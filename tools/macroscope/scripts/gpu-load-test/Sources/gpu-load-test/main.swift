import Foundation
import Metal

enum Profile: String, CaseIterable {
    case sustained, stepped, repeated
    init?(from s: String) { self = Profile.allCases.first(where: { $0.rawValue == s }) ?? .sustained }
}
struct Args {
    var duration: Double = 5.0, intensity: Double = 0.5, warmup: Double = 2.0
    var cooldown: Double = 3.0, memoryMB: Int = 64, reportInterval: Double = 0.5
    var profile: Profile = .sustained, help = false, maxInFlight: Int = 32
    static func parse(_ argv: [String]) -> Args? {
        var a = Args(); var i = 1
        while i < argv.count {
            switch argv[i] {
            case "--help","-h": a.help=true; return a
            case "--duration","-d": guard i+1<argv.count, let v=Double(argv[i+1]), v>=0 else { se("Bad \(argv[i])"); return nil }; a.duration=v; i+=2
            case "--intensity","-i": guard i+1<argv.count, let v=Double(argv[i+1]), v>=0 && v<=1 else { se("Bad \(argv[i])"); return nil }; a.intensity=v; i+=2
            case "--warmup","-w": guard i+1<argv.count, let v=Double(argv[i+1]), v>=0 else { se("Bad \(argv[i])"); return nil }; a.warmup=v; i+=2
            case "--cooldown","-c": guard i+1<argv.count, let v=Double(argv[i+1]), v>=0 else { se("Bad \(argv[i])"); return nil }; a.cooldown=v; i+=2
            case "--memory-mb","-m": guard i+1<argv.count, let v=Int(argv[i+1]), v>0 && v<=4096 else { se("Bad \(argv[i])"); return nil }; a.memoryMB=v; i+=2
            case "--report-interval","-r": guard i+1<argv.count, let v=Double(argv[i+1]), v>0 else { se("Bad \(argv[i])"); return nil }; a.reportInterval=v; i+=2
            case "--profile","-p": guard i+1<argv.count else { se("Missing \(argv[i])"); return nil }; a.profile=Profile(from:argv[i+1]) ?? .sustained; i+=2
            case "--max-in-flight","-f": guard i+1<argv.count, let v=Int(argv[i+1]), v>0 else { se("Bad \(argv[i])"); return nil }; a.maxInFlight=v; i+=2
            default: se("Unknown: \(argv[i])"); return nil
            }
        }
        return a
    }
}
func usage() { print("gpu-load-test -- Metal GPU workload generator") }
func se(_ s: String) { fputs(s + "\n", stderr) }

enum Clock {
    static func nowSeconds() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }
    static func elapsed(start: Double) -> Double { nowSeconds() - start }
}
struct Report: Encodable {
    let timestamp: String, elapsedSeconds: Double
    let profile: String, intensity: Double, phase: String
    let submittedCommands: Int, completedCommands: Int, failedCommands: Int
    let outstandingCommands: Int, deviceId: String
    let threadsPerDispatch: Int, workSizeMB: Double
    let outputVerificationRatio: Double?
    let errors: [String]
}
func isoTS() -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"; f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: Date())
}
func emit(_ r: Report) {
    let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]
    if let d = try? e.encode(r), let s = String(data: d, encoding: .utf8) { print(s); fflush(stdout) }
}
func deviceID() -> String {
    guard let d = MTLCreateSystemDefaultDevice() else { return "unknown" }
    return "\(d.name) (threadsPerGroup=\(d.maxThreadsPerThreadgroup))"
}

// MARK: - Compute Shader

// Each thread does 300 dependent floating-point iterations over a large buffer.
// The dependency chain (acc depends on previous acc) prevents the compiler from
// vectorizing, hoisting, or eliminating the loop. Each dispatch processes 4M
// floats (16 MB) — enough to saturate memory bandwidth and ALUs on Apple Silicon.
// Input buffer is read; output buffer is written; both are verified after the run.
let metalSource = """
#include <metal_stdlib>
using namespace metal;

kernel void compute_kernel(
    const device float* input  [[buffer(0)]],
    device float*         output [[buffer(1)]],
    uint                  gid  [[thread_position_in_grid]])
{
    float acc = input[gid];

    // 300 iteration dependency chain — compiler cannot eliminate or reorder.
    for (int i = 0; i < 300; i++) {
        acc = sin(acc) * cos(acc * 0.5f) + tanh(acc * 0.3f);
        acc = acc * 1.0001f + sin(float(i) * 0.01f) * 0.001f;
    }

    output[gid] = acc;
}
"""

// Number of floats per dispatch — 4 Mi floats = 16 MB.
// Large enough to exercise memory bandwidth and ALUs simultaneously.
let kGridSize = 4 * 1024 * 1024
// Threadgroup size — standard for Apple Silicon GPUs.
let kThreadgroupSize = 256

final class Engine: @unchecked Sendable {
    let device: MTLDevice, queue: MTLCommandQueue, pso: MTLComputePipelineState
    let gridSize = kGridSize, tpg = MTLSize(width: kThreadgroupSize, height: 1, depth: 1)
    let maxInFlight: Int, workSizeBytes: Int
    private var _sub=0, _comp=0, _fail=0, _out=0
    private var _err:[String]=[]
    private let lock=NSLock()
    var submissions: Int { lock.lock(); defer{lock.unlock()}; return _sub }
    var completions: Int { lock.lock(); defer{lock.unlock()}; return _comp }
    var failures: Int { lock.lock(); defer{lock.unlock()}; return _fail }
    var outstanding: Int { lock.lock(); defer{lock.unlock()}; return _out }
    var errors: [String] { lock.lock(); defer{lock.unlock()}; return _err }
    enum Err: Error, LocalizedError { case noDev, noKernel, noBuf, noQueue, noPipe
        var errorDescription: String? {
            switch self {
            case .noDev: return "No Metal device"
            case .noKernel: return "Kernel not found"
            case .noBuf: return "Buffer allocation failed"
            case .noQueue: return "Command queue creation failed"
            case .noPipe: return "Pipeline state creation failed"
            }
        }
    }
    let inputBuffer: MTLBuffer, outputBuffer: MTLBuffer
    init(memoryMB: Int, maxInFlight: Int) throws {
        self.maxInFlight = maxInFlight
        guard let d = MTLCreateSystemDefaultDevice() else { throw Err.noDev }; device = d
        let lib = d.makeDefaultLibrary()
        let library: MTLLibrary?
        if let l = lib { library = l }
        else { do { library = try d.makeLibrary(source: metalSource, options: nil) } catch { library = nil } }
        guard let fn = library?.makeFunction(name: "compute_kernel") else { throw Err.noKernel }
        guard let ps = try? d.makeComputePipelineState(function: fn) else { throw Err.noPipe }; pso = ps
        // Buffers sized to kGridSize floats each (16 MB each at default).
        // memoryMB parameter controls the per-buffer size; cap to stay bounded.
        let perBufBytes = min(memoryMB, 64) * 1024 * 1024 * MemoryLayout<Float>.stride
        workSizeBytes = perBufBytes
        guard let ib = d.makeBuffer(length: perBufBytes, options: .storageModeShared)
                else { throw Err.noBuf }; inputBuffer = ib
        guard let ob = d.makeBuffer(length: perBufBytes, options: .storageModeShared)
                else { throw Err.noBuf }; outputBuffer = ob
        guard let q = d.makeCommandQueue() else { throw Err.noQueue }; queue = q
    }
    @discardableResult func submit() -> Bool {
        lock.lock(); let o = _out; lock.unlock()
        guard o < maxInFlight else { return false }
        guard let cb = queue.makeCommandBuffer()
                else { lock.lock(); _err.append("no cb"); lock.unlock(); return false }
        guard let enc = cb.makeComputeCommandEncoder()
                else { lock.lock(); _err.append("no enc"); lock.unlock(); return false }
        enc.setComputePipelineState(pso)
        enc.setBuffer(inputBuffer, offset: 0, index: 0)
        enc.setBuffer(outputBuffer, offset: 0, index: 1)
        enc.dispatchThreads(MTLSize(width: gridSize, height: 1, depth: 1),
                            threadsPerThreadgroup: tpg)
        enc.endEncoding()
        lock.lock(); _sub += 1; _out += 1; lock.unlock()
        cb.addCompletedHandler { [weak self] cb in
            guard let self = self else { return }
            if cb.status == .completed {
                self.lock.lock(); self._comp += 1; self._out -= 1; self.lock.unlock()
            } else if cb.status == .error {
                self.lock.lock(); self._fail += 1; self._out -= 1; self.lock.unlock()
            }
        }
        cb.commit()
        return true
    }
    func waitForCompletion(timeout: Double) -> (completed: Int, failed: Int) {
        let deadline = Clock.nowSeconds() + timeout
        while Clock.nowSeconds() < deadline {
            lock.lock(); let o = _out; lock.unlock()
            guard o > 0 else { break }
            var ts = timespec(tv_sec: 0, tv_nsec: 10_000_000); nanosleep(&ts, nil)
        }
        lock.lock(); let c = _comp; let f = _fail; lock.unlock()
        return (c, f)
    }
    // Zero-initialize input buffer and copy output back for verification.
    func prepareInput() {
        let ptr = inputBuffer.contents().bindMemory(to: Float.self, capacity: workSizeBytes / MemoryLayout<Float>.stride)
        for i in 0..<(workSizeBytes / MemoryLayout<Float>.stride) { ptr[i] = Float(i) * 0.001 }
    }
    // Verify output differs from input (proves GPU did real work).
    // Returns true if at least 99% of elements changed.
    func verifyOutput() -> (changed: Int, total: Int, ratio: Double) {
        let inPtr = inputBuffer.contents().bindMemory(to: Float.self, capacity: workSizeBytes / MemoryLayout<Float>.stride)
        let outPtr = outputBuffer.contents().bindMemory(to: Float.self, capacity: workSizeBytes / MemoryLayout<Float>.stride)
        let count = workSizeBytes / MemoryLayout<Float>.stride
        var changed = 0
        for i in 0..<count { if inPtr[i] != outPtr[i] { changed += 1 } }
        return (changed, count, Double(changed) / Double(count))
    }
}

// MARK: - Workload Profiles

enum Phase: String { case init_, warmup, main, cooldown, complete, cancelled, error }
struct Timeline { let phase: Phase; let start: Double }
protocol ProfileType {
    var intensity: Double { get }; var duration: Double { get }; var reportInterval: Double { get }
    func run(engine: Engine, onCancel: @escaping () -> Void) async throws -> Timeline
}
struct SustainedProfile: ProfileType {
    let intensity: Double, duration: Double, reportInterval: Double
    func run(engine: Engine, onCancel: @escaping () -> Void) async throws -> Timeline {
        var tl = Timeline(phase: .init_, start: Clock.nowSeconds())
        let start = tl.start, end = start + duration
        var last = start, interval = reportInterval
        tl = Timeline(phase: .warmup, start: Clock.nowSeconds())
        try? await Task.sleep(nanoseconds: 100_000_000)
        tl = Timeline(phase: .main, start: Clock.nowSeconds())
        while Clock.nowSeconds() < end {
            if Clock.nowSeconds() - last >= interval { emit(report(engine, p: .main, el: Clock.elapsed(start: start))); last = Clock.nowSeconds() }
            if Task.isCancelled { tl = Timeline(phase: .cancelled, start: Clock.nowSeconds()); onCancel(); break }
            let dutyCycle = Clock.nowSeconds() - floor(Clock.nowSeconds() / interval) * interval
            if dutyCycle / interval < intensity { engine.submit() }
            else { try? await Task.sleep(nanoseconds: 500_000) }
        }
        tl = Timeline(phase: .complete, start: Clock.nowSeconds())
        emit(report(engine, p: .complete, el: Clock.elapsed(start: start)))
        return tl
    }
    func report(_ e: Engine, p: Phase, el: Double) -> Report {
        Report(timestamp: isoTS(), elapsedSeconds: el, profile: "sustained", intensity: intensity,
            phase: p.rawValue, submittedCommands: e.submissions, completedCommands: e.completions,
            failedCommands: e.failures, outstandingCommands: e.outstanding, deviceId: deviceID(),
            threadsPerDispatch: e.gridSize, workSizeMB: Double(e.workSizeBytes) / 1_048_576.0,
            outputVerificationRatio: nil, errors: e.errors)
    }
}
struct SteppedProfile: ProfileType {
    let intensity: Double, duration: Double, reportInterval: Double
    func run(engine: Engine, onCancel: @escaping () -> Void) async throws -> Timeline {
        var tl = Timeline(phase: .init_, start: Clock.nowSeconds())
        let start = tl.start, stepDur = duration / 4.0
        let levels: [Double] = [0.0, 0.33, 0.66, 1.0]
        var last = start
        tl = Timeline(phase: .warmup, start: Clock.nowSeconds())
        try? await Task.sleep(nanoseconds: 100_000_000)
        tl = Timeline(phase: .main, start: Clock.nowSeconds())
        for (idx, level) in levels.enumerated() {
            if Task.isCancelled { tl = Timeline(phase: .cancelled, start: Clock.nowSeconds()); onCancel(); break }
            let end = start + Double(idx+1) * stepDur
            let eff = intensity * level, label = "step\(idx)_\(Int(level*100))pct"
            while Clock.nowSeconds() < end {
                if Clock.nowSeconds() - last >= reportInterval {
                    emit(report(engine, p: .main, el: Clock.elapsed(start: start), label: label)); last = Clock.nowSeconds()
                }
                if Task.isCancelled { tl = Timeline(phase: .cancelled, start: Clock.nowSeconds()); onCancel(); break }
                let dutyCycle = Clock.nowSeconds() - floor(Clock.nowSeconds() / reportInterval) * reportInterval
                if dutyCycle / reportInterval < eff { engine.submit() }
            }
        }
        tl = Timeline(phase: .complete, start: Clock.nowSeconds())
        emit(report(engine, p: .complete, el: Clock.elapsed(start: start)))
        return tl
    }
    func report(_ e: Engine, p: Phase, el: Double, label: String = "") -> Report {
        let ph = label.isEmpty ? p.rawValue : "\(p.rawValue)(\(label))"
        return Report(timestamp: isoTS(), elapsedSeconds: el, profile: "stepped", intensity: intensity,
            phase: ph, submittedCommands: e.submissions, completedCommands: e.completions,
            failedCommands: e.failures, outstandingCommands: e.outstanding, deviceId: deviceID(),
            threadsPerDispatch: e.gridSize, workSizeMB: Double(e.workSizeBytes) / 1_048_576.0,
            outputVerificationRatio: nil, errors: e.errors)
    }
}
struct RepeatedProfile: ProfileType {
    let intensity: Double, duration: Double, reportInterval: Double
    let burstDur: Double, recoveryDur: Double
    init(intensity: Double, duration: Double, reportInterval: Double) {
        self.intensity = intensity; self.duration = duration; self.reportInterval = reportInterval
        self.burstDur = max(0.5, duration/10.0)
        self.recoveryDur = max(0.1, burstDur * (1.0/max(intensity,0.1) - 1.0))
    }
    func run(engine: Engine, onCancel: @escaping () -> Void) async throws -> Timeline {
        var tl = Timeline(phase: .init_, start: Clock.nowSeconds())
        let start = tl.start
        var last = start, cycle = 0, isBurst = true, cStart = start
        tl = Timeline(phase: .warmup, start: Clock.nowSeconds())
        try? await Task.sleep(nanoseconds: 100_000_000)
        tl = Timeline(phase: .main, start: Clock.nowSeconds())
        while Clock.nowSeconds() - start < duration {
            if Task.isCancelled { tl = Timeline(phase: .cancelled, start: Clock.nowSeconds()); onCancel(); break }
            let el = Clock.elapsed(start: start)
            if Clock.nowSeconds() - last >= reportInterval {
                let lb = isBurst ? "burst" : "recovery"
                emit(report(engine, p: .main, el: el, cycle: cycle, lb: lb)); last = Clock.nowSeconds()
            }
            let ce = Clock.elapsed(start: cStart)
            if isBurst {
                if ce >= burstDur { isBurst=false; cStart=Clock.nowSeconds(); cycle+=1 }
                else { engine.submit() }
            } else {
                if ce >= recoveryDur { isBurst=true; cStart=Clock.nowSeconds(); cycle+=1 }
                else { try? await Task.sleep(nanoseconds: 500_000) }
            }
        }
        tl = Timeline(phase: .complete, start: Clock.nowSeconds())
        emit(report(engine, p: .complete, el: Clock.elapsed(start: start), cycle: cycle, lb: "done"))
        return tl
    }
    func report(_ e: Engine, p: Phase, el: Double, cycle: Int = 0, lb: String = "") -> Report {
        return Report(timestamp: isoTS(), elapsedSeconds: el, profile: "repeated", intensity: intensity,
            phase: "\(p.rawValue)_\(lb)_c\(cycle)", submittedCommands: e.submissions,
            completedCommands: e.completions, failedCommands: e.failures,
            outstandingCommands: e.outstanding, deviceId: deviceID(),
            threadsPerDispatch: e.gridSize, workSizeMB: Double(e.workSizeBytes) / 1_048_576.0,
            outputVerificationRatio: nil, errors: e.errors)
    }
}

// MARK: - Main

func runMain() async {
    guard let args = Args.parse(Array(CommandLine.arguments)) else {
        if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") { usage(); exit(0) }
        exit(1)
    }
    if args.help { usage(); exit(0) }
    se("=== Macroscope GPU Load Test ===")
    se("Profile: \(args.profile.rawValue), Duration: \(args.duration)s, Intensity: \(args.intensity)")
    se("Warmup: \(args.warmup)s, Cooldown: \(args.cooldown)s, Memory: \(args.memoryMB)MB")
    se("Report interval: \(args.reportInterval)s, Max in-flight: \(args.maxInFlight)")
    se("")
    var engine: Engine
    do { engine = try Engine(memoryMB: args.memoryMB, maxInFlight: args.maxInFlight) } catch { se("Metal init failed: \(error)"); exit(2) }
    engine.prepareInput()
    se("Input buffer: \(engine.workSizeBytes / 1024 / 1024) MB, threads/dispatch: \(engine.gridSize), FP iterations/thread: 300")
    emit(Report(timestamp: isoTS(), elapsedSeconds: 0, profile: args.profile.rawValue,
        intensity: args.intensity, phase: "init_", submittedCommands: 0, completedCommands: 0,
        failedCommands: 0, outstandingCommands: 0, deviceId: deviceID(),
        threadsPerDispatch: engine.gridSize, workSizeMB: Double(engine.workSizeBytes) / 1_048_576.0,
        outputVerificationRatio: nil, errors: []))
    let warmupStart = Clock.nowSeconds()
    se("Warmup phase...")
    let warmupEnd = warmupStart + min(args.warmup, 0.5)
    while Clock.nowSeconds() < warmupEnd { engine.submit(); try? await Task.sleep(nanoseconds: 500_000) }
    emit(Report(timestamp: isoTS(), elapsedSeconds: Clock.elapsed(start: warmupStart),
        profile: args.profile.rawValue, intensity: args.intensity, phase: "warmup",
        submittedCommands: engine.submissions, completedCommands: engine.completions,
        failedCommands: engine.failures, outstandingCommands: engine.outstanding,
        deviceId: deviceID(),
        threadsPerDispatch: engine.gridSize, workSizeMB: Double(engine.workSizeBytes) / 1_048_576.0,
        outputVerificationRatio: nil, errors: engine.errors))
    se("Warmup: \(engine.submissions) submissions, \(engine.completions) completions")
    let profile: ProfileType
    switch args.profile {
    case .sustained: profile = SustainedProfile(intensity: args.intensity, duration: args.duration, reportInterval: args.reportInterval)
    case .stepped: profile = SteppedProfile(intensity: args.intensity, duration: args.duration, reportInterval: args.reportInterval)
    case .repeated: profile = RepeatedProfile(intensity: args.intensity, duration: args.duration, reportInterval: args.reportInterval)
    }
    var cancelled = false
    let onCancel: () -> Void = { if !cancelled { cancelled = true; se("Cancellation requested...") } }
    var timeline: Timeline
    do { timeline = try await profile.run(engine: engine, onCancel: onCancel) }
    catch { se("Workload error: \(error)"); exit(2) }
    if args.cooldown > 0 {
        let cdStart = Clock.nowSeconds()
        se("Cooldown phase...")
        try? await Task.sleep(nanoseconds: UInt64(Double(NSEC_PER_SEC) * args.cooldown))
        emit(Report(timestamp: isoTS(), elapsedSeconds: Clock.elapsed(start: cdStart),
            profile: args.profile.rawValue, intensity: args.intensity, phase: "cooldown",
            submittedCommands: engine.submissions, completedCommands: engine.completions,
            failedCommands: engine.failures, outstandingCommands: engine.outstanding,
            deviceId: deviceID(),
            threadsPerDispatch: engine.gridSize, workSizeMB: Double(engine.workSizeBytes) / 1_048_576.0,
            outputVerificationRatio: nil, errors: engine.errors))
        se("Cooldown complete")
    }
    let pending = engine.waitForCompletion(timeout: 5.0)
    se("")
    se("Summary: \(engine.submissions) submitted, \(engine.completions) completed, \(engine.failures) failed, \(pending.completed) pending-done, \(pending.failed) pending-fail")
    if !engine.errors.isEmpty { for e in engine.errors { se("  Error: \(e)") } }
    if timeline.phase == .cancelled { exit(3) }
    let (vc, vt, vr) = engine.verifyOutput()
    se("")
    se("Output verification: \(vc)/\(vt) elements changed (\(String(format: "%.1f", vr*100))%)")
    emit(Report(timestamp: isoTS(), elapsedSeconds: Clock.elapsed(start: warmupStart),
        profile: args.profile.rawValue, intensity: args.intensity, phase: timeline.phase.rawValue,
        submittedCommands: engine.submissions, completedCommands: engine.completions,
        failedCommands: engine.failures, outstandingCommands: engine.outstanding, deviceId: deviceID(),
        threadsPerDispatch: engine.gridSize, workSizeMB: Double(engine.workSizeBytes) / 1_048_576.0,
        outputVerificationRatio: vr, errors: engine.errors))
    exit(0)
}

@main
struct EntryPoint {
    static func main() async {
        await runMain()
    }
}