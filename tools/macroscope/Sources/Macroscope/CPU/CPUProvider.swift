import MachO
import Darwin
import os.log

private let cpuLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "CPU")

/// Releases the out-of-line processor information returned in this task.
@discardableResult
func releaseProcessorInfo(_ raw: processor_info_array_t, count: mach_msg_type_number_t) -> kern_return_t {
    let result = vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: raw)),
                               vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride))
    if result != KERN_SUCCESS {
        os_log(.error, log: cpuLog, "CPUProvider - vm_deallocate failed: %d", result)
    }
    return result
}

struct CPUReading: Sendable {
    let isAvailable: Bool
    let utilization: Double?
}

final class CPUProvider {
    private var previousCPUtimes: [processor_cpu_load_info_data_t]?
    private let cpuCount: natural_t
    private let host: host_t

    init() {
        let host = mach_host_self()
        self.host = host
        var count: natural_t = 0
        var raw: processor_info_array_t? = nil
        var rawCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            host, PROCESSOR_CPU_LOAD_INFO, &count, &raw, &rawCount
        )
        if result == KERN_SUCCESS {
            cpuCount = count
            if let raw {
                releaseProcessorInfo(raw, count: rawCount)
            }
        } else {
            cpuCount = 0
        }
    }

    deinit {
        let result = mach_port_deallocate(mach_task_self_, host)
        if result != KERN_SUCCESS {
            os_log(.error, log: cpuLog, "CPUProvider - host port deallocation failed: %d", result)
        }
    }

    func sample() -> CPUReading {
        os_log(.debug, log: cpuLog, "CPUProvider.sample - cpuCount=%d, previousCPUtimes=%@", cpuCount, previousCPUtimes == nil ? "nil" : "has \(previousCPUtimes!.count) entries")
        guard cpuCount > 0 else {
            os_log(.debug, log: cpuLog, "CPUProvider.sample - returning unavailable (cpuCount=0)")
            return CPUReading(isAvailable: false, utilization: nil)
        }
        var count: natural_t = cpuCount
        var raw: processor_info_array_t? = nil
        var rawCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            host, PROCESSOR_CPU_LOAD_INFO, &count, &raw, &rawCount
        )
        os_log(.debug, log: cpuLog, "CPUProvider.sample - host_processor_info result=%d, raw=%@", result, raw == nil ? "nil" : "valid")
        guard result == KERN_SUCCESS, let raw else {
            os_log(.debug, log: cpuLog, "CPUProvider.sample - returning unavailable (guard failed)")
            return CPUReading(isAvailable: false, utilization: nil)
        }
        defer { releaseProcessorInfo(raw, count: rawCount) }
        guard count == cpuCount else {
            os_log(.debug, log: cpuLog, "CPUProvider.sample - processor count changed")
            return CPUReading(isAvailable: false, utilization: nil)
        }
        let currPtr = UnsafePointer<processor_cpu_load_info_data_t>(
            raw.withMemoryRebound(to: processor_cpu_load_info_data_t.self, capacity: Int(count)) { $0 }
        )
        let currentCopy = Array(UnsafeBufferPointer(start: currPtr, count: Int(count)))
        if previousCPUtimes == nil {
            os_log(.debug, log: cpuLog, "CPUProvider.sample - first sample, storing baseline and returning unavailable")
            previousCPUtimes = currentCopy
            return CPUReading(isAvailable: false, utilization: nil)
        }
        os_log(.debug, log: cpuLog, "CPUProvider.sample - computing delta (previousCPUtimes has %d entries)", previousCPUtimes!.count)

        let previousRaw = previousCPUtimes!
        var totalIdle: UInt64 = 0
        var totalBusy: UInt64 = 0
        var countersValid = true
        for i in 0..<Int(count) {
            let prev = previousRaw[i]
            let curr = currentCopy[i]
            guard curr.cpu_ticks.2 >= prev.cpu_ticks.2,
                  curr.cpu_ticks.0 >= prev.cpu_ticks.0,
                  curr.cpu_ticks.1 >= prev.cpu_ticks.1,
                  curr.cpu_ticks.3 >= prev.cpu_ticks.3
            else {
                countersValid = false
                break
            }
            totalIdle += UInt64(curr.cpu_ticks.2 - prev.cpu_ticks.2)
            totalBusy += UInt64(curr.cpu_ticks.0 - prev.cpu_ticks.0)
            totalBusy += UInt64(curr.cpu_ticks.1 - prev.cpu_ticks.1)
            totalBusy += UInt64(curr.cpu_ticks.3 - prev.cpu_ticks.3)
        }
        if !countersValid {
            previousCPUtimes = nil
            return CPUReading(isAvailable: false, utilization: nil)
        }
        let total = totalIdle + totalBusy
        guard total > 0 else {
            previousCPUtimes = currentCopy
            return CPUReading(isAvailable: true, utilization: 0.0)
        }
        let rawUtil = Double(totalBusy) / Double(total) * 100.0
        let clamped = max(0.0, min(100.0, rawUtil))
        previousCPUtimes = currentCopy
        os_log(.debug, log: cpuLog, "CPUProvider.sample - returning available with utilization=%.2f%%", clamped)
        return CPUReading(isAvailable: true, utilization: clamped)
    }
}