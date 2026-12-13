import Darwin
import os.log

private let memoryLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "Memory")

/// Total physical memory in bytes, read once from sysctl at provider creation.
private func readPhysicalMemoryBytes() -> UInt64? {
    var size: size_t = MemoryLayout<UInt64>.size
    var bytes: UInt64 = 0
    let result = sysctlbyname("hw.memsize", &bytes, &size, nil, 0)
    guard result == 0 else {
        os_log(.error, log: memoryLog, "sysctlbyname(hw.memsize) failed: result=%d", result)
        return nil
    }
    return bytes
}

/// Page size in bytes, read once from sysctl at provider creation.
/// Using sysctl avoids the strict-concurrency flag on the C var `vm_page_size`.
private func readPageSizeBytes() -> UInt64? {
    var size: size_t = MemoryLayout<Int>.size
    var pagesize: Int = 0
    let result = sysctlbyname("hw.pagesize", &pagesize, &size, nil, 0)
    guard result == 0, pagesize > 0 else {
        os_log(.error, log: memoryLog, "sysctlbyname(hw.pagesize) failed: result=%d", result)
        return nil
    }
    return UInt64(pagesize)
}

/// A single memory reading from the provider.
///
/// Metric semantics:
/// - `totalBytes`: physical RAM from `sysctl hw.memsize`.
/// - `usedBytes`: `(active + wired) × page_size`.
///   These are pages definitively in use — active (being touched by the CPU)
///   and wired (locked in physical memory, cannot be paged out). This is
///   explicitly NOT claimed to equal Activity Monitor's "Memory Used"; it is
///   a documented "in-use" measure. vm_stat categories such as compressed
///   pages overlap with active/wired and are omitted to avoid double counting.
/// - `utilizationPercent`: `usedBytes / totalBytes × 100`, clamped to [0, 100].
struct MemoryReading: Sendable {
    let isAvailable: Bool
    let totalBytes: UInt64?
    let usedBytes: UInt64?
    let utilizationPercent: Double?
}

/// Collects real system memory statistics via `host_statistics64` and `sysctl`.
///
/// Returns `unavailable` on first sample (baseline), on API failure, or when
/// the physical memory query fails. All published values are real system
/// measurements — no synthetic or interpolated values are produced.
final class MemoryProvider {
    // Exposed for test access only.
    var totalBytesForTesting: UInt64 { totalBytes }
    var pageSizeForTesting: UInt64 { pageSize }

    private let totalBytes: UInt64
    private let pageSize: UInt64
    private let host = mach_host_self()

    init() {
        guard let physical = readPhysicalMemoryBytes() else {
            os_log(.error, log: memoryLog, "MemoryProvider.init - hw.memsize unavailable")
            totalBytes = 0
            pageSize = 0
            return
        }
        guard let pageSizeBytes = readPageSizeBytes() else {
            os_log(.error, log: memoryLog, "MemoryProvider.init - hw.pagesize unavailable")
            totalBytes = 0
            pageSize = 0
            return
        }
        totalBytes = physical
        pageSize = pageSizeBytes
        os_log(.debug, log: memoryLog, "MemoryProvider.init - total=%llu bytes (%.2f GB), page_size=%llu",
               totalBytes, Double(totalBytes) / 1_073_741_824.0, pageSize)
    }

    deinit {
        let result = mach_port_deallocate(mach_task_self_, host)
        if result != KERN_SUCCESS {
            os_log(.error, log: memoryLog, "MemoryProvider - host port deallocation failed: %d", result)
        }
    }

    func sample() -> MemoryReading {
        guard totalBytes > 0 else {
            os_log(.debug, log: memoryLog, "MemoryProvider.sample - returning unavailable (totalBytes=0)")
            return MemoryReading(isAvailable: false, totalBytes: nil, usedBytes: nil, utilizationPercent: nil)
        }

        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<natural_t>.size)
        var stats = vm_statistics64_data_t()
        let result = withUnsafeMutableBytes(of: &stats) { bytesPtr in
            host_statistics64(host, HOST_VM_INFO64,
                              bytesPtr.baseAddress!.assumingMemoryBound(to: integer_t.self), &size)
        }
        guard result == KERN_SUCCESS else {
            os_log(.debug, log: memoryLog, "MemoryProvider.sample - host_statistics64 failed: %d", result)
            return MemoryReading(isAvailable: false, totalBytes: totalBytes, usedBytes: nil, utilizationPercent: nil)
        }

        // Metric definition:
        //   used = (active + wired) * page_size
        // Active pages are being touched by the CPU. Wired pages are locked in
        // physical memory and cannot be paged out. These categories do not
        // overlap with free or inactive pages. Compressed pages are omitted
        // because they overlap with active/wired and would cause double counting.
        let active = UInt64(stats.active_count)
        let wired = UInt64(stats.wire_count)
        let usedPages = active + wired
        let usedBytes = usedPages * pageSize

        let clampedUsed = min(usedBytes, totalBytes)
        let utilization = Double(clampedUsed) / Double(totalBytes) * 100.0
        let clampedUtilization = max(0.0, min(100.0, utilization))

        os_log(.debug, log: memoryLog, "MemoryProvider.sample - active=%llu wired=%llu used=%llu total=%llu util=%.2f%%",
               active, wired, clampedUsed, totalBytes, clampedUtilization)
        return MemoryReading(
            isAvailable: true,
            totalBytes: totalBytes,
            usedBytes: clampedUsed,
            utilizationPercent: clampedUtilization
        )
    }
}