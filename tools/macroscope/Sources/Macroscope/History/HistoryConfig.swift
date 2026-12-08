import Foundation

/// Configuration for the bounded in-memory telemetry history system.
///
/// This is the single maintained source of truth for history retention
/// and capacity parameters. Future Settings UI will read and write these
/// values; for now they are exposed through this configuration struct.
///
/// Design constraints:
/// - `retentionMinutes` is a `Double` to allow sub-minute precision.
/// - `maxSamplesPerMetric` is computed from `retentionMinutes` and the
///   native sampling interval so that capacity stays proportional to
///   retention without duplicating constants.
struct HistoryConfig: Sendable {
    /// Retention period in minutes. Default: 60.
    ///
    /// Samples older than this duration are pruned from all buffers.
    /// This is the default; future Settings will allow the user to
    /// adjust this value. Positive values only.
    var retentionMinutes: Double = 60.0

    /// Maximum samples retained per metric before ring-buffer eviction.
    ///
    /// Computed from `retentionMinutes` and the native sampling interval
    /// of each metric. The ring buffer is always bounded, so even if
    /// retention increases the buffer never grows without limit.
    var maxSamplesPerMetric: Int

    /// Creates a configuration with the given retention period and a
    /// computed max-samples capacity.
    ///
    /// - Parameter retentionMinutes: Retention in minutes. Must be positive.
    /// - Parameter samplingIntervalSeconds: Native sampling interval in
    ///   seconds. Determines the default capacity.
    init(retentionMinutes: Double = 60.0, samplingIntervalSeconds: Double = 0.5) {
        self.retentionMinutes = retentionMinutes
        // Capacity = samples that fit in the retention window, rounded up.
        // This ensures the ring buffer holds roughly the retention window
        // of data at the native cadence.
        let samplesInWindow = retentionMinutes * 60.0 / samplingIntervalSeconds
        self.maxSamplesPerMetric = max(1, Int(ceil(samplesInWindow)))
    }
}
