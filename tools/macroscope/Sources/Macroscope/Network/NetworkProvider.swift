import Darwin
import Foundation
import os.log

private let networkLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "Network")

// MARK: - Counter source

/// Cumulative byte counters for a single network interface.
/// Source: `getifaddrs()` with `if_data64` from `<net/if.h>`.
/// These are host-kernel counters, not per-process or per-application.
struct NetworkInterfaceStats: Sendable {
    let identifier: String
    let interfaceType: InterfaceType
    let isEligible: Bool
    let exclusionReason: String?
    let receivedBytes: UInt64
    let transmittedBytes: UInt64
}

/// Classifies a network interface for aggregation eligibility.
///
/// Only physical, operational interfaces contribute to the host-wide total.
/// Virtual, tunnel, loopback, and aggregate interfaces are excluded to avoid
/// double-counting traffic that appears on multiple interfaces.
enum InterfaceType: String, Sendable {
    /// A physical Ethernet or Wi-Fi interface eligible for inclusion.
    case physical
    /// A loopback interface — excluded (local traffic only).
    case loopback
    /// A point-to-point VPN or tunnel interface — excluded (would double-count).
    case tunnel
    /// A bridge or aggregate interface — excluded (member interfaces counted separately).
    case bridge
    /// A virtual or software-only interface — excluded (no physical medium).
    case virtual
    /// An AWDL (Apple Wireless Direct Link) interface — excluded (double-counts en0).
    case awdl
}

// MARK: - Reading model

/// A single network I/O throughput reading.
///
/// First sample is unavailable (baseline required for delta calculation).
/// Rates are in bytes/sec using decimal SI units.
struct NetworkReading: Sendable {
    let isAvailable: Bool
    let receiveBytesPerSecond: Double?
    let transmitBytesPerSecond: Double?
    let interfaces: [NetworkInterfaceStats]?
}

// MARK: - Provider

/// Reads host-wide network receive and transmit throughput from `netstat -nib`.
///
/// **Counter source:** `netstat -nib` subprocess output. The `-n` flag suppresses
/// reverse DNS lookups, making each invocation ~8ms instead of ~5s.
/// Output format provides cumulative `Ibytes` (receive bytes) and `Obytes`
/// (transmit bytes) per interface as fixed-width columns.
///
/// **Why not `getifaddrs()`?** macOS populates `ifa_data` with `sockaddr_dl`
/// (link-layer address info, 20 bytes) for AF_LINK entries, NOT `if_data64`
/// (interface statistics, 128 bytes). Casting `ifa_data` to `if_data64*` and
/// reading `ifi_ibytes`/`ifi_obytes` (at offsets 64/72) reads undefined memory.
/// `netstat -nib` is the reliable user-space source for cumulative byte counters.
///
/// **Interface aggregation policy:**
/// - **Included:** `en*` interfaces (Ethernet/Wi-Fi) that are operational
///   (`IFF_RUNNING` flag set) and not part of a bridge.
/// - **Excluded:**
///   - `lo0` (loopback — local traffic only)
///   - `utun*` (VPN tunnels — traffic also appears on underlying physical interfaces)
///   - `awdl0` (AWDL — double-counts Wi-Fi traffic on en0)
///   - `bridge0` (bridge — member interfaces counted separately)
///   - `anpi*`, `nan0`, `llw0` (virtual/USB-only — no physical medium or zero activity)
///   - `ap1` (access point mode)
///   - `gif0`, `stf0` (tunnel interfaces)
///
/// **Total = Receive bytes/sec + Transmit bytes/sec**, calculated from unrounded
/// numeric values and formatted only after the sum.
final class NetworkProvider {
    private var previousSnapshot: [NetworkInterfaceStats]?
    private var previousMonotonicTime: UInt64?

    /// Returns the current network I/O reading.
    /// First call stores baseline and returns unavailable.
    func sample() -> NetworkReading {
        let currentStats = collectInterfaceStats()
        guard !currentStats.isEmpty else {
            return NetworkReading(isAvailable: false, receiveBytesPerSecond: nil,
                                  transmitBytesPerSecond: nil, interfaces: nil)
        }

        if previousSnapshot == nil {
            previousSnapshot = currentStats
            previousMonotonicTime = monotonicNow()
            return NetworkReading(isAvailable: false, receiveBytesPerSecond: nil,
                                  transmitBytesPerSecond: nil, interfaces: currentStats)
        }

        guard let prev = previousSnapshot, let prevTime = previousMonotonicTime else {
            return NetworkReading(isAvailable: false, receiveBytesPerSecond: nil,
                                  transmitBytesPerSecond: nil, interfaces: currentStats)
        }

        let currentTime = monotonicNow()
        let elapsedSeconds = Double(currentTime - prevTime) / Double(NSEC_PER_SEC)
        guard elapsedSeconds > 0 else {
            return NetworkReading(isAvailable: false, receiveBytesPerSecond: nil,
                                  transmitBytesPerSecond: nil, interfaces: currentStats)
        }

        // Sum counters across all eligible interfaces.
        var totalReceived: UInt64 = 0, totalTransmitted: UInt64 = 0
        for iface in currentStats where iface.isEligible {
            totalReceived += iface.receivedBytes
            totalTransmitted += iface.transmittedBytes
        }
        var prevReceived: UInt64 = 0, prevTransmitted: UInt64 = 0
        for iface in prev where iface.isEligible {
            prevReceived += iface.receivedBytes
            prevTransmitted += iface.transmittedBytes
        }

        // Detect counter resets (should be rare with 64-bit counters).
        if totalReceived < prevReceived || totalTransmitted < prevTransmitted {
            os_log(.debug, log: networkLog,
                   "NetworkProvider.sample - counter reset detected: recv %llu->%llu, tx %llu->%llu",
                   prevReceived, totalReceived, prevTransmitted, totalTransmitted)
            previousSnapshot = currentStats
            previousMonotonicTime = currentTime
            return NetworkReading(isAvailable: false, receiveBytesPerSecond: nil,
                                  transmitBytesPerSecond: nil, interfaces: currentStats)
        }

        let receiveRate = Double(totalReceived - prevReceived) / elapsedSeconds
        let transmitRate = Double(totalTransmitted - prevTransmitted) / elapsedSeconds
        previousSnapshot = currentStats
        previousMonotonicTime = currentTime

        os_log(.debug, log: networkLog,
               "NetworkProvider.sample - return: recv=%.0f B/s, tx=%.0f B/s, elapsed=%.3fs",
               receiveRate, transmitRate, elapsedSeconds)
        return NetworkReading(isAvailable: true, receiveBytesPerSecond: receiveRate,
                              transmitBytesPerSecond: transmitRate, interfaces: currentStats)
    }

    // MARK: - Collection

    /// Collects interface statistics from `netstat -nib` and classifies them.
    ///
    /// Uses `getifaddrs()` for interface discovery (names, flags) and
    /// `netstat -nib` for cumulative byte counters.
    private func collectInterfaceStats() -> [NetworkInterfaceStats] {
        // Step 1: Get interface names and flags from getifaddrs for classification.
        var addrList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrList) == 0, let addrList = addrList else {
            os_log(.error, log: networkLog, "NetworkProvider.collectInterfaceStats - getifaddrs failed")
            return []
        }
        defer { freeifaddrs(addrList) }

        // Build classification map: name -> (type, isEligible, exclusionReason)
        var classification: [String: (type: InterfaceType, isEligible: Bool, exclusionReason: String?)] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = addrList
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            classification[name] = classifyInterface(name: name, flags: flags)
            ptr = current.pointee.ifa_next
        }

        // Step 2: Get cumulative byte counters from netstat -nib.
        let netstatOutput = runNetstat()
        let counterMap = parseNetstatCounters(from: netstatOutput)

        // Step 3: Combine classification with counters.
        var result: [NetworkInterfaceStats] = []
        for (name, classInfo) in classification {
            let receivedBytes = counterMap[name] ?? 0
            let transmittedBytes = counterMap[name + "_tx"] ?? 0
            result.append(NetworkInterfaceStats(
                identifier: name,
                interfaceType: classInfo.type,
                isEligible: classInfo.isEligible,
                exclusionReason: classInfo.exclusionReason,
                receivedBytes: receivedBytes,
                transmittedBytes: transmittedBytes
            ))
        }

        os_log(.debug, log: networkLog,
               "NetworkProvider.collectInterfaceStats - %d interfaces: %d eligible",
               result.count, result.filter { $0.isEligible }.count)
        return result
    }

    // MARK: - netstat parsing

    /// Runs `netstat -nib` and returns its stdout.
    private func runNetstat() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-nib"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            os_log(.error, log: networkLog, "NetworkProvider.runNetstat - failed to run: %@", error.localizedDescription)
            return ""
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            os_log(.error, log: networkLog, "NetworkProvider.runNetstat - exit status %d", process.terminationStatus)
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return "" }
        return output
    }

    /// Parses `netstat -nib` output to extract cumulative byte counters per interface.
    ///
    /// The output has one summary line per interface (Network column starts with `<Link#`),
    /// followed by protocol-specific lines with `-` in the byte columns.
    /// Format: Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
    ///
    /// IMPORTANT: netstat output uses fixed-width columns with variable whitespace.
    /// We must collapse whitespace when splitting to avoid empty-field misalignment.
    private func parseNetstatCounters(from output: String) -> [String: UInt64] {
        var result: [String: UInt64] = [:]
        let lines = output.components(separatedBy: .newlines)
        for line in lines {
            // Collapse whitespace: split on any whitespace run, discard empties.
            let fields = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard fields.count >= 10 else { continue }
            let name = fields[0]
            let network = fields[2]
            guard network.hasPrefix("<Link#") else { continue }

            // Parse Ibytes (field 6) and Obytes (field 9)
            if let ibytes = UInt64(fields[6]), let obytes = UInt64(fields[9]) {
                result[name] = ibytes
                result[name + "_tx"] = obytes
            }
        }
        return result
    }

    // MARK: - Classification

    /// Classifies an interface for inclusion in the host-wide aggregate.
    private func classifyInterface(name: String, flags: Int32) -> (type: InterfaceType, isEligible: Bool, exclusionReason: String?) {
        let isLoopback = (flags & IFF_LOOPBACK) != 0
        let isRunning = (flags & IFF_RUNNING) != 0

        // Loopback: always excluded.
        if name == "lo0" || isLoopback {
            return (.loopback, false, "loopback interface")
        }

        // VPN / tunnel interfaces: excluded to avoid double-counting.
        if name.hasPrefix("utun") || name.hasPrefix("gif") || name.hasPrefix("stf") {
            return (.tunnel, false, "VPN/tunnel interface")
        }

        // AWDL: excluded because it double-counts Wi-Fi traffic on en0.
        if name == "awdl0" {
            return (.awdl, false, "AWDL (double-counts Wi-Fi on en0)")
        }

        // Bridge interfaces: excluded because member interfaces are counted separately.
        if name.hasPrefix("bridge") {
            return (.bridge, false, "bridge interface (members counted separately)")
        }

        // Virtual/USB-only interfaces with no physical medium.
        if name.hasPrefix("anpi") || name == "nan0" || name == "llw0" {
            return (.virtual, false, "virtual/USB-only interface")
        }

        // Access point mode interface.
        if name == "ap1" {
            return (.virtual, false, "access point mode interface")
        }

        // Include physical/en interfaces that are running.
        if name.hasPrefix("en") {
            if isRunning {
                return (.physical, true, nil)
            } else {
                return (.physical, false, "interface not running")
            }
        }

        // Default: exclude unknown interface types.
        return (.virtual, false, "unknown interface type")
    }

    // MARK: - Monotonic time

    /// Returns current monotonic time in nanoseconds using Mach absolute time.
    private func monotonicNow() -> UInt64 {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = mach_absolute_time()
        return ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}