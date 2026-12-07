import Foundation
import Darwin

// MARK: - Transfer Phases

/// Results from an upload phase.
struct UploadResult: Sendable, Encodable {
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let bytesTransferred: Int64
    let elapsedSeconds: Double
    let throughputBytesPerSecond: Double
    let throughputHuman: String
    let sourcePath: String
    let destinationPath: String
    let checksum: String
    let errors: [String]
}

/// Results from a download phase.
struct DownloadResult: Sendable, Encodable {
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let bytesTransferred: Int64
    let elapsedSeconds: Double
    let throughputBytesPerSecond: Double
    let throughputHuman: String
    let sourcePath: String
    let destinationPath: String
    let checksum: String
    let checksumMatches: Bool?
    let errors: [String]
}

/// Results from a bidirectional phase.
struct BidirectionalResult: Sendable, Encodable {
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    var uploadBytes: Int64
    var downloadBytes: Int64
    let uploadThroughput: Double
    let downloadThroughput: Double
    let combinedThroughput: Double
    var uploadElapsed: Double
    var downloadElapsed: Double
    var uploadChecksum: String?
    var downloadChecksum: String?
    let checksumsMatch: Bool?
    let errors: [String]
}

enum TransferPhases {
    private static func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    static func runUpload(localPath: URL, remotePath: URL, samplingInterval: Double, cancellation: CancellationState) -> UploadResult {
        let start = Clock.continuousTime(); let startTime = Clock.utcNow(); let _ = NetworkCounterCollector()
        var totalBytes: Int64 = 0; var errors: [String] = []
        let sourceHandle: FileHandle; let destHandle: FileHandle
        do {
            sourceHandle = try FileHandle(forReadingFrom: localPath)
            if !FileManager.default.createFile(atPath: remotePath.path, contents: nil) &&
               !FileManager.default.fileExists(atPath: remotePath.path) {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
            }
            destHandle = try FileHandle(forWritingTo: remotePath)
        }
        catch { return UploadResult(timestamp_utc: startTime, monotonic_elapsed_seconds: Clock.elapsed(), bytesTransferred: 0, elapsedSeconds: 0, throughputBytesPerSecond: 0, throughputHuman: "0 B/s", sourcePath: localPath.path, destinationPath: remotePath.path, checksum: "", errors: ["Failed to open: \(error)"]) }
        defer { try? sourceHandle.close(); try? destHandle.close() }
        let fileSize = fileSize(at: localPath)
        while totalBytes < fileSize && !cancellation.isCancelled {
            let remaining = fileSize - totalBytes
            let chunkSize = min(4 * 1024 * 1024, Int(remaining))
            guard let chunk = try? sourceHandle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            do { try destHandle.write(contentsOf: chunk); totalBytes += Int64(chunk.count) }
            catch { errors.append("Upload write failed: \(error.localizedDescription)"); break }
            if samplingInterval > 0 { Thread.sleep(forTimeInterval: samplingInterval * 0.3) }
        }
        do { try destHandle.synchronize() } catch { errors.append("Upload synchronization failed: \(error.localizedDescription)") }
        if totalBytes < fileSize && !cancellation.isCancelled {
            errors.append("Upload incomplete: expected \(fileSize) bytes, transferred \(totalBytes)")
        }
        let elapsed = Clock.continuousTime() - start
        let throughput = elapsed > 0 ? Double(totalBytes) / elapsed : 0
        let checksum = TestFileGenerator.checksum(path: remotePath) ?? ""
        return UploadResult(timestamp_utc: startTime, monotonic_elapsed_seconds: Clock.elapsed(), bytesTransferred: totalBytes, elapsedSeconds: elapsed, throughputBytesPerSecond: throughput, throughputHuman: NetworkShareVerifier.formatBytes(Int64(throughput)) + "/s", sourcePath: localPath.path, destinationPath: remotePath.path, checksum: checksum, errors: errors)
    }
    static func runDownload(remotePath: URL, localPath: URL, samplingInterval: Double, originalChecksum: String, cancellation: CancellationState) -> DownloadResult {
        let start = Clock.continuousTime(); let startTime = Clock.utcNow(); let _ = NetworkCounterCollector()
        var totalBytes: Int64 = 0; var errors: [String] = []
        let sourceHandle: FileHandle; let destHandle: FileHandle
        do {
            sourceHandle = try FileHandle(forReadingFrom: remotePath)
            if !FileManager.default.createFile(atPath: localPath.path, contents: nil) &&
               !FileManager.default.fileExists(atPath: localPath.path) {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
            }
            destHandle = try FileHandle(forWritingTo: localPath)
        }
        catch { return DownloadResult(timestamp_utc: startTime, monotonic_elapsed_seconds: Clock.elapsed(), bytesTransferred: 0, elapsedSeconds: 0, throughputBytesPerSecond: 0, throughputHuman: "0 B/s", sourcePath: remotePath.path, destinationPath: localPath.path, checksum: "", checksumMatches: nil, errors: ["Failed to open: \(error)"]) }
        defer { try? sourceHandle.close(); try? destHandle.close() }
        let fileSize = fileSize(at: remotePath)
        while totalBytes < fileSize && !cancellation.isCancelled {
            let remaining = fileSize - totalBytes
            let chunkSize = min(4 * 1024 * 1024, Int(remaining))
            guard let chunk = try? sourceHandle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            do { try destHandle.write(contentsOf: chunk); totalBytes += Int64(chunk.count) }
            catch { errors.append("Download write failed: \(error.localizedDescription)"); break }
            if samplingInterval > 0 { Thread.sleep(forTimeInterval: samplingInterval * 0.3) }
        }
        do { try destHandle.synchronize() } catch { errors.append("Download synchronization failed: \(error.localizedDescription)") }
        if totalBytes < fileSize && !cancellation.isCancelled {
            errors.append("Download incomplete: expected \(fileSize) bytes, transferred \(totalBytes)")
        }
        let elapsed = Clock.continuousTime() - start
        let throughput = elapsed > 0 ? Double(totalBytes) / elapsed : 0
        let checksum = TestFileGenerator.checksum(path: localPath) ?? ""
        return DownloadResult(timestamp_utc: startTime, monotonic_elapsed_seconds: Clock.elapsed(), bytesTransferred: totalBytes, elapsedSeconds: elapsed, throughputBytesPerSecond: throughput, throughputHuman: NetworkShareVerifier.formatBytes(Int64(throughput)) + "/s", sourcePath: remotePath.path, destinationPath: localPath.path, checksum: checksum, checksumMatches: checksum == originalChecksum, errors: errors)
    }
    static func runBidirectional(localFile: URL, remoteUpload: URL, remoteDownload: URL, localDownload: URL, samplingInterval: Double, originalChecksum: String, cancellation: CancellationState) -> BidirectionalResult {
        let startTime = Clock.utcNow(); let _ = NetworkCounterCollector()
        let uploadGroup = DispatchGroup(); let downloadGroup = DispatchGroup()
        var uploadResult: UploadResult?; var downloadResult: DownloadResult?
        uploadGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async { uploadResult = runUpload(localPath: localFile, remotePath: remoteUpload, samplingInterval: samplingInterval, cancellation: cancellation); uploadGroup.leave() }
        downloadGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async { downloadResult = runDownload(remotePath: remoteDownload, localPath: localDownload, samplingInterval: samplingInterval, originalChecksum: originalChecksum, cancellation: cancellation); downloadGroup.leave() }
        let sampleStart = Clock.continuousTime()
        let uploadFinished = uploadGroup.wait(timeout: .now() + 120)
        let downloadFinished = downloadGroup.wait(timeout: .now() + 120)
        let elapsed = Clock.continuousTime() - sampleStart
        var errors: [String] = []
        if uploadFinished == .timedOut { errors.append("Bidirectional upload timed out") }
        if downloadFinished == .timedOut { errors.append("Bidirectional download timed out") }
        let uploadTP = uploadResult.map { $0.elapsedSeconds > 0 ? Double($0.bytesTransferred) / $0.elapsedSeconds : 0 } ?? 0
        let downloadTP = downloadResult.map { $0.elapsedSeconds > 0 ? Double($0.bytesTransferred) / $0.elapsedSeconds : 0 } ?? 0
        if let uploadResult { errors.append(contentsOf: uploadResult.errors) }
        if let downloadResult { errors.append(contentsOf: downloadResult.errors) }
        return BidirectionalResult(timestamp_utc: startTime, monotonic_elapsed_seconds: Clock.elapsed(), uploadBytes: uploadResult?.bytesTransferred ?? 0, downloadBytes: downloadResult?.bytesTransferred ?? 0, uploadThroughput: uploadTP, downloadThroughput: downloadTP, combinedThroughput: uploadTP + downloadTP, uploadElapsed: uploadResult?.elapsedSeconds ?? 0, downloadElapsed: downloadResult?.elapsedSeconds ?? 0, uploadChecksum: uploadResult?.checksum.isEmpty == true ? nil : uploadResult?.checksum, downloadChecksum: downloadResult?.checksum.isEmpty == true ? nil : downloadResult?.checksum, checksumsMatch: (uploadResult?.checksum ?? "") == (downloadResult?.checksum ?? "") && !(uploadResult?.checksum ?? "").isEmpty, errors: errors)
    }
}
