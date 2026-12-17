import Foundation
import os.log

private let gpuLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "GPU")

/// A single GPU telemetry reading from the provider.
///
/// Source: read-only IORegistry inspection of the AGXAccelerator service's
/// `PerformanceStatistics` dictionary. This is an **undocumented** macOS
/// interface. Values are experimental and must not be presented as authoritative
/// until their semantics, scale, and portability are established.
struct GPUReading: Sendable {
    let isAvailable: Bool
    let deviceUtilization: Double?
    let rendererUtilization: Double?
    let tilerUtilization: Double?
}

/// Reads GPU utilization from the IORegistry AGXAccelerator service.
///
/// Uses read-only subprocess access to `ioreg` to inspect the IORegistry.
/// Discovers the GPU registry service at runtime by matching IOClass = AGXAccelerator*.
/// Parses `PerformanceStatistics` defensively. Never fabricates values.
///
/// The provider holds no mutable state: every `sample()` call is self-contained,
/// so the type is unconditionally `Sendable` and safe to invoke from the
/// model's dedicated sampling queue.
///
/// **Experimental:** undocumented source, not validated across generations.
final class GPUProvider: Sendable {

    private func findPerformanceStatistics() -> [String: Any]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-r", "-d", "1", "-w", "500", "-c", "AGXAccelerator"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            os_log(.debug, log: gpuLog, "GPUProvider.findPerformanceStatistics - ioreg exec failed")
            return nil
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let ascii = String(data: data, encoding: .ascii) else { return nil }
        return parsePerformanceStatistics(from: ascii)
    }

    private func parsePerformanceStatistics(from output: String) -> [String: Any]? {
        guard let statsRange = output.range(of: "\"PerformanceStatistics\" = {") else { return nil }
        let startIndex = statsRange.upperBound
        var braceCount = 1
        var endIndex = startIndex
        for (i, char) in output[startIndex...].enumerated() {
            if char == "{" { braceCount += 1 }
            if char == "}" { braceCount -= 1 }
            if braceCount == 0 {
                endIndex = output.index(startIndex, offsetBy: i)
                break
            }
        }
        guard endIndex > startIndex else { return nil }
        return parseStatsDictionary(String(output[startIndex..<endIndex]))
    }

    private func parseStatsDictionary(_ content: String) -> [String: Any]? {
        var result: [String: Any] = [:]
        let pattern = "\"([^\"]+)\"\\s*=\\s*([^,}\\n]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let nsContent = content as NSString
        let matches = regex.matches(in: content, options: [], range: NSRange(location: 0, length: nsContent.length))
        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let key = nsContent.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let rawValue = nsContent.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            result[key] = rawValue
        }
        guard !result.isEmpty else { return nil }
        return result
    }

    private func parseUtilization(from dict: [String: Any], key: String) -> Double? {
        guard let rawValue = dict[key] as? String else { return nil }
        let stripped = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "%").union(.whitespaces))
        return Double(stripped)
    }

    func sample() -> GPUReading {
        guard let stats = findPerformanceStatistics() else {
            return GPUReading(isAvailable: false, deviceUtilization: nil, rendererUtilization: nil, tilerUtilization: nil)
        }
        let device = parseUtilization(from: stats, key: "Device Utilization %")
        let renderer = parseUtilization(from: stats, key: "Renderer Utilization %")
        let tiler = parseUtilization(from: stats, key: "Tiler Utilization %")
        let isAvailable = device != nil || renderer != nil || tiler != nil
        os_log(.debug, log: gpuLog, "GPUProvider.sample - device=%@ renderer=%@ tiler=%@ available=%d",
               device.map { String(format: "%.1f", $0) } ?? "nil",
               renderer.map { String(format: "%.1f", $0) } ?? "nil",
               tiler.map { String(format: "%.1f", $0) } ?? "nil",
               isAvailable ? 1 : 0)
        return GPUReading(isAvailable: isAvailable, deviceUtilization: device, rendererUtilization: renderer, tilerUtilization: tiler)
    }
}
