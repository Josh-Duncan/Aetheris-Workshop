import Combine
import Foundation

// MARK: - Graph Presentation Coordinator

/// Coordinates graph presentation at approximately 1 Hz, independent of
/// telemetry sampling cadence. Telemetry publications mark metrics dirty;
/// the 1 Hz timer rebuilds and publishes snapshots only for dirty metrics.
///
/// ## Architecture
///
/// - Telemetry sampling continues at its existing rate (e.g. 2 Hz for CPU).
/// - Each model publication marks its metric dirty via `markDirty(_:)`.
/// - A 1 Hz timer drives `processTick()`, which rebuilds snapshots for
///   dirty metrics and publishes them through per-metric snapshot objects.
/// - Intermediate telemetry publications do NOT replace presentation snapshots.
/// - User-initiated events (mode toggle, resize, initial appearance) trigger
///   immediate refresh via `immediateRefresh(for:)`.
///
/// ## Immutability
///
/// Each snapshot is an immutable `[GraphSeries]` array. Once published,
/// it is not modified. A new snapshot replaces the old one only when
/// the rebuilt data differs from the current snapshot.
///
/// ## Memory bounds
///
/// At most one snapshot per metric is held. No unbounded accumulation.
@MainActor
final class GraphPresentationSnapshot: ObservableObject {
    /// Immutable graph series for one metric, replaced as a complete snapshot.
    @Published private(set) var series: [GraphSeries] = []

    fileprivate func replace(with series: [GraphSeries]) {
        self.series = series
    }
}

@MainActor
final class GraphPresentationCoordinator: ObservableObject {

    /// Metric identifiers matching the five non-thermal graphed metrics.
    enum Metric: String, CaseIterable, Hashable {
        case cpu, memory, gpu, disk, network
    }

    /// Stable, independently observable snapshots prevent one metric update
    /// from invalidating the dashboard and every other graph.
    private let snapshots: [Metric: GraphPresentationSnapshot] = [
        .cpu: GraphPresentationSnapshot(),
        .memory: GraphPresentationSnapshot(),
        .gpu: GraphPresentationSnapshot(),
        .disk: GraphPresentationSnapshot(),
        .network: GraphPresentationSnapshot()
    ]

    /// Metrics that have received new telemetry since the last presentation tick.
    private var dirtyFlags: Set<Metric> = []
    private var availability: [Metric: Bool] = [:]

    /// Exposed for testing.
    var dirtyFlagsIsEmpty: Bool { dirtyFlags.isEmpty }

    /// Returns the stable observable snapshot for one metric.
    func snapshot(for metric: Metric) -> GraphPresentationSnapshot {
        guard let snapshot = snapshots[metric] else {
            preconditionFailure("Every graph metric must have a presentation snapshot")
        }
        return snapshot
    }

    private var timer: AnyCancellable?
    private var history: HistoryQueryProtocol?
    private var palette: MetricPalette?

    // MARK: - Lifecycle

    /// Starts the presentation coordinator.
    ///
    /// Begins the 1 Hz timer and performs an initial immediate refresh so
    /// that graphs appear without waiting for the first timer tick.
    func start(history: HistoryQueryProtocol, palette: MetricPalette) {
        self.history = history
        self.palette = palette
        if timer == nil {
            startTimer()
        }
        // Initial refresh ensures graphs appear immediately on first render.
        immediateRefresh(for: nil)
    }

    /// Stops the presentation timer and clears all state.
    func stop() {
        timer?.cancel()
        timer = nil
        dirtyFlags.removeAll()
        availability.removeAll()
        for snapshot in snapshots.values {
            snapshot.replace(with: [])
        }
    }

    // MARK: - Dirty tracking

    /// Marks a metric as needing a presentation refresh.
    ///
    /// Called when the corresponding model publishes a new reading.
    /// The actual rebuild is deferred to the next 1 Hz tick.
    func markDirty(_ metric: Metric) {
        dirtyFlags.insert(metric)
    }

    /// Refreshes immediately when a metric recovers from unavailable telemetry.
    func updateAvailability(for metric: Metric, isAvailable: Bool) {
        let previousAvailability = availability.updateValue(isAvailable, forKey: metric)
        if previousAvailability == false && isAvailable {
            immediateRefresh(for: metric)
        } else {
            markDirty(metric)
        }
    }

    /// Forces an immediate presentation refresh for the given metric (or all
    /// metrics if nil). Used for user-initiated events like mode toggles.
    func immediateRefresh(for metric: Metric?) {
        let targets: [Metric]
        if let metric = metric {
            targets = [metric]
        } else {
            targets = Metric.allCases
        }
        for m in targets {
            refreshMetric(m)
        }
    }

    // MARK: - Private

    private func startTimer() {
        timer = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.processTick()
            }
    }

    /// Applies pending metric refreshes at the presentation cadence.
    ///
    /// A no-op when the coordinator is not started. The timer's presence is
    /// the single source of truth for the running state, so a stopped
    /// coordinator never produces tick-driven snapshot publications even if
    /// a tick is delivered directly.
    func processTick() {
        guard timer != nil else { return }
        guard !dirtyFlags.isEmpty else { return }
        let toRefresh = dirtyFlags
        for metric in toRefresh {
            refreshMetric(metric)
        }
    }

    private func refreshMetric(_ metric: Metric) {
        guard let history = history, let palette = palette else { return }
        let timeRange = TimeRange.graphHistory(duration: history.historyDuration)
        var newSnapshot: [GraphSeries]?

        switch metric {
        case .cpu:
            let samples = history.queryCPU(timeRange: timeRange)
            newSnapshot = [GraphSeries(
                id: "cpu", displayName: "CPU",
                samples: graphPoints(from: samples),
                unit: "%", yAxisMin: 0, yAxisMax: 100,
                color: palette.cpuGraph, colorStrategy: .series
            )]

        case .memory:
            let samples = history.queryMemory(timeRange: timeRange)
            newSnapshot = [GraphSeries(
                id: "memory", displayName: "Memory",
                samples: graphPoints(from: samples),
                unit: "%", yAxisMin: 0, yAxisMax: 100,
                color: palette.memoryGraph, colorStrategy: .series
            )]

        case .gpu:
            let samples = history.queryGPU(timeRange: timeRange)
            newSnapshot = LiveMetricCard.gpuGraphSeries(from: samples, palette: palette)

        case .disk:
            let samples = history.queryDisk(timeRange: timeRange)
            newSnapshot = LiveMetricCard.diskGraphSeries(from: samples, palette: palette)

        case .network:
            let samples = history.queryNetwork(timeRange: timeRange)
            newSnapshot = LiveMetricCard.networkGraphSeries(from: samples, palette: palette)
        }

        guard let snapshot = snapshots[metric] else { return }
        if let newSnapshot {
            if !hasSameGraphData(snapshot.series, newSnapshot) {
                snapshot.replace(with: newSnapshot)
            }
        } else if !snapshot.series.isEmpty {
            snapshot.replace(with: [])
        }
        // Clear dirty flag once processed, regardless of whether data changed.
        dirtyFlags.remove(metric)
    }

    private func hasSameGraphData(_ current: [GraphSeries], _ next: [GraphSeries]) -> Bool {
        guard current.count == next.count else { return false }
        for (oldSeries, newSeries) in zip(current, next) {
            guard oldSeries.id == newSeries.id,
                  oldSeries.displayName == newSeries.displayName,
                  oldSeries.unit == newSeries.unit,
                  oldSeries.yAxisMin == newSeries.yAxisMin,
                  oldSeries.yAxisMax == newSeries.yAxisMax,
                  oldSeries.colorStrategy == newSeries.colorStrategy,
                  oldSeries.lineStyle == newSeries.lineStyle,
                  oldSeries.yAxisAllowsExpansion == newSeries.yAxisAllowsExpansion,
                  oldSeries.samples.count == newSeries.samples.count,
                  oldSeries.samples.first?.timestamp == newSeries.samples.first?.timestamp,
                  oldSeries.samples.last?.timestamp == newSeries.samples.last?.timestamp
            else {
                return false
            }
            guard zip(oldSeries.samples, newSeries.samples).allSatisfy({ oldPoint, newPoint in
                oldPoint.id == newPoint.id
                    && oldPoint.timestamp == newPoint.timestamp
                    && oldPoint.value == newPoint.value
                    && oldPoint.graphState == newPoint.graphState
                    && oldPoint.chartIdentity == newPoint.chartIdentity
            }) else {
                return false
            }
        }
        return true
    }
}
