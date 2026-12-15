import Foundation
import SwiftUI

/// Persistent per-metric cache for historical graph series.
///
/// The cache stores freshly-constructed `GraphSeries` arrays keyed by metric.
/// Entries are invalidated only when the corresponding model publishes a new
/// reading, so unrelated telemetry updates never trigger redundant history
/// queries or graph reconstruction for unchanged metrics.
///
/// Entries also carry a wall-clock query timestamp. If more than one full
/// history duration has elapsed since the last query, the entry is treated
/// as stale because the ring buffer may have pruned the underlying samples.
@MainActor
final class GraphSeriesCache: ObservableObject {

    /// The five metrics whose graphs are cached.
    ///
    /// Thermal is excluded because it observes `thermalUpdates` directly
    /// through `ThermalGraphView` and does not use the shared cache path.
    enum Metric: String, CaseIterable {
        case cpu, memory, gpu, disk, network
    }

    /// A single cache entry pairing built series with the time at which
    /// the history query was performed.
    private struct Entry {
        let series: [GraphSeries]
        /// The moment the series was built from history.
        let queryTime: Date
        /// The history window that was queried.
        let queryDuration: TimeInterval
    }

    /// Cached series per metric. `nil` means "not yet built or invalidated."
    private var entries: [Metric: Entry] = [:]

    // MARK: - Public API

    /// Returns cached series for the given metric, rebuilding from history
    /// when the entry is absent or stale.
    func series(for metric: Metric,
                history: HistoryQueryProtocol,
                palette: MetricPalette) -> [GraphSeries]? {
        switch metric {
        case .cpu:
            if let entry = entries[.cpu], isStillValid(entry) {
                return entry.series
            }
            let samples = history.queryCPU(timeRange: .graphHistory(duration: history.historyDuration))
            let series: [GraphSeries] = [
                GraphSeries(
                    id: "cpu", displayName: "CPU",
                    samples: graphPoints(from: samples),
                    unit: "%", yAxisMin: 0, yAxisMax: 100,
                    color: palette.cpuGraph
                )
            ]
            entries[.cpu] = Entry(series: series, queryTime: Date(), queryDuration: history.historyDuration)
            return series

        case .memory:
            if let entry = entries[.memory], isStillValid(entry) {
                return entry.series
            }
            let samples = history.queryMemory(timeRange: .graphHistory(duration: history.historyDuration))
            let series: [GraphSeries] = [
                GraphSeries(
                    id: "memory", displayName: "Memory",
                    samples: graphPoints(from: samples),
                    unit: "%", yAxisMin: 0, yAxisMax: 100,
                    color: palette.memoryGraph
                )
            ]
            entries[.memory] = Entry(series: series, queryTime: Date(), queryDuration: history.historyDuration)
            return series

        case .gpu:
            if let entry = entries[.gpu], isStillValid(entry) {
                return entry.series
            }
            let samples = history.queryGPU(timeRange: .graphHistory(duration: history.historyDuration))
            let series = LiveMetricCard.gpuGraphSeries(from: samples, palette: palette)
            entries[.gpu] = Entry(series: series, queryTime: Date(), queryDuration: history.historyDuration)
            return series

        case .disk:
            if let entry = entries[.disk], isStillValid(entry) {
                return entry.series
            }
            let samples = history.queryDisk(timeRange: .graphHistory(duration: history.historyDuration))
            let series = LiveMetricCard.diskGraphSeries(from: samples, palette: palette)
            entries[.disk] = Entry(series: series, queryTime: Date(), queryDuration: history.historyDuration)
            return series

        case .network:
            if let entry = entries[.network], isStillValid(entry) {
                return entry.series
            }
            let samples = history.queryNetwork(timeRange: .graphHistory(duration: history.historyDuration))
            let series = LiveMetricCard.networkGraphSeries(from: samples, palette: palette)
            entries[.network] = Entry(series: series, queryTime: Date(), queryDuration: history.historyDuration)
            return series
        }
    }

    /// Marks the given metric's cached series as stale so the next access
    /// rebuilds it from the current history window.
    func invalidate(_ metric: Metric) {
        entries[metric] = nil
    }

    /// Returns the number of distinct metrics currently held in the cache.
    var cachedMetricCount: Int {
        return entries.filter { _, entry in isStillValid(entry) }.count
    }

    /// Returns the total number of graph points across all cached entries.
    var cachedPointCount: Int {
        return entries.reduce(0) { total, pair in
            guard isStillValid(pair.value) else { return total }
            return total + pair.value.series.reduce(0) { $0 + $1.samples.count }
        }
    }

    // MARK: - Private

    /// An entry is still valid when it has been queried within one full
    /// history duration. This bounds stale-data risk without requiring
    /// precise coordination with the ring-buffer pruning cadence.
    private func isStillValid(_ entry: Entry, at now: Date = Date()) -> Bool {
        return now.timeIntervalSince(entry.queryTime) < entry.queryDuration
    }
}

/// Configuration for the bounded in-memory telemetry history system.