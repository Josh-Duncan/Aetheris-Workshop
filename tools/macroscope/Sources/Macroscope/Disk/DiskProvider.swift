import Foundation
import os.log

private let diskLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "Disk")

/// Cumulative disk I/O counters for a single block storage driver.
/// Source: IOBlockStorageDriver.Statistics in IORegistry.
/// Drivers may represent physical or virtual media; counters are not per-process.
struct DiskDeviceStats: Sendable {
    let bytesRead: UInt64
    let bytesWritten: UInt64
    let operationsRead: UInt64
    let operationsWritten: UInt64
    let totalTimeReadNanoseconds: UInt64
    let totalTimeWriteNanoseconds: UInt64
    let errorsRead: UInt64
    let errorsWritten: UInt64
    let retriesRead: UInt64
    let identifier: String
}

/// A single disk I/O throughput reading.
/// First sample is unavailable (need two samples for delta).
/// Rates in bytes/sec (decimal SI: 1KB/s=1000, 1MB/s=10^6, 1GB/s=10^9).
struct DiskReading: Sendable {
    let isAvailable: Bool
    let readBytesPerSecond: Double?
    let writeBytesPerSecond: Double?
    let devices: [DiskDeviceStats]?
}

/// Reads cumulative block-driver I/O counters via read-only /usr/sbin/ioreg.
/// Includes drivers with nonzero counters, without distinguishing physical and virtual media.
///
/// The provider's counter-delta state is accessed exclusively from the owning
/// model's dedicated serial sampling queue, so the unchecked Sendable
/// conformance reflects real confinement to that queue rather than an
/// unchecked assumption.
final class DiskProvider: @unchecked Sendable {
    private var previousSnapshot: [DiskDeviceStats]?
    private var previousMonotonicTime: UInt64?

    /// Returns the current disk I/O reading. First call stores baseline (unavailable).
    func sample() -> DiskReading {
        let currentStats = collectDeviceStats()
        guard !currentStats.isEmpty else {
            return DiskReading(isAvailable: false, readBytesPerSecond: nil, writeBytesPerSecond: nil, devices: nil)
        }
        if previousSnapshot == nil {
            previousSnapshot = currentStats
            previousMonotonicTime = monotonicNow()
            return DiskReading(isAvailable: false, readBytesPerSecond: nil, writeBytesPerSecond: nil, devices: currentStats)
        }
        guard let prev = previousSnapshot, let prevTime = previousMonotonicTime else {
            return DiskReading(isAvailable: false, readBytesPerSecond: nil, writeBytesPerSecond: nil, devices: currentStats)
        }
        let currentTime = monotonicNow()
        let elapsedSeconds = Double(currentTime - prevTime) / Double(NSEC_PER_SEC)
        guard elapsedSeconds > 0 else {
            return DiskReading(isAvailable: false, readBytesPerSecond: nil, writeBytesPerSecond: nil, devices: currentStats)
        }
        var totalBytesRead: UInt64 = 0, totalBytesWritten: UInt64 = 0
        for device in currentStats { totalBytesRead += device.bytesRead; totalBytesWritten += device.bytesWritten }
        var prevBytesRead: UInt64 = 0, prevBytesWritten: UInt64 = 0
        for device in prev { prevBytesRead += device.bytesRead; prevBytesWritten += device.bytesWritten }
        if totalBytesRead < prevBytesRead || totalBytesWritten < prevBytesWritten {
            previousSnapshot = currentStats
            previousMonotonicTime = currentTime
            return DiskReading(isAvailable: false, readBytesPerSecond: nil, writeBytesPerSecond: nil, devices: currentStats)
        }
        let readRate = Double(totalBytesRead - prevBytesRead) / elapsedSeconds
        let writeRate = Double(totalBytesWritten - prevBytesWritten) / elapsedSeconds
        previousSnapshot = currentStats
        previousMonotonicTime = currentTime
        return DiskReading(isAvailable: true, readBytesPerSecond: readRate, writeBytesPerSecond: writeRate, devices: currentStats)
    }

    /// Scans IORegistry for IOBlockStorageDriver services and extracts Statistics.
    private func collectDeviceStats() -> [DiskDeviceStats] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-r", "-d", "2", "-w", "300", "-c", "IOBlockStorageDriver"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return [] }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .ascii) else { return [] }
        return parseBlockStorageDrivers(from: output)
    }

    private func parseBlockStorageDrivers(from output: String) -> [DiskDeviceStats] {
        let lines = output.split(separator: "\n")
        var result: [DiskDeviceStats] = []
        var i = 0
        while i < lines.count {
            let line = String(lines[i])
            if line.contains("class IOBlockStorageDriver") {
                let deviceId = extractDeviceId(from: line)
                let deviceClass = extractDeviceClass(from: line)
                var stats: [String: UInt64] = [:]
                var j = i + 1
                while j < lines.count {
                    let statsLine = String(lines[j])
                    if statsLine.contains("\"Statistics\" = {") {
                        var fullStats = statsLine
                        var k = j + 1
                        while !fullStats.contains("}") && k < lines.count { fullStats += String(lines[k]); k += 1 }
                        stats = parseStatsDictionary(fullStats)
                        break
                    }
                    if statsLine.hasPrefix("+-o") && statsLine.contains("class") { break }
                    j += 1
                }
                let bytesRead = stats["Bytes (Read)"] ?? 0
                let bytesWritten = stats["Bytes (Write)"] ?? 0
                let opsRead = stats["Operations (Read)"] ?? 0
                let opsWritten = stats["Operations (Write)"] ?? 0
                if bytesRead > 0 || bytesWritten > 0 || opsRead > 0 || opsWritten > 0 {
                    result.append(DiskDeviceStats(
                        bytesRead: bytesRead, bytesWritten: bytesWritten,
                        operationsRead: opsRead, operationsWritten: opsWritten,
                        totalTimeReadNanoseconds: stats["Total Time (Read)"] ?? 0,
                        totalTimeWriteNanoseconds: stats["Total Time (Write)"] ?? 0,
                        errorsRead: stats["Errors (Read)"] ?? 0,
                        errorsWritten: stats["Errors (Write)"] ?? 0,
                        retriesRead: stats["Retries (Read)"] ?? 0,
                        identifier: "\(deviceClass) (id: \(deviceId))"))
                }
            }
            i += 1
        }
        return result
    }

    private func parseStatsDictionary(_ content: String) -> [String: UInt64] {
        var result: [String: UInt64] = [:]
        guard let regex = try? NSRegularExpression(pattern: "\"([^\"]+)\"\\s*=\\s*(\\d+)", options: []) else { return result }
        let nsContent = content as NSString
        for match in regex.matches(in: content, options: [], range: NSRange(location: 0, length: nsContent.length)) {
            guard match.numberOfRanges >= 3 else { continue }
            let key = nsContent.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let rawValue = nsContent.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if let value = UInt64(rawValue) { result[key] = value }
        }
        return result
    }

    private func extractDeviceId(from line: String) -> String {
        guard let range = line.range(of: "id 0x") else { return "unknown" }
        let rest = String(line[range.upperBound...])
        guard let end = rest.firstIndex(of: " ") else { return "unknown" }
        return String(rest[rest.startIndex..<end])
    }

    private func extractDeviceClass(from line: String) -> String {
        guard let range = line.range(of: "class ") else { return "IOBlockStorageDriver" }
        let rest = String(line[range.upperBound...])
        guard let start = rest.firstIndex(of: "\""), let end = rest[rest.index(after: start)...].firstIndex(of: "\"") else {
            return "IOBlockStorageDriver"
        }
        return String(rest[rest.index(after: start)..<end])
    }

    private func monotonicNow() -> UInt64 {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = mach_absolute_time()
        return ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}
