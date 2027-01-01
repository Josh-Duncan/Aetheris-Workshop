import SwiftUI

/// Non-thermal colors can be overridden together through the view environment.
struct MetricPalette {
    var cpu = Color(red: 153 / 255, green: 198 / 255, blue: 203 / 255)
    var memory = Color(red: 161 / 255, green: 180 / 255, blue: 215 / 255)
    var gpu = Color(red: 216 / 255, green: 165 / 255, blue: 185 / 255)
    var disk = Color(red: 194 / 255, green: 176 / 255, blue: 212 / 255)
    var network = Color(red: 174 / 255, green: 181 / 255, blue: 211 / 255)
    var cpuGraph: Color { cpu }
    var memoryGraph: Color { memory }
    var gpuGraph: Color { gpu }
    var incoming = Color(red: 153 / 255, green: 198 / 255, blue: 203 / 255)
    var outgoing = Color(red: 182 / 255, green: 168 / 255, blue: 203 / 255)
    var gpuTiler = Color(red: 182 / 255, green: 168 / 255, blue: 203 / 255)

    static let `default` = MetricPalette()
}

private struct MetricPaletteKey: EnvironmentKey {
    static let defaultValue = MetricPalette.default
}

extension EnvironmentValues {
    var metricPalette: MetricPalette {
        get { self[MetricPaletteKey.self] }
        set { self[MetricPaletteKey.self] = newValue }
    }
}

/// Shared horizontal card requirements, measured using the displayed fonts.
enum MetricCardLayout {
    static let horizontalPadding: CGFloat = 16
    static let spacing: CGFloat = 20
    static let compactGraphWidth: CGFloat = 360
    static let expandedGraphWidth: CGFloat = 440

    static let minimumWidth: CGFloat = {
        let titleFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        let valueFont = NSFont.monospacedSystemFont(ofSize: 28, weight: .bold)
        let unitFont = NSFont.monospacedSystemFont(ofSize: 26, weight: .regular)
        let title = ("PMU tdie14" as NSString).size(withAttributes: [.font: titleFont]).width + 1
        let value = ("100.0" as NSString).size(withAttributes: [.font: valueFont]).width
        let unit = ("°C" as NSString).size(withAttributes: [.font: unitFont]).width
        return ceil(max(title, value + 2 + unit) + 2 * horizontalPadding)
    }()

    static func columns(availableWidth: CGFloat, maximum: Int) -> Int {
        max(1, min(maximum, Int((max(0, availableWidth) + spacing) / (minimumWidth + spacing))))
    }

    static func presentation(width: CGFloat) -> CardPresentation {
        if width >= expandedGraphWidth { return .expanded }
        if width >= compactGraphWidth { return .compact }
        return .minimal
    }

    static func canFitGraphs(availableWidth: CGFloat, columns: Int) -> Bool {
        availableWidth >= CGFloat(columns) * compactGraphWidth + CGFloat(columns - 1) * spacing
    }
}

enum CardPresentation {
    case minimal, compact, expanded
}

private struct CardPresentationKey: EnvironmentKey {
    static let defaultValue: CardPresentation = .expanded
}

extension EnvironmentValues {
    var cardPresentation: CardPresentation {
        get { self[CardPresentationKey.self] }
        set { self[CardPresentationKey.self] = newValue }
    }
}

func graphDiagnosticEnabled(_ name: String) -> Bool {
    #if DEBUG
    return ProcessInfo.processInfo.environment[name] != "0"
    #else
    return true
    #endif
}

/// Returns true when all historical graph rendering is suppressed via
/// the MACROSCOPE_GRAPHS_DISABLED environment variable.
/// Used by Gate 7C CPU-isolation experiments.
private func graphsDisabled() -> Bool {
    return ProcessInfo.processInfo.environment["MACROSCOPE_GRAPHS_DISABLED"] == "1"
}

/// The availability state of a metric card.
enum MetricState: Sendable {
    /// A valid current value is available.
    case active
    /// No value is available yet (e.g. first sample not yet computed).
    case unavailable
}

/// Configuration for a LiveMetricCard.
///
/// The card is a reusable, geometry-aware SwiftUI component that presents a
/// single metric value with a title, unit, and optional secondary detail.
struct LiveMetricCardConfiguration {
    let title: String
    let value: String
    let unit: String
    let accentColor: Color
    let borderColor: Color
    let state: MetricState
    let secondaryDetail: String?
    let secondaryDetails: [MetricSecondaryDetail]
    let futureContent: (() -> AnyView)?
    /// Identifies the tile whose Avg/HiRes rendering mode the header control
    /// toggles. Nil when the card has no graph (no mode control to show).
    let graphTileId: String?



    init(
        title: String,
        value: String,
        unit: String,
        accentColor: Color = .blue,
        borderColor: Color = .gray,
        state: MetricState = .active,
        secondaryDetail: String? = nil,
        secondaryDetails: [MetricSecondaryDetail] = [],
        futureContent: (() -> AnyView)? = nil,
        graphTileId: String? = nil
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.accentColor = accentColor
        self.borderColor = borderColor
        self.state = state
        self.secondaryDetail = secondaryDetail ?? (secondaryDetails.isEmpty ? nil : secondaryDetails.map(\.text).joined(separator: "\n"))
        self.secondaryDetails = secondaryDetails
        self.futureContent = futureContent
        self.graphTileId = graphTileId
    }
}

struct MetricSecondaryDetail {
    let text: String
    let color: Color
}

/// A reusable, dynamically resizing metric-card component.
///
/// Key layout properties:
/// - Monospaced digits ensure stable numeric alignment across digit transitions.
/// - No fixed dimensions; the card uses flexible layouts.
/// - State-aware: switches between real value and "N/A" without footprint change.
struct LiveMetricCard: View {
    let config: LiveMetricCardConfiguration
    @State private var cardWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 4) {
            titleView
            valueRow
                .padding(.top, 10)
            if !config.secondaryDetails.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(config.secondaryDetails.enumerated()), id: \.offset) { _, detail in
                        Text(detail.text)
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundColor(detail.color)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, 8)
            } else if let detail = config.secondaryDetail {
                Text(detail)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }
            if MetricCardLayout.presentation(width: cardWidth) != .minimal,
               let content = config.futureContent {
                content()
                    .environment(\.cardPresentation, MetricCardLayout.presentation(width: cardWidth))
                    .padding(.top, 10)
            }
            // Section spacing above is fixed, so any extra row height is
            // absorbed here at the bottom. Every card therefore shows the
            // title, value, detail, and graph at identical offsets.
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MetricCardLayout.horizontalPadding)
        .padding(.vertical, 12)
        .frame(minWidth: MetricCardLayout.minimumWidth, maxWidth: .infinity,
               maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.6))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(config.borderColor.opacity(0.7), lineWidth: 1)
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
    }

    private var titleView: some View {
        HStack(spacing: 4) {
            Text(config.title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .tracking(0.08)
            Spacer(minLength: 4)
            if let tileId = config.graphTileId {
                GraphModeToggle(tileId: tileId)
            }
        }
    }

    private var valueRow: some View {
        HStack(spacing: 2) {
            Text(config.value)
                .font(.system(size: 28, weight: .bold, design: .monospaced))
                .foregroundColor(
                    config.state == .unavailable ? .gray : config.accentColor
                )
                .fixedSize(horizontal: false, vertical: true)
            if config.state == .active {
                Text(config.unit)
                    .font(.system(size: 26, weight: .regular, design: .monospaced))
                    .foregroundColor(config.accentColor)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

private struct GraphPresentationContent: View {
    @ObservedObject var snapshot: GraphPresentationSnapshot
    let historyDuration: TimeInterval
    let tileId: String

    var body: some View {
        GraphToggleableGraph(
            series: snapshot.series,
            timeRange: .last(historyDuration),
            height: 80,
            tileId: tileId
        )
    }
}

// MARK: - Convenience factories

extension LiveMetricCard {
    /// Compatibility factory for callers that do not yet supply history.
    static func memory(_ model: MemoryModel) -> LiveMetricCard {
        return memory(model, history: HistoryIngestor())
    }

    /// Creates a CPU metric card bound to a CPUModel and HistoryQueryProtocol.
    ///
    /// The card displays the current CPU utilization prominently and,
    /// when a valid reading is available, appends a historical trend
    /// graph (last 5 minutes) below the numeric value. The graph queries
    /// the provided history at render time — no additional polling timer
    /// is introduced.
    ///
    /// - Parameters:
    ///   - model: The live CPU model providing the current value.
    ///   - history: The history query interface providing sample data.
    ///   - graphSeries: Pre-computed graph series; when non-nil, history is not queried.
    static func cpu(_ model: CPUModel, history: HistoryQueryProtocol, palette: MetricPalette = .default,
                    readingOverride: CPUReading? = nil, graphSeries: [GraphSeries]? = nil,
                    graphSnapshot: GraphPresentationSnapshot? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let value: String
        if isAvailable, let util = reading.utilization {
            value = String(format: "%.1f", util)
        } else {
            value = "N/A"
        }

        let futureContent: (() -> AnyView)?
        if isAvailable && !graphsDisabled() {
            if let graphSnapshot {
                futureContent = {
                    AnyView(GraphPresentationContent(
                        snapshot: graphSnapshot,
                        historyDuration: history.historyDuration,
                        tileId: "cpu"
                    ))
                }
            } else {
                let series = graphSeries ?? {
                    let samples = history.queryCPU(timeRange: .graphHistory(duration: history.historyDuration))
                    return [GraphSeries(
                        id: "cpu", displayName: "CPU", samples: graphPoints(from: samples),
                        unit: "%", yAxisMin: 0, yAxisMax: 100, color: palette.cpuGraph
                    )]
                }()
                futureContent = {
                    AnyView(GraphToggleableGraph(
                        series: series,
                        timeRange: .last(history.historyDuration),
                        height: 80,
                        tileId: "cpu"
                    ))
                }
            }
        } else {
            futureContent = nil
        }

        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU",
                value: value,
                unit: "%",
                accentColor: palette.cpu,
                borderColor: PerformanceThresholds.default.utilization(reading.utilization, capacity: 100, available: isAvailable).color,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: "aggregate host",
                futureContent: futureContent,
                graphTileId: "cpu"
            )
        )
    }

    /// Creates a Memory metric card bound to a MemoryModel.
    ///
    /// Primary value: utilization percentage.
    /// Secondary detail: used / total in decimal GB (SI units, 1 GB = 10^9 bytes).
    static func memory(_ model: MemoryModel, history: HistoryQueryProtocol, palette: MetricPalette = .default,
                       readingOverride: MemoryReading? = nil, graphSeries: [GraphSeries]? = nil,
                       graphSnapshot: GraphPresentationSnapshot? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let value: String
        let secondaryDetail: String?
        if isAvailable,
           let util = reading.utilizationPercent,
           let used = reading.usedBytes,
           let total = reading.totalBytes {
            value = String(format: "%.1f", util)
            let usedGB = Double(used) / 1_000_000_000.0
            let totalGB = Double(total) / 1_000_000_000.0
            secondaryDetail = String(format: "%.1f GB / %.1f GB", usedGB, totalGB)
        } else {
            value = "N/A"
            secondaryDetail = nil
        }
        let futureContent: (() -> AnyView)?
        if isAvailable && !graphsDisabled() && graphDiagnosticEnabled("MACROSCOPE_GRAPH_MEMORY") {
            if let graphSnapshot {
                futureContent = {
                    AnyView(GraphPresentationContent(
                        snapshot: graphSnapshot,
                        historyDuration: history.historyDuration,
                        tileId: "memory"
                    ))
                }
            } else {
                let series = graphSeries ?? [GraphSeries(
                    id: "memory", displayName: "Memory", samples: graphPoints(from: history.queryMemory(
                        timeRange: .graphHistory(duration: history.historyDuration)
                    )),
                    unit: "%", yAxisMin: 0, yAxisMax: 100, color: palette.memoryGraph
                )]
                futureContent = {
                    AnyView(GraphToggleableGraph(
                        series: series,
                        timeRange: .last(history.historyDuration),
                        height: 80,
                        tileId: "memory"
                    ))
                }
            }
        } else {
            futureContent = nil
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory",
                value: value,
                unit: "%",
                accentColor: palette.memory,
                borderColor: PerformanceThresholds.default.utilization(
                    reading.usedBytes.map(Double.init),
                    capacity: reading.totalBytes.map(Double.init),
                    available: isAvailable
                ).color,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: secondaryDetail,
                futureContent: futureContent,
                graphTileId: "memory"
            )
        )
    }

    /// Creates a Thermal metric card bound to a ThermalModel.
    ///
    /// Primary value: the thermal state label (Nominal / Fair / Serious / Critical).
    /// Accent color reflects the severity: green → yellow → orange → red.
    /// Unknown or unavailable states render in gray with "N/A".
    /// Compatibility factory for callers that do not yet supply history.
    static func thermal(_ model: ThermalModel) -> LiveMetricCard {
        return thermal(model, history: HistoryIngestor())
    }

    static func thermal(_ model: ThermalModel, history: HistoryQueryProtocol,
                        readingOverride: ThermalReading? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let value: String
        let accentColor: Color
        if isAvailable {
            let state = reading.state
            value = ThermalProvider.thermalStateLabel(state)
            accentColor = ThermalStateColor.color(for: state)
        } else {
            value = "N/A"
            accentColor = GraphStateColorPalette.color(for: .unknown)
        }
        let futureContent: (() -> AnyView)? = !graphsDisabled() && graphDiagnosticEnabled("MACROSCOPE_GRAPH_THERMAL") ? {
            // Use ThermalGraphView to properly observe history updates instead of
            // capturing history once in a closure. This ensures the graph re-renders
            // whenever new samples arrive.
            return AnyView(ThermalGraphView(
                history: history,
                enableStateColoring: graphDiagnosticEnabled("MACROSCOPE_GRAPH_THERMAL_STATE_COLORING")
            ))
        } : nil
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Thermal",
                value: value,
                unit: "",
                accentColor: accentColor,
                borderColor: accentColor,
                state: isAvailable ? .active : .unavailable,
                futureContent: futureContent,
                graphTileId: "thermal"
            )
        )
    }

    /// Creates a GPU metric card bound to a GPUModel.
    ///
    /// Primary value: Device utilization percentage (the most reliable field).
    /// Secondary detail shows all available utilization fields when present.
    /// The card title includes "Experimental" to indicate the undocumented source.
    static func gpu(_ model: GPUModel, history: HistoryQueryProtocol, palette: MetricPalette = .default,
                    readingOverride: GPUReading? = nil, graphSeries: [GraphSeries]? = nil,
                    graphSnapshot: GraphPresentationSnapshot? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let status = PerformanceThresholds.default.utilization(reading.deviceUtilization, capacity: 100,
                                                               available: isAvailable)
        let value: String
        let secondaryDetail: String?
        if status != .unknown,
            let device = reading.deviceUtilization,
            let renderer = reading.rendererUtilization,
            let tiler = reading.tilerUtilization {
            value = String(format: "%.0f", device)
            secondaryDetail = String(
                format: "Device %.0f%%  Renderer %.0f%%  Tiler %.0f%%",
                device, renderer, tiler
            )
        } else if status != .unknown,
                  let device = reading.deviceUtilization {
            value = String(format: "%.0f", device)
            secondaryDetail = String(format: "Device %.0f%%", device)
        } else {
            value = "N/A"
            secondaryDetail = nil
        }

        let futureContent: (() -> AnyView)?
        if isAvailable && !graphsDisabled() {
            if let graphSnapshot {
                futureContent = {
                    AnyView(GraphPresentationContent(
                        snapshot: graphSnapshot,
                        historyDuration: history.historyDuration,
                        tileId: "gpu"
                    ))
                }
            } else {
                let series = graphSeries ?? gpuGraphSeries(
                    from: history.queryGPU(timeRange: .graphHistory(duration: history.historyDuration)),
                    palette: palette
                )
                futureContent = {
                    AnyView(GraphToggleableGraph(
                        series: series,
                        timeRange: .last(history.historyDuration),
                        height: 80,
                        tileId: "gpu"
                    ))
                }
            }

        } else {
            futureContent = nil
        }

        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental",
                value: value,
                unit: "%",
                accentColor: palette.gpu,
                borderColor: status.color,
                state: status == .unknown ? .unavailable : .active,
                secondaryDetail: secondaryDetail,
                futureContent: futureContent,
                graphTileId: "gpu"
            )
        )
    }

    static func gpuGraphSeries(from samples: [GPUSample], palette: MetricPalette) -> [GraphSeries] {
        let device = GraphSeries(
            id: "gpu-device", displayName: "Device", samples: graphPoints(from: samples),
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: palette.gpuGraph
        )
        let rendererPoints = samples.map { sample in
            GraphPoint(id: Int(sample.historyWallTime.timeIntervalSince1970),
                       timestamp: sample.historyWallTime,
                       value: sample.isAvailable ? sample.rendererUtilization : nil)
        }
        let renderer = GraphSeries(
            id: "gpu-renderer", displayName: "Renderer", samples: rendererPoints,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: palette.cpu
        )
        let tilerPoints = samples.map { sample in
            GraphPoint(id: Int(sample.historyWallTime.timeIntervalSince1970),
                       timestamp: sample.historyWallTime,
                       value: sample.isAvailable ? sample.tilerUtilization : nil)
        }
        let tiler = GraphSeries(
            id: "gpu-tiler", displayName: "Tiler", samples: tilerPoints,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: palette.gpuTiler
        )
        return [device, renderer, tiler]
    }

    /// Creates a disk I/O metric card bound to a DiskModel.
    ///
    /// Primary value: total throughput = Read + Write (decimal SI, auto-scaled).
    /// Secondary detail shows separate Read and Write rates.
    static func disk(_ model: DiskModel, history: HistoryQueryProtocol, palette: MetricPalette = .default,
                     readingOverride: DiskReading? = nil, graphSeries: [GraphSeries]? = nil,
                     graphSnapshot: GraphPresentationSnapshot? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let readRate: String
        let writeRate: String
        if isAvailable {
            readRate = reading.readBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
            writeRate = reading.writeBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
        } else {
            readRate = "N/A"
            writeRate = "N/A"
        }
        let secondaryDetails: [MetricSecondaryDetail]
        if isAvailable {
            secondaryDetails = [
                MetricSecondaryDetail(text: "Read: \(readRate)", color: palette.incoming),
                MetricSecondaryDetail(text: "Write: \(writeRate)", color: palette.outgoing)
            ]
        } else {
            secondaryDetails = []
        }
        // Primary value is total throughput: read + write, calculated from
        // unrounded numeric values and formatted only after the sum.
        let totalValue: String
        if isAvailable,
           let readRateRaw = reading.readBytesPerSecond,
           let writeRateRaw = reading.writeBytesPerSecond {
            totalValue = formatByteRate(readRateRaw + writeRateRaw)
        } else {
            totalValue = "N/A"
        }

        let futureContent: (() -> AnyView)?
        if isAvailable && !graphsDisabled() {
            if let graphSnapshot {
                futureContent = {
                    AnyView(GraphPresentationContent(
                        snapshot: graphSnapshot,
                        historyDuration: history.historyDuration,
                        tileId: "disk"
                    ))
                }
            } else {
                let series = graphSeries ?? diskGraphSeries(
                    from: history.queryDisk(timeRange: .graphHistory(duration: history.historyDuration)),
                    palette: palette
                )
                futureContent = {
                    AnyView(GraphToggleableGraph(
                        series: series,
                        timeRange: .last(history.historyDuration),
                        height: 80,
                        tileId: "disk"
                    ))
                }
            }
        } else {
            futureContent = nil
        }

        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Disk I/O",
                value: totalValue,
                unit: "",
                accentColor: palette.disk,
                state: isAvailable ? .active : .unavailable,
                secondaryDetails: secondaryDetails,
                futureContent: futureContent,
                graphTileId: "disk"
            )
        )
    }

    static func diskGraphSeries(from samples: [DiskSample], palette: MetricPalette) -> [GraphSeries] {
        let readPoints = samples.map { s in
            GraphPoint(id: Int(s.historyWallTime.timeIntervalSince1970), timestamp: s.historyWallTime,
                       value: s.isAvailable ? s.readBytesPerSecond ?? 0 : nil)
        }
        let writePoints = samples.map { s in
            GraphPoint(id: Int(s.historyWallTime.timeIntervalSince1970), timestamp: s.historyWallTime,
                       value: s.isAvailable ? s.writeBytesPerSecond ?? 0 : nil)
        }
        return [
            GraphSeries(id: "disk-read", displayName: "Read", samples: readPoints,
                        unit: "B/s", yAxisMin: 0, yAxisMax: 0, color: palette.incoming),
            GraphSeries(id: "disk-write", displayName: "Write", samples: writePoints,
                        unit: "B/s", yAxisMin: 0, yAxisMax: 0, color: palette.outgoing)
        ]
    }

    /// Creates a network I/O metric card bound to a NetworkModel.
    ///
    /// Primary value: total throughput = Receive + Transmit (decimal SI, auto-scaled).
    /// Secondary detail shows separate Receive and Transmit rates.
    static func network(_ model: NetworkModel, history: HistoryQueryProtocol, palette: MetricPalette = .default,
                        readingOverride: NetworkReading? = nil, graphSeries: [GraphSeries]? = nil,
                        graphSnapshot: GraphPresentationSnapshot? = nil) -> LiveMetricCard {
        let reading = readingOverride ?? model.reading
        let isAvailable = reading.isAvailable
        let receiveRate: String
        let transmitRate: String
        if isAvailable {
            receiveRate = reading.receiveBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
            transmitRate = reading.transmitBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
        } else {
            receiveRate = "N/A"
            transmitRate = "N/A"
        }
        let secondaryDetails: [MetricSecondaryDetail]
        if isAvailable {
            secondaryDetails = [
                MetricSecondaryDetail(text: "Recv: \(receiveRate)", color: palette.incoming),
                MetricSecondaryDetail(text: "Xmit: \(transmitRate)", color: palette.outgoing),
                MetricSecondaryDetail(text: reading.statusSourceLabel, color: .secondary)
            ]
        } else {
            secondaryDetails = []
        }
        // Primary value is total throughput: receive + transmit, calculated from
        // unrounded numeric values and formatted only after the sum.
        let totalValue: String
        if isAvailable,
           let recvRateRaw = reading.receiveBytesPerSecond,
           let txRateRaw = reading.transmitBytesPerSecond {
            totalValue = formatByteRate(recvRateRaw + txRateRaw)
        } else {
            totalValue = "N/A"
        }

        let futureContent: (() -> AnyView)?
        if isAvailable && !graphsDisabled() {
            if let graphSnapshot {
                futureContent = {
                    AnyView(GraphPresentationContent(
                        snapshot: graphSnapshot,
                        historyDuration: history.historyDuration,
                        tileId: "network"
                    ))
                }
            } else {
                let series = graphSeries ?? networkGraphSeries(
                    from: history.queryNetwork(timeRange: .graphHistory(duration: history.historyDuration)),
                    palette: palette
                )
                futureContent = {
                    AnyView(GraphToggleableGraph(
                        series: series,
                        timeRange: .last(history.historyDuration),
                        height: 80,
                        tileId: "network"
                    ))
                }
            }
        } else {
            futureContent = nil
        }

        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Network I/O",
                value: totalValue,
                unit: "",
                accentColor: palette.network,
                borderColor: reading.status.color,
                state: isAvailable ? .active : .unavailable,
                secondaryDetails: secondaryDetails,
                futureContent: futureContent,
                graphTileId: "network"
            )
        )
    }

    static func networkGraphSeries(from samples: [NetworkSample], palette: MetricPalette) -> [GraphSeries] {
        let receivePoints = samples.map { s in
            GraphPoint(id: Int(s.historyWallTime.timeIntervalSince1970), timestamp: s.historyWallTime,
                       value: s.isAvailable ? s.receiveBytesPerSecond ?? 0 : nil)
        }
        let transmitPoints = samples.map { s in
            GraphPoint(id: Int(s.historyWallTime.timeIntervalSince1970), timestamp: s.historyWallTime,
                       value: s.isAvailable ? s.transmitBytesPerSecond ?? 0 : nil)
        }
        return [
            GraphSeries(id: "net-recv", displayName: "Receive", samples: receivePoints,
                        unit: "B/s", yAxisMin: 0, yAxisMax: 0, color: palette.incoming),
            GraphSeries(id: "net-transmit", displayName: "Transmit", samples: transmitPoints,
                        unit: "B/s", yAxisMin: 0, yAxisMax: 0, color: palette.outgoing)
        ]
    }

    /// Creates a die-temperature metric card for a specific sensor.
    ///
    /// Primary value: temperature in degrees Celsius.
    /// Title: the literal sensor name (e.g. "PMU tdie1").
    /// No CPU/GPU labels are assigned — sensor identities are preserved
    /// as discovered. Sensors that are unavailable show "N/A".
    static func temperature(_ model: TemperatureModel, sensorIndex: Int) -> LiveMetricCard {
        let reading: TemperatureSensorReading
        if sensorIndex < model.readings.count {
            reading = model.readings[sensorIndex]
        } else {
            reading = TemperatureSensorReading(
                name: "PMU tdie\(sensorIndex + 1)",
                smcKey: nil, celsius: nil,
                isAvailable: false, timestamp: Date()
            )
        }
        return temperature(reading)
    }

    static func temperature(_ reading: TemperatureSensorReading) -> LiveMetricCard {
        let isAvailable = reading.isAvailable && PerformanceThresholds.default.temperature(reading.celsius) != .unknown
        let color = PerformanceThresholds.default.temperature(reading.celsius, available: isAvailable).color
        let value: String
        if isAvailable, let celsius = reading.celsius {
            value = String(format: "%.1f", celsius)
        } else {
            value = "N/A"
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: reading.name,
                value: value,
                unit: "°C",
                accentColor: color,
                borderColor: color,
                state: isAvailable ? .active : .unavailable
            )
        )
    }
}

// MARK: - Thermal state colors

/// Maps each `ProcessInfo.ThermalState` to a human-readable color.
///
/// The mapping is direct and immediate:
/// - Nominal  → Green
/// - Fair     → Yellow
/// - Serious  → Orange
/// - Critical → Red
/// - Unknown  → Gray
enum ThermalStateColor {
    static func color(for state: ProcessInfo.ThermalState) -> Color {
        switch state {
        case .nominal: return GraphStateColorPalette.color(for: .nominal)
        case .fair: return GraphStateColorPalette.color(for: .fair)
        case .serious: return GraphStateColorPalette.color(for: .serious)
        case .critical: return GraphStateColorPalette.color(for: .critical)
        @unknown default: return GraphStateColorPalette.color(for: .unknown)
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 16) {
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "N/A", unit: "%",
                accentColor: .cyan, state: .unavailable, secondaryDetail: "initializing"
            )
        )
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "7.4", unit: "%",
                accentColor: .cyan, state: .active, secondaryDetail: "4 logical processors"
            )
        )
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory", value: "12.8", unit: "GB",
                accentColor: .purple, state: .active, secondaryDetail: "of 24 GB physical"
            )
        )
    }
    .padding()
}
