import Foundation
import Darwin

// MARK: - JSONL Record Types

struct ExperimentMetadata: Encodable {
    let type = "experiment_metadata"
    let experiment_id: String
    let start_timestamp_utc: String
    let mode: String
    let share_root: String
    let file_size_bytes: Int64
    let sampling_interval_seconds: Double
    let harness_name: String = "network-validation"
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

struct CounterSampleRecord: Encodable {
    let type = "counter_sample"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let elapsed_seconds: Double
    let receive_bytes_per_second: Double?
    let transmit_bytes_per_second: Double?
    let total_bytes_per_second: Double?
    let measurement_valid: Bool
    let interfaces: [InterfaceSample]?
}

struct TransferRecord: Encodable {
    let type = "transfer_result"
    let phase_name: String
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let bytes_transferred: Int64
    let elapsed_seconds: Double
    let throughput_bytes_per_second: Double
    let throughput_human: String
    let source_path: String
    let destination_path: String
    let checksum: String?
    let checksum_matches: Bool?
    let errors: [String]
}

struct CleanupRecord: Encodable {
    let type = "cleanup_result"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let run_id: String
    let cleaned_files: Int
    let errors: [String]
}

struct CancellationRecord: Encodable {
    let type = "cancellation"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let phase_name: String?
    let reason: String
    let completed_phases: [String]
}

struct ShareVerificationRecord: Encodable {
    let type = "share_verification"
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let is_valid: Bool
    let resolved_path: String
    let is_network_mount: Bool
    let is_writable: Bool
    let remote_free_bytes: Int64
    let local_free_bytes: Int64
    let errors: [String]
    let warnings: [String]
}

// MARK: - Record Writer

final class RecordWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private var failure: Error?
    init(_ handle: FileHandle) { self.handle = handle }
    func emit<T: Encodable>(_ value: T) {
        lock.lock(); defer { lock.unlock() }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            var data = try encoder.encode(value); data.append(0x0a)
            try handle.write(contentsOf: data)
        } catch { if failure == nil { failure = error } }
    }
    func flush() throws {
        lock.lock(); defer { lock.unlock() }
        if let failure { throw failure }
        try handle.synchronize()
    }
}

// MARK: - Experiment Orchestrator
enum Experiment: @unchecked Sendable {
    static func run(args: Arguments, projectRoot: URL) throws -> Int32 {
        let jsonlPath: String
        let jsonlHandle: FileHandle
        do {
            let p = args.outputDirectory.appendingPathComponent("network-" + ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-") + ".jsonl")
            try FileManager.default.createDirectory(at: args.outputDirectory, withIntermediateDirectories: true)
            try FileManager.default.createFile(atPath: p.path, contents: nil)
            jsonlPath = p.path
            jsonlHandle = try FileHandle(forWritingTo: p)
        } catch { fputs("Failed to open JSONL output: \(error.localizedDescription)\n", stderr); return 1 }
        defer { try? jsonlHandle.close() }
        _ = Clock.start
        let cancellation = CancellationState()
        let signalSource = installCancellation(cancellation)
        defer { signalSource.cancel(); signal(SIGINT, SIG_DFL) }
        let runId = UUID().uuidString
        let experimentId = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let verification = NetworkShareVerifier.verify(share: args.share, fileSize: args.fileSize)
        let writer = RecordWriter(jsonlHandle)
        writer.emit(ShareVerificationRecord(timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(), is_valid: verification.isValid, resolved_path: "[runtime-share]", is_network_mount: verification.isNetworkMount, is_writable: verification.isWritable, remote_free_bytes: verification.remoteFreeBytes, local_free_bytes: verification.localFreeBytes, errors: verification.errors, warnings: verification.warnings))
        if !verification.isValid { for err in verification.errors { fputs("ERROR: " + err + "\n", stderr) }; return 1 }
        let runDir = try CleanupManager.createRunDirectory(shareRoot: URL(fileURLWithPath: verification.resolvedPath), runId: runId)
        var manifest = RunManifest.create(runId: runId, shareRoot: URL(fileURLWithPath: verification.resolvedPath), fileSize: args.fileSize)
        manifest.runDirectory = runDir.path
        let localTestFile = args.outputDirectory.appendingPathComponent("network-validation-" + runId + ".bin")
        let collector = NetworkCounterCollector()
        var completedPhases: [String] = []
        var allErrors: [String] = []
        cancellation.setPhase("generation")
        let (genChecksum, bytesWritten, _) = try TestFileGenerator.generate(path: localTestFile, size: args.fileSize, seed: 0xDEADBEEF, cancellation: cancellation)
        if cancellation.isCancelled || bytesWritten != args.fileSize {
            try? FileManager.default.removeItem(at: localTestFile)
            allErrors.append("Generation incomplete")
        }
        manifest.testFileLocal = localTestFile.path; manifest.testFileChecksum = genChecksum
        let remoteUploadFile = runDir.appendingPathComponent("upload-test.bin")
        let localDownloadFile = args.outputDirectory.appendingPathComponent("download-test-" + runId + ".bin")
        manifest.testFileRemote = remoteUploadFile.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        writer.emit(ExperimentMetadata(experiment_id: experimentId, start_timestamp_utc: Clock.utcNow(), mode: args.mode.rawValue, share_root: "[runtime-share]", file_size_bytes: args.fileSize, sampling_interval_seconds: args.samplingInterval))
        func marker(_ event: String, _ phase: String, _ index: Int, status: String? = nil) {
            RecordWriter(jsonlHandle).emit(PhaseMarker(event_type: event, timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(), phase_name: phase, phase_index: index, status: status))
        }
        if args.mode == .smoke || args.mode == .upload || args.mode == .sequential {
            marker("phase_start", "upload", 0)
            cancellation.setPhase("upload")
            collector.reset()
            _ = collector.sample()
            let r = TransferPhases.runUpload(localPath: localTestFile, remotePath: remoteUploadFile, samplingInterval: args.samplingInterval, cancellation: cancellation)
            let uploadCounter = collector.sample()
            writer.emit(CounterSampleRecord(timestamp_utc: uploadCounter.timestamp_utc, monotonic_elapsed_seconds: uploadCounter.monotonic_elapsed_seconds, elapsed_seconds: uploadCounter.elapsed_seconds, receive_bytes_per_second: uploadCounter.receiveBytesPerSecond, transmit_bytes_per_second: uploadCounter.transmitBytesPerSecond, total_bytes_per_second: uploadCounter.totalBytesPerSecond, measurement_valid: uploadCounter.measurementValid, interfaces: uploadCounter.interfaces))
            manifest.uploadBytes = r.bytesTransferred; manifest.uploadElapsed = r.elapsedSeconds; manifest.uploadChecksum = r.checksum
            RecordWriter(jsonlHandle).emit(TransferRecord(phase_name: "upload", timestamp_utc: r.timestamp_utc, monotonic_elapsed_seconds: r.monotonic_elapsed_seconds, bytes_transferred: r.bytesTransferred, elapsed_seconds: r.elapsedSeconds, throughput_bytes_per_second: r.throughputBytesPerSecond, throughput_human: r.throughputHuman, source_path: r.sourcePath, destination_path: r.destinationPath, checksum: r.checksum, checksum_matches: nil, errors: r.errors))
            marker("phase_end", "upload", 0, status: cancellation.isCancelled ? "incomplete" : (r.errors.isEmpty ? "complete" : "failed"))
            completedPhases.append("upload"); if !r.errors.isEmpty { allErrors.append(contentsOf: r.errors) }
        }
        if args.mode == .smoke || args.mode == .download || args.mode == .sequential {
            marker("phase_start", "download", 1)
            cancellation.setPhase("download")
            collector.reset()
            _ = collector.sample()
            let dlRef = args.mode == .download ? genChecksum : (manifest.uploadChecksum ?? genChecksum)
            let r = TransferPhases.runDownload(remotePath: remoteUploadFile, localPath: localDownloadFile, samplingInterval: args.samplingInterval, originalChecksum: dlRef, cancellation: cancellation)
            let downloadCounter = collector.sample()
            writer.emit(CounterSampleRecord(timestamp_utc: downloadCounter.timestamp_utc, monotonic_elapsed_seconds: downloadCounter.monotonic_elapsed_seconds, elapsed_seconds: downloadCounter.elapsed_seconds, receive_bytes_per_second: downloadCounter.receiveBytesPerSecond, transmit_bytes_per_second: downloadCounter.transmitBytesPerSecond, total_bytes_per_second: downloadCounter.totalBytesPerSecond, measurement_valid: downloadCounter.measurementValid, interfaces: downloadCounter.interfaces))
            manifest.downloadBytes = r.bytesTransferred; manifest.downloadElapsed = r.elapsedSeconds; manifest.downloadChecksum = r.checksum; manifest.checksumsMatch = r.checksumMatches
            RecordWriter(jsonlHandle).emit(TransferRecord(phase_name: "download", timestamp_utc: r.timestamp_utc, monotonic_elapsed_seconds: r.monotonic_elapsed_seconds, bytes_transferred: r.bytesTransferred, elapsed_seconds: r.elapsedSeconds, throughput_bytes_per_second: r.throughputBytesPerSecond, throughput_human: r.throughputHuman, source_path: r.sourcePath, destination_path: r.destinationPath, checksum: r.checksum, checksum_matches: r.checksumMatches, errors: r.errors))
            marker("phase_end", "download", 1, status: cancellation.isCancelled ? "incomplete" : (r.errors.isEmpty ? "complete" : "failed"))
            completedPhases.append("download"); if !r.errors.isEmpty { allErrors.append(contentsOf: r.errors) }
        }
        if args.mode == .bidirectional {
            marker("phase_start", "bidirectional", 2)
            cancellation.setPhase("bidirectional")
            collector.reset()
            _ = collector.sample()
            let r = TransferPhases.runBidirectional(localFile: localTestFile, remoteUpload: remoteUploadFile, remoteDownload: remoteUploadFile, localDownload: localDownloadFile, samplingInterval: args.samplingInterval, originalChecksum: genChecksum, cancellation: cancellation)
            let bidiCounter = collector.sample()
            writer.emit(CounterSampleRecord(timestamp_utc: bidiCounter.timestamp_utc, monotonic_elapsed_seconds: bidiCounter.monotonic_elapsed_seconds, elapsed_seconds: bidiCounter.elapsed_seconds, receive_bytes_per_second: bidiCounter.receiveBytesPerSecond, transmit_bytes_per_second: bidiCounter.transmitBytesPerSecond, total_bytes_per_second: bidiCounter.totalBytesPerSecond, measurement_valid: bidiCounter.measurementValid, interfaces: bidiCounter.interfaces))
            RecordWriter(jsonlHandle).emit(TransferRecord(phase_name: "bidirectional", timestamp_utc: r.timestamp_utc, monotonic_elapsed_seconds: r.monotonic_elapsed_seconds, bytes_transferred: r.uploadBytes + r.downloadBytes, elapsed_seconds: max(r.uploadElapsed, r.downloadElapsed), throughput_bytes_per_second: r.combinedThroughput, throughput_human: NetworkShareVerifier.formatBytes(Int64(r.combinedThroughput)) + "/s", source_path: localTestFile.path, destination_path: remoteUploadFile.path, checksum: r.uploadChecksum, checksum_matches: r.checksumsMatch, errors: r.errors))
            marker("phase_end", "bidirectional", 2, status: cancellation.isCancelled ? "incomplete" : "complete")
            completedPhases.append("bidirectional")
        }
        if let recovered = CleanupManager.readManifest(at: runDir) {
            let (cleaned, cleanupErrors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: recovered)
            manifest.cleanupStatus = cleanupErrors.isEmpty ? "cleaned" : "partial"; manifest.cleanupTimestamp = Clock.utcNow()
            RecordWriter(jsonlHandle).emit(CleanupRecord(timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(), run_id: runId, cleaned_files: cleaned, errors: cleanupErrors))
            if !cleanupErrors.isEmpty { allErrors.append(contentsOf: cleanupErrors) }
        }
        try? FileManager.default.removeItem(at: localTestFile); try? FileManager.default.removeItem(at: localDownloadFile)
        if let req = cancellation.cancellationRequest {
            RecordWriter(jsonlHandle).emit(CancellationRecord(timestamp_utc: req.timestamp, monotonic_elapsed_seconds: req.elapsed, phase_name: req.phase, reason: req.reason, completed_phases: completedPhases))
        }
        try RecordWriter(jsonlHandle).flush()
        let summaryPath = args.outputDirectory.appendingPathComponent("network-" + experimentId + "-summary.json")
        let summary: [String: Any] = ["experiment_id": experimentId, "run_id": runId, "jsonl": jsonlPath, "mode": args.mode.rawValue, "status": cancellation.isCancelled ? "cancelled" : (allErrors.isEmpty ? "complete" : "failed"), "completed_phases": completedPhases, "errors": allErrors]
        let sd = try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys, .prettyPrinted])
        try sd.write(to: summaryPath); print(jsonlPath)
        return cancellation.isCancelled ? 130 : (allErrors.isEmpty ? 0 : 1)
    }
    private static func installCancellation(_ cancellation: CancellationState) -> DispatchSourceSignal {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .userInitiated))
        source.setEventHandler { cancellation.cancel(); fputs("\nCancellation requested\n", stderr) }
        source.resume(); return source
    }
}
