import Darwin
import Foundation
import os.log
import SystemConfiguration

private let networkLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "Network")

// MARK: - Counter source

/// Cumulative byte counters for a single network interface.
/// Source: `netstat -nib` with classification from `getifaddrs()`.
/// These are host-kernel counters, not per-process or per-application.
struct NetworkInterfaceStats: Sendable {
    let identifier: String
    let interfaceType: InterfaceType
    let isEligible: Bool
    let exclusionReason: String?
    let receivedBytes: UInt64
    let transmittedBytes: UInt64
    var countersAvailable: Bool = true
    var link: NetworkLink?
    var mediaInactive: Bool = false
    var medium: NetworkMedium = .unknown
}

enum NetworkMedium: Equatable, Sendable {
    case ethernet, other, unknown
}

struct NetworkLink: Equatable, Sendable {
    let bitsPerSecond: Double
    let fullDuplex: Bool
}

struct NetworkInterfaceAssessment: Sendable {
    let identifier: String
    let medium: NetworkMedium
    let link: NetworkLink?
    let receiveBytesPerSecond: Double?
    let transmitBytesPerSecond: Double?
    let status: PerformanceStatus

    var utilization: Double? {
        guard status != .unknown, let link, link.bitsPerSecond.isFinite, link.bitsPerSecond > 0,
              let receiveBytesPerSecond, receiveBytesPerSecond.isFinite, receiveBytesPerSecond >= 0,
              let transmitBytesPerSecond, transmitBytesPerSecond.isFinite, transmitBytesPerSecond >= 0 else { return nil }
        let value = max(receiveBytesPerSecond, transmitBytesPerSecond) / link.bitsPerSecond
        return value.isFinite ? value : nil
    }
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
    var interfaceAssessments: [NetworkInterfaceAssessment] = []

    var statusAssessment: NetworkInterfaceAssessment? {
        guard isAvailable, !interfaceAssessments.isEmpty else { return nil }
        if interfaceAssessments.count == 1 { return interfaceAssessments[0] }
        let ranked = interfaceAssessments.compactMap { assessment in
            assessment.utilization.map { (assessment: assessment, utilization: $0) }
        }
        guard ranked.count == interfaceAssessments.count else { return nil }
        return ranked.sorted { left, right in
            left.utilization == right.utilization
                ? left.assessment.identifier < right.assessment.identifier
                : left.utilization > right.utilization
        }.first?.assessment
    }

    var status: PerformanceStatus { statusAssessment?.status ?? .unknown }

    var statusSourceLabel: String {
        if let assessment = statusAssessment, assessment.medium == .ethernet {
            return "Status: Ethernet (\(assessment.identifier))"
        }
        return "Status: Ethernet unavailable"
    }
}

/// Assesses Ethernet independently of Wi-Fi; changed or incomplete Ethernet baselines remain unknown.
func assessNetworkInterfaces(previous: [NetworkInterfaceStats], current: [NetworkInterfaceStats],
                             elapsed: Double) -> [NetworkInterfaceAssessment] {
    let oldEligible = previous.filter { $0.isEligible && $0.interfaceType == .physical && $0.medium != .other }
    let currentEligible = current.filter { $0.isEligible && $0.interfaceType == .physical && $0.medium != .other }
    let sameInterfaces = Set(oldEligible.map(\.identifier)) == Set(currentEligible.map(\.identifier))
    let oldByName = Dictionary(oldEligible.map { ($0.identifier, $0) },
                               uniquingKeysWith: { first, _ in first })
    return currentEligible.compactMap { interface in
        let old = oldByName[interface.identifier]
        if sameInterfaces, let old, old.mediaInactive, interface.mediaInactive,
           old.countersAvailable, interface.countersAvailable,
           old.receivedBytes == interface.receivedBytes,
           old.transmittedBytes == interface.transmittedBytes {
            return nil
        }
        guard sameInterfaces, let old, old.medium == .ethernet, interface.medium == .ethernet,
              !old.mediaInactive, !interface.mediaInactive, old.countersAvailable, interface.countersAvailable,
              let link = interface.link, old.link == link, link.fullDuplex,
              link.bitsPerSecond.isFinite, link.bitsPerSecond > 0,
              elapsed.isFinite, elapsed > 0,
              interface.receivedBytes >= old.receivedBytes,
              interface.transmittedBytes >= old.transmittedBytes else {
            return NetworkInterfaceAssessment(identifier: interface.identifier, medium: interface.medium, link: interface.link,
                                              receiveBytesPerSecond: nil, transmitBytesPerSecond: nil,
                                              status: .unknown)
        }
        let receive = Double(interface.receivedBytes - old.receivedBytes) / elapsed
        let transmit = Double(interface.transmittedBytes - old.transmittedBytes) / elapsed
        let status = PerformanceThresholds.default.utilization(max(receive, transmit) * 8,
                                                               capacity: link.bitsPerSecond)
        return NetworkInterfaceAssessment(identifier: interface.identifier, medium: interface.medium, link: link,
                                          receiveBytesPerSecond: receive, transmitBytesPerSecond: transmit,
                                          status: status)
    }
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
final class NetworkProvider: @unchecked Sendable {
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
        let assessments = assessNetworkInterfaces(previous: prev, current: currentStats, elapsed: elapsedSeconds)
        if ProcessInfo.processInfo.environment["MACROSCOPE_NETWORK_DIAGNOSTICS"] == "1" {
            for item in assessments {
                let speed = item.link.map { String($0.bitsPerSecond) } ?? "unknown"
                let receive = item.receiveBytesPerSecond.map { String($0) } ?? "unknown"
                let transmit = item.transmitBytesPerSecond.map { String($0) } ?? "unknown"
                let utilization: String
                if item.status != .unknown, let link = item.link,
                   let rx = item.receiveBytesPerSecond, let tx = item.transmitBytesPerSecond {
                    utilization = String(max(rx, tx) * 8 / link.bitsPerSecond * 100)
                } else {
                    utilization = "unknown"
                }
                NSLog("NETWORK_DIAGNOSTIC interface=%@ speed_bps=%@ rx_Bps=%@ tx_Bps=%@ utilization_percent=%@ status=%@",
                      item.identifier, speed, receive, transmit, utilization, String(describing: item.status))
            }
        }
        return NetworkReading(isAvailable: true, receiveBytesPerSecond: receiveRate,
                              transmitBytesPerSecond: transmitRate, interfaces: currentStats,
                              interfaceAssessments: assessments)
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

        // Step 3: Identify Ethernet separately from Wi-Fi without relying on interface names.
        let systemInterfaces: [SCNetworkInterface]
        if let discovered = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            systemInterfaces = discovered
        } else {
            os_log(.error, log: networkLog, "NetworkProvider - interface type discovery failed")
            systemInterfaces = []
        }
        var mediaTypes: [String: NetworkMedium] = [:]
        for interface in systemInterfaces {
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as String? else { continue }
            mediaTypes[name] = type == (kSCNetworkInterfaceTypeEthernet as String) ? .ethernet : .other
        }

        // Step 4: Combine classification with counters.
        var result: [NetworkInterfaceStats] = []
        for (name, classInfo) in classification {
            let receivedBytes = counterMap[name] ?? 0
            let transmittedBytes = counterMap[name + "_tx"] ?? 0
            let media = classInfo.isEligible ? negotiatedEthernetLink(name: name) : (link: nil, inactive: false)
            result.append(NetworkInterfaceStats(
                identifier: name,
                interfaceType: classInfo.type,
                isEligible: classInfo.isEligible,
                exclusionReason: classInfo.exclusionReason,
                receivedBytes: receivedBytes,
                transmittedBytes: transmittedBytes,
                countersAvailable: counterMap[name] != nil && counterMap[name + "_tx"] != nil,
                link: media.link,
                mediaInactive: media.inactive,
                medium: mediaTypes[name] ?? .unknown
            ))
        }

        os_log(.debug, log: networkLog,
               "NetworkProvider.collectInterfaceStats - %d interfaces: %d eligible",
               result.count, result.filter { $0.isEligible }.count)
        return result
    }

    /// Reads the active Ethernet medium, not the adapter's advertised maximum.
    private func negotiatedEthernetLink(name: String) -> (link: NetworkLink?, inactive: Bool) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            os_log(.error, log: networkLog, "NetworkProvider - media socket failed: %d", errno)
            return (nil, false)
        }
        defer { close(fd) }
        var request = ifmediareq()
        let bytes = Array(name.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: request.ifm_name) else { return (nil, false) }
        withUnsafeMutableBytes(of: &request.ifm_name) { $0.copyBytes(from: bytes) }
        // Darwin's _IOWR('i', 56, struct ifmediareq), whose macro is not imported by Swift.
        let command = UInt(0xc0000000 | (MemoryLayout<ifmediareq>.size << 16) | (105 << 8) | 56)
        guard ioctl(fd, command, &request) == 0, (request.ifm_status & IFM_AVALID) != 0 else {
            return (nil, false)
        }
        guard (request.ifm_status & IFM_ACTIVE) != 0 else { return (nil, true) }
        guard (request.ifm_active & IFM_NMASK) == IFM_ETHER else { return (nil, false) }
        let speed: Double
        switch request.ifm_active & IFM_TMASK {
        case IFM_10_T: speed = 10_000_000
        case IFM_100_TX: speed = 100_000_000
        case IFM_1000_T: speed = 1_000_000_000
        case IFM_2500_T: speed = 2_500_000_000
        case IFM_5000_T: speed = 5_000_000_000
        case IFM_10G_T: speed = 10_000_000_000
        default: return (nil, false)
        }
        return (NetworkLink(bitsPerSecond: speed, fullDuplex: (request.ifm_active & IFM_FDX) != 0), false)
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