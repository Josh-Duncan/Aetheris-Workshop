import Foundation

/// Configuration for the bounded in-memory telemetry history system.
///
/// One duration controls both graph display and in-memory retention.
/// The numeric minutes value can later be supplied by persisted settings.
struct HistoryConfig: Sendable {
    /// Graph and retention duration in minutes.
    let retentionMinutes: Double

    /// Duration shown by the graph and retained by history, in seconds.
    var durationSeconds: TimeInterval { retentionMinutes * 60 }

    /// The leading partial averaging bucket is retained as boundary context.
    var retentionWithBoundary: TimeInterval { durationSeconds + graphBucketInterval }

    /// Maximum samples retained per metric before ring-buffer eviction.
    let maxSamplesPerMetric: Int

    /// Creates a configuration with the given retention period and a
    /// computed max-samples capacity.
    ///
    /// - Parameter retentionMinutes: Retention in minutes. Must be positive.
    /// - Parameter samplingIntervalSeconds: Native sampling interval in
    ///   seconds. Determines the default capacity.
    init(retentionMinutes: Double = 5.0, samplingIntervalSeconds: Double = 0.5) {
        precondition(retentionMinutes.isFinite && retentionMinutes > 0)
        precondition(samplingIntervalSeconds.isFinite && samplingIntervalSeconds > 0)
        self.retentionMinutes = retentionMinutes
        self.maxSamplesPerMetric = Self.capacity(
            duration: retentionMinutes * 60 + graphBucketInterval,
            samplingInterval: samplingIntervalSeconds
        )
    }

    func capacity(samplingIntervalSeconds: Double) -> Int {
        precondition(samplingIntervalSeconds.isFinite && samplingIntervalSeconds > 0)
        return min(maxSamplesPerMetric, Self.capacity(
            duration: retentionWithBoundary,
            samplingInterval: samplingIntervalSeconds
        ))
    }

    private static func capacity(duration: TimeInterval, samplingInterval: TimeInterval) -> Int {
        let samplesInWindow = duration / samplingInterval
        return Int(min(7200, max(1, ceil(samplesInWindow) + 1)))
    }
}
