import Charts
import Foundation
import SwiftUI

// MARK: - Presentation mode

/// Adaptive presentation density for the historical graph.
///
/// Selected from the available rendering height so that axis labels,
/// gridlines, and legends remain readable at every card size.
enum GraphPresentationMode: Comparable {
    /// Full axes, labels, legend — sufficient height for detail.
    case expanded
    /// Fewer axis ticks, no legend — moderate height.
    case compact
    /// Sparkline only, no axes or legend — minimal height.
    case minimal

    static func from(height: CGFloat) -> GraphPresentationMode {
        if height >= 120 { return .expanded }
        if height >= 60 { return .compact }
        return .minimal
    }
}

// MARK: - Rendering mode

/// How historical samples are transformed before rendering.
enum GraphRenderingMode: String, CaseIterable, Sendable {
    /// Group samples into time buckets and render means.
    case averaged
    /// Render original samples with no smoothing.
    case highResolution
}

// MARK: - Default graph window

/// Default graph window: last 5 minutes of history.
internal let defaultGraphWindow: TimeInterval = HistoryConfig().durationSeconds
/// Forty buckets per five-minute window at the standard 80-point graph height.
/// This fixed resolution does not change when the view is resized.
internal let graphBucketInterval: TimeInterval = 7.5

/// A contiguous run of available data points within a single series.
struct ChartSegment: Identifiable {
    let id: String
    let seriesId: String
    let points: [ChartSegmentPoint]
    let color: Color
    let lineStyle: GraphLineStyle
}

@MainActor
private enum GraphRuntimeDiagnostics {
    private static var lastReportByGraph: [String: Date] = [:]
    private static var evaluationsByGraph: [String: Int] = [:]

    static func record(
        series: [GraphSeries],
        rendered: [[GraphPoint]],
        segments: [ChartSegment],
        renderingMode: GraphRenderingMode
    ) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1"
            || environment["MACROSCOPE_RUNTIME_DIAGNOSTICS"] == "1" else { return }
        let key = series.map(\.id).joined(separator: ",")
        evaluationsByGraph[key, default: 0] += 1
        let now = Date()
        guard now.timeIntervalSince(lastReportByGraph[key] ?? .distantPast) >= 30 else { return }
        let sampleCount = series.reduce(0) { $0 + $1.samples.count }
        let pointCount = rendered.reduce(0) { $0 + $1.filter { $0.value != nil }.count }
        let markCount = segments.reduce(0) { $0 + $1.points.count }
        let evaluations = evaluationsByGraph[key, default: 0]
        NSLog("GRAPH_DIAGNOSTIC time=\(now.timeIntervalSince1970) graph=\(key) mode=\(renderingMode.rawValue) queried=\(sampleCount) renderedPoints=\(pointCount) segments=\(segments.count) canvasEndpoints=\(markCount) chartMarks=1 evaluations30s=\(evaluations)")
        lastReportByGraph[key] = now
        evaluationsByGraph[key] = 0
    }
}

struct ChartSegmentPoint: Identifiable {
    let id: String
    let timestamp: Date
    let value: Double
}

/// Maps a historical measurement into the existing Charts plot rectangle.
func graphPlotPoint(_ point: ChartSegmentPoint, timeRange: TimeRange,
                    yRange: ClosedRange<Double>, size: CGSize) -> CGPoint {
    let x = point.timestamp.timeIntervalSince(timeRange.start)
        / timeRange.end.timeIntervalSince(timeRange.start) * size.width
    let y = (yRange.upperBound - point.value) / (yRange.upperBound - yRange.lowerBound) * size.height
    return CGPoint(x: x, y: y)
}

func graphAxisDate(at fraction: Double, timeRange: TimeRange) -> Date {
    timeRange.start.addingTimeInterval(timeRange.end.timeIntervalSince(timeRange.start) * fraction)
}

// MARK: - Historical graph

/// Reusable SwiftUI chart that renders one or more historical data series.
///
/// ## Architecture
///
/// The graph is a pure View — it owns no state of its own. Data is
/// supplied externally as an array of GraphSeries. The caller is
/// responsible for populating the series from the HistoryQueryProtocol
/// at render time so that the chart always reflects the latest history.
///
/// ## Missing-data handling
///
/// Unavailable samples break line segments rather than becoming zeros.
/// Charts supplies the axes; Canvas draws the bounded line segments.
///
/// ## Responsive presentation
///
/// The graph adapts its visual density to the available height:
/// - expanded (>= 120 pt): full axes, labels, legend
/// - compact (>= 60 pt): fewer ticks, no legend
/// - minimal (< 60 pt): sparkline only, no axes or legend
struct HistoricalGraph: View {
    /// Data series to render. May be empty.
    let series: [GraphSeries]
    /// Time window displayed on the X axis.
    let timeRange: TimeRange
    /// Preferred rendering height in points.
    let height: CGFloat
    /// Rendering mode: averaged or high-resolution.
    let renderingMode: GraphRenderingMode
    @Environment(\.cardPresentation) private var cardPresentation
    private let presentationMode: GraphPresentationMode

    init(series: [GraphSeries], timeRange: TimeRange, height: CGFloat, renderingMode: GraphRenderingMode = .averaged) {
        self.series = series
        self.timeRange = timeRange
        self.height = height
        self.renderingMode = renderingMode
        self.presentationMode = .from(height: height)
    }

    func renderSamples(_ s: GraphSeries) -> [GraphPoint] {
        switch renderingMode {
        case .averaged:
            return averageSeries(s)
        case .highResolution:
            return highResSeries(s)
        }
    }

    private func averageSeries(_ s: GraphSeries) -> [GraphPoint] {
        let samples = s.samples.sorted { $0.timestamp < $1.timestamp }
        guard let first = samples.first else { return [] }
        let firstBucket = floor(first.timestamp.timeIntervalSince1970 / graphBucketInterval)
        if samples.count <= 3,
           samples.allSatisfy({ floor($0.timestamp.timeIntervalSince1970 / graphBucketInterval) == firstBucket }),
           timeRange.end.timeIntervalSince1970 < (firstBucket + 1) * graphBucketInterval {
            return samples.map { sample in
                GraphPoint(id: sample.id, timestamp: sample.timestamp, value: sample.value,
                           graphState: sample.graphState,
                           chartIdentity: "sample-\(sample.timestamp.timeIntervalSinceReferenceDate.bitPattern)")
            }
        }

        var rendered: [GraphPoint] = []
        var bucket: Int?
        var firstInRun: GraphPoint?
        var lastInRun: GraphPoint?
        var sum = 0.0
        var count = 0

        func flush() {
            guard let bucket, let firstInRun, let lastInRun, count > 0 else { return }
            let identity = "bucket-\(bucket)-\(firstInRun.timestamp.timeIntervalSinceReferenceDate.bitPattern)"
            let pointID = Int(bitPattern: UInt(firstInRun.timestamp.timeIntervalSinceReferenceDate.bitPattern))
            rendered.append(GraphPoint(id: pointID, timestamp: lastInRun.timestamp,
                                       value: sum / Double(count), graphState: lastInRun.graphState,
                                       chartIdentity: identity))
            selfReset()
        }
        func selfReset() {
            firstInRun = nil
            lastInRun = nil
            sum = 0
            count = 0
        }

        for sample in samples {
            let sampleBucket = Int(floor(sample.timestamp.timeIntervalSince1970 / graphBucketInterval))
            guard let value = sample.value else {
                flush()
                rendered.append(sample)
                bucket = nil
                continue
            }
            let changesColor: Bool
            switch s.colorStrategy {
            case .temperature:
                changesColor = firstInRun != nil &&
                    PerformanceThresholds.default.temperature(lastInRun?.value) != PerformanceThresholds.default.temperature(sample.value)
            case .stateDerived:
                changesColor = firstInRun != nil && lastInRun?.graphState != sample.graphState
            case .series:
                changesColor = false
            }
            if bucket != sampleBucket || changesColor {
                flush()
                bucket = sampleBucket
            }
            if firstInRun == nil { firstInRun = sample }
            lastInRun = sample
            sum += value
            count += 1
        }
        flush()
        return rendered
    }

    private func highResSeries(_ s: GraphSeries) -> [GraphPoint] {
        return s.samples
    }

    var body: some View {
        if !series.isEmpty {
            VStack(spacing: 2) {
                Chart {
                    RuleMark(x: .value("Time", 0.0))
                        .opacity(0)
                }
                .chartPlotStyle { plot in
                    plot.overlay {
                        Canvas { context, size in
                            let yRange = computedYRange
                            let xDuration = timeRange.end.timeIntervalSince(timeRange.start)
                            let ySpan = yRange.upperBound - yRange.lowerBound
                            if xDuration > 0 && ySpan > 0 {
                                var previousSeries = ""
                                var previousPoint: ChartSegmentPoint?
                                var dashDistance: CGFloat = 0
                                for segment in chartSegments {
                                    guard let first = segment.points.first,
                                          let last = segment.points.last else { continue }
                                    let start = graphPlotPoint(first, timeRange: timeRange, yRange: yRange, size: size)
                                    let end = graphPlotPoint(last, timeRange: timeRange, yRange: yRange, size: size)
                                    if previousSeries != segment.seriesId
                                        || previousPoint?.timestamp != first.timestamp
                                        || previousPoint?.value != first.value {
                                        dashDistance = 0
                                    }
                                    var path = Path()
                                    path.move(to: start)
                                    path.addLine(to: end)
                                    context.stroke(path, with: .color(segment.color),
                                                   style: segment.lineStyle == .dashed
                                                       ? StrokeStyle(lineWidth: 2, dash: [5, 3], dashPhase: dashDistance)
                                                       : StrokeStyle(lineWidth: 2))
                                    dashDistance = (dashDistance + hypot(end.x - start.x, end.y - start.y))
                                        .truncatingRemainder(dividingBy: 8)
                                    previousSeries = segment.seriesId
                                    previousPoint = last
                                }
                            }
                        }
                        .clipped()
                        .allowsHitTesting(false)
                    }
                }
                // A moving Charts date domain causes AttributeGraph growth; Canvas and labels retain real timestamps.
                .chartXScale(domain: 0.0...1.0, type: .linear)
                #if DEBUG
                .onAppear {
                    if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
                        NSLog("GRAPH_XSCALE timeRange=[\(timeRange.start.timeIntervalSince1970), \(timeRange.end.timeIntervalSince1970)] duration=\(timeRange.end.timeIntervalSince(timeRange.start))s")
                    }
                }
                #endif
                .chartYScale(domain: computedYRange)
                .chartXAxis {
                    AxisMarks(values: [0.25, 0.75]) { value in
                        if let fraction = value.as(Double.self) {
                            let date = graphAxisDate(at: fraction, timeRange: timeRange)
                            AxisGridLine()
                            if cardPresentation == .expanded {
                                AxisValueLabel {
                                    Text(date, format: .dateTime.hour().minute())
                                }
                            } else if presentationMode != .minimal {
                                AxisValueLabel {
                                    Text(date, format: .dateTime.minute())
                                }
                            }
                        } else {
                            AxisGridLine()
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic) { value in
                        AxisGridLine()
                        if let numericValue = value.as(Double.self), presentationMode != .minimal {
                            AxisValueLabel(anchor: .trailing) {
                                let unit = series.first?.unit ?? "%"
                                Text(formatYAxisLabel(numericValue, unit: unit))
                                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .frame(height: height)
                .padding(.horizontal, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Historical graph")
                .accessibilityValue(series.map { item in
                    if let value = item.samples.last(where: { $0.value != nil })?.value {
                        return "\(item.displayName): \(String(format: "%.1f", value)) \(item.unit)"
                    }
                    return "\(item.displayName): unavailable"
                }.joined(separator: ", "))

                if presentationMode != .minimal && series.contains(where: {
                    switch $0.colorStrategy {
                    case .stateDerived, .temperature: return true
                    case .series: return false
                    }
                }) {
                    thermalLegend
                } else if series.count > 1 {
                    HStack(spacing: 10) {
                        ForEach(series) { item in
                            HStack(spacing: 3) {
                                Circle().fill(item.color).frame(width: 6, height: 6)
                                Text(item.displayName)
                                    .font(.system(size: 9, design: .monospaced))
                            }
                        }
                    }
                    .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - Private

    private var thermalLegend: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                Text("Average  —")
                    .font(.system(size: 8, weight: .regular, design: .monospaced))
                Text("Hottest  - -")
                    .font(.system(size: 8, weight: .regular, design: .monospaced))
            }
            HStack(spacing: 6) {
                statusLegendItem("Normal", status: .normal)
                statusLegendItem("Warning", status: .warning)
                statusLegendItem("Elevated", status: .elevated)
                statusLegendItem("Critical", status: .critical)
                statusLegendItem("Unknown", status: .unknown)
            }
        }
        .foregroundColor(.secondary)
    }

    private func statusLegendItem(_ label: String, status: PerformanceStatus) -> some View {
        HStack(spacing: 2) {
            Circle()
                .fill(status.color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 8, weight: .regular, design: .monospaced))
        }
    }

    /// Contiguous two-point segments of available data for line rendering.
    private var chartSegments: [ChartSegment] {
        var result: [ChartSegment] = []
        var rendered: [[GraphPoint]] = []
        for s in series {
            let points = renderSamples(s)
            rendered.append(points)
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
                let available = points.filter { $0.value != nil }.count
                NSLog("GRAPH_RENDER series=\(s.id) samples=\(points.count) available=\(available) firstTs=\(points.first?.timestamp.timeIntervalSince1970 ?? -1) lastTs=\(points.last?.timestamp.timeIntervalSince1970 ?? -1)")
            }
            #endif
            result.append(contentsOf: buildSegments(
                for: s,
                rendered: points,
                renderingMode: renderingMode
            ))
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
            let totalPoints = rendered.reduce(0) { $0 + $1.filter { $0.value != nil }.count }
            let totalSegments = result.reduce(0) { $0 + $1.points.count }
            let logLine = "GRAPH_DIAG_THERMAL seriesCount=\(series.count) timeRange=[\(timeRange.start.timeIntervalSince1970), \(timeRange.end.timeIntervalSince1970)] totalAvailablePoints=\(totalPoints) totalSegmentPoints=\(totalSegments)"
            NSLog(logLine)
            if let fh = fopen("/tmp/macroscope-graph-diag.log", "a") {
                let msg = logLine + "\n"
                fwrite(msg, 1, msg.count, fh)
                fclose(fh)
            }
            if let firstSeries = series.first, let firstPoint = firstSeries.samples.first {
                let line = "  firstSample: ts=\(firstPoint.timestamp.timeIntervalSince1970) val=\(firstPoint.value ?? -999) state=\(String(describing: firstPoint.graphState))"
                NSLog(line)
                if let fh = fopen("/tmp/macroscope-graph-diag.log", "a") {
                    let msg = line + "\n"
                    fwrite(msg, 1, msg.count, fh)
                    fclose(fh)
                }
            }
            if let lastSeries = series.last, let lastPoint = lastSeries.samples.last {
                let line = "  lastSample: ts=\(lastPoint.timestamp.timeIntervalSince1970) val=\(lastPoint.value ?? -999) state=\(String(describing: lastPoint.graphState))"
                NSLog(line)
                if let fh = fopen("/tmp/macroscope-graph-diag.log", "a") {
                    let msg = line + "\n"
                    fwrite(msg, 1, msg.count, fh)
                    fclose(fh)
                }
            }
        }
        #endif
        GraphRuntimeDiagnostics.record(
            series: series,
            rendered: rendered,
            segments: result,
            renderingMode: renderingMode
        )
        return result
    }

    /// Splits a single series into contiguous runs of available values.
    func buildSegments(
        for s: GraphSeries,
        rendered: [GraphPoint],
        renderingMode: GraphRenderingMode = .averaged
    ) -> [ChartSegment] {
        var segments: [ChartSegment] = []
        guard rendered.count >= 2 else { return [] }
        for index in 1..<rendered.count {
            let previous = rendered[index - 1]
            let current = rendered[index]
            guard let previousValue = previous.value, let currentValue = current.value else { continue }
            let previousIdentity = chartPointIdentity(previous, renderingMode: renderingMode)
            let currentIdentity = chartPointIdentity(current, renderingMode: renderingMode)
            let segmentID = "\(s.id)-\(previousIdentity)-\(currentIdentity)"
            let segmentColor: Color
            switch s.colorStrategy {
            case .series:
                segmentColor = s.color
            case .stateDerived:
                segmentColor = GraphStateColorPalette.color(for: previous.graphState ?? .unknown)
            case .temperature:
                segmentColor = PerformanceThresholds.default.temperature(previous.value).color
            }
            segments.append(ChartSegment(
                id: segmentID,
                seriesId: s.id,
                points: [
                    ChartSegmentPoint(id: "\(segmentID)-start", timestamp: previous.timestamp, value: previousValue),
                    ChartSegmentPoint(id: "\(segmentID)-end", timestamp: current.timestamp, value: currentValue),
                ],
                color: segmentColor,
                lineStyle: s.lineStyle
            ))
        }
        return segments
    }

    private func chartPointIdentity(_ point: GraphPoint, renderingMode: GraphRenderingMode) -> String {
        switch renderingMode {
        case .averaged:
            return point.chartIdentity ?? "bucket-\(point.id)"
        case .highResolution:
            return "timestamp-\(point.timestamp.timeIntervalSinceReferenceDate.bitPattern)"
        }
    }

    /// Computes the combined Y-axis range from all series.
    ///
    /// For each series, if `yAxisMax` is zero (the sentinel for "compute from data"),
    /// the actual maximum value in the sample set is used. This allows throughput
    /// metrics (Disk, Network) to auto-scale based on their measured values while
    /// percentage metrics (CPU, GPU) retain their fixed 0–100% range.
    private var computedYRange: ClosedRange<Double> {
        guard !series.isEmpty else { return 0...100 }
        let allMins = series.map { $0.yAxisMin }
        let allMaxs = series.map { seriesMax(for: $0) }
        return (allMins.min() ?? 0)...(allMaxs.max() ?? 100)
    }

    /// Returns the effective maximum for a series, using its configured max
    /// unless that max is zero (indicating dynamic computation is preferred).
    private func seriesMax(for series: GraphSeries) -> Double {
        effectiveGraphYMaximum(for: series, timeRange: timeRange)
    }

    /// Formats a Y-axis tick value using the provided unit.
    ///
    /// For percentage units ("%"), displays with one decimal place.
    /// For byte-rate units ("B/s"), uses SI-formatted labels (B/s, KB/s, MB/s, GB/s).
    private func formatYAxisLabel(_ value: Double, unit: String) -> String {
        switch unit {
        case "%":
            return String(format: "%.0f%%", value)
        case "B/s":
            let absVal = abs(value)
            if absVal >= 1_000_000_000.0 {
                return String(format: "%.1f GB/s", value / 1_000_000_000.0)
            } else if absVal >= 1_000_000.0 {
                return String(format: "%.1f MB/s", value / 1_000_000.0)
            } else if absVal >= 1_000.0 {
                return String(format: "%.1f KB/s", value / 1_000.0)
            } else {
                return String(format: "%.0f B/s", value)
            }
        default:
            if unit == "°C" {
                return String(format: "%.0f°C", value)
            }
            return String(format: "%.1f", value)
        }
    }
}

// MARK: - Toggleable graph wrapper

/// Keeps independent graph selections alive when cards reflow or hide graphs.
@MainActor
final class GraphModeStore: ObservableObject {
    @Published private var modes: [String: GraphRenderingMode] = [:]
    private let settings: SettingsStore

    init(settings: SettingsStore = .shared) {
        self.settings = settings
        var loaded: [String: GraphRenderingMode] = [:]
        for (tile, rawValue) in settings.graphModes() {
            if let mode = GraphRenderingMode(rawValue: rawValue) {
                loaded[tile] = mode
            }
        }
        self.modes = loaded
    }

    func mode(for tile: String) -> GraphRenderingMode {
        modes[tile] ?? .averaged
    }

    func toggle(for tile: String) {
        let newMode: GraphRenderingMode = mode(for: tile) == .averaged ? .highResolution : .averaged
        modes[tile] = newMode
        settings.setGraphMode(newMode.rawValue, forTile: tile)
    }
}

/// A small button that toggles a tile's rendering mode and shows the current mode.
///
/// Selections belong to the dashboard (GraphModeStore) rather than the
/// transient graph view, so the choice survives card reflow and re-creation.
struct GraphModeToggle: View {
    let tileId: String

    @EnvironmentObject private var modes: GraphModeStore

    var body: some View {
        Button(action: {
            modes.toggle(for: tileId)
        }) {
            Text(modes.mode(for: tileId) == .averaged ? "Avg" : "HiRes")
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
    }
}

/// A graph view that renders a per-tile rendering mode.
///
/// Wraps `HistoricalGraph`; the Avg/HiRes selection lives in the card header
/// (GraphModeToggle) so the graph itself owns no controls. Selections belong
/// to the dashboard, rather than the transient graph view.
struct GraphToggleableGraph: View {
    let series: [GraphSeries]
    let timeRange: TimeRange
    let height: CGFloat
    let tileId: String

    @EnvironmentObject private var modes: GraphModeStore
    var body: some View {
        HistoricalGraph(
            series: series,
            timeRange: timeRange,
            height: height,
            renderingMode: modes.mode(for: tileId)
        )
    }
}
