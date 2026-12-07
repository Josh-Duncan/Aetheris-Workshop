import Foundation
import Darwin

// MARK: - Run Manifest

/// Identifies a single harness run and its owned artifacts.
struct RunManifest: Sendable, Encodable, Decodable {
    let runId: String
    let createdAt: String
    let shareRoot: String
    var runDirectory: String
    let fileSize: Int64
    var testFileLocal: String?
    var testFileRemote: String?
    var testFileChecksum: String?
    var uploadBytes: Int64?
    var uploadElapsed: Double?
    var downloadBytes: Int64?
    var downloadElapsed: Double?
    let bidirectionalElapsed: Double?
    var uploadChecksum: String?
    var downloadChecksum: String?
    var checksumsMatch: Bool?
    var cleanupStatus: String?
    var cleanupTimestamp: String?
    let errors: [String]

    static func create(runId: String, shareRoot: URL, fileSize: Int64) -> RunManifest {
        RunManifest(
            runId: runId, createdAt: Clock.utcNow(), shareRoot: shareRoot.path,
            runDirectory: "", fileSize: fileSize,
            testFileLocal: nil, testFileRemote: nil, testFileChecksum: nil,
            uploadBytes: nil, uploadElapsed: nil, downloadBytes: nil, downloadElapsed: nil,
            bidirectionalElapsed: nil, uploadChecksum: nil, downloadChecksum: nil,
            checksumsMatch: nil, cleanupStatus: nil, cleanupTimestamp: nil, errors: []
        )
    }
}

// MARK: - Network Share Verification

/// Describes the result of verifying a mounted network share.
struct ShareVerification: Sendable, Encodable {
    let isValid: Bool
    let resolvedPath: String
    let isNetworkMount: Bool
    let isWritable: Bool
    let remoteFreeBytes: Int64
    let localFreeBytes: Int64
    let errors: [String]
    let warnings: [String]
}

// MARK: - ShareVerifier Implementation

/// Verifies that the supplied share path is a valid, writable network mount.
enum NetworkShareVerifier {
    static func requiredRemoteFreeSpace(for fileSize: Int64) -> Int64 { fileSize * 3 / 2 }
    static func requiredLocalFreeSpace(for fileSize: Int64) -> Int64 { fileSize * 3 / 2 }

    static func verify(share: URL, fileSize: Int64) -> ShareVerification {
        var errors: [String] = []
        var warnings: [String] = []

        let canonical = resolveCanonicalPath(share)
        guard canonical != nil else {
            return ShareVerification(isValid: false, resolvedPath: share.path, isNetworkMount: false,
                                     isWritable: false, remoteFreeBytes: 0, localFreeBytes: 0,
                                     errors: ["Cannot resolve share path: \(share.path)"], warnings: [])
        }

        guard let path = canonical, FileManager.default.fileExists(atPath: path) else {
            return ShareVerification(isValid: false, resolvedPath: canonical ?? share.path, isNetworkMount: false,
                                     isWritable: false, remoteFreeBytes: 0, localFreeBytes: 0,
                                     errors: ["Share path does not exist: \(canonical ?? share.path)"], warnings: [])
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return ShareVerification(isValid: false, resolvedPath: path, isNetworkMount: false,
                                     isWritable: false, remoteFreeBytes: 0, localFreeBytes: 0,
                                     errors: ["Share path is not a directory: \(path)"], warnings: [])
        }

        if !isNetworkMount(path: path) {
            errors.append("Path is not a mounted network filesystem: \(path)")
        }

        if !testWritability(path: path) {
            errors.append("Share is not writable: \(path)")
        }

        let remoteFree = freeSpaceBytes(for: path)
        let localFree = freeSpaceBytes(for: FileManager.default.temporaryDirectory.path)
        if remoteFree < requiredRemoteFreeSpace(for: fileSize) {
            errors.append("Remote free \(formatBytes(remoteFree)) < required \(formatBytes(requiredRemoteFreeSpace(for: fileSize)))")
        }
        if localFree < requiredLocalFreeSpace(for: fileSize) {
            warnings.append("Local free \(formatBytes(localFree)) < recommended \(formatBytes(requiredLocalFreeSpace(for: fileSize)))")
        }

        return ShareVerification(isValid: errors.isEmpty, resolvedPath: path,
                                 isNetworkMount: isNetworkMount(path: path), isWritable: testWritability(path: path),
                                 remoteFreeBytes: remoteFree, localFreeBytes: localFree, errors: errors, warnings: warnings)
    }

    private static func resolveCanonicalPath(_ url: URL) -> String? {
        var path = url.path
        var count = 0
        while count < 10 {
            if !FileManager.default.fileExists(atPath: path) { return path }
            if (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeSymbolicLink {
                count += 1
                do {
                    let target = try FileManager.default.destinationOfSymbolicLink(atPath: path)
                    path = target.hasPrefix("/") ? target : (URL(fileURLWithPath: path).deletingLastPathComponent().path + "/" + target)
                } catch { return path }
            } else { break }
        }
        return path
    }

    private static func isNetworkMount(path: String) -> Bool {
        let output = runCommand("/sbin/mount")
        for line in output.components(separatedBy: .newlines) {
            if line.contains(" on \(path) ") || line.hasSuffix(" on \(path)") { return true }
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            if line.contains(" on \(parent) ") { return true }
        }
        return false
    }

    private static func testWritability(path: String) -> Bool {
        let testFile = URL(fileURLWithPath: path).appendingPathComponent(".macroscope-write-test-\(ProcessInfo.processInfo.processIdentifier)")
        do {
            try "test".write(to: testFile, atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: testFile)
            return true
        } catch {
            try? FileManager.default.removeItem(at: testFile)
            return false
        }
    }

    private static func freeSpaceBytes(for path: String) -> Int64 {
        (try? FileManager.default.attributesOfFileSystem(forPath: path)[FileAttributeKey.systemFreeSize] as? Int64) ?? 0
    }

    private static func runCommand(_ cmd: String) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: cmd)
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let abs = abs(bytes)
        if abs >= 1_000_000_000_000 { return String(format: "%.1f TB", Double(abs) / 1e12) }
        if abs >= 1_000_000_000 { return String(format: "%.1f GB", Double(abs) / 1e9) }
        if abs >= 1_000_000 { return String(format: "%.1f MB", Double(abs) / 1e6) }
        if abs >= 1_000 { return String(format: "%.1f KB", Double(abs) / 1e3) }
        return "\(bytes) B"
    }
}
