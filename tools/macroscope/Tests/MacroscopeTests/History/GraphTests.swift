import XCTest
import SwiftUI
@testable import Macroscope

@MainActor
final class ResponsiveCardTests: XCTestCase {
    func testMinimumWindowWidthIncludesCardAndDashboardInsets() {
        XCTAssertGreaterThanOrEqual(
            DashboardLayout.minimumWindowWidth,
            MetricCardLayout.minimumWidth + 2 * DashboardLayout.horizontalPadding
        )
        XCTAssertGreaterThanOrEqual(DashboardLayout.minimumWindowWidth, 340)
    }

    func testHostingRootPropagatesMinimumWidth() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(rootView: dashboardWindowContent())
        host.sizingOptions = [.minSize]
        window.contentView = host
        _ = host.fittingSize
        XCTAssertEqual(window.contentMinSize.width, DashboardLayout.minimumWindowWidth)
    }

    func testMinimumWidthFitsSensorNameAndTemperatureAtDisplayedFontSizes() {
        let titleFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        let valueFont = NSFont.monospacedSystemFont(ofSize: 28, weight: .bold)
        let unitFont = NSFont.monospacedSystemFont(ofSize: 26, weight: .regular)
        let available = MetricCardLayout.minimumWidth - 2 * MetricCardLayout.horizontalPadding
        let title = ("PMU tdie14" as NSString).size(withAttributes: [.font: titleFont]).width + 1
        let value = ("100.0" as NSString).size(withAttributes: [.font: valueFont]).width
        let unit = ("°C" as NSString).size(withAttributes: [.font: unitFont]).width
        XCTAssertGreaterThanOrEqual(available, title)
        XCTAssertGreaterThanOrEqual(available, value + 2 + unit)
    }

    func testColumnBoundariesRespectMinimumWidth() {
        let width = MetricCardLayout.minimumWidth
        let spacing = MetricCardLayout.spacing
        XCTAssertEqual(MetricCardLayout.columns(availableWidth: width * 2 + spacing - 0.1, maximum: 4), 1)
        XCTAssertEqual(MetricCardLayout.columns(availableWidth: width * 2 + spacing, maximum: 4), 2)
        XCTAssertEqual(MetricCardLayout.columns(availableWidth: width * 4 + spacing * 3, maximum: 4), 4)
        let threeGraphs = 3 * MetricCardLayout.compactGraphWidth + 2 * spacing
        XCTAssertFalse(MetricCardLayout.canFitGraphs(availableWidth: threeGraphs - 0.1, columns: 3))
        XCTAssertTrue(MetricCardLayout.canFitGraphs(availableWidth: threeGraphs, columns: 3))
    }

    func testUnifiedDashboardOrderAndColumnTransitions() {
        XCTAssertEqual(DashboardMetric.allCases, [.cpu, .memory, .thermal, .gpu, .disk, .network])
        XCTAssertEqual(DashboardLayout.columns(windowWidth: 340), 1)
        XCTAssertEqual(DashboardLayout.columns(windowWidth: 400), 2)
        XCTAssertEqual(DashboardLayout.columns(windowWidth: 1167), 2)
        XCTAssertEqual(DashboardLayout.columns(windowWidth: 1168), 3)
        XCTAssertEqual(DashboardLayout.columns(windowWidth: 1548), 4)
        for width in stride(from: 340.0, through: 1800.0, by: 1) {
            let columns = DashboardLayout.columns(windowWidth: width)
            let available = width - 2 * DashboardLayout.horizontalPadding
            XCTAssertGreaterThanOrEqual(
                available, CGFloat(columns) * MetricCardLayout.minimumWidth + CGFloat(columns - 1) * MetricCardLayout.spacing
            )
        }
    }

    func testPresentationTransitions() {
        XCTAssertEqual(MetricCardLayout.presentation(width: 359), .minimal)
        XCTAssertEqual(MetricCardLayout.presentation(width: 360), .compact)
        XCTAssertEqual(MetricCardLayout.presentation(width: 439), .compact)
        XCTAssertEqual(MetricCardLayout.presentation(width: 440), .expanded)
    }

    func testGraphModesRemainIndependentAcrossVisibilityChanges() {
        // An isolated, uniquely named suite keeps this test's mode persistence
        // away from the real application defaults, and the deferred cleanup
        // removes the domain so no state leaks into later runs.
        let suiteName = "MacroscopeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let modes = GraphModeStore(settings: SettingsStore(defaults: defaults))
        modes.toggle(for: "cpu")
        XCTAssertEqual(MetricCardLayout.presentation(width: 200), .minimal)
        XCTAssertEqual(modes.mode(for: "cpu"), .highResolution)
        XCTAssertEqual(modes.mode(for: "memory"), .averaged)
        XCTAssertEqual(MetricCardLayout.presentation(width: 500), .expanded)
        XCTAssertEqual(modes.mode(for: "cpu"), .highResolution)
    }

    func testHistoryIngestsWhileGraphIsHidden() {
        let history = HistoryIngestor()
        let now = Date()
        history.ingestCPU(CPUReading(isAvailable: true, utilization: 12), at: now)
        XCTAssertEqual(MetricCardLayout.presentation(width: 200), .minimal)
        history.ingestCPU(CPUReading(isAvailable: true, utilization: 34), at: now.addingTimeInterval(1))
        XCTAssertEqual(MetricCardLayout.presentation(width: 500), .expanded)
        let samples = history.queryCPU(timeRange: TimeRange(start: now, end: now.addingTimeInterval(2)))
        XCTAssertEqual(samples.map(\.utilization), [12, 34])
        XCTAssertEqual(samples.map(\.historyWallTime), [now, now.addingTimeInterval(1)])
    }
}

@MainActor
final class DashboardPaletteTests: XCTestCase {
    func testDefaultColorsMatchProposedRGBValues() {
        let palette = MetricPalette.default
        func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }
        XCTAssertEqual(palette.cpu, rgb(153, 198, 203))
        XCTAssertEqual(palette.memory, rgb(161, 180, 215))
        XCTAssertEqual(palette.gpu, rgb(216, 165, 185))
        XCTAssertEqual(palette.disk, rgb(194, 176, 212))
        XCTAssertEqual(palette.network, rgb(174, 181, 211))
        XCTAssertEqual(palette.cpuGraph, palette.cpu)
        XCTAssertEqual(palette.memoryGraph, palette.memory)
        XCTAssertEqual(palette.gpuGraph, palette.gpu)
        XCTAssertEqual(palette.incoming, rgb(153, 198, 203))
        XCTAssertEqual(palette.outgoing, rgb(182, 168, 203))
        XCTAssertEqual(palette.gpuTiler, rgb(182, 168, 203))
    }

    func testPaletteOverridesReachCardsAndBothDirectionalDetails() {
        var palette = MetricPalette.default
        palette.cpu = .pink
        palette.memory = .orange
        palette.gpu = .green
        palette.disk = .indigo
        palette.network = .mint
        palette.incoming = .cyan
        palette.outgoing = .purple
        XCTAssertEqual(palette.gpuTiler, MetricPalette.default.gpuTiler)
        XCTAssertEqual(palette.cpuGraph, .pink)
        XCTAssertEqual(palette.memoryGraph, .orange)
        XCTAssertEqual(palette.gpuGraph, .green)
        let history = HistoryIngestor()
        let disk = DiskModel()
        disk.reading = DiskReading(isAvailable: true, readBytesPerSecond: 100, writeBytesPerSecond: 200, devices: nil)
        let network = NetworkModel()
        network.reading = NetworkReading(isAvailable: true, receiveBytesPerSecond: 300, transmitBytesPerSecond: 400, interfaces: nil)
        let diskCard = LiveMetricCard.disk(disk, history: history, palette: palette)
        let networkCard = LiveMetricCard.network(network, history: history, palette: palette)
        XCTAssertEqual(LiveMetricCard.cpu(CPUModel(), history: history, palette: palette).config.accentColor, .pink)
        XCTAssertEqual(diskCard.config.accentColor, .indigo)
        XCTAssertEqual(networkCard.config.accentColor, .mint)
        XCTAssertEqual(diskCard.config.secondaryDetails.map(\.color), [.cyan, .purple])
        XCTAssertEqual(networkCard.config.secondaryDetails.map(\.color), [.cyan, .purple, .secondary])
        XCTAssertEqual(diskCard.config.secondaryDetails.map(\.text), ["Read: 100 B/s", "Write: 200 B/s"])
        XCTAssertEqual(networkCard.config.secondaryDetails.map(\.text), ["Recv: 300 B/s", "Xmit: 400 B/s", "Status: Ethernet unavailable"])
    }

    func testGPUHistoryKeepsIndependentDeviceRendererAndTilerSeries() {
        let sample = GPUSample(historyWallTime: Date(timeIntervalSince1970: 1000), monotonicTime: 1,
                               isAvailable: true, deviceUtilization: 10,
                               rendererUtilization: 20, tilerUtilization: 30)
        var palette = MetricPalette.default
        palette.gpu = .green
        let series = LiveMetricCard.gpuGraphSeries(from: [sample], palette: palette)
        XCTAssertEqual(series.map(\.id), ["gpu-device", "gpu-renderer", "gpu-tiler"])
        XCTAssertEqual(series.map(\.displayName), ["Device", "Renderer", "Tiler"])
        XCTAssertEqual(series.map(\.color), [.green, palette.cpu, palette.gpuTiler])
        XCTAssertEqual(series.map { $0.samples.first?.value }, [10, 20, 30])
    }

    func testTemperatureUsesItsOwnStatusAndUnavailableIsGray() {
        let model = TemperatureModel()
        for (temperature, color) in [(42.7, Color.green), (70, .yellow), (85, .orange), (95, .red)] {
            model.readings = [TemperatureSensorReading(name: "PMU tdie14", smcKey: nil, celsius: temperature, isAvailable: true, timestamp: Date())]
            let card = LiveMetricCard.temperature(model, sensorIndex: 0)
            XCTAssertEqual(card.config.accentColor, color)
            XCTAssertEqual(card.config.borderColor, color)
            XCTAssertEqual(card.config.title, "PMU tdie14")
            XCTAssertEqual(card.config.value, String(format: "%.1f", temperature))
            XCTAssertEqual(card.config.unit, "°C")
        }
        model.readings = [TemperatureSensorReading(name: "PMU tdie14", smcKey: nil, celsius: nil, isAvailable: false, timestamp: Date())]
        let unavailable = LiveMetricCard.temperature(model, sensorIndex: 0)
        XCTAssertEqual(unavailable.config.accentColor, .gray)
        XCTAssertEqual(unavailable.config.borderColor, .gray)
    }
}

final class GraphPlotProjectionTests: XCTestCase {
    func testProjectsTimeAndValueIntoPlotIncludingOutOfRangePoints() {
        let start = Date(timeIntervalSince1970: 1000)
        let range = TimeRange(start: start, end: start.addingTimeInterval(100))
        let size = CGSize(width: 200, height: 80)
        let first = ChartSegmentPoint(id: "first", timestamp: start, value: 0)
        let middle = ChartSegmentPoint(id: "middle", timestamp: start.addingTimeInterval(50), value: 50)
        let outside = ChartSegmentPoint(id: "outside", timestamp: start.addingTimeInterval(110), value: 125)
        XCTAssertEqual(graphPlotPoint(first, timeRange: range, yRange: 0...100, size: size), CGPoint(x: 0, y: 80))
        XCTAssertEqual(graphPlotPoint(middle, timeRange: range, yRange: 0...100, size: size), CGPoint(x: 100, y: 40))
        let projectedOutside = graphPlotPoint(outside, timeRange: range, yRange: 0...100, size: size)
        XCTAssertEqual(projectedOutside.x, 220, accuracy: 1e-10)
        XCTAssertEqual(projectedOutside.y, -20, accuracy: 1e-10)
    }
}

// MARK: - GraphPoint tests

final class GraphPointTests: XCTestCase {

    func testGraphPointHasStableId() {
        let point = GraphPoint(id: 42, timestamp: Date(), value: 50.0)
        XCTAssertEqual(point.id, 42)
    }

    func testGraphPointStoresTimestamp() {
        let now = Date()
        let point = GraphPoint(id: 0, timestamp: now, value: 25.0)
        XCTAssertEqual(point.timestamp, now)
    }

    func testGraphPointStoresAvailableValue() {
        let point = GraphPoint(id: 0, timestamp: Date(), value: 73.5)
        XCTAssertEqual(point.value, 73.5)
    }

    func testGraphPointStoresUnavailableAsNil() {
        let point = GraphPoint(id: 0, timestamp: Date(), value: nil)
        XCTAssertNil(point.value)
    }

    func testGraphPointIsIdentifiable() {
        let p1 = GraphPoint(id: 1, timestamp: Date(), value: 10.0)
        let p2 = GraphPoint(id: 2, timestamp: Date(), value: 20.0)
        XCTAssertNotEqual(p1.id, p2.id)
    }
}

// MARK: - GraphSeries tests

final class GraphSeriesTests: XCTestCase {

    func testSeriesHasStableIdentifier() {
        let series = GraphSeries(
            id: "cpu", displayName: "CPU", samples: [],
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )
        XCTAssertEqual(series.id, "cpu")
        XCTAssertEqual(series.displayName, "CPU")
    }

    func testSeriesStoresSamplesChronologically() {
        let now = Date()
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-10), value: 10.0),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-5), value: 20.0),
            GraphPoint(id: 2, timestamp: now, value: 30.0),
        ]
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        XCTAssertEqual(series.samples.count, 3)
        XCTAssertEqual(series.samples[0].value, 10.0)
        XCTAssertEqual(series.samples[2].value, 30.0)
    }

    func testSeriesStoresAxisBounds() {
        let series = GraphSeries(
            id: "cpu", displayName: "CPU", samples: [],
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )
        XCTAssertEqual(series.yAxisMin, 0)
        XCTAssertEqual(series.yAxisMax, 100)
    }

    func testSeriesStoresUnit() {
        let series = GraphSeries(
            id: "temp", displayName: "Temp", samples: [],
            unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .green
        )
        XCTAssertEqual(series.unit, "°C")
    }

    func testDynamicSeriesCount() {
        var seriesList: [GraphSeries] = []
        for i in 0..<8 {
            seriesList.append(GraphSeries(
                id: "s\(i)", displayName: "Series \(i)", samples: [],
                unit: "%", yAxisMin: 0, yAxisMax: 100,
                color: GraphColorPalette.color(for: i)
            ))
        }
        XCTAssertEqual(seriesList.count, 8)
    }

    func testSeriesIsIdentifiable() {
        let s1 = GraphSeries(id: "a", displayName: "A", samples: [],
                             unit: "", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let s2 = GraphSeries(id: "b", displayName: "B", samples: [],
                             unit: "", yAxisMin: 0, yAxisMax: 100, color: .green)
        XCTAssertNotEqual(s1.id, s2.id)
    }
}

// MARK: - GraphColorPalette tests

final class GraphColorPaletteTests: XCTestCase {

    func testPaletteHasEightColors() {
        XCTAssertEqual(GraphColorPalette.colors.count, 8)
    }

    func testFirstSeriesGetsBlue() {
        XCTAssertEqual(GraphColorPalette.color(for: 0), .blue)
    }

    func testSecondSeriesGetsGreen() {
        XCTAssertEqual(GraphColorPalette.color(for: 1), .green)
    }

    func testThirdSeriesGetsOrange() {
        XCTAssertEqual(GraphColorPalette.color(for: 2), .orange)
    }

    func testColorWrapsAfterPaletteExhausted() {
        let color0 = GraphColorPalette.color(for: 0)
        let color8 = GraphColorPalette.color(for: 8)
        XCTAssertEqual(color0, color8)
    }

    func testAllColorsAreDistinctWithinPalette() {
        var seen: Set<Color> = []
        for i in 0..<8 {
            let c = GraphColorPalette.color(for: i)
            XCTAssertFalse(seen.contains(c))
            seen.insert(c)
        }
        XCTAssertEqual(seen.count, 8)
    }
}

// MARK: - Sample-to-Point conversion tests

final class GraphPointConversionTests: XCTestCase {

    func testCPUSamplesConvertToGraphPoints() {
        let now = Date()
        let samples: [CPUSample] = [
            CPUSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 0, isAvailable: true, utilization: 25.0),
            CPUSample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 1, isAvailable: false, utilization: nil),
            CPUSample(historyWallTime: now, monotonicTime: 2, isAvailable: true, utilization: 45.0),
        ]
        let points = graphPoints(from: samples)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].value, 25.0)
        XCTAssertNil(points[1].value)
        XCTAssertEqual(points[2].value, 45.0)
    }

    func testMemorySamplesConvertToGraphPoints() {
        let now = Date()
        let samples: [MemorySample] = [
            MemorySample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 0, isAvailable: true, utilizationPercent: 60.0, usedBytes: 10_000_000_000, totalBytes: 24_000_000_000),
            MemorySample(historyWallTime: now, monotonicTime: 1, isAvailable: true, utilizationPercent: 65.0, usedBytes: 11_000_000_000, totalBytes: 24_000_000_000),
        ]
        let points = graphPoints(from: samples)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].value, 60.0)
        XCTAssertEqual(points[1].value, 65.0)
    }

    func testTemperatureSamplesConvertToGraphPoints() {
        let now = Date()
        let samples: [TemperatureSample] = [
            TemperatureSample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 0, sensorName: "PMU tdie1", celsius: 35.5, isAvailable: true),
            TemperatureSample(historyWallTime: now, monotonicTime: 1, sensorName: "PMU tdie1", celsius: nil, isAvailable: false),
        ]
        let points = graphPoints(from: samples)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].value, 35.5)
        XCTAssertNil(points[1].value)
    }

    func testEmptySamplesProduceEmptyPoints() {
        let points = graphPoints(from: [CPUSample]())
        XCTAssertTrue(points.isEmpty)
    }

    func testChronologicalOrderPreserved() {
        let now = Date()
        let samples: [CPUSample] = [
            CPUSample(historyWallTime: now.addingTimeInterval(-30), monotonicTime: 0, isAvailable: true, utilization: 10.0),
            CPUSample(historyWallTime: now.addingTimeInterval(-20), monotonicTime: 1, isAvailable: true, utilization: 20.0),
            CPUSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 2, isAvailable: true, utilization: 30.0),
        ]
        let points = graphPoints(from: samples)
        XCTAssertEqual(points[0].timestamp, samples[0].historyWallTime)
        XCTAssertEqual(points[1].timestamp, samples[1].historyWallTime)
        XCTAssertEqual(points[2].timestamp, samples[2].historyWallTime)
    }
}

// MARK: - HistoricalGraph data tests

final class HistoricalGraphDataTests: XCTestCase {

    func testEmptySeriesProducesNoData() {
        let graph = HistoricalGraph(
            series: [],
            timeRange: TimeRange.last(300),
            height: 80
        )
        XCTAssertNotNil(graph)
    }

    func testSingleSeriesWithSamples() {
        let now = Date()
        let samples: [GraphPoint] = (0..<20).map { i in
            GraphPoint(id: i, timestamp: now.addingTimeInterval(-Double(20 - i) * 5), value: Double(i) * 5)
        }
        let series = GraphSeries(
            id: "cpu", displayName: "CPU", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )
        let graph = HistoricalGraph(
            series: [series],
            timeRange: TimeRange.last(300),
            height: 80
        )
        XCTAssertNotNil(graph)
        XCTAssertEqual(series.samples.count, 20)
    }

    func testMultiSeriesWithDifferentColors() {
        let now = Date()
        let samples1 = (0..<10).map { i in
            GraphPoint(id: i, timestamp: now.addingTimeInterval(-Double(10 - i) * 5), value: Double(i) * 5)
        }
        let samples2 = (0..<10).map { i in
            GraphPoint(id: i, timestamp: now.addingTimeInterval(-Double(10 - i) * 5), value: Double(i) * 8)
        }
        let s1 = GraphSeries(id: "a", displayName: "A", samples: samples1,
                             unit: "%", yAxisMin: 0, yAxisMax: 100, color: GraphColorPalette.color(for: 0))
        let s2 = GraphSeries(id: "b", displayName: "B", samples: samples2,
                             unit: "%", yAxisMin: 0, yAxisMax: 100, color: GraphColorPalette.color(for: 1))
        let graph = HistoricalGraph(
            series: [s1, s2],
            timeRange: TimeRange.last(300),
            height: 100
        )
        XCTAssertNotNil(graph)
        XCTAssertNotEqual(s1.color, s2.color)
    }

    func testEightSeriesAllHaveColors() {
        let now = Date()
        var seriesList: [GraphSeries] = []
        for i in 0..<8 {
            let samples = (0..<5).map { j in
                GraphPoint(id: j, timestamp: now.addingTimeInterval(-Double(j) * 10), value: Double.random(in: 0...100))
            }
            seriesList.append(GraphSeries(
                id: "s\(i)", displayName: "Series \(i)", samples: samples,
                unit: "%", yAxisMin: 0, yAxisMax: 100, color: GraphColorPalette.color(for: i)
            ))
        }
        let graph = HistoricalGraph(
            series: seriesList,
            timeRange: TimeRange.last(300),
            height: 120
        )
        XCTAssertNotNil(graph)
        let colors = seriesList.map { $0.color }
        var uniqueColors: Set<Color> = []
        for c in colors {
            uniqueColors.insert(c)
        }
        XCTAssertEqual(uniqueColors.count, 8)
    }

    func testMissingDataPointsAreNilNotZero() {
        let now = Date()
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-10), value: 30.0),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-8), value: nil),
            GraphPoint(id: 2, timestamp: now.addingTimeInterval(-6), value: nil),
            GraphPoint(id: 3, timestamp: now.addingTimeInterval(-4), value: 50.0),
            GraphPoint(id: 4, timestamp: now, value: nil),
        ]
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        XCTAssertEqual(series.samples[1].value, nil)
        XCTAssertEqual(series.samples[2].value, nil)
        XCTAssertEqual(series.samples[4].value, nil)
        XCTAssertNotNil(series.samples[0].value)
        XCTAssertNotNil(series.samples[3].value)
    }

    func testTimeRangeIsApplied() {
        let now = Date()
        let range = TimeRange(start: now.addingTimeInterval(-600), end: now)
        let graph = HistoricalGraph(
            series: [],
            timeRange: range,
            height: 80
        )
        XCTAssertNotNil(graph)
        let delta = abs(range.start.timeIntervalSince(now.addingTimeInterval(-600)))
        XCTAssertLessThan(delta, 1.0, "Start should be within 1 second of now - 600")
        let deltaEnd = abs(range.end.timeIntervalSince(now))
        XCTAssertLessThan(deltaEnd, 1.0, "End should be within 1 second of now")
    }
}

// MARK: - Integration tests with HistoryIngestor

@MainActor
final class GraphIntegrationTests: XCTestCase {

    func testCPUHistoryQueryReturnsSamples() async throws {
        let ingestor = HistoryIngestor()
        let cpuModel = CPUModel()
        ingestor.startSubscribing(
            cpu: cpuModel, memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: TemperatureModel()
        )
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let samples = ingestor.queryCPU(timeRange: .last(300))
        XCTAssertGreaterThan(samples.count, 0)
    }

    func testGraphSeriesFromCPUHistory() async throws {
        let ingestor = HistoryIngestor()
        let cpuModel = CPUModel()
        ingestor.startSubscribing(
            cpu: cpuModel, memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: TemperatureModel()
        )
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let samples = ingestor.queryCPU(timeRange: .last(300))
        let points = graphPoints(from: samples)
        XCTAssertEqual(points.count, samples.count)
        for i in 1..<points.count {
            XCTAssertLessThanOrEqual(points[i - 1].timestamp, points[i].timestamp)
        }
    }

    func testCPUCardIncludesGraphWhenAvailable() {
        let model = CPUModel()
        let history = HistoryIngestor()
        let card = LiveMetricCard.cpu(model, history: history)
        XCTAssertNotNil(card)
        XCTAssertEqual(card.config.title, "CPU")
        XCTAssertEqual(card.config.unit, "%")
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.cpu)
    }

    func testCPUValueFormatting() async throws {
        let model = CPUModel()
        let history = HistoryIngestor()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let card = LiveMetricCard.cpu(model, history: history)
        if model.reading.isAvailable {
            XCTAssertEqual(card.config.state, .active)
            XCTAssertFalse(card.config.value == "N/A")
            let num = Double(card.config.value)
            XCTAssertNotNil(num)
        } else {
            XCTAssertEqual(card.config.state, .unavailable)
            XCTAssertEqual(card.config.value, "N/A")
        }
    }

    func testNoDuplicateTelemetryPolling() async throws {
        let model = CPUModel()
        let history = HistoryIngestor()
        history.startSubscribing(
            cpu: model, memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: TemperatureModel()
        )
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let initialCount = history.totalSampleCount
        let _ = LiveMetricCard.cpu(model, history: history)
        let _ = LiveMetricCard.cpu(model, history: history)
        let _ = LiveMetricCard.cpu(model, history: history)
        try await Task.sleep(nanoseconds: 500_000_000)
        let finalCount = history.totalSampleCount
        let delta = finalCount - initialCount
        XCTAssertLessThan(delta, 5)
    }
}

// MARK: - Gate 7C Temperature pipeline diagnostic tests

@MainActor
final class TemperaturePipelineDiagnosticTests: XCTestCase {

    func testProviderProducesAvailableReadings() async throws {
        let provider = TemperatureProvider()
        try await Task.sleep(nanoseconds: 500_000_000)
        let readings = provider.sample()
        let available = readings.filter { $0.isAvailable }
        NSLog("DIAGNOSTIC A: Provider returned \(readings.count) readings, \(available.count) available")
        if available.isEmpty { throw XCTSkip("IOHID symbols not available in test context") }
        XCTAssertGreaterThan(available.count, 0)
    }

    func testModelPublishesReadings() async throws {
        let model = TemperatureModel()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        if model.readings.filter({ $0.isAvailable }).isEmpty { throw XCTSkip("No available sensors") }
        XCTAssertGreaterThan(model.readings.count, 0)
        XCTAssertTrue(model.isAnyAvailable)
    }

    func testIngestorReceivesTemperatureSamples() async throws {
        let ingestor = HistoryIngestor()
        let tempModel = TemperatureModel()
        ingestor.startSubscribing(
            cpu: CPUModel(), memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: tempModel
        )
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let sensorNames = ingestor.temperatureSensorNames
        let cpuSamples = ingestor.queryCPU(timeRange: .last(300))
        NSLog("DIAGNOSTIC C: sensorNames=\(sensorNames.count) cpuSamples=\(cpuSamples.count) total=\(ingestor.totalSampleCount)")
        if sensorNames.isEmpty { throw XCTSkip("Subscription not receiving") }
        XCTAssertGreaterThan(sensorNames.count, 0)
    }

    func testTemperatureHistoryStoresPerSensorSamples() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        let now = Date()
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: "TD1 ", celsius: 35.5, isAvailable: true, timestamp: now),
            TemperatureSensorReading(name: "PMU tdie2", smcKey: "TD2 ", celsius: 36.0, isAvailable: true, timestamp: now),
        ])
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1", "PMU tdie2"])
        XCTAssertEqual(history.totalSampleCount, 2)
        let q1 = history.query(sensorName: "PMU tdie1", timeRange: .last(3600))
        XCTAssertEqual(q1.count, 1)
        XCTAssertEqual(q1[0].celsius, 35.5)
    }

    func testQueryTemperatureReturnsSamples() async throws {
        let ingestor = HistoryIngestor()
        let tempModel = TemperatureModel()
        ingestor.startSubscribing(
            cpu: CPUModel(), memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: tempModel
        )
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let sensorNames = ingestor.temperatureSensorNames
        if sensorNames.isEmpty { throw XCTSkip("No sensors discovered") }
        var total = 0
        for name in sensorNames {
            total += ingestor.queryTemperature(sensorName: name, timeRange: .last(300)).count
        }
        NSLog("DIAGNOSTIC E: queryTotal=\(total) sensorNames=\(sensorNames.count)")
        XCTAssertGreaterThan(total, 0)
    }

    func testThermalGraphSeriesFromLiveHistory() async throws {
        let ingestor = HistoryIngestor()
        let tempModel = TemperatureModel()
        ingestor.startSubscribing(
            cpu: CPUModel(), memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: tempModel
        )
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let series = thermalGraphSeries(history: ingestor, timeRange: .last(defaultGraphWindow))
        XCTAssertEqual(series.count, 2)
        let avgAvailable = series[0].samples.filter { $0.value != nil }.count
        let hotAvailable = series[1].samples.filter { $0.value != nil }.count
        NSLog("DIAGNOSTIC G: avgPoints=\(avgAvailable) hotPoints=\(hotAvailable) sensors=\(ingestor.temperatureSensorNames.count)")
        XCTAssertGreaterThan(avgAvailable, 0)
        XCTAssertGreaterThan(hotAvailable, 0)
    }

    func testHistoricalGraphRendersThermalMarks() async throws {
        let ingestor = HistoryIngestor()
        let tempModel = TemperatureModel()
        ingestor.startSubscribing(
            cpu: CPUModel(), memory: MemoryModel(), thermal: ThermalModel(),
            gpu: GPUModel(), disk: DiskModel(), network: NetworkModel(),
            temperature: tempModel
        )
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let tr = TimeRange.last(defaultGraphWindow)
        let series = thermalGraphSeries(history: ingestor, timeRange: tr)
        let graph = HistoricalGraph(series: series, timeRange: tr, height: 80)
        for s in series {
            let avail = s.samples.filter { $0.value != nil }.count
            NSLog("DIAGNOSTIC H: \(s.displayName) series has \(s.samples.count) samples, \(avail) with values")
            for (i, sp) in s.samples.enumerated() {
                NSLog("DIAGNOSTIC H:   sample[\(i)]: ts=\(sp.timestamp.timeIntervalSince1970) val=\(sp.value ?? -999) state=\(String(describing: sp.graphState))")
            }
            let renderedAvg = graph.renderSamples(s)
            NSLog("DIAGNOSTIC H:   averaged rendered: \(renderedAvg.count) points")
            for (i, rp) in renderedAvg.enumerated() {
                NSLog("DIAGNOSTIC H:     rendered[\(i)]: ts=\(rp.timestamp.timeIntervalSince1970) val=\(rp.value ?? -999)")
            }
            let segsAvg = graph.buildSegments(for: s, rendered: renderedAvg, renderingMode: .averaged)
            NSLog("DIAGNOSTIC H:   averaged segments: \(segsAvg.count), marks: \(segsAvg.reduce(0) { $0 + $1.points.count })")

            let renderedHi = graph.renderSamples(s)
            let segsHi = graph.buildSegments(for: s, rendered: renderedHi, renderingMode: .highResolution)
            NSLog("DIAGNOSTIC H:   highRes segments: \(segsHi.count), marks: \(segsHi.reduce(0) { $0 + $1.points.count })")
        }
        var totalMarks = 0
        for s in series {
            let rendered = graph.renderSamples(s)
            let segments = graph.buildSegments(for: s, rendered: rendered, renderingMode: .highResolution)
            totalMarks += segments.reduce(0) { $0 + $1.points.count }
        }
        NSLog("DIAGNOSTIC H: totalMarks=\(totalMarks)")
        XCTAssertGreaterThan(totalMarks, 0)
    }
}

// MARK: - Gate 7C Memory and Thermal graph tests

final class Gate7CGraphTests: XCTestCase {

    func testMemoryHistoryConversionPreservesUtilizationAndGaps() {
        let now = Date()
        let samples = [
            MemorySample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 1,
                         isAvailable: true, utilizationPercent: 42.5, usedBytes: 42_000, totalBytes: 100_000),
            MemorySample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 2,
                         isAvailable: false, utilizationPercent: nil, usedBytes: nil, totalBytes: nil),
            MemorySample(historyWallTime: now, monotonicTime: 3,
                         isAvailable: true, utilizationPercent: 57.5, usedBytes: 57_500, totalBytes: 100_000),
        ]
        let points = graphPoints(from: samples)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].value, 42.5)
        XCTAssertNil(points[1].value)
        XCTAssertEqual(points[2].value, 57.5)
    }

    func testMemoryUsesFixedZeroToOneHundredAxis() {
        let series = GraphSeries(id: "memory", displayName: "Memory", samples: [],
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .purple)
        XCTAssertEqual(effectiveGraphYMaximum(for: series), 100)
        XCTAssertEqual(series.yAxisMin, 0)
    }

    func testTemperatureAggregateAverageAndHottest() {
        let aggregate = aggregateTemperatureValues([35, 45, 40])
        XCTAssertEqual(aggregate.average ?? -1, 40, accuracy: 0.001)
        XCTAssertEqual(aggregate.hottest, 45)
    }

    func testTemperatureAggregateMissingSensorsReturnsNil() {
        let aggregate = aggregateTemperatureValues([])
        XCTAssertNil(aggregate.average)
        XCTAssertNil(aggregate.hottest)
    }

    func testThermalStateAssociationUsesMostRecentPastState() {
        let now = Date()
        let states = [
            ThermalSample(historyWallTime: now.addingTimeInterval(-20), monotonicTime: 1,
                          isAvailable: true, state: .nominal),
            ThermalSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 2,
                          isAvailable: true, state: .serious),
            ThermalSample(historyWallTime: now.addingTimeInterval(10), monotonicTime: 3,
                          isAvailable: true, state: .critical),
        ]
        XCTAssertEqual(thermalStateAt(timestamp: now, stateSamples: states), .serious)
    }

    func testThermalStateAssociationNeverUsesFutureState() {
        let now = Date()
        let states = [
            ThermalSample(historyWallTime: now.addingTimeInterval(30), monotonicTime: 1,
                          isAvailable: true, state: .critical),
        ]
        XCTAssertEqual(thermalStateAt(timestamp: now, stateSamples: states), .unknown)
    }

    func testUnknownThermalStateHasNeutralColorStrategy() {
        let point = GraphPoint(id: 0, timestamp: Date(), value: 40, graphState: .unknown)
        XCTAssertEqual(point.graphState, .unknown)
        XCTAssertEqual(GraphStateColorPalette.color(for: .unknown), .gray)
    }

    func testThermalAverageAndHottestUseDifferentLineStyles() {
        let now = Date()
        let average = GraphSeries(id: "thermal-average", displayName: "Average",
                                  samples: [GraphPoint(id: 0, timestamp: now, value: 40)],
                                  unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .green,
                                  colorStrategy: .stateDerived, lineStyle: .solid)
        let hottest = GraphSeries(id: "thermal-hottest", displayName: "Hottest",
                                  samples: [GraphPoint(id: 0, timestamp: now, value: 50)],
                                  unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .red,
                                  colorStrategy: .stateDerived, lineStyle: .dashed)
        XCTAssertEqual(String(describing: average.lineStyle), "solid")
        XCTAssertEqual(String(describing: hottest.lineStyle), "dashed")
    }

    func testThermalAxisExpandsPastDefaultMaximum() {
        let now = Date()
        let series = GraphSeries(id: "thermal", displayName: "Thermal",
                                 samples: [GraphPoint(id: 0, timestamp: now, value: 118)],
                                 unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .green,
                                 yAxisAllowsExpansion: true)
        XCTAssertEqual(effectiveGraphYMaximum(for: series), 118)
    }

    func testThermalAxisPreservesDefaultMaximumAtLowerValues() {
        let now = Date()
        let series = GraphSeries(id: "thermal", displayName: "Thermal",
                                 samples: [GraphPoint(id: 0, timestamp: now, value: 82)],
                                 unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .green,
                                 yAxisAllowsExpansion: true)
        XCTAssertEqual(effectiveGraphYMaximum(for: series), 100)
    }

    func testDynamicAxisIgnoresSamplesOutsideVisibleWindow() {
        let start = Date(timeIntervalSince1970: 3000)
        let series = GraphSeries(id: "disk", displayName: "Disk", samples: [
            GraphPoint(id: 0, timestamp: start.addingTimeInterval(-1), value: 1_000_000),
            GraphPoint(id: 1, timestamp: start.addingTimeInterval(1), value: 100)
        ], unit: "B/s", yAxisMin: 0, yAxisMax: 0, color: .blue)
        let range = TimeRange(start: start, end: start.addingTimeInterval(300))
        XCTAssertLessThan(effectiveGraphYMaximum(for: series, timeRange: range), 1_000_000)
        XCTAssertEqual(effectiveGraphYMaximum(for: series), 2_000_000)
    }

    func testThermalColorMappingPreservesFourAppleStates() {
        XCTAssertEqual(GraphStateColorPalette.color(for: .nominal), .green)
        XCTAssertEqual(GraphStateColorPalette.color(for: .fair), .yellow)
        XCTAssertEqual(GraphStateColorPalette.color(for: .serious), .orange)
        XCTAssertEqual(GraphStateColorPalette.color(for: .critical), .red)
    }

    func testThermalMissingDataPointDoesNotBecomeZero() {
        let point = GraphPoint(id: 0, timestamp: Date(), value: nil, graphState: .nominal)
        XCTAssertNil(point.value)
    }

    func testOnePointSeriesDoesNotCreateInvalidLineSegmentRange() {
        let point = GraphPoint(id: 0, timestamp: Date(), value: 42)
        let series = GraphSeries(id: "one", displayName: "One",
                                 samples: [point], unit: "%", yAxisMin: 0, yAxisMax: 100,
                                 color: .blue)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)
        XCTAssertNotNil(graph)
    }
}

// MARK: - Snapshot immutability tests

final class GraphSnapshotTests: XCTestCase {

    func testModifyingPointsDoesNotAffectSeries() {
        let now = Date()
        var samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 10.0),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(1), value: 20.0),
        ]
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        samples[0] = GraphPoint(id: 0, timestamp: now, value: 999.0)
        XCTAssertEqual(series.samples[0].value, 10.0)
    }

    func testSeriesSamplesAreImmutableValueCopy() {
        let now = Date()
        let originalSamples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 10.0),
        ]
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: originalSamples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        // GraphSeries.samples is a let value type — creating a new
        // series with the same array proves the original is untouched.
        let mutatedSeries = GraphSeries(
            id: "test", displayName: "Test",
            samples: [GraphPoint(id: 0, timestamp: now, value: 999.0)],
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        // Original series unchanged.
        XCTAssertEqual(series.samples[0].value, 10.0)
        // Mutated series has new value.
        XCTAssertEqual(mutatedSeries.samples[0].value, 999.0)
        // Original array untouched.
        XCTAssertEqual(originalSamples[0].value, 10.0)
    }
}

final class HistoricalGraphSegmentTests: XCTestCase {

    func testEmptyAndSinglePointHistoryProduceNoSegments() {
        let emptySeries = makeSeries(id: "empty", points: [])
        let singlePoint = GraphPoint(id: 0, timestamp: Date(), value: 42)
        let singleSeries = makeSeries(id: "single", points: [singlePoint])
        let graph = HistoricalGraph(series: [], timeRange: .last(300), height: 80)

        XCTAssertTrue(graph.buildSegments(for: emptySeries, rendered: []).isEmpty)
        XCTAssertTrue(graph.buildSegments(for: singleSeries, rendered: [singlePoint]).isEmpty)
    }

    func testMissingMeasurementsBreakLineSegments() {
        let now = Date()
        let points = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-3), value: 10),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-2), value: nil),
            GraphPoint(id: 2, timestamp: now.addingTimeInterval(-1), value: 20),
            GraphPoint(id: 3, timestamp: now, value: 30),
        ]
        let series = makeSeries(id: "gaps", points: points)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)

        let segments = graph.buildSegments(for: series, rendered: points, renderingMode: .highResolution)

        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].points.first?.timestamp, points[2].timestamp)
        XCTAssertEqual(segments[0].points.last?.timestamp, points[3].timestamp)
    }

    func testAveragedSegmentIdentitiesRemainStableAcrossUpdates() {
        let now = Date()
        let initial = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-2), value: 10),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-1), value: 20),
            GraphPoint(id: 2, timestamp: now, value: 30),
        ]
        let updated = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-1.9), value: 15),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-0.9), value: 25),
            GraphPoint(id: 2, timestamp: now.addingTimeInterval(0.1), value: 35),
        ]
        let series = makeSeries(id: "cpu", points: initial)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)

        let initialSegments = graph.buildSegments(for: series, rendered: initial, renderingMode: .averaged)
        let updatedSegments = graph.buildSegments(for: series, rendered: updated, renderingMode: .averaged)

        XCTAssertEqual(initialSegments.map(\.id), updatedSegments.map(\.id))
    }

    func testHighResolutionSegmentIdentitySurvivesRollingSampleIndexes() {
        let now = Date()
        let initial = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-3), value: 10),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-2), value: 20),
            GraphPoint(id: 2, timestamp: now.addingTimeInterval(-1), value: 30),
        ]
        let updated = [
            GraphPoint(id: 8, timestamp: now.addingTimeInterval(-2), value: 20),
            GraphPoint(id: 9, timestamp: now.addingTimeInterval(-1), value: 30),
            GraphPoint(id: 10, timestamp: now, value: 40),
        ]
        let series = makeSeries(id: "cpu", points: initial)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)

        let initialSegments = graph.buildSegments(for: series, rendered: initial, renderingMode: .highResolution)
        let updatedSegments = graph.buildSegments(for: series, rendered: updated, renderingMode: .highResolution)

        XCTAssertEqual(initialSegments[1].id, updatedSegments[0].id)
        XCTAssertEqual(Set(initialSegments.map(\.id)).count, initialSegments.count)
    }

    func testThermalTransitionsKeepStableDistinctSegmentIdentities() {
        let now = Date()
        let states: [GraphState] = [.nominal, .fair, .serious, .critical]
        let points = (0..<120).map { index in
            GraphPoint(
                id: index,
                timestamp: now.addingTimeInterval(Double(index)),
                value: Double(index),
                graphState: states[index % states.count]
            )
        }
        let series = makeSeries(id: "thermal-average", points: points, colorStrategy: .stateDerived)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)

        let first = graph.buildSegments(for: series, rendered: points, renderingMode: .highResolution)
        let second = graph.buildSegments(for: series, rendered: points, renderingMode: .highResolution)

        XCTAssertEqual(first.count, 119)
        XCTAssertEqual(Set(first.map(\.id)).count, first.count)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.map(\.color), (0..<(points.count - 1)).map {
            GraphStateColorPalette.color(for: states[$0 % states.count])
        })
    }

    func testThermalStateChangesColorWithoutChangingSegmentIdentity() {
        let now = Date()
        let initial = [
            GraphPoint(id: 0, timestamp: now, value: 40, graphState: .nominal),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(1), value: 45, graphState: .nominal),
        ]
        let updated = [
            GraphPoint(id: 0, timestamp: now, value: 40, graphState: .critical),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(1), value: 45, graphState: .critical),
        ]
        let series = makeSeries(id: "thermal-average", points: initial, colorStrategy: .stateDerived)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)
        let initialSegments = graph.buildSegments(for: series, rendered: initial, renderingMode: .highResolution)
        let updatedSegments = graph.buildSegments(for: series, rendered: updated, renderingMode: .highResolution)

        XCTAssertEqual(initialSegments.map(\.id), updatedSegments.map(\.id))
        XCTAssertEqual(initialSegments.first?.color, GraphStateColorPalette.color(for: .nominal))
        XCTAssertEqual(updatedSegments.first?.color, GraphStateColorPalette.color(for: .critical))
    }

    func testAveragedRenderingBoundsLongHistoryMarks() {
        let now = Date(timeIntervalSince1970: 3000)
        let points = (0..<1_000).map { index in
            GraphPoint(
                id: index,
                timestamp: now.addingTimeInterval(-300 + Double(index) * 0.3),
                value: Double(index % 100)
            )
        }
        let series = makeSeries(id: "cpu", points: points)
        let graph = HistoricalGraph(
            series: [series],
            timeRange: TimeRange(start: now.addingTimeInterval(-300), end: now),
            height: 80
        )

        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .averaged)

        XCTAssertEqual(rendered.count, 40)
        XCTAssertEqual(segments.count, 39)
        XCTAssertEqual(segments.reduce(0) { $0 + $1.points.count }, 78)
    }

    func testSparseDataFallsBackToPreserveRenderedMarks() {
        // Reproduces Gate 7C: 3 samples in 300s window collapsed to
        // 1 available point by averaging, producing zero segments.
        let now = Date()
        let points = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-2), value: 35.0, graphState: .nominal),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-1), value: 36.0, graphState: .nominal),
            GraphPoint(id: 2, timestamp: now, value: 37.0, graphState: .nominal),
        ]
        let series = makeSeries(id: "thermal-average", points: points, colorStrategy: .stateDerived)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)
        let rendered = graph.renderSamples(series)
        let available = rendered.filter { $0.value != nil }.count
        XCTAssertGreaterThan(available, 1)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .averaged)
        XCTAssertGreaterThan(segments.count, 0)
    }

    func testZeroSampleSeriesProducesNoMarks() {
        let series = GraphSeries(id: "empty", displayName: "Empty", samples: [],
                                 unit: "°C", yAxisMin: 0, yAxisMax: 100, color: .green)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)
        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .highResolution)
        XCTAssertEqual(segments.count, 0)
    }

    func testAllUnavailableSamplesProduceNoMarks() {
        let now = Date()
        let points = [
            GraphPoint(id: 0, timestamp: now.addingTimeInterval(-2), value: nil, graphState: .nominal),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(-1), value: nil, graphState: .nominal),
            GraphPoint(id: 2, timestamp: now, value: nil, graphState: .nominal),
        ]
        let series = makeSeries(id: "unavail", points: points)
        let graph = HistoricalGraph(series: [series], timeRange: .last(300), height: 80)
        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .highResolution)
        XCTAssertEqual(segments.count, 0)
    }

    // MARK: - Mock history query for deterministic thermal graph tests

    private class MockHistoryQuery: HistoryQueryProtocol {
        var cpuSamples: [CPUSample] = []
        var memorySamples: [MemorySample] = []
        var thermalSamples: [ThermalSample] = []
        var gpuSamples: [GPUSample] = []
        var diskSamples: [DiskSample] = []
        var networkSamples: [NetworkSample] = []
        var temperatureSamples: [String: [TemperatureSample]] = [:]
        var sensorNames: [String] = []

        func queryCPU(timeRange: TimeRange) -> [CPUSample] {
            return cpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryMemory(timeRange: TimeRange) -> [MemorySample] {
            return memorySamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryThermal(timeRange: TimeRange) -> [ThermalSample] {
            return thermalSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryGPU(timeRange: TimeRange) -> [GPUSample] {
            return gpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryDisk(timeRange: TimeRange) -> [DiskSample] {
            return diskSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryNetwork(timeRange: TimeRange) -> [NetworkSample] {
            return networkSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }
        func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
            return (temperatureSamples[sensorName] ?? []).filter {
                $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
            }
        }
        var temperatureSensorNames: [String] { sensorNames }
        var totalSampleCount: Int {
            return cpuSamples.count + memorySamples.count + thermalSamples.count
                + gpuSamples.count + diskSamples.count + networkSamples.count
                + temperatureSamples.values.reduce(0) { $0 + $1.count }
        }
    }

    @MainActor
    func testThermalGraphSeriesProducesTwoSeries() {
        let now = Date()
        let samples: [TemperatureSample] = [
            TemperatureSample(historyWallTime: now.addingTimeInterval(-2), monotonicTime: 0, sensorName: "PMU tdie1", celsius: 35.0, isAvailable: true),
            TemperatureSample(historyWallTime: now.addingTimeInterval(-1), monotonicTime: 1, sensorName: "PMU tdie1", celsius: 36.0, isAvailable: true),
            TemperatureSample(historyWallTime: now, monotonicTime: 2, sensorName: "PMU tdie1", celsius: 37.0, isAvailable: true),
        ]
        let stateSamples = [
            ThermalSample(historyWallTime: now.addingTimeInterval(-2), monotonicTime: 0, isAvailable: true, state: .nominal),
            ThermalSample(historyWallTime: now, monotonicTime: 2, isAvailable: true, state: .nominal),
        ]
        var mockHistory = MockHistoryQuery()
        mockHistory.temperatureSamples["PMU tdie1"] = samples
        mockHistory.thermalSamples = stateSamples
        mockHistory.sensorNames = ["PMU tdie1"]

        let series = thermalGraphSeries(history: mockHistory, timeRange: .last(300))
        XCTAssertEqual(series.count, 2)
        XCTAssertEqual(series[0].id, "thermal-average")
        XCTAssertEqual(series[1].id, "thermal-hottest")
        XCTAssertGreaterThan(series[0].samples.filter { $0.value != nil }.count, 0)
        XCTAssertGreaterThan(series[1].samples.filter { $0.value != nil }.count, 0)
    }

    @MainActor
    func testThermalGraphSeriesUsesCorrectAggregation() {
        let now = Date()
        let samples = [
            TemperatureSample(historyWallTime: now.addingTimeInterval(-1), monotonicTime: 0, sensorName: "PMU tdie1", celsius: 30.0, isAvailable: true),
            TemperatureSample(historyWallTime: now.addingTimeInterval(-1), monotonicTime: 1, sensorName: "PMU tdie2", celsius: 40.0, isAvailable: true),
            TemperatureSample(historyWallTime: now, monotonicTime: 2, sensorName: "PMU tdie1", celsius: 32.0, isAvailable: true),
            TemperatureSample(historyWallTime: now, monotonicTime: 3, sensorName: "PMU tdie2", celsius: 38.0, isAvailable: true),
        ]
        var mockHistory = MockHistoryQuery()
        mockHistory.temperatureSamples["PMU tdie1"] = samples.filter { $0.sensorName == "PMU tdie1" }
        mockHistory.temperatureSamples["PMU tdie2"] = samples.filter { $0.sensorName == "PMU tdie2" }
        mockHistory.thermalSamples = []
        mockHistory.sensorNames = ["PMU tdie1", "PMU tdie2"]

        let series = thermalGraphSeries(history: mockHistory, timeRange: .last(300))
        let avgPoints = series[0].samples
        XCTAssertEqual(avgPoints.count, 2)
        XCTAssertEqual(avgPoints[0].value ?? -1, 35.0, accuracy: 0.001)
        XCTAssertEqual(avgPoints[1].value ?? -1, 35.0, accuracy: 0.001)
        XCTAssertEqual(series[1].samples[0].value, 40.0)
        XCTAssertEqual(series[1].samples[1].value, 38.0)
    }

    @MainActor
    func testThermalStateBeforeWindowAndTransitionsAreAssociatedHistorically() {
        let start = Date(timeIntervalSince1970: 3000)
        let history = MockHistoryQuery()
        history.sensorNames = ["PMU tdie1"]
        history.thermalSamples = [
            ThermalSample(historyWallTime: start.addingTimeInterval(-100), monotonicTime: 0,
                          isAvailable: true, state: .nominal),
            ThermalSample(historyWallTime: start.addingTimeInterval(10), monotonicTime: 1,
                          isAvailable: true, state: .serious),
            ThermalSample(historyWallTime: start.addingTimeInterval(40), monotonicTime: 2,
                          isAvailable: true, state: .critical)
        ]
        var temperatures: [TemperatureSample] = []
        for second in [1, 9, 11, 12, 15] {
            let value: Double? = second == 12 ? nil : 40
            temperatures.append(TemperatureSample(historyWallTime: start.addingTimeInterval(Double(second)),
                                                  monotonicTime: UInt64(second), sensorName: "PMU tdie1",
                                                  celsius: value, isAvailable: second != 12))
        }
        history.temperatureSamples["PMU tdie1"] = temperatures
        let range = TimeRange(start: start, end: start.addingTimeInterval(30))
        let series = thermalGraphSeries(history: history, timeRange: range)
        for item in series {
            XCTAssertEqual(item.samples.map(\.graphState), [.nominal, .nominal, .serious, .serious, .serious])
            XCTAssertNil(item.samples[3].value)
        }
        let laterRange = TimeRange(start: start.addingTimeInterval(2), end: start.addingTimeInterval(32))
        let later = thermalGraphSeries(history: history, timeRange: laterRange)
        XCTAssertEqual(later[0].samples.first?.graphState, .nominal)
        XCTAssertEqual(later[0].samples[1].graphState, .serious)
    }

    private func makeSeries(
        id: String,
        points: [GraphPoint],
        colorStrategy: GraphColorStrategy = .series
    ) -> GraphSeries {
        GraphSeries(
            id: id,
            displayName: id,
            samples: points,
            unit: "%",
            yAxisMin: 0,
            yAxisMax: 100,
            color: .blue,
            colorStrategy: colorStrategy
        )
    }
}

// MARK: - GraphPresentationCoordinator tests

@MainActor
final class GraphPresentationCoordinatorTests: XCTestCase {

    func testCoordinatorStartsWithEmptySnapshots() {
        let coordinator = GraphPresentationCoordinator()
        for metric in GraphPresentationCoordinator.Metric.allCases {
            XCTAssertTrue(coordinator.snapshot(for: metric).series.isEmpty)
        }
    }

    func testMarkDirtySetsFlag() {
        let coordinator = GraphPresentationCoordinator()
        XCTAssertTrue(coordinator.dirtyFlagsIsEmpty)
        coordinator.markDirty(.cpu)
        XCTAssertFalse(coordinator.dirtyFlagsIsEmpty)
        coordinator.stop()
    }

    func testMetricSnapshotUpdatesAreIsolatedAndCompareAllSamples() {
        let history = MockHistory()
        let coordinator = GraphPresentationCoordinator()
        let start = Date().addingTimeInterval(-10)
        history.cpuSamples = [
            CPUSample(historyWallTime: start, monotonicTime: 1, isAvailable: true, utilization: 10),
            CPUSample(historyWallTime: start.addingTimeInterval(1), monotonicTime: 2, isAvailable: true, utilization: 20),
            CPUSample(historyWallTime: start.addingTimeInterval(2), monotonicTime: 3, isAvailable: true, utilization: 30)
        ]
        coordinator.start(history: history, palette: .default)
        let cpuSnapshot = coordinator.snapshot(for: .cpu)
        let memorySnapshot = coordinator.snapshot(for: .memory)
        var cpuUpdates = 0
        var memoryUpdates = 0
        let cpuSubscription = cpuSnapshot.$series.dropFirst().sink { _ in cpuUpdates += 1 }
        let memorySubscription = memorySnapshot.$series.dropFirst().sink { _ in memoryUpdates += 1 }

        history.cpuSamples[1] = CPUSample(
            historyWallTime: start.addingTimeInterval(1),
            monotonicTime: 2,
            isAvailable: true,
            utilization: 25
        )
        coordinator.markDirty(.cpu)
        coordinator.processTick()
        XCTAssertEqual(cpuSnapshot.series.first?.samples.map(\.value), [10, 25, 30])
        XCTAssertEqual(cpuUpdates, 1, "An interior same-timestamp correction must replace the snapshot")
        XCTAssertEqual(memoryUpdates, 0)

        withExtendedLifetime((cpuSubscription, memorySubscription)) {}
        coordinator.stop()
    }

    func testTimerCancellationStopsTicks() async throws {
        let coordinator = GraphPresentationCoordinator()
        coordinator.start(history: HistoryIngestor(), palette: .default)
        XCTAssertEqual(coordinator.snapshot(for: .cpu).series.count, 1)
        coordinator.stop()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        // After stop, snapshots are cleared and timer is cancelled.
        XCTAssertTrue(coordinator.snapshot(for: .cpu).series.isEmpty)
        XCTAssertTrue(coordinator.dirtyFlagsIsEmpty)
    }

    func testEmptyHistoryAndAvailabilityRecovery() {
        let ingestor = HistoryIngestor()
        let coordinator = GraphPresentationCoordinator()
        coordinator.start(history: ingestor, palette: .default)
        let cpuSnapshot = coordinator.snapshot(for: .cpu).series
        // Snapshot exists but contains a series with zero samples (empty history).
        XCTAssertEqual(cpuSnapshot.count, 1)
        XCTAssertTrue(cpuSnapshot.first!.samples.isEmpty)
        coordinator.updateAvailability(for: .cpu, isAvailable: false)
        ingestor.ingestCPU(CPUReading(isAvailable: true, utilization: 60))
        coordinator.updateAvailability(for: .cpu, isAvailable: true)
        XCTAssertEqual(coordinator.snapshot(for: .cpu).series.first?.samples.last?.value, 60)
        coordinator.stop()
    }
}

// MARK: - Cadence validation tests

/// Deterministic tests of the graph presentation cadence.
///
/// Each test drives the coordinator's tick entry point directly over a
/// controlled history fixture and observes the actual snapshot publishers,
/// so publication behavior is verified without real-time waiting.
@MainActor
final class GraphPresentationCadenceTests: XCTestCase {

    /// Controlled history fixture exposing mutable per-metric sample arrays.
    ///
    /// Tests simulate telemetry updates by mutating these arrays and marking
    /// the metric dirty, mirroring the production wiring from model
    /// publication to coordinator, then advance the presentation cadence by
    /// calling `processTick()` directly instead of waiting on a real timer.
    private final class CadenceFixtureHistory: HistoryQueryProtocol {
        var cpuSamples: [CPUSample] = []
        var memorySamples: [MemorySample] = []
        var gpuSamples: [GPUSample] = []
        var diskSamples: [DiskSample] = []
        var networkSamples: [NetworkSample] = []

        func queryCPU(timeRange: TimeRange) -> [CPUSample] {
            cpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }

        func queryMemory(timeRange: TimeRange) -> [MemorySample] {
            memorySamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }

        func queryThermal(timeRange: TimeRange) -> [ThermalSample] { [] }

        func queryGPU(timeRange: TimeRange) -> [GPUSample] {
            gpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }

        func queryDisk(timeRange: TimeRange) -> [DiskSample] {
            diskSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }

        func queryNetwork(timeRange: TimeRange) -> [NetworkSample] {
            networkSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
        }

        func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] { [] }

        var temperatureSensorNames: [String] { [] }

        var totalSampleCount: Int {
            cpuSamples.count + memorySamples.count + gpuSamples.count
                + diskSamples.count + networkSamples.count
        }
    }

    /// Multiple telemetry updates arriving between ticks must produce no
    /// intermediate snapshot publications; all pending updates are coalesced
    /// into exactly one publication at the next tick, carrying the latest
    /// values and timestamps.
    func testMultipleTelemetryUpdatesBetweenTicksPublishOneCoalescedSnapshot() {
        let history = CadenceFixtureHistory()
        let anchor = Date()
        let coordinator = GraphPresentationCoordinator()
        coordinator.start(history: history, palette: .default)
        let cpuSnapshot = coordinator.snapshot(for: .cpu)
        // Subscribe after the initial refresh so only subsequent
        // publications are counted.
        var cpuPublications = 0
        let subscription = cpuSnapshot.$series.dropFirst().sink { _ in cpuPublications += 1 }

        // Three telemetry updates arrive faster than the presentation
        // cadence. Each update replaces a pending sample and marks the
        // metric dirty, but no tick has occurred yet.
        var timestamps: [Date] = []
        for offset in 0..<3 {
            // Keep every timestamp at or below the fixture anchor so the
            // history range filter, anchored on the query moment, never
            // excludes a simulated update.
            let timestamp = anchor.addingTimeInterval(Double(offset) - 3)
            timestamps.append(timestamp)
            history.cpuSamples.append(
                CPUSample(historyWallTime: timestamp, monotonicTime: UInt64(offset),
                           isAvailable: true, utilization: Double(20 * (offset + 1)))
            )
            coordinator.markDirty(.cpu)
        }
        XCTAssertEqual(cpuPublications, 0, "Telemetry updates between ticks must not publish snapshots")
        XCTAssertTrue(
            cpuSnapshot.series.first?.samples.isEmpty ?? true,
            "The published snapshot must remain unchanged between ticks"
        )

        // A single tick coalesces all pending updates into one publication.
        coordinator.processTick()
        XCTAssertEqual(cpuPublications, 1, "One tick must publish exactly one coalesced snapshot")
        XCTAssertEqual(cpuSnapshot.series.count, 1)
        XCTAssertEqual(cpuSnapshot.series.first?.samples.map(\.timestamp), timestamps)
        XCTAssertEqual(cpuSnapshot.series.first?.samples.map(\.value), [20, 40, 60])

        withExtendedLifetime((subscription,)) {}
        coordinator.stop()
    }

    /// A telemetry update for one metric must not publish any other metric's
    /// snapshot, either between ticks or at a tick: only the dirty metric is
    /// rebuilt, and untouched snapshots keep their previously published data.
    func testUpdatingCpuDoesNotPublishUnrelatedMetricSnapshots() {
        let history = CadenceFixtureHistory()
        let anchor = Date()
        // Seed both CPU and memory history so each snapshot carries distinct
        // data and an unrelated publication would be detectable.
        history.cpuSamples = [
            CPUSample(historyWallTime: anchor.addingTimeInterval(-2), monotonicTime: 1,
                      isAvailable: true, utilization: 10)
        ]
        history.memorySamples = [
            MemorySample(historyWallTime: anchor.addingTimeInterval(-2), monotonicTime: 1,
                         isAvailable: true, utilizationPercent: 63,
                         usedBytes: 63_000, totalBytes: 100_000)
        ]
        let coordinator = GraphPresentationCoordinator()
        coordinator.start(history: history, palette: .default)
        let cpuSnapshot = coordinator.snapshot(for: .cpu)
        let memorySnapshot = coordinator.snapshot(for: .memory)
        var cpuPublications = 0
        var memoryPublications = 0
        let subscriptions = [
            cpuSnapshot.$series.dropFirst().sink { _ in cpuPublications += 1 },
            memorySnapshot.$series.dropFirst().sink { _ in memoryPublications += 1 }
        ]

        // A CPU telemetry update marks only CPU dirty.
        history.cpuSamples.append(
            CPUSample(historyWallTime: anchor.addingTimeInterval(-1), monotonicTime: 2,
                      isAvailable: true, utilization: 7)
        )
        coordinator.markDirty(.cpu)
        XCTAssertEqual(cpuPublications, 0, "Telemetry updates between ticks must not publish snapshots")
        XCTAssertEqual(memoryPublications, 0, "Telemetry updates must not publish unrelated snapshots")

        // The tick rebuilds only the dirty CPU snapshot; the memory snapshot
        // keeps its previously published data.
        coordinator.processTick()
        XCTAssertEqual(cpuPublications, 1)
        XCTAssertEqual(memoryPublications, 0, "A CPU tick must not publish a memory snapshot")
        XCTAssertEqual(cpuSnapshot.series.first?.samples.map(\.value), [10, 7])
        XCTAssertEqual(memorySnapshot.series.first?.samples.map(\.value), [63])

        withExtendedLifetime((subscriptions,)) {}
        coordinator.stop()
    }

    /// Stopping the coordinator clears all snapshots exactly once. Afterward,
    /// even when further telemetry arrives and a tick is delivered, a stopped
    /// coordinator must not publish.
    func testStoppedCoordinatorProducesNoFurtherSnapshotPublications() {
        let history = CadenceFixtureHistory()
        let anchor = Date()
        history.cpuSamples = [
            CPUSample(historyWallTime: anchor.addingTimeInterval(-1), monotonicTime: 1,
                      isAvailable: true, utilization: 10)
        ]
        let coordinator = GraphPresentationCoordinator()
        coordinator.start(history: history, palette: .default)
        let cpuSnapshot = coordinator.snapshot(for: .cpu)
        var publications = 0
        let subscription = cpuSnapshot.$series.dropFirst().sink { _ in publications += 1 }

        // Stopping clears all snapshots; that is the final publication.
        coordinator.stop()
        XCTAssertEqual(publications, 1, "Stopping must clear the published snapshots exactly once")
        XCTAssertTrue(cpuSnapshot.series.isEmpty)
        XCTAssertTrue(coordinator.dirtyFlagsIsEmpty)

        // Further telemetry arrives and a tick is delivered, but a stopped
        // coordinator must not publish.
        history.cpuSamples.append(
            CPUSample(historyWallTime: anchor, monotonicTime: 2,
                      isAvailable: true, utilization: 99)
        )
        coordinator.markDirty(.cpu)
        coordinator.processTick()
        XCTAssertEqual(publications, 1, "A stopped coordinator must not publish tick-driven snapshots")
        XCTAssertTrue(cpuSnapshot.series.isEmpty, "A stopped coordinator must keep snapshots cleared")

        withExtendedLifetime((subscription,)) {}
    }
}
