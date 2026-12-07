import Foundation
import CommonCrypto

// MARK: - Test File Generator

/// Generates reproducible test files with known checksums and bounded memory usage.
enum TestFileGenerator {
    /// Block size for streaming I/O (4 MB chunks).
    static let blockSize: Int = 4 * 1024 * 1024

    /// Generates a test file at the given path with the given size.
    static func generate(path: URL, size: Int64, seed: UInt64, cancellation: CancellationState) throws -> (checksum: String, bytesWritten: Int64, elapsed: Double) {
        let start = Clock.continuousTime()
        
        FileManager.default.createFile(atPath: path.path, contents: nil)
        
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: path)
        } catch {
            throw error
        }
        defer { try? handle.close() }

        var bytesWritten: Int64 = 0
        var blockIndex: UInt64 = 0
        var localSeed = seed

        while bytesWritten < size && !cancellation.isCancelled {
            let remaining = size - bytesWritten
            let thisBlock = min(Int64(blockSize), remaining)
            let block = generateBlock(index: blockIndex, seed: &localSeed, size: Int(thisBlock))
            try handle.write(contentsOf: block)
            bytesWritten += Int64(block.count)
            blockIndex += 1
        }

        let elapsed = Clock.continuousTime() - start
        try? handle.synchronize()
        let checksum = sha256(of: path)
        return (checksum, bytesWritten, elapsed)
    }

    /// Computes SHA-256 checksum of a file.
    static func checksum(path: URL) -> String? {
        sha256(of: path)
    }

    /// Reads a file and returns its SHA-256 checksum and byte count.
    static func verifyChecksum(path: URL) -> (checksum: String, bytes: Int64)? {
        guard let handle = try? FileHandle(forReadingFrom: path) else { return nil }
        defer { try? handle.close() }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        var bytes: Int64 = 0
        while let chunk = try? handle.read(upToCount: blockSize), !chunk.isEmpty {
            bytes += Int64(chunk.count)
            chunk.withUnsafeBytes { buffer in
                _ = CC_SHA256_Update(&context, buffer.baseAddress, CC_LONG(buffer.count))
            }
        }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&hash, &context)
        let checksum = hash.map { String(format: "%02x", $0) }.joined()
        return (checksum, bytes)
    }

    // MARK: - Internal

    private static func generateBlock(index: UInt64, seed: inout UInt64, size: Int) -> Data {
        var data = Data(capacity: size)
        var localSeed = seed ^ (index & 0xFFFFFFFF)
        var i = 0
        while i < size {
            localSeed ^= localSeed << 13
            localSeed ^= localSeed >> 7
            localSeed ^= localSeed << 17
            let val = localSeed & 0xFFFFFFFF
            let bytes = [UInt8((val >> 24) & 0xFF), UInt8((val >> 16) & 0xFF), UInt8((val >> 8) & 0xFF), UInt8(val & 0xFF)]
            let writeCount = min(4, size - i)
            data.append(bytes, count: writeCount)
            i += writeCount
        }
        seed = localSeed
        return data
    }

    private static func sha256(of path: URL) -> String {
        guard let (checksum, _) = verifyChecksum(path: path) else { return "unknown" }
        return checksum
    }

    private static func sha256(data: Data) -> String {
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            CC_SHA256(buf.baseAddress, CC_LONG(buf.count), &hash)
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
