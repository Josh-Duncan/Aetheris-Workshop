import Foundation

/// Native bounded multicore CPU workload with duty-cycle intensity control.
enum CPUWorkload {
    @discardableResult
    static func run(duration: Double, workers: Int, intensity: Double, cancellation: CancellationState,
                    onWorkerActive: @escaping @Sendable () -> Void = {}) -> Bool {
        let end = Clock.continuousTime() + duration
        let queue = DispatchQueue(label: "telemetry.cpu-workload", attributes: .concurrent)
        let group = DispatchGroup()
        for _ in 0..<workers {
            group.enter()
            queue.async {
                defer { group.leave() }
                var seed: UInt64 = UInt64.random(in: 1...UInt64.max)
                var result: UInt64 = 0
                var reportedActive = false
                var dutyStart = Clock.continuousTime()
                while Clock.continuousTime() < end && !cancellation.isCancelled {
                    let now = Clock.continuousTime()
                    if now - dutyStart >= 0.02 {
                        dutyStart = now
                    }
                    let elapsedInDuty = now - dutyStart
                    if elapsedInDuty <= 0.02 * intensity {
                        seed ^= seed << 13
                        seed ^= seed >> 7
                        seed ^= seed << 17
                        result &+= seed &+ UInt64(now * 1_000_000)
                        if !reportedActive {
                            onWorkerActive()
                            reportedActive = true
                        }
                        withUnsafePointer(to: seed) { _ = $0.pointee }
                    } else {
                        Thread.sleep(forTimeInterval: 0.002)
                    }
                }
                _ = withUnsafePointer(to: result) { $0.pointee }
            }
        }
        while group.wait(timeout: .now() + 0.05) == .timedOut {
            if cancellation.isCancelled {
                return group.wait(timeout: .now() + 2) == .success
            }
        }
        return true
    }
}

/// GPU workload reuses the project-local Swift/Metal executable; this type never
/// implements a second GPU kernel or changes the existing workload protocol.
enum GPUWorkload {
    static func run(duration: Double, cancellation: CancellationState, projectRoot: URL,
                    onStart: @escaping @Sendable (Int32) -> Void = { _ in },
                    onOutput: (@Sendable (Int32, Data) -> Bool)? = nil) -> ProcessOutcome {
        let executable = projectRoot.appendingPathComponent("scripts/gpu-load-test/.build/debug/gpu-load-test")
        return ManagedProcess.run(
            executable: executable,
            arguments: ["--duration", String(format: "%.3f", duration), "--intensity", "0.8",
                        "--profile", "sustained", "--warmup", "0", "--cooldown", "0", "--report-interval", "0.5"],
            cancellation: cancellation, timeout: duration + 15, onStart: onStart, onOutput: onOutput
        )
    }
}
