import Foundation
import Darwin

// Runs one owned subprocess with bounded cancellation, output capture, and reaping.
struct ProcessOutcome: Sendable {
    let pid: Int32?
    let status: Int32?
    let terminationReason: String?
    let stopAction: String?
    let output: String
    let error: String?
}

enum ManagedProcess {
    static func run(
        executable: URL, arguments: [String], cancellation: CancellationState,
        timeout: Double, onStart: @Sendable (Int32) -> Void = { _ in },
        onOutput: (@Sendable (Int32, Data) -> Bool)? = nil
    ) -> ProcessOutcome {
        if cancellation.isCancelled {
            return ProcessOutcome(pid: nil, status: nil, terminationReason: nil, stopAction: "not_started",
                                  output: "", error: nil)
        }
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil),
              let outputHandle = try? FileHandle(forUpdating: outputURL) else {
            return ProcessOutcome(pid: nil, status: nil, terminationReason: nil, stopAction: nil,
                                  output: "", error: "Could not create subprocess output file")
        }
        defer {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        let progressHandle: FileHandle?
        do {
            progressHandle = onOutput == nil ? nil : try FileHandle(forReadingFrom: outputURL)
        } catch {
            return ProcessOutcome(pid: nil, status: nil, terminationReason: nil, stopAction: nil,
                                  output: "", error: "Could not read subprocess progress: \(error)")
        }
        defer { try? progressHandle?.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = outputHandle
        process.standardError = outputHandle
        do {
            try process.run()
        } catch {
            return ProcessOutcome(pid: nil, status: nil, terminationReason: nil, stopAction: nil,
                                  output: "", error: "Could not launch \(executable.path): \(error)")
        }
        let pid = process.processIdentifier
        onStart(pid)
        let deadline = Clock.continuousTime() + timeout
        var stopAction: String?
        var stopDeadline: Double?
        var progressComplete = false
        var processError: String?
        while process.isRunning {
            let now = Clock.continuousTime()
            if !progressComplete, let progressHandle, let onOutput {
                do {
                    if let chunk = try progressHandle.readToEnd(), !chunk.isEmpty {
                        progressComplete = onOutput(pid, chunk)
                    }
                } catch {
                    processError = "Could not read subprocess progress: \(error)"
                    progressComplete = true
                }
            }
            if stopAction == nil && (cancellation.isCancelled || now >= deadline) {
                stopAction = cancellation.isCancelled ? "sigterm_on_cancel" : "sigterm_on_timeout"
                if !cancellation.isCancelled { processError = "Subprocess exceeded timeout" }
                if kill(pid, SIGTERM) != 0 && errno != ESRCH {
                    processError = "SIGTERM failed for owned child \(pid): \(errno)"
                    stopDeadline = now
                } else {
                    stopDeadline = now + 1
                }
            } else if let stopDeadline, now >= stopDeadline, stopAction != "sigkill" {
                if kill(pid, SIGKILL) != 0 && errno != ESRCH {
                    processError = "SIGKILL failed for owned child \(pid): \(errno)"
                }
                stopAction = "sigkill"
                selfSleep(0.01)
            }
            if stopAction == "sigkill", let stopDeadline, now > stopDeadline + 2 {
                return ProcessOutcome(pid: pid, status: nil, terminationReason: nil, stopAction: stopAction,
                                      output: "", error: "Owned child \(pid) did not terminate after SIGKILL")
            }
            selfSleep(0.01)
        }
        process.waitUntilExit()
        do {
            try outputHandle.seek(toOffset: 0)
            let data = try outputHandle.readToEnd() ?? Data()
            return ProcessOutcome(
                pid: pid, status: process.terminationStatus,
                terminationReason: process.terminationReason == .exit ? "exit" : "signal",
                stopAction: stopAction, output: String(decoding: data, as: UTF8.self),
                error: processError
            )
        } catch {
            return ProcessOutcome(pid: pid, status: process.terminationStatus, terminationReason: nil,
                                  stopAction: stopAction, output: "", error: "Could not read subprocess output: \(error)")
        }
    }

    private static func selfSleep(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
