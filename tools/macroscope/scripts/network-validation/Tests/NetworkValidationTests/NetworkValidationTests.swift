import XCTest
@testable import NetworkValidation
import Foundation

final class NetworkValidationTests: XCTestCase {
    var fixtureDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        fixtureDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nv-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: fixtureDir)
        try await super.tearDown()
    }

    // MARK: - Clock Tests

    func testClockStartIsSet() throws {
        XCTAssertGreaterThan(Clock.start, 0)
    }

    func testClockElapsedIncreases() async throws {
        let before = Clock.elapsed()
        try await Task.sleep(nanoseconds: 50_000_000)
        let after = Clock.elapsed()
        XCTAssertGreaterThan(after, before)
    }

    func testClockContinuousTime() async throws {
        let t1 = Clock.continuousTime()
        try await Task.sleep(nanoseconds: 50_000_000)
        let t2 = Clock.continuousTime()
        XCTAssertGreaterThan(t2, t1)
    }

    func testClockUtcNowFormat() throws {
        let now = Clock.utcNow()
        XCTAssertFalse(now.isEmpty)
        XCTAssertTrue(now.contains("-"))
    }

    // MARK: - Cancellation Tests

    func testCancellationInitialState() throws {
        let cs = CancellationState()
        XCTAssertFalse(cs.isCancelled)
        XCTAssertNil(cs.cancellationRequest)
    }

    func testCancellationRequestsAreRecorded() throws {
        let cs = CancellationState()
        cs.cancel(reason: "testing")
        XCTAssertTrue(cs.isCancelled)
        XCTAssertNotNil(cs.cancellationRequest)
        XCTAssertEqual(cs.cancellationRequest?.reason, "testing")
    }

    // MARK: - Format Bytes Tests

    func testFormatBytes() throws {
        XCTAssertEqual(NetworkShareVerifier.formatBytes(0), "0 B")
        XCTAssertTrue(NetworkShareVerifier.formatBytes(1023).contains("KB"))
        XCTAssertTrue(NetworkShareVerifier.formatBytes(1024).contains("KB"))
        XCTAssertTrue(NetworkShareVerifier.formatBytes(1_048_576).contains("MB"))
        XCTAssertTrue(NetworkShareVerifier.formatBytes(1_073_741_824).contains("GB"))
    }

    // MARK: - Share Verification Tests

    func testVerifyLocalDirectory() throws {
        let testDir = fixtureDir.appendingPathComponent("verify-test")
        try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        let result = NetworkShareVerifier.verify(share: testDir, fileSize: 1024)
        // Local directories should fail network share verification (not a mounted network filesystem)
        XCTAssertFalse(result.isValid)
        XCTAssertEqual(result.resolvedPath, testDir.path)
        XCTAssertTrue(result.isWritable)
        XCTAssertFalse(result.isNetworkMount)
        XCTAssertFalse(result.errors.isEmpty)
    }

    func testVerifyNonExistentPath() throws {
        let result = NetworkShareVerifier.verify(share: URL(fileURLWithPath: "/nonexistent/path/\(UUID().uuidString)"), fileSize: 1024)
        XCTAssertFalse(result.isValid)
        XCTAssertFalse(result.errors.isEmpty)
    }

    func testVerifySymlinkRejection() throws {
        let targetDir = fixtureDir.appendingPathComponent("symlink-target")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let linkDir = fixtureDir.appendingPathComponent("symlink-link")
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: targetDir)
        let result = NetworkShareVerifier.verify(share: linkDir, fileSize: 1024)
        XCTAssertFalse(result.isValid)
        XCTAssertTrue(result.errors.contains { $0.lowercased().contains("symlink") })
    }

    // MARK: - File Generator Tests

    func testGenerateSmallFile() async throws {
        let path = fixtureDir.appendingPathComponent("small-test.bin")
        let (checksum, bytesWritten, _) = try TestFileGenerator.generate(path: path, size: 1_048_576, seed: 0x1234, cancellation: CancellationState())
        XCTAssertEqual(bytesWritten, 1_048_576)
        XCTAssertFalse(checksum.isEmpty)
        XCTAssertEqual(checksum.count, 64)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
    }

    func testGenerateReproducibleChecksum() async throws {
        let path1 = fixtureDir.appendingPathComponent("repro-1.bin")
        let path2 = fixtureDir.appendingPathComponent("repro-2.bin")
        let (cs1, _, _) = try TestFileGenerator.generate(path: path1, size: 65536, seed: 0xABCD, cancellation: CancellationState())
        let (cs2, _, _) = try TestFileGenerator.generate(path: path2, size: 65536, seed: 0xABCD, cancellation: CancellationState())
        XCTAssertEqual(cs1, cs2)
    }

    func testGenerateDifferentSeedDifferentChecksum() async throws {
        let path1 = fixtureDir.appendingPathComponent("diff-1.bin")
        let path2 = fixtureDir.appendingPathComponent("diff-2.bin")
        let (cs1, _, _) = try TestFileGenerator.generate(path: path1, size: 65536, seed: 0x1111, cancellation: CancellationState())
        let (cs2, _, _) = try TestFileGenerator.generate(path: path2, size: 65536, seed: 0x2222, cancellation: CancellationState())
        XCTAssertNotEqual(cs1, cs2)
    }

    func testChecksumStability() async throws {
        let path = fixtureDir.appendingPathComponent("checksum-stable.bin")
        let (genChecksum, _, _) = try TestFileGenerator.generate(path: path, size: 102400, seed: 0xCAFE, cancellation: CancellationState())
        let fileChecksum = TestFileGenerator.checksum(path: path) ?? ""
        XCTAssertEqual(genChecksum, fileChecksum)
    }

    func testVerifyChecksum() async throws {
        let path = fixtureDir.appendingPathComponent("verify-checksum.bin")
        let (expectedChecksum, _, _) = try TestFileGenerator.generate(path: path, size: 8192, seed: 0xBEEF, cancellation: CancellationState())
        guard let result = TestFileGenerator.verifyChecksum(path: path) else {
            XCTFail("verifyChecksum returned nil")
            return
        }
        XCTAssertEqual(result.checksum, expectedChecksum)
        XCTAssertEqual(result.bytes, 8192)
    }

    func testGenerationCancelled() async throws {
        let path = fixtureDir.appendingPathComponent("cancelled.bin")
        let cancellation = CancellationState()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            cancellation.cancel(reason: "test cancellation")
        }
        let (_, bytesWritten, _) = try TestFileGenerator.generate(path: path, size: 100_000_000, seed: 0x9999, cancellation: cancellation)
        XCTAssertLessThan(bytesWritten, 100_000_000)
        XCTAssertTrue(cancellation.isCancelled)
    }

    // MARK: - Network Counter Tests

    func testCounterCollectorReturnsValidSample() async throws {
        let collector = NetworkCounterCollector()
        let before = collector.sample()
        try await Task.sleep(nanoseconds: 100_000_000)
        let after = collector.sample()
        XCTAssertNotNil(before)
        XCTAssertNotNil(after)
        XCTAssertFalse((after.interfaces ?? []).isEmpty)
    }

    // MARK: - Cleanup Manager Tests

    func testCleanupCreatesRunDirectory() async throws {
        let shareRoot = fixtureDir.appendingPathComponent("share-root")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        XCTAssertTrue(FileManager.default.fileExists(atPath: runDir.path))
        XCTAssertTrue(runDir.lastPathComponent.contains(runId))
    }

    func testCleanupPreservesUnrelatedFiles() async throws {
        let shareRoot = fixtureDir.appendingPathComponent("preserve-test")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        let unrelated = shareRoot.appendingPathComponent("unrelated.txt")
        try "unrelated".write(to: unrelated, atomically: true, encoding: .utf8)
        var manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 1024)
        manifest.runDirectory = runDir.path
        let owned = runDir.appendingPathComponent("upload-test.bin")
        try "owned".write(to: owned, atomically: true, encoding: .utf8)
        manifest.testFileRemote = owned.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testCleanupHandlesMissingManifest() async throws {
        let shareRoot = fixtureDir.appendingPathComponent("no-manifest-test")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: UUID().uuidString)
        let manifest = RunManifest(runId: "", createdAt: Clock.utcNow(), shareRoot: "", runDirectory: "", fileSize: 0, bidirectionalElapsed: nil, errors: [])
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertFalse(errors.isEmpty)
        XCTAssertTrue(errors.joined().lowercased().contains("manifest"))
    }

    func testCleanupRejectsCorruptedManifest() throws {
        let shareRoot = fixtureDir.appendingPathComponent("corrupt-manifest")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        try "{ definitely-not-json".write(to: runDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let uncertain = runDir.appendingPathComponent("uncertain.bin")
        try Data(repeating: 1, count: 128).write(to: uncertain)
        let manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 128)
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertFalse(errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: uncertain.path))
    }

    func testCleanupRejectsMismatchedRunId() throws {
        let shareRoot = fixtureDir.appendingPathComponent("mismatch-manifest")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        var manifest = RunManifest.create(runId: "different-run", shareRoot: shareRoot, fileSize: 128)
        manifest.runDirectory = runDir.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        let owned = runDir.appendingPathComponent("upload-test.bin")
        try Data(repeating: 2, count: 128).write(to: owned)
        manifest.testFileRemote = owned.path
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertFalse(errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: owned.path))
    }

    func testCleanupRejectsArtifactOutsideRunDirectory() throws {
        let shareRoot = fixtureDir.appendingPathComponent("outside-manifest")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        var manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 128)
        manifest.runDirectory = runDir.path
        let outside = shareRoot.appendingPathComponent("unrelated.bin")
        try Data(repeating: 3, count: 128).write(to: outside)
        manifest.testFileRemote = outside.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertFalse(errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testCleanupRejectsSymlinkSubstitution() throws {
        let shareRoot = fixtureDir.appendingPathComponent("symlink-manifest")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        var manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 128)
        manifest.runDirectory = runDir.path
        let target = fixtureDir.appendingPathComponent("symlink-target.bin")
        try Data(repeating: 4, count: 128).write(to: target)
        let link = runDir.appendingPathComponent("upload-test.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        manifest.testFileRemote = link.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        let (_, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertFalse(errors.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testCleanupWriteAndReadManifest() async throws {
        let shareRoot = fixtureDir.appendingPathComponent("manifest-test")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        var manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 1_048_576)
        manifest.testFileLocal = "/local/test.bin"
        manifest.testFileRemote = "/remote/test.bin"
        try CleanupManager.writeManifest(manifest, at: runDir)
        guard let read = CleanupManager.readManifest(at: runDir) else {
            XCTFail("Failed to read manifest")
            return
        }
        XCTAssertEqual(read.runId, runId)
        XCTAssertEqual(read.testFileLocal, "/local/test.bin")
        XCTAssertEqual(read.testFileRemote, "/remote/test.bin")
    }

    func testCleanupRemovesOwnFiles() async throws {
        let shareRoot = fixtureDir.appendingPathComponent("cleanup-test")
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)
        let runId = UUID().uuidString
        let runDir = try CleanupManager.createRunDirectory(shareRoot: shareRoot, runId: runId)
        var manifest = RunManifest.create(runId: runId, shareRoot: shareRoot, fileSize: 1024)
        manifest.runDirectory = runDir.path
        let testFile = runDir.appendingPathComponent("test.bin")
        try "hello".write(to: testFile, atomically: true, encoding: .utf8)
        manifest.testFileRemote = testFile.path
        try CleanupManager.writeManifest(manifest, at: runDir)
        let (cleaned, errors) = CleanupManager.safeCleanup(runDirectory: runDir, manifest: manifest)
        XCTAssertGreaterThan(cleaned, 0)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: testFile.path))
    }

    // MARK: - Arguments Parsing Tests

    func testParseDefaults() throws {
        let args = Arguments.parse(["network-validation"], projectRoot: URL(fileURLWithPath: "/"))!
        XCTAssertEqual(args.mode, .smoke)
        XCTAssertEqual(args.fileSize, 256_000_000)
        XCTAssertEqual(args.samplingInterval, 0.5)
    }

    func testParseShareFlag() throws {
        let args = Arguments.parse(["network-validation", "--share", "/test/share"], projectRoot: URL(fileURLWithPath: "/"))!
        XCTAssertEqual(args.share.path, "/test/share")
    }

    func testParseModeFlag() throws {
        let args = Arguments.parse(["network-validation", "--mode", "upload"], projectRoot: URL(fileURLWithPath: "/"))!
        XCTAssertEqual(args.mode, .upload)
    }

    func testParseSizeFlag() throws {
        let args = Arguments.parse(["network-validation", "--size", "536870912"], projectRoot: URL(fileURLWithPath: "/"))!
        XCTAssertEqual(args.fileSize, 536_870_912)
    }

    func testParseHelpFlag() throws {
        let result = Arguments.parse(["network-validation", "--help"], projectRoot: URL(fileURLWithPath: "/"))
        XCTAssertNil(result)
    }

    func testParseInvalidMode() throws {
        let result = Arguments.parse(["network-validation", "--mode", "invalid"], projectRoot: URL(fileURLWithPath: "/"))
        XCTAssertNil(result)
    }

    // MARK: - Manifest Tests

    func testManifestDefaults() throws {
        let m = RunManifest(runId: "", createdAt: Clock.utcNow(), shareRoot: "", runDirectory: "", fileSize: 0, bidirectionalElapsed: nil, errors: [])
        XCTAssertEqual(m.runId, "")
        XCTAssertEqual(m.shareRoot, "")
        XCTAssertEqual(m.fileSize, 0)
    }

    func testManifestCreate() throws {
        let m = RunManifest.create(runId: "abc", shareRoot: URL(fileURLWithPath: "/share"), fileSize: 1_073_741_824)
        XCTAssertEqual(m.runId, "abc")
        XCTAssertEqual(m.shareRoot, "/share")
        XCTAssertEqual(m.fileSize, 1_073_741_824)
    }
}
