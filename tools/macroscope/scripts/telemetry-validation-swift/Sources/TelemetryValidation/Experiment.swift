import Foundation
import Darwin

/// Lock-protected result set for independently executing collectors.
final class CollectionResults: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var cpu: Double?
    private(set) var gpuDevice: Double?
    private(set) var gpuRenderer: Double?
    private(set) var gpuTiler: Double?
    private(set) var temperatures: [[String: AnyEncodable]] = []
    private(set) var thermal: String?
    private(set) var metrics: [CollectorMetric] = []
    private(set) var errors: [String] = []

    func setCPU(_ value: Double?, _ metric: CollectorMetric) {
        lock.lock(); cpu = value
        if value == nil { errors.append("cpu unavailable") }
        metrics.append(metric); lock.unlock()
    }
    func setGPU(device: Double?, renderer: Double?, tiler: Double?, metric: CollectorMetric) {
        lock.lock(); gpuDevice = device; gpuRenderer = renderer; gpuTiler = tiler
        if !metric.success { errors.append("gpu unavailable") }
        metrics.append(metric); lock.unlock()
    }
    func setTemperature(_ value: [[String: AnyEncodable]], _ metric: CollectorMetric) {
        lock.lock(); temperatures = value
        if !metric.success { errors.append("temperature unavailable") }
        metrics.append(metric); lock.unlock()
    }
    func setThermal(_ value: String?, _ metric: CollectorMetric) {
        lock.lock(); thermal = value
        if !metric.success { errors.append("thermal unavailable") }
        metrics.append(metric); lock.unlock()
    }
}

// Serializes records from the phase and workload threads in a single JSONL stream.
final class RecordWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private var failure: Error?

    init(_ handle: FileHandle) { self.handle = handle }
    func emit<T: Encodable>(_ value: T) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var data = try encoder.encode(value)
            data.append(0x0a)
            try handle.write(contentsOf: data)
        } catch {
            if failure == nil { failure = error }
        }
    }
    func flush() throws {
        lock.lock()
        defer { lock.unlock() }
        if let failure { throw failure }
        try handle.synchronize()
    }
}

struct WorkloadRecord: Encodable {
    let type = "workload_event"
    let event_type: String
    let phase_name: String
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    var pid: Int32? = nil
    var status: Int32? = nil
    var termination_reason: String? = nil
    var cleanup: String? = nil
    var error: String? = nil
}

struct CancellationRecord: Encodable {
    let type = "cancellation"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let phase_name: String?
    let reason: String
    let completed_samples: Int
    let errors: [String]
}

final class WorkloadResult: @unchecked Sendable {
    private let lock = NSLock()
    private var error: String?
    func setError(_ value: String?) { lock.lock(); error = value; lock.unlock() }
    func getError() -> String? { lock.lock(); defer { lock.unlock() }; return error }
}

final class CPUProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var activeWorkers = 0
    func markActive(total: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        activeWorkers += 1
        return activeWorkers == total
    }
}

// Parses the GPU tool's live JSONL reports until a command submission is observed.
final class GPUProgress: @unchecked Sendable {
    private var buffer = Data()
    func consume(_ data: Data) -> Int? {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0a) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
               object["phase"] as? String == "main",
               let submitted = object["submittedCommands"] as? Int, submitted > 0 {
                return submitted
            }
        }
        if buffer.count > 65536 { buffer.removeAll() }
        return nil
    }
}

/// Coordinates phases, concurrent collection, workload subprocesses, and JSONL output.
enum Experiment {
    static func run(args: Arguments, projectRoot: URL) throws -> Int32 {
        _ = Clock.start
        let cancellation = CancellationState()
        let signalSource = installCancellation(cancellation)
        defer { signalSource.cancel(); signal(SIGINT, SIG_DFL) }
        try FileManager.default.createDirectory(at: args.outputDirectory, withIntermediateDirectories: true)
        let experimentId = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let timestamp = Clock.utcNow()
        let jsonl = args.outputDirectory.appendingPathComponent("swift-\(experimentId).jsonl")
        let summary = args.outputDirectory.appendingPathComponent("swift-\(experimentId)-summary.json")
        guard FileManager.default.createFile(atPath: jsonl.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: jsonl)
        defer { try? handle.close() }
        let writer = RecordWriter(handle)
        func emit<T: Encodable>(_ value: T) {
            writer.emit(value)
        }

        let model = productName(cancellation: cancellation)
        let chip = sysctlString("machdep.cpu.brand_string") ?? "unknown"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osText = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        emit(Metadata(
            experiment_id: experimentId,
            start_timestamp_utc: timestamp,
            mode: args.mode,
            phase_config: [
                "baseline_seconds": AnyEncodable(args.baseline),
                "workload_seconds": AnyEncodable(args.workload),
                "recovery_seconds": AnyEncodable(args.recovery),
                "worker_count": AnyEncodable(args.workers),
                "requested_intensity": AnyEncodable(args.intensity)
            ],
            hardware_model: model,
            chip: chip,
            macos_version: osText,
            collector_versions: [
                "cpu": "Mach host_processor_info",
                "gpu": "IORegistry ioreg AGXAccelerator",
                "temperature": "IOHID diagnostic executable",
                "thermal": "ProcessInfo.thermalState"
            ],
            sampling_interval_seconds: args.interval,
            harness_name: "native-swift"
        ))

        let cpuCollector = CPUCollector()
        var sequence = 0
        var experimentErrors: [String] = []

        func collect(phase: String) {
            let sampleStart = Clock.continuousTime()
            let results = CollectionResults()

            DispatchQueue.concurrentPerform(iterations: 4) { index in
                if index == 0 {
                    let r = cpuCollector.sample()
                    results.setCPU(r.value, r.metric)
                } else if index == 1 {
                    let r = GPUCollector.sample(cancellation: cancellation)
                    results.setGPU(device: r.device, renderer: r.renderer, tiler: r.tiler, metric: r.metric)
                } else if index == 2 {
                    let r = TemperatureCollector.sample(cancellation: cancellation)
                    results.setTemperature(r.0, r.1)
                } else {
                    let r = ThermalCollector.sample()
                    results.setThermal(r.0, r.1)
                }
            }
            let processMetrics = ProcessCollector.processMetrics(filter: "Macroscope", cancellation: cancellation)
            let harnessMetrics = ProcessCollector.harnessMetrics()
            let sampleEnd = Clock.continuousTime()
            sequence += 1
            emit(TelemetrySample(
                timestamp_utc: Clock.utcNow(),
                monotonic_elapsed_seconds: Clock.elapsed(),
                sample_sequence: sequence,
                workload_phase: phase,
                cpu_utilization_percent: results.cpu,
                gpu_device_utilization_percent: results.gpuDevice,
                gpu_renderer_utilization_percent: results.gpuRenderer,
                gpu_tiler_utilization_percent: results.gpuTiler,
                temperature_sensors: results.temperatures,
                thermal_state: results.thermal,
                macroscope_process: processMetrics,
                harness_process: harnessMetrics,
                sample_collection_latency_ms: (sampleEnd - sampleStart) * 1000,
                collector_metrics: results.metrics.sorted { $0.name < $1.name },
                errors: results.errors
            ))
        }

        func marker(_ event: String, _ phase: String, _ index: Int, status: String? = nil) {
            emit(PhaseMarker(
                event_type: event,
                timestamp_utc: Clock.utcNow(),
                monotonic_elapsed_seconds: Clock.elapsed(),
                phase_name: phase,
                phase_index: index,
                status: status
            ))
        }

        func runPhase(name: String, index: Int, duration: Double, workload: String? = nil) {
            guard !cancellation.isCancelled, duration >= 0 else { return }
            cancellation.setPhase(name)
            guard !cancellation.isCancelled else { return }
            marker("phase_start", name, index)
            let end = Clock.continuousTime() + duration
            let workloadGroup = DispatchGroup()
            let result = WorkloadResult()
            if let workload {
                workloadGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    if workload == "cpu" {
                        writer.emit(WorkloadRecord(event_type: "start", phase_name: name,
                                                   timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed()))
                        let progress = CPUProgress()
                        let stopped = CPUWorkload.run(duration: duration, workers: args.workers, intensity: args.intensity, cancellation: cancellation) {
                            if progress.markActive(total: args.workers) {
                                writer.emit(WorkloadRecord(event_type: "active", phase_name: name,
                                                           timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
                                                           cleanup: "active_workers=\(args.workers)"))
                            }
                        }
                        if !stopped { result.setError("CPU workers did not stop within two seconds") }
                        writer.emit(WorkloadRecord(event_type: "stop", phase_name: name,
                                                   timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
                                                   cleanup: stopped ? "workers_joined" : "worker_timeout",
                                                   error: result.getError()))
                    } else {
                        let progress = GPUProgress()
                        let outcome = GPUWorkload.run(duration: duration, cancellation: cancellation, projectRoot: projectRoot,
                            onStart: { pid in
                                writer.emit(WorkloadRecord(event_type: "start", phase_name: name,
                                                           timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(), pid: pid))
                            },
                            onOutput: { pid, data in
                                guard let submitted = progress.consume(data) else { return false }
                                writer.emit(WorkloadRecord(event_type: "active", phase_name: name,
                                                           timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
                                                           pid: pid, cleanup: "submitted_commands=\(submitted)"))
                                return true
                            })
                        let error = outcome.error ?? ((outcome.status != 0 && !cancellation.isCancelled) ? "GPU workload failed: \(outcome.output.prefix(500))" : nil)
                        result.setError(error)
                        writer.emit(WorkloadRecord(event_type: "stop", phase_name: name,
                                                   timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
                                                   pid: outcome.pid, status: outcome.status,
                                                   termination_reason: outcome.terminationReason,
                                                   cleanup: outcome.stopAction ?? "reaped", error: error))
                    }
                    workloadGroup.leave()
                }
            }
            while Clock.continuousTime() < end && !cancellation.isCancelled {
                collect(phase: name)
                let remaining = end - Clock.continuousTime()
                if remaining > 0 { cancellation.wait(seconds: min(args.interval, remaining)) }
                if ProcessInfo.processInfo.thermalState == .serious ||
                   ProcessInfo.processInfo.thermalState == .critical {
                    cancellation.cancel(reason: "thermal")
                }
            }
            if workload != nil {
                if workloadGroup.wait(timeout: .now() + (cancellation.isCancelled ? 5 : 20)) == .timedOut {
                    cancellation.cancel(reason: "workload_shutdown_timeout")
                    experimentErrors.append("\(name) shutdown timed out")
                }
                if let error = result.getError() { experimentErrors.append(error) }
            }
            marker("phase_end", name, index, status: cancellation.isCancelled ? "incomplete" : (result.getError() == nil ? "complete" : "failed"))
            cancellation.setPhase(nil)
        }

        if args.mode == "observe" {
            runPhase(name: "baseline", index: 0, duration: args.baseline)
        } else {
            runPhase(name: "baseline", index: 0, duration: args.baseline)
            if args.mode == "cpu" {
                runPhase(name: "cpu_workload", index: 1, duration: args.workload, workload: "cpu")
                runPhase(name: "recovery", index: 2, duration: args.recovery)
            } else if args.mode == "gpu" {
                runPhase(name: "gpu_workload", index: 1, duration: args.workload, workload: "gpu")
                runPhase(name: "recovery", index: 2, duration: args.recovery)
            } else {
                runPhase(name: "cpu_workload", index: 1, duration: args.workload, workload: "cpu")
                runPhase(name: "cpu_recovery", index: 2, duration: args.recovery)
                runPhase(name: "gpu_workload", index: 3, duration: args.workload, workload: "gpu")
                runPhase(name: "gpu_recovery", index: 4, duration: args.recovery)
            }
        }

        if let request = cancellation.cancellationRequest {
            emit(CancellationRecord(timestamp_utc: request.timestamp, monotonic_elapsed_seconds: request.elapsed,
                                    phase_name: request.phase, reason: request.reason,
                                    completed_samples: sequence, errors: experimentErrors))
        }
        try writer.flush()
        let status = cancellation.isCancelled ? "cancelled" : (experimentErrors.isEmpty ? "complete" : "failed")
        let data = try JSONSerialization.data(withJSONObject: ["experiment_id": experimentId, "jsonl": jsonl.path, "mode": args.mode, "status": status, "completed_samples": sequence, "errors": experimentErrors], options: [.sortedKeys, .prettyPrinted])
        try data.write(to: summary)
        print(jsonl.path)
        return cancellation.isCancelled ? 130 : (experimentErrors.isEmpty ? 0 : 1)
    }

    static func installCancellation(_ cancellation: CancellationState) -> DispatchSourceSignal {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .userInitiated))
        source.setEventHandler { cancellation.cancel(); fputs("\nCancellation requested\n", stderr) }
        source.resume()
        return source
    }

    static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: bytes, encoding: .utf8)
    }

    static func productName(cancellation: CancellationState) -> String? {
        let process = ManagedProcess.run(executable: URL(fileURLWithPath: "/usr/sbin/system_profiler"),
                                         arguments: ["SPHardwareDataType"], cancellation: cancellation, timeout: 5)
        guard process.status == 0, process.terminationReason == "exit" else { return nil }
        let text = process.output
        return text.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.contains("Model Name") else { return nil }
            return line.split(separator: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
        }.first
    }
}
