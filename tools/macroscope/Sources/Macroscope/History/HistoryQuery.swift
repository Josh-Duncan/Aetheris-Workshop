import Foundation

/// A time range for historical queries.
///
/// Both `start` and `end` are inclusive. The range must have `start <= end`.
struct TimeRange: Sendable {
    let start: Date
    let end: Date

    init(start: Date, end: Date) {
        precondition(end >= start, "TimeRange end must not be before start")
        self.start = start
        self.end = end
    }

    /// A time range spanning the last `duration` seconds up to now.
    static func last(_ duration: TimeInterval) -> TimeRange {
        return TimeRange(start: Date().addingTimeInterval(-duration), end: Date())
    }
}

/// Read-only query interface for bounded in-memory telemetry history.
///
/// This protocol abstracts the underlying ring buffers so that future
/// graph rendering code queries history without mutating buffers. Each
/// method returns a new array — internal buffers are never exposed.
@MainActor
protocol HistoryQueryProtocol: Sendable {
    /// Returns CPU samples within the given time range, chronological.
    func queryCPU(timeRange: TimeRange) -> [CPUSample]

    /// Returns memory samples within the given time range, chronological.
    func queryMemory(timeRange: TimeRange) -> [MemorySample]

    /// Returns thermal samples within the given time range, chronological.
    func queryThermal(timeRange: TimeRange) -> [ThermalSample]

    /// Returns GPU samples within the given time range, chronological.
    func queryGPU(timeRange: TimeRange) -> [GPUSample]

    /// Returns disk I/O samples within the given time range, chronological.
    func queryDisk(timeRange: TimeRange) -> [DiskSample]

    /// Returns network I/O samples within the given time range, chronological.
    func queryNetwork(timeRange: TimeRange) -> [NetworkSample]

    /// Returns temperature samples for a sensor within the given time range.
    func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample]

    /// Returns the names of all temperature sensors with history.
    var temperatureSensorNames: [String] { get }

    /// Total sample count across all metric types.
    var totalSampleCount: Int { get }
}
