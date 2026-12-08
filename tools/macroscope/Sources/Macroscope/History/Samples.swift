import Foundation

// MARK: - CPU sample

/// A single timestamped CPU utilization sample.
///
/// Stores the raw utilization percentage from the provider. First samples
/// (before the baseline is established) are recorded with `isAvailable = false`.
struct CPUSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let utilization: Double?
}

// MARK: - Memory sample

/// A single timestamped memory utilization sample.
///
/// Stores utilization percentage, used bytes, and total physical bytes.
/// Total bytes is constant across samples and read once from sysctl.
struct MemorySample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let utilizationPercent: Double?
    let usedBytes: UInt64?
    let totalBytes: UInt64?
}

// MARK: - Thermal sample

/// A single timestamped thermal state sample.
///
/// Stores the categorical macOS thermal state. This is NOT a temperature
/// measurement — it is the system thermal management level.
struct ThermalSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let state: ProcessInfo.ThermalState
}

// MARK: - GPU sample

/// A single timestamped GPU utilization sample.
///
/// Stores Device, Renderer, and Tiler utilization percentages from the
/// undocumented IORegistry PerformanceStatistics source.
struct GPUSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let deviceUtilization: Double?
    let rendererUtilization: Double?
    let tilerUtilization: Double?
}

// MARK: - Disk sample

/// A single timestamped disk I/O throughput sample.
///
/// Stores read and write rates in bytes/sec (decimal SI). First samples
/// (before the baseline) are recorded with `isAvailable = false`.
struct DiskSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let readBytesPerSecond: Double?
    let writeBytesPerSecond: Double?
}

// MARK: - Network sample

/// A single timestamped network I/O throughput sample.
///
/// Stores receive and transmit rates in bytes/sec (decimal SI). First
/// samples (before the baseline) are recorded with `isAvailable = false`.
struct NetworkSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let isAvailable: Bool
    let receiveBytesPerSecond: Double?
    let transmitBytesPerSecond: Double?
}

// MARK: - Temperature sample

/// A single timestamped temperature sensor sample.
///
/// Each sensor gets its own ring buffer. The sensor name is stored with
/// each sample to preserve identity across sensor inventory changes.
/// Unavailable sensors retain their identity with `celsius = nil`.
struct TemperatureSample: Sendable, HistorySampleProtocol {
    let historyWallTime: Date
    let monotonicTime: UInt64
    let sensorName: String
    let celsius: Double?
    let isAvailable: Bool
}
