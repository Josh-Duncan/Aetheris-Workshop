import Foundation
import Darwin

// MARK: - Network Counter Collector

struct NetworkInterfaceStats: Sendable {
    let identifier: String
    let interfaceType: InterfaceType
    let isEligible: Bool
    let receivedBytes: UInt64
    let transmittedBytes: UInt64
}

enum InterfaceType: String, Sendable {
    case physical, loopback, tunnel, bridge, virtual, awdl
}

struct NetworkCounterSample: Sendable, Encodable {
    let timestamp_utc: String
    let monotonic_elapsed_seconds: Double
    let elapsed_seconds: Double
    let receiveBytesPerSecond: Double?
    let transmitBytesPerSecond: Double?
    let totalBytesPerSecond: Double?
    let interfaces: [InterfaceSample]?
    let measurementValid: Bool
}

struct InterfaceSample: Sendable, Encodable {
    let identifier: String
    let type: String
    let isEligible: Bool
}

/// Collects host-wide network throughput from netstat -nib.
final class NetworkCounterCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var previousSnapshot: [NetworkInterfaceStats]?
    private var previousMonotonicTime: UInt64?
    func reset() { lock.lock(); defer { lock.unlock() }; previousSnapshot = nil; previousMonotonicTime = nil }
    func sample() -> NetworkCounterSample {
        let currentStats = collectInterfaceStats()
        guard !currentStats.isEmpty else { return sampleUnavailable() }
        lock.lock()
        let hasPrev = previousSnapshot != nil
        lock.unlock()
        if !hasPrev {
            lock.lock(); previousSnapshot = currentStats; previousMonotonicTime = monotonicNow(); lock.unlock()
            return sampleUnavailable(interfaces: interfaceSamples(currentStats))
        }
        lock.lock()
        let prev = previousSnapshot
        let prevTime = previousMonotonicTime
        lock.unlock()
        guard let prev else { return sampleUnavailable(interfaces: interfaceSamples(currentStats)) }
        guard let prevTime else { return sampleUnavailable(interfaces: interfaceSamples(currentStats)) }
        let currentTime = monotonicNow()
        let elapsed = Double(currentTime - prevTime) / Double(NSEC_PER_SEC)
        guard elapsed > 0 else { return sampleUnavailable(interfaces: interfaceSamples(currentStats)) }
        var totalReceived: UInt64 = 0, totalTransmitted: UInt64 = 0
        for iface in currentStats where iface.isEligible {
            totalReceived += iface.receivedBytes; totalTransmitted += iface.transmittedBytes
        }
        var prevReceived: UInt64 = 0, prevTransmitted: UInt64 = 0
        for iface in prev where iface.isEligible {
            prevReceived += iface.receivedBytes; prevTransmitted += iface.transmittedBytes
        }
        if totalReceived < prevReceived || totalTransmitted < prevTransmitted {
            lock.lock(); previousSnapshot = currentStats; previousMonotonicTime = currentTime; lock.unlock()
            return sampleUnavailable(interfaces: interfaceSamples(currentStats))
        }
        let recvRate = Double(totalReceived - prevReceived) / elapsed
        let txRate = Double(totalTransmitted - prevTransmitted) / elapsed
        lock.lock(); previousSnapshot = currentStats; previousMonotonicTime = currentTime; lock.unlock()
        return NetworkCounterSample(timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
            elapsed_seconds: elapsed, receiveBytesPerSecond: recvRate,
            transmitBytesPerSecond: txRate, totalBytesPerSecond: recvRate + txRate,
            interfaces: interfaceSamples(currentStats), measurementValid: true)
    }
    private func sampleUnavailable(interfaces: [InterfaceSample]? = nil) -> NetworkCounterSample {
        NetworkCounterSample(timestamp_utc: Clock.utcNow(), monotonic_elapsed_seconds: Clock.elapsed(),
            elapsed_seconds: 0, receiveBytesPerSecond: nil, transmitBytesPerSecond: nil,
            totalBytesPerSecond: nil, interfaces: interfaces, measurementValid: false)
    }
    private func collectInterfaceStats() -> [NetworkInterfaceStats] {
        var addrList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrList) == 0, let addrList = addrList else { return [] }
        defer { freeifaddrs(addrList) }
        var classification: [String: (type: InterfaceType, isEligible: Bool)] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = addrList
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            classification[name] = classifyInterface(name: name, flags: Int32(current.pointee.ifa_flags))
            ptr = current.pointee.ifa_next
        }
        let counterMap = parseNetstatCounters()
        return classification.map { name, info in
            NetworkInterfaceStats(identifier: name, interfaceType: info.type, isEligible: info.isEligible,
                receivedBytes: counterMap[name] ?? 0, transmittedBytes: counterMap[name + "_tx"] ?? 0)
        }
    }
    private func parseNetstatCounters() -> [String: UInt64] {
        let output = runNetstat()
        var result: [String: UInt64] = [:]
        for line in output.components(separatedBy: .newlines) {
            let fields = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard fields.count >= 10, fields[2].hasPrefix("<Link#") else { continue }
            if let ibytes = UInt64(fields[6]), let obytes = UInt64(fields[9]) {
                result[fields[0]] = ibytes; result[fields[0] + "_tx"] = obytes
            }
        }
        return result
    }
    private func classifyInterface(name: String, flags: Int32) -> (type: InterfaceType, isEligible: Bool) {
        let isRunning = (flags & IFF_RUNNING) != 0
        if name == "lo0" || (flags & IFF_LOOPBACK) != 0 { return (.loopback, false) }
        if name.hasPrefix("utun") || name.hasPrefix("gif") || name.hasPrefix("stf") { return (.tunnel, false) }
        if name == "awdl0" { return (.awdl, false) }
        if name.hasPrefix("bridge") { return (.bridge, false) }
        if name.hasPrefix("anpi") || name == "nan0" || name == "llw0" { return (.virtual, false) }
        if name == "ap1" { return (.virtual, false) }
        if name.hasPrefix("en") { return (isRunning ? (.physical, true) : (.physical, false)) }
        return (.virtual, false)
    }
    private func interfaceSamples(_ stats: [NetworkInterfaceStats]) -> [InterfaceSample]? {
        stats.map { InterfaceSample(identifier: $0.identifier, type: $0.interfaceType.rawValue, isEligible: $0.isEligible) }
    }
    private func runNetstat() -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat"); p.arguments = ["-nib"]
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { return "" }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
    private func monotonicNow() -> UInt64 {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return mach_absolute_time() * UInt64(tb.numer) / UInt64(tb.denom)
    }
}
