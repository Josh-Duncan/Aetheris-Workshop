import Foundation
import Darwin

/// Monotonic and wall-clock time source shared by all experiment records.
enum Clock {
    static let start = continuousTime()

    static func continuousTime() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000.0
    }

    static func elapsed() -> Double { continuousTime() - start }

    static func utcNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}

/// Thread-safe bounded experiment cancellation state.
final class CancellationState: @unchecked Sendable {
    struct Request {
        let timestamp: String
        let elapsed: Double
        let phase: String?
        let reason: String
    }

    private let condition = NSCondition()
    private var request: Request?
    private var phase: String?

    var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return request != nil
    }

    var cancellationRequest: Request? {
        condition.lock()
        defer { condition.unlock() }
        return request
    }

    func setPhase(_ name: String?) {
        condition.lock()
        phase = name
        condition.unlock()
    }

    func cancel(reason: String = "SIGINT") {
        condition.lock()
        if request == nil {
            request = Request(timestamp: Clock.utcNow(), elapsed: Clock.elapsed(), phase: phase, reason: reason)
            condition.broadcast()
        }
        condition.unlock()
    }

    func wait(seconds: Double) {
        condition.lock()
        if request == nil && seconds > 0 {
            _ = condition.wait(until: Date(timeIntervalSinceNow: seconds))
        }
        condition.unlock()
    }
}

/// Validates and stores command-line experiment configuration.
struct Arguments: Sendable {
    var mode = "observe"
    var baseline = 5.0
    var workload = 5.0
    var recovery = 5.0
    var interval = 1.0
    var workers = ProcessInfo.processInfo.activeProcessorCount
    var intensity = 0.8
    var outputDirectory: URL

    static func parse(_ argv: [String], projectRoot: URL) -> Arguments? {
        var args = Arguments(outputDirectory: projectRoot.appendingPathComponent("results", isDirectory: true))
        var i = 1
        while i < argv.count {
            let key = argv[i]
            guard i + 1 < argv.count || key == "--help" || key == "-h" else {
                fputs("Missing value for \(key)\n", stderr)
                return nil
            }
            switch key {
            case "--help", "-h":
                usage()
                return nil
            case "--mode":
                args.mode = argv[i + 1]; i += 2
            case "--baseline":
                guard let v = Double(argv[i + 1]), v >= 0 else { return nil }; args.baseline = v; i += 2
            case "--workload":
                guard let v = Double(argv[i + 1]), v >= 0 else { return nil }; args.workload = v; i += 2
            case "--recovery":
                guard let v = Double(argv[i + 1]), v >= 0 else { return nil }; args.recovery = v; i += 2
            case "--sampling-interval", "--interval":
                guard let v = Double(argv[i + 1]), v > 0 else { return nil }; args.interval = v; i += 2
            case "--workers":
                guard let v = Int(argv[i + 1]), v > 0, v <= 64 else { return nil }; args.workers = v; i += 2
            case "--intensity":
                guard let v = Double(argv[i + 1]), v >= 0, v <= 1 else { return nil }; args.intensity = v; i += 2
            case "--output-dir", "--output":
                args.outputDirectory = URL(fileURLWithPath: argv[i + 1], isDirectory: true); i += 2
            default:
                fputs("Unknown argument: \(key)\n", stderr)
                return nil
            }
        }
        guard ["observe", "cpu", "gpu", "sequential-cpu-gpu"].contains(args.mode) else {
            fputs("Invalid mode: \(args.mode)\n", stderr)
            return nil
        }
        if args.mode == "observe" { args.workload = 0; args.recovery = 0 }
        return args
    }

    static func usage() {
        print("""
        telemetry-validation-swift
        --mode observe|cpu|gpu|sequential-cpu-gpu
        --baseline SEC --workload SEC --recovery SEC
        --sampling-interval SEC --workers N --intensity 0..1
        --output-dir DIRECTORY
        """)
    }
}

struct CollectorMetric: Encodable {
    let name: String
    let start_monotonic_seconds: Double
    let completion_monotonic_seconds: Double
    let elapsed_ms: Double
    let success: Bool
    let sample_age_ms: Double?
}

/// Reusable sample result with compatibility names for the Python analyzer.
struct TelemetrySample: Encodable {
    let type = "telemetry_sample"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let sample_sequence: Int
    let workload_phase: String
    let cpu_utilization_percent: Double?
    let gpu_device_utilization_percent: Double?
    let gpu_renderer_utilization_percent: Double?
    let gpu_tiler_utilization_percent: Double?
    let temperature_sensors: [[String: AnyEncodable]]
    let thermal_state: String?
    let macroscope_process: [String: AnyEncodable]?
    let harness_process: [String: AnyEncodable]?
    let sample_collection_latency_ms: Double
    let collector_metrics: [CollectorMetric]
    let errors: [String]
}

struct AnyEncodable: Encodable, @unchecked Sendable {
    let value: Any
    init(_ value: Any) { self.value = value }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let v = value as? String { try container.encode(v) }
        else if let v = value as? Int { try container.encode(v) }
        else if let v = value as? Double { try container.encode(v) }
        else if let v = value as? Bool { try container.encode(v) }
        else if value is NSNull { try container.encodeNil() }
        else { try container.encodeNil() }
    }
}

struct PhaseMarker: Encodable {
    let type = "phase_marker"
    let event_type: String
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let phase_name: String
    let phase_index: Int
    var status: String? = nil
}

struct Metadata: Encodable {
    let type = "experiment_metadata"
    let experiment_id: String
    let start_timestamp_utc: String
    let mode: String
    let phase_config: [String: AnyEncodable]
    let hardware_model: String?
    let chip: String?
    let macos_version: String?
    let collector_versions: [String: String]
    let sampling_interval_seconds: Double
    let harness_name: String
}

/// Aggregate host CPU counter collector.
final class CPUCollector: @unchecked Sendable {
    private var previous: [processor_cpu_load_info_data_t]?

    func sample() -> (value: Double?, metric: CollectorMetric) {
        let start = Clock.continuousTime()
        var count: natural_t = 0
        var raw: processor_info_array_t?
        var rawCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &raw, &rawCount)
        guard result == KERN_SUCCESS, let raw else {
            let now = Clock.continuousTime()
            return (nil, CollectorMetric(name: "cpu", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: false, sample_age_ms: nil))
        }
        let ptr = raw.withMemoryRebound(to: processor_cpu_load_info_data_t.self, capacity: Int(count)) { $0 }
        let current = Array(UnsafeBufferPointer(start: ptr, count: Int(count)))
        vm_deallocate(mach_host_self(), vm_address_t(UInt(bitPattern: raw)), vm_size_t(Int(count) * MemoryLayout<natural_t>.stride))
        defer {
            previous = current
        }
        guard let previous else {
            let now = Clock.continuousTime()
            return (nil, CollectorMetric(name: "cpu", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: false, sample_age_ms: nil))
        }
        var idle: UInt64 = 0
        var busy: UInt64 = 0
        for i in 0..<Int(count) {
            let p = previous[i]
            let c = current[i]
            guard c.cpu_ticks.0 >= p.cpu_ticks.0, c.cpu_ticks.1 >= p.cpu_ticks.1,
                  c.cpu_ticks.2 >= p.cpu_ticks.2, c.cpu_ticks.3 >= p.cpu_ticks.3 else {
                let now = Clock.continuousTime()
                return (nil, CollectorMetric(name: "cpu", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: false, sample_age_ms: nil))
            }
            idle += UInt64(c.cpu_ticks.2 - p.cpu_ticks.2)
            busy += UInt64(c.cpu_ticks.0 - p.cpu_ticks.0)
            busy += UInt64(c.cpu_ticks.1 - p.cpu_ticks.1)
            busy += UInt64(c.cpu_ticks.3 - p.cpu_ticks.3)
        }
        let total = idle + busy
        let value = total > 0 ? max(0, min(100, Double(busy) / Double(total) * 100)) : 0
        let now = Clock.continuousTime()
        return (value, CollectorMetric(name: "cpu", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: true, sample_age_ms: 0))
    }
}

/// GPU utilization collector based on the existing read-only ioreg source.
enum GPUCollector {
    static func sample(cancellation: CancellationState) -> (device: Double?, renderer: Double?, tiler: Double?, metric: CollectorMetric) {
        let start = Clock.continuousTime()
        let process = ManagedProcess.run(
            executable: URL(fileURLWithPath: "/usr/sbin/ioreg"),
            arguments: ["-r", "-d", "1", "-w", "500", "-c", "AGXAccelerator"],
            cancellation: cancellation, timeout: 5)
        let text = process.output
        func read(_ key: String) -> Double? {
            guard let range = text.range(of: "\"\(key)\"\\s*=\\s*([^,}\\n]+)", options: .regularExpression) else { return nil }
            let raw = String(text[range])
            let match = raw.split(separator: "=").last.map(String.init) ?? ""
            return Double(match.trimmingCharacters(in: CharacterSet(charactersIn: " %\"").union(.whitespacesAndNewlines)))
        }
        let now = Clock.continuousTime()
        let device = read("Device Utilization %")
        let renderer = read("Renderer Utilization %")
        let tiler = read("Tiler Utilization %")
        return (device, renderer, tiler, CollectorMetric(name: "gpu", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: process.status == 0 && process.terminationReason == "exit" && (device != nil || renderer != nil || tiler != nil), sample_age_ms: 0))
    }
}

/// Temperature collection reuses the proven project-local IOHID diagnostic executable.
enum TemperatureCollector {
    static var executable: URL {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while dir.path != "/" {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("Sources/Macroscope").path) {
                break
            }
            dir.deleteLastPathComponent()
        }
        let projectRoot = dir
        return projectRoot.appendingPathComponent("scripts/smc-hid-event-diagnostic/.build/debug/smc-hid-event-diagnostic")
    }

    static func sample(cancellation: CancellationState) -> ([[String: AnyEncodable]], CollectorMetric) {
        let start = Clock.continuousTime()
        let process = ManagedProcess.run(executable: executable, arguments: [], cancellation: cancellation, timeout: 15)
        var success = process.status == 0 && process.terminationReason == "exit"
        let text = process.output
        var sensors: [[String: AnyEncodable]] = []
        for line in text.components(separatedBy: .newlines) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["test"] as? String == "iohid_event_system",
                  let services = obj["services"] as? [[String: Any]] else { continue }
            var seen: Set<String> = []
            for service in services {
                guard let name = service["name"] as? String, name.lowercased().contains("tdie") else { continue }
                guard !seen.contains(name) else { continue }
                seen.insert(name)
                let celsius = service["temp_celsius"] as? Double
                let valid = celsius != nil && celsius!.isFinite && celsius! > -50 && celsius! < 150
                sensors.append([
                    "name": AnyEncodable(name),
                    "celsius": AnyEncodable(valid ? celsius! : NSNull()),
                    "smc_key": AnyEncodable(service["smc_key"] as Any),
                    "available": AnyEncodable(valid)
                ])
            }
        }
        let now = Clock.continuousTime()
        success = success && !sensors.isEmpty
        return (sensors, CollectorMetric(name: "temperature", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: success, sample_age_ms: 0))
    }
}

enum ThermalCollector {
    static func sample() -> (String?, CollectorMetric) {
        let start = Clock.continuousTime()
        let name: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: name = "nominal"
        case .fair: name = "fair"
        case .serious: name = "serious"
        case .critical: name = "critical"
        @unknown default: name = "unknown"
        }
        let now = Clock.continuousTime()
        return (name, CollectorMetric(name: "thermal", start_monotonic_seconds: start, completion_monotonic_seconds: now, elapsed_ms: (now - start) * 1000, success: name != "unknown", sample_age_ms: 0))
    }
}

final class HarnessOverheadTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCPUSeconds: Double?
    private var previousWallSeconds: Double?

    func cpuPercent(currentCPUSeconds: Double, wall: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let percent: Double
        if let previousCPUSeconds, let previousWallSeconds {
            let wallDelta = wall - previousWallSeconds
            percent = wallDelta > 0
                ? max(0, min(100, (currentCPUSeconds - previousCPUSeconds) / wallDelta * 100))
                : 0
        } else {
            percent = 0
        }
        previousCPUSeconds = currentCPUSeconds
        previousWallSeconds = wall
        return percent
    }
}

enum ProcessCollector {
    private static let overheadTracker = HarnessOverheadTracker()

    static func processMetrics(filter: String, cancellation: CancellationState) -> [String: AnyEncodable]? {
        let process = ManagedProcess.run(executable: URL(fileURLWithPath: "/bin/ps"),
                                         arguments: ["-eo", "pid=,rss=,%cpu=,comm="],
                                         cancellation: cancellation, timeout: 5)
        guard process.status == 0, process.terminationReason == "exit" else { return nil }
        let text = process.output
        for line in text.components(separatedBy: .newlines) {
            guard line.contains(filter) else { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 4,
                  let pid = Int(parts[0]),
                  let rss = Int(parts[1]),
                  let cpu = Double(parts[2]) else { continue }
            return ["pid": AnyEncodable(pid), "rss_kb": AnyEncodable(rss), "cpu_percent": AnyEncodable(cpu)]
        }
        return nil
    }

    static func harnessMetrics() -> [String: AnyEncodable] {
        var info = rusage()
        getrusage(RUSAGE_SELF, &info)
        let cpuSeconds = Double(info.ru_utime.tv_sec + info.ru_stime.tv_sec)
            + Double(info.ru_utime.tv_usec + info.ru_stime.tv_usec) / 1_000_000.0
        let wall = Clock.continuousTime()
        let cpuPercent = overheadTracker.cpuPercent(currentCPUSeconds: cpuSeconds, wall: wall)
        var taskInfo = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &taskInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let rss = kr == KERN_SUCCESS ? Int(taskInfo.resident_size / 1024) : 0
        return ["pid": AnyEncodable(Int(ProcessInfo.processInfo.processIdentifier)), "rss_kb": AnyEncodable(rss), "cpu_percent": AnyEncodable(cpuPercent)]
    }
}
