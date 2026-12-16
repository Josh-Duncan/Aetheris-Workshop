import Foundation
import SwiftUI

// MARK: - GraphPoint

/// A single timestamped data point in a historical graph series.
///
/// `value` is `nil` for unavailable measurements. The charting layer
/// must not fabricate a zero or interpolate across nil values — gaps
/// are represented by breaking the line at that point.
struct GraphPoint: Identifiable, Sendable {
    /// Chronological index used as a stable identifier.
    let id: Int
    /// Wall-clock timestamp when the measurement was captured.
    let timestamp: Date
    /// Numeric value; `nil` means the measurement was unavailable.
    let value: Double?
    /// Optional historical categorical state used by state-based segment coloring.
    let graphState: GraphState?
    /// Stable rendering identity when a point represents an averaged time bucket.
    let chartIdentity: String?

    init(id: Int, timestamp: Date, value: Double?, graphState: GraphState? = nil, chartIdentity: String? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.value = value
        self.graphState = graphState
        self.chartIdentity = chartIdentity
    }
}

/// Reusable categorical state used for state-derived graph segment colors.
enum GraphState: String, Sendable {
    case nominal
    case fair
    case serious
    case critical
    case unknown
}

/// Reusable graph line-style choices.
enum GraphLineStyle: Equatable, Sendable {
    case solid
    case dashed
}

/// Reusable color strategy for a graph series.
enum GraphColorStrategy: Equatable, Sendable {
    case series
    case stateDerived
    case temperature
}

/// Apple thermal-state colors shared by thermal graph segments.
enum GraphStateColorPalette {
    static func color(for state: GraphState) -> Color {
        switch state {
        case .nominal: return PerformanceStatus.normal.color
        case .fair: return PerformanceStatus.warning.color
        case .serious: return PerformanceStatus.elevated.color
        case .critical: return PerformanceStatus.critical.color
        case .unknown: return PerformanceStatus.unknown.color
        }
    }
}

// MARK: - GraphSeries

/// A single data series in a reusable historical graph.
///
/// Each series carries a stable metric identifier, a display name for
/// the legend, an ordered array of timestamped samples, unit semantics,
/// axis boundaries, and an automatically assigned color. The number of
/// series is dynamic — the graph component does not hard-code a limit.
///
/// The `yAxisMin` and `yAxisMax` values define the series' own axis
/// policy. For CPU this is `0...100`. Other metric families define
/// their own ranges (e.g. thermal default 100°C upper bound).
struct GraphSeries: Identifiable, Sendable {
    /// Stable metric identifier.
    let id: String
    /// Human-readable name shown in the legend.
    let displayName: String
    /// Timestamped numeric samples in chronological order.
    let samples: [GraphPoint]
    /// Unit label for the series (e.g. "%", "°C", "B/s").
    let unit: String
    /// Fixed Y-axis minimum for this series.
    let yAxisMin: Double
    /// Fixed Y-axis maximum for this series.
    let yAxisMax: Double
    /// Automatically assigned visual color.
    let color: Color
    /// Determines whether the series uses one fixed color or point-derived state colors.
    let colorStrategy: GraphColorStrategy
    /// Distinguishes multiple thermal series while preserving state-derived colors.
    let lineStyle: GraphLineStyle
    /// Allows a fixed upper bound to expand temporarily for out-of-range measurements.
    let yAxisAllowsExpansion: Bool

    init(
        id: String,
        displayName: String,
        samples: [GraphPoint],
        unit: String,
        yAxisMin: Double,
        yAxisMax: Double,
        color: Color,
        colorStrategy: GraphColorStrategy = .series,
        lineStyle: GraphLineStyle = .solid,
        yAxisAllowsExpansion: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.samples = samples
        self.unit = unit
        self.yAxisMin = yAxisMin
        self.yAxisMax = yAxisMax
        self.color = color
        self.colorStrategy = colorStrategy
        self.lineStyle = lineStyle
        self.yAxisAllowsExpansion = yAxisAllowsExpansion
    }
}

// MARK: - Color Palette

/// Automatic color assignment for graph series.
///
/// Colors are assigned in a fixed deterministic order. When the number
/// of series exceeds the palette size the palette wraps around. No
/// user-configurable colors are supported.
enum GraphColorPalette {
    static let colors: [Color] = [
        .blue, .green, .orange, .purple,
        .red, .cyan, .pink, .yellow,
    ]

    /// Returns the color for the series at the given index.
    static func color(for index: Int) -> Color {
        return colors[index % colors.count]
    }
}

// MARK: - Sample-to-Point Helpers

/// Converts a collection of CPU history samples into graph points.
///
/// Available samples produce a numeric point; unavailable samples
/// produce a point with `value = nil`, which the chart renders as a
/// gap rather than a fabricated zero.
func graphPoints(from cpuSamples: [CPUSample]) -> [GraphPoint] {
    return cpuSamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.utilization : nil
        )
    }
}

/// Converts a collection of memory history samples into graph points.
func graphPoints(from memorySamples: [MemorySample]) -> [GraphPoint] {
    return memorySamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.utilizationPercent : nil
        )
    }
}

/// Converts a collection of temperature history samples into graph points.
func graphPoints(from tempSamples: [TemperatureSample]) -> [GraphPoint] {
    return tempSamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.celsius : nil
        )
    }
}

/// Converts a collection of GPU history samples into graph points.
func graphPoints(from gpuSamples: [GPUSample]) -> [GraphPoint] {
    return gpuSamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.deviceUtilization : nil
        )
    }
}

/// Converts a collection of disk history samples into graph points.
func graphPoints(from diskSamples: [DiskSample]) -> [GraphPoint] {
    return diskSamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.readBytesPerSecond ?? 0 : nil
        )
    }
}

/// Converts a collection of network history samples into graph points.
func graphPoints(from netSamples: [NetworkSample]) -> [GraphPoint] {
    return netSamples.enumerated().map { index, sample in
        GraphPoint(
            id: index,
            timestamp: sample.historyWallTime,
            value: sample.isAvailable ? sample.receiveBytesPerSecond ?? 0 : nil
        )
    }
}

// MARK: - Thermal aggregate helpers

/// Calculates average and hottest values for valid temperatures in one observation cycle.
func aggregateTemperatureValues(_ values: [Double]) -> (average: Double?, hottest: Double?) {
    guard !values.isEmpty else { return (nil, nil) }
    let average = values.reduce(0, +) / Double(values.count)
    let hottest = values.max()
    return (average, hottest)
}

/// Computes the effective graph maximum, preserving fixed bounds and optional expansion.
func effectiveGraphYMaximum(for series: GraphSeries, timeRange: TimeRange? = nil) -> Double {
    let dataMax = series.samples.filter {
        guard let timeRange else { return true }
        return $0.timestamp >= timeRange.start && $0.timestamp <= timeRange.end
    }.compactMap { $0.value }.max() ?? 0
    if series.yAxisMax > 0 {
        if series.yAxisAllowsExpansion {
            return max(series.yAxisMax, dataMax)
        }
        return series.yAxisMax
    }
    if dataMax <= 0 { return 100 }
    let magnitude = pow(10.0, floor(log10(dataMax)))
    let normalized = dataMax / magnitude
    let headroom = normalized <= 2 ? 0.25 : 0.20
    return ceil((dataMax * (1.0 + headroom)) / magnitude) * magnitude
}

// MARK: - Thermal graph diagnostics

/// Low-overhead diagnostic collector for thermal graph aggregation instrumentation.
///
/// Enabled by setting `MACROSCOPE_THERMAL_GRAPH_DIAGNOSTICS=1` in the process
/// environment. When enabled, collects invocation counts, execution durations,
/// input/output sample counts, and redundant evaluation counts. Emits a summary
/// every 30 seconds via NSLog.
@MainActor
final class ThermalGraphDiagnostics {
    struct Stats {
        var invocationCount: Int = 0
        var accumulatedDurationNanoseconds: UInt64 = 0
        var maxDurationNanoseconds: UInt64 = 0
        var inputSampleCount: Int = 0
        var outputPointCount: Int = 0
        var redundantEvaluationCount: Int = 0
    }

    private var stats = Stats()
    private var lastReportTime: Date = Date()
    private var lastRevision: Int = -1

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["MACROSCOPE_THERMAL_GRAPH_DIAGNOSTICS"] == "1"
    }

    static let shared = ThermalGraphDiagnostics()

    func beginInvoking(atRevision revision: Int) {
        guard Self.isEnabled else { return }
        stats.invocationCount += 1
        // Redundant when the revision is known (>= 0) and matches the
        // previous completed evaluation's revision. Unknown revisions
        // (-1) are never counted as redundant.
        if revision >= 0 && revision == lastRevision {
            stats.redundantEvaluationCount += 1
        }
        lastRevision = revision
    }

    func endInvoking(inputSamples: Int, outputPoints: Int, startTime: UInt64) {
        guard Self.isEnabled else { return }
        let duration = monotonicNowNanoseconds() - startTime
        stats.accumulatedDurationNanoseconds += duration
        stats.maxDurationNanoseconds = max(stats.maxDurationNanoseconds, duration)
        stats.inputSampleCount += inputSamples
        stats.outputPointCount += outputPoints
        maybeEmitSummary()
    }

    private func maybeEmitSummary() {
        let now = Date()
        guard now.timeIntervalSince(lastReportTime) >= 30 else { return }
        lastReportTime = now
        guard stats.invocationCount > 0 else { return }
        let avgUs = Double(stats.accumulatedDurationNanoseconds) / Double(stats.invocationCount) / 1000.0
        let maxUs = Double(stats.maxDurationNanoseconds) / 1000.0
        let totMs = Double(stats.accumulatedDurationNanoseconds) / 1_000_000.0
        NSLog(
            "THERMAL_GRAPH_DIAGNOSTIC time=\(now.timeIntervalSince1970)"
            + " inv=\(stats.invocationCount)"
            + " tot=\(String(format: "%.2f", totMs))ms"
            + " max=\(String(format: "%.2f", maxUs))us"
            + " avg=\(String(format: "%.2f", avgUs))us"
            + " in=\(stats.inputSampleCount)"
            + " out=\(stats.outputPointCount)"
            + " red=\(stats.redundantEvaluationCount)"
        )
        stats = Stats()
    }
}

/// Builds average and hottest PMU die-temperature series from existing temperature and thermal history.
@MainActor
func thermalGraphSeries(
    history: HistoryQueryProtocol,
    timeRange: TimeRange
) -> [GraphSeries] {
    let diagnosticStartTime = ThermalGraphDiagnostics.isEnabled ? monotonicNowNanoseconds() : UInt64(0)
    let stateSamples = [history.queryThermalState(atOrBefore: timeRange.start)].compactMap { $0 }
        + history.queryThermal(timeRange: timeRange)
    let sensorNames = history.temperatureSensorNames
    var observations: [Date: [Double]] = [:]

    for sensorName in sensorNames {
        let samples = history.queryTemperature(sensorName: sensorName, timeRange: timeRange)
        for sample in samples {
            if observations[sample.historyWallTime] == nil {
                observations[sample.historyWallTime] = []
            }
            if sample.isAvailable, let celsius = sample.celsius {
                observations[sample.historyWallTime, default: []].append(celsius)
            }
        }
    }

    var averagePoints: [GraphPoint] = []
    var hottestPoints: [GraphPoint] = []
    let timestamps = observations.keys.sorted()

    for (index, timestamp) in timestamps.enumerated() {
        let values = observations[timestamp] ?? []
        let state = thermalStateAt(timestamp: timestamp, stateSamples: stateSamples)
        if values.isEmpty {
            averagePoints.append(GraphPoint(id: index, timestamp: timestamp, value: nil, graphState: state))
            hottestPoints.append(GraphPoint(id: index, timestamp: timestamp, value: nil, graphState: state))
        } else {
            let aggregates = aggregateTemperatureValues(values)
            let average = aggregates.average
            let hottest = aggregates.hottest
            averagePoints.append(GraphPoint(id: index, timestamp: timestamp, value: average, graphState: state))
            hottestPoints.append(GraphPoint(id: index, timestamp: timestamp, value: hottest, graphState: state))
        }
    }

    let average = GraphSeries(
        id: "thermal-average",
        displayName: "Average",
        samples: averagePoints,
        unit: "°C",
        yAxisMin: 0,
        yAxisMax: 100,
        color: GraphStateColorPalette.color(for: .unknown),
        colorStrategy: .temperature,
        lineStyle: .solid,
        yAxisAllowsExpansion: true
    )
    let hottest = GraphSeries(
        id: "thermal-hottest",
        displayName: "Hottest",
        samples: hottestPoints,
        unit: "°C",
        yAxisMin: 0,
        yAxisMax: 100,
        color: GraphStateColorPalette.color(for: .unknown),
        colorStrategy: .temperature,
        lineStyle: .dashed,
        yAxisAllowsExpansion: true
    )

    if ThermalGraphDiagnostics.isEnabled {
        // inputSamples is an approximation: it counts state samples and
        // sensor names, not the total individual temperature samples.
        let inputSamples = stateSamples.count + sensorNames.count
        let outputPoints = averagePoints.count + hottestPoints.count
        ThermalGraphDiagnostics.shared.endInvoking(
            inputSamples: inputSamples,
            outputPoints: outputPoints,
            startTime: diagnosticStartTime
        )
    }

    return [average, hottest]
}

/// Associates the most recent state observed at or before a temperature timestamp.
func thermalStateAt(timestamp: Date, stateSamples: [ThermalSample]) -> GraphState {
    guard !stateSamples.isEmpty else { return .unknown }
    let sorted = stateSamples.sorted { $0.historyWallTime < $1.historyWallTime }
    var result: GraphState = .unknown
    for sample in sorted {
        guard sample.historyWallTime <= timestamp else { break }
        guard sample.isAvailable else { continue }
        switch sample.state {
        case .nominal: result = .nominal
        case .fair: result = .fair
        case .serious: result = .serious
        case .critical: result = .critical
        @unknown default: result = .unknown
        }
    }
    return result
}