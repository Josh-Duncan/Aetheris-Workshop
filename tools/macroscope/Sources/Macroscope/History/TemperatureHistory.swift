import Foundation

/// Bounded in-memory history for temperature sensor readings.
///
/// Unlike scalar metrics, the temperature domain has a variable sensor
/// inventory: sensors can appear and disappear across samples. This class
/// maintains a separate ring buffer per sensor, keyed by literal sensor
/// name (e.g. "PMU tdie1"). The sensor inventory is discovered lazily from
/// the first sample that contains available readings.
///
/// Each sensor's buffer is independently bounded by `config.maxSamplesPerMetric`.
/// Time-based pruning is applied uniformly across all sensor buffers.
@MainActor
final class TemperatureHistory {
    private let config: HistoryConfig
    private var sensorBuffers: [String: RingBuffer<TemperatureSample>] = [:]

    /// Creates a temperature history with the given configuration.
    ///
    /// - Parameter config: Retention and capacity settings.
    init(config: HistoryConfig) {
        self.config = config
    }

    /// Ingests a batch of temperature sensor readings.
    ///
    /// For each available sensor, the reading is stored in that sensor's
    /// ring buffer. Previously discovered sensors that are absent from
    /// this sample receive an unavailable sentinel entry so that gaps are
    /// preserved explicitly rather than erased.
    ///
    /// - Parameter readings: Readings from `TemperatureProvider.sample()`.
    func ingest(_ readings: [TemperatureSensorReading]) {
        let now = Date()
        let monotonic = monotonicNowNanoseconds()

        // Track which sensors are present in this sample.
        var presentNames: Set<String> = []

        for reading in readings {
            presentNames.insert(reading.name)
            let sample = TemperatureSample(
                historyWallTime: now,
                monotonicTime: monotonic,
                sensorName: reading.name,
                celsius: reading.celsius,
                isAvailable: reading.isAvailable
            )
            getOrCreateBuffer(for: reading.name).insert(sample)
        }

        // Add unavailable sentinel entries for previously seen sensors
        // that are absent from this sample. This preserves gaps in the
        // time series rather than erasing them.
        for sensorName in sensorBuffers.keys where !presentNames.contains(sensorName) {
            let sample = TemperatureSample(
                historyWallTime: now,
                monotonicTime: monotonic,
                sensorName: sensorName,
                celsius: nil,
                isAvailable: false
            )
            sensorBuffers[sensorName]?.insert(sample)
        }
    }

    /// Returns samples for a specific sensor within a time range.
    ///
    /// Results are returned in chronological order. Only samples whose
    /// `historyWallTime` falls within `[range.start, range.end]` are
    /// included.
    ///
    /// - Parameters:
    ///   - sensorName: Literal sensor identifier (e.g. "PMU tdie1").
    ///   - range: Inclusive time range.
    /// - Returns: Chronologically ordered samples, or an empty array if
    ///   the sensor has no history.
    func query(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
        guard let buffer = sensorBuffers[sensorName] else { return [] }
        return buffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns the names of all sensors that have been discovered.
    var discoveredSensorNames: [String] {
        return Array(sensorBuffers.keys).sorted()
    }

    /// Prunes samples older than the configured retention period across
    /// all sensor buffers.
    func pruneExpired(asOf now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-config.retentionWithBoundary)
        for name in sensorBuffers.keys {
            sensorBuffers[name]?.pruneOlderThan(cutoff)
        }
        // Remove buffers that have been fully pruned.
        let emptyKeys = sensorBuffers.keys.filter { sensorBuffers[$0]!.size == 0 }
        for key in emptyKeys {
            sensorBuffers.removeValue(forKey: key)
        }
    }

    /// Returns the total number of samples across all sensor buffers.
    var totalSampleCount: Int {
        return sensorBuffers.values.reduce(0) { $0 + $1.size }
    }

    // MARK: - Private

    private func getOrCreateBuffer(for name: String) -> RingBuffer<TemperatureSample> {
        if let existing = sensorBuffers[name] {
            return existing
        }
        let buffer = RingBuffer<TemperatureSample>(capacity: config.capacity(samplingIntervalSeconds: 1))
        sensorBuffers[name] = buffer
        return buffer
    }
}
