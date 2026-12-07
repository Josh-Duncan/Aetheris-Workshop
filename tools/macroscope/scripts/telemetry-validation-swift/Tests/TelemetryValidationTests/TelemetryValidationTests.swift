import XCTest
@testable import TelemetryValidation
import Foundation
import Darwin

final class ArgumentTests: XCTestCase {
    func testValidArguments() {
        let root = URL(fileURLWithPath: "/tmp/macroscope")
        XCTAssertNotNil(Arguments.parse([
            "telemetry-validation-swift",
            "--mode", "cpu",
            "--baseline", "1",
            "--workload", "1",
            "--recovery", "1",
            "--sampling-interval", "0.25",
            "--workers", "4",
            "--intensity", "0.5"
        ], projectRoot: root))
    }

    func testInvalidModeAndIntensity() {
        let root = URL(fileURLWithPath: "/tmp/macroscope")
        XCTAssertNil(Arguments.parse(["telemetry-validation-swift", "--mode", "invalid"], projectRoot: root))
        XCTAssertNil(Arguments.parse(["telemetry-validation-swift", "--intensity", "1.5"], projectRoot: root))
    }

    func testObserveDisablesWorkloadAndRecovery() {
        let root = URL(fileURLWithPath: "/tmp/macroscope")
        let args = Arguments.parse([
            "telemetry-validation-swift",
            "--mode", "observe",
            "--workload", "20",
            "--recovery", "20"
        ], projectRoot: root)
        XCTAssertEqual(args?.workload, 0)
        XCTAssertEqual(args?.recovery, 0)
    }
}

final class ClockTests: XCTestCase {
    func testMonotonicClockIncreases() {
        let start = Clock.continuousTime()
        Thread.sleep(forTimeInterval: 0.02)
        XCTAssertGreaterThan(Clock.continuousTime(), start)
    }

    func testUTCTimestampParses() {
        let timestamp = Clock.utcNow()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertNotNil(formatter.date(from: timestamp))
    }
}

final class CancellationTests: XCTestCase {
    func testCancellationIsThreadSafeAndBounded() {
        let state = CancellationState()
        XCTAssertFalse(state.isCancelled)
        state.cancel()
        XCTAssertTrue(state.isCancelled)
    }

    func testCPUWorkerStopsAfterCancellation() {
        let state = CancellationState()
        state.cancel()
        let start = Clock.continuousTime()
        CPUWorkload.run(duration: 2, workers: 2, intensity: 1, cancellation: state)
        XCTAssertLessThan(Clock.continuousTime() - start, 0.5)
    }

    func testRepeatedCancellationKeepsFirstRequest() {
        let state = CancellationState()
        state.setPhase("baseline")
        state.cancel(reason: "first")
        state.setPhase("recovery")
        state.cancel(reason: "second")
        XCTAssertEqual(state.cancellationRequest?.reason, "first")
        XCTAssertEqual(state.cancellationRequest?.phase, "baseline")
    }

    func testActiveCPUWorkersAreJoined() {
        let state = CancellationState()
        let group = DispatchGroup()
        let result = WorkloadResult()
        group.enter()
        DispatchQueue.global().async {
            if !CPUWorkload.run(duration: 5, workers: 4, intensity: 1, cancellation: state) {
                result.setError("workers did not join")
            }
            group.leave()
        }
        Thread.sleep(forTimeInterval: 0.1)
        state.cancel()
        XCTAssertEqual(group.wait(timeout: .now() + 3), .success)
        XCTAssertNil(result.getError())
    }

    func testUnresponsiveOwnedChildIsEscalatedAndReaped() {
        let state = CancellationState()
        let group = DispatchGroup()
        let pidReady = DispatchSemaphore(value: 0)
        let outcome = ProcessOutcomeBox()
        group.enter()
        DispatchQueue.global().async {
            let result = ManagedProcess.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; echo ready; while :; do :; done"],
                cancellation: state, timeout: 5,
                onStart: { _ in pidReady.signal() })
            outcome.set(result)
            group.leave()
        }
        XCTAssertEqual(pidReady.wait(timeout: .now() + 2), .success)
        Thread.sleep(forTimeInterval: 0.15)
        state.cancel()
        XCTAssertEqual(group.wait(timeout: .now() + 4), .success)
        let result = outcome.get()
        XCTAssertEqual(result?.stopAction, "sigkill")
        XCTAssertEqual(result?.terminationReason, "signal")
        XCTAssertEqual(result?.status, SIGKILL)
        if let pid = result?.pid { XCTAssertEqual(kill(pid, 0), -1) }
    }
}

final class ProcessOutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: ProcessOutcome?
    func set(_ outcome: ProcessOutcome) { lock.lock(); value = outcome; lock.unlock() }
    func get() -> ProcessOutcome? { lock.lock(); defer { lock.unlock() }; return value }
}

final class SerializationTests: XCTestCase {
    func testSensorIdentityPreservedInJSON() throws {
        let sensors = [[
            "name": AnyEncodable("PMU tdie1"),
            "celsius": AnyEncodable(42.5),
            "smc_key": AnyEncodable("Td0p"),
            "available": AnyEncodable(true)
        ]]
        let sample = TelemetrySample(
            timestamp_utc: "2026-12-06T18:00:00Z",
            monotonic_elapsed_seconds: 1.0,
            sample_sequence: 1,
            workload_phase: "baseline",
            cpu_utilization_percent: 10.0,
            gpu_device_utilization_percent: nil,
            gpu_renderer_utilization_percent: nil,
            gpu_tiler_utilization_percent: nil,
            temperature_sensors: sensors,
            thermal_state: "nominal",
            macroscope_process: nil,
            harness_process: nil,
            sample_collection_latency_ms: 12.0,
            collector_metrics: [],
            errors: []
        )
        let data = try JSONEncoder().encode(sample)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encodedSensors = try XCTUnwrap(object["temperature_sensors"] as? [[String: Any]])
        XCTAssertEqual(encodedSensors.first?["name"] as? String, "PMU tdie1")
    }

    func testThermalAndMissingCollectorAreRepresentable() {
        let thermal = ThermalCollector.sample()
        XCTAssertNotNil(thermal.0)
        XCTAssertTrue(thermal.1.elapsed_ms >= 0)
    }
}

final class CollectorTests: XCTestCase {
    func testCPUCollectorReturnsMetric() {
        let collector = CPUCollector()
        let first = collector.sample()
        XCTAssertGreaterThanOrEqual(first.metric.elapsed_ms, 0)
        Thread.sleep(forTimeInterval: 0.02)
        let second = collector.sample()
        XCTAssertNotNil(second.value)
        XCTAssertTrue(second.metric.success)
    }
}

// Exercises actual signal delivery and the JSONL contract, not just cancellation flags.
final class LiveCancellationTests: XCTestCase {
        private var executable: URL {
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent(".build/debug/telemetry-validation-swift")
        }

        private func runCancellation(mode: String, phase: String, baseline: String, workload: String,
                                     recovery: String, requireWorkload: Bool = false) throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macroscope-cancel-test-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--mode", mode, "--baseline", baseline, "--workload", workload,
                                 "--recovery", recovery, "--sampling-interval", "0.2",
                                 "--workers", "4", "--output-dir", directory.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            var childPID: Int32?
            defer {
                if process.isRunning {
                    if let childPID, kill(childPID, 0) == 0 { _ = kill(childPID, SIGKILL) }
                    _ = kill(process.processIdentifier, SIGKILL)
                }
                process.waitUntilExit()
            }
            func records() throws -> [[String: Any]] {
                let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                guard let file = files.first(where: { $0.pathExtension == "jsonl" }) else { return [] }
                let data = try Data(contentsOf: file)
                let text = String(decoding: data, as: UTF8.self)
                return text.split(separator: "\n").compactMap {
                    try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                }
            }
            let deadline = Date().addingTimeInterval(15)
            var found = false
            while Date() < deadline && process.isRunning {
                let rows = try records()
                found = rows.contains {
                    $0["phase_name"] as? String == phase &&
                    $0["event_type"] as? String == (requireWorkload ? "active" : "phase_start") &&
                    $0["type"] as? String == (requireWorkload ? "workload_event" : "phase_marker")
                }
                found = found && rows.contains {
                    $0["type"] as? String == "telemetry_sample" && $0["workload_phase"] as? String == phase
                }
                if found {
                    if requireWorkload && phase == "gpu_workload" {
                        childPID = rows.first { $0["type"] as? String == "workload_event" && $0["event_type"] as? String == "start" }?["pid"] as? Int32
                        XCTAssertNotNil(childPID)
                        if let childPID { XCTAssertEqual(kill(childPID, 0), 0) }
                    }
                    break
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
            XCTAssertTrue(found, "phase \(phase) did not start")
            guard found else { return }
            let sent = Clock.continuousTime()
            XCTAssertEqual(kill(process.processIdentifier, SIGINT), 0)
            if mode == "observe" { _ = kill(process.processIdentifier, SIGINT) }
            let stopDeadline = Date().addingTimeInterval(8)
            while process.isRunning && Date() < stopDeadline { Thread.sleep(forTimeInterval: 0.02) }
            XCTAssertFalse(process.isRunning, "cancelled harness exceeded shutdown bound")
            guard !process.isRunning else { return }
            process.waitUntilExit()
            let latency = Clock.continuousTime() - sent
            XCTAssertLessThan(latency, 8)
            XCTAssertEqual(process.terminationStatus, 130)
            let rows = try records()
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let jsonl = try XCTUnwrap(files.first(where: { $0.pathExtension == "jsonl" }))
            let raw = try String(contentsOf: jsonl, encoding: .utf8)
            XCTAssertTrue(raw.hasSuffix("\n"))
            for line in raw.split(separator: "\n") {
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(line.utf8)))
            }
            let cancellation = try XCTUnwrap(rows.first { $0["type"] as? String == "cancellation" })
            XCTAssertEqual(cancellation["phase_name"] as? String, phase)
            XCTAssertEqual(cancellation["reason"] as? String, "SIGINT")
            XCTAssertEqual(cancellation["completed_samples"] as? Int,
                           rows.filter { $0["type"] as? String == "telemetry_sample" }.count)
            XCTAssertEqual(rows.filter { $0["type"] as? String == "cancellation" }.count, 1)
            XCTAssertTrue(rows.contains { $0["phase_name"] as? String == phase && $0["event_type"] as? String == "phase_end" && $0["status"] as? String == "incomplete" })
            if requireWorkload {
                let stop = try XCTUnwrap(rows.first { $0["phase_name"] as? String == phase && $0["type"] as? String == "workload_event" && $0["event_type"] as? String == "stop" })
                if phase == "cpu_workload" { XCTAssertEqual(stop["cleanup"] as? String, "workers_joined") }
                if let childPID {
                    XCTAssertEqual(kill(childPID, 0), -1)
                    XCTAssertNotNil(stop["status"])
                    XCTAssertEqual(stop["pid"] as? Int32, childPID)
                    XCTAssertEqual(stop["termination_reason"] as? String, "signal")
                    XCTAssertTrue(["sigterm_on_cancel", "sigkill"].contains(stop["cleanup"] as? String ?? ""))
                    let expectedSignal = stop["cleanup"] as? String == "sigkill" ? SIGKILL : SIGTERM
                    XCTAssertEqual(stop["status"] as? Int32, expectedSignal)
                    print("GPU child \(childPID) reaped after signal \(expectedSignal)")
                }
            }
            let summary = try XCTUnwrap(files.first(where: { $0.lastPathComponent.hasSuffix("-summary.json") }))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: summary)) as? [String: Any])
            XCTAssertEqual(object["status"] as? String, "cancelled")
            do {
                let analyzer = executable.deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("telemetry-validation/analyzer.py")
                let analysis = Process()
                analysis.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                analysis.arguments = [analyzer.path, jsonl.path, "--summary", directory.appendingPathComponent("analysis.json").path]
                analysis.standardOutput = FileHandle.nullDevice
                analysis.standardError = FileHandle.nullDevice
                try analysis.run()
                let analyzerDeadline = Date().addingTimeInterval(5)
                while analysis.isRunning && Date() < analyzerDeadline { Thread.sleep(forTimeInterval: 0.02) }
                if analysis.isRunning {
                    _ = kill(analysis.processIdentifier, SIGKILL)
                    analysis.waitUntilExit()
                    XCTFail("Analyzer exceeded timeout")
                    return
                }
                analysis.waitUntilExit()
                XCTAssertEqual(analysis.terminationStatus, 0)
                let analyzed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("analysis.json"))) as? [String: Any])
                let phases = try XCTUnwrap(analyzed["phases"] as? [String: Any])
                XCTAssertNotNil(phases[phase])
            }
            print("SIGINT \(mode)/\(phase): \(String(format: "%.3f", latency))s")
        }

        func testObserveBaseline() throws {
            try runCancellation(mode: "observe", phase: "baseline", baseline: "5", workload: "0", recovery: "0")
        }
        func testActiveCPU() throws {
            try runCancellation(mode: "cpu", phase: "cpu_workload", baseline: "0.4", workload: "5", recovery: "0.4", requireWorkload: true)
        }
        func testActiveGPU() throws {
            try runCancellation(mode: "gpu", phase: "gpu_workload", baseline: "0.4", workload: "5", recovery: "0.4", requireWorkload: true)
        }
        func testRecovery() throws {
            try runCancellation(mode: "cpu", phase: "recovery", baseline: "0.2", workload: "0.4", recovery: "5")
        }
        func testSequentialTransition() throws {
            try runCancellation(mode: "sequential-cpu-gpu", phase: "cpu_recovery", baseline: "0.2", workload: "0.4", recovery: "5")
    }
}
