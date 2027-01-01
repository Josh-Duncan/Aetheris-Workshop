import XCTest
import SwiftUI
@testable import Macroscope

@MainActor
final class PerformanceStatusTests: XCTestCase {
    func testApprovedBoundariesAndTransitions() {
        let thresholds = PerformanceThresholds.default
        let values: [Double?] = [nil, 69.9, 70, 84.9, 85, 94.9, 95, 110, 85, 70, 0, nil]
        let expected: [PerformanceStatus] = [
            .unknown, .normal, .warning, .warning, .elevated, .elevated,
            .critical, .critical, .elevated, .warning, .normal, .unknown
        ]
        XCTAssertEqual(values.map { thresholds.assess($0) }, expected)
        XCTAssertEqual([69.9, 70, 69.9, 70].map { thresholds.assess($0) },
                       [.normal, .warning, .normal, .warning])
    }

    private func interface(_ name: String = "en8", rx: UInt64 = 0, tx: UInt64 = 0,
                           speed: Double? = 1_000_000_000, fullDuplex: Bool = true,
                           eligible: Bool = true, type: InterfaceType = .physical,
                           countersAvailable: Bool = true, mediaInactive: Bool = false,
                           medium: NetworkMedium = .ethernet) -> NetworkInterfaceStats {
        NetworkInterfaceStats(identifier: name, interfaceType: type, isEligible: eligible,
                              exclusionReason: nil, receivedBytes: rx, transmittedBytes: tx,
                              countersAvailable: countersAvailable,
                              link: speed.map { NetworkLink(bitsPerSecond: $0, fullDuplex: fullDuplex) },
                              mediaInactive: mediaInactive, medium: medium)
    }

    private func status(_ previous: [NetworkInterfaceStats], _ current: [NetworkInterfaceStats],
                        elapsed: Double = 1) -> PerformanceStatus {
        let assessments = assessNetworkInterfaces(previous: previous, current: current, elapsed: elapsed)
        return NetworkReading(isAvailable: true, receiveBytesPerSecond: 0,
                              transmitBytesPerSecond: 0, interfaces: current,
                              interfaceAssessments: assessments).status
    }

    func testNegotiatedCapacityAndExactBoundaries() {
        for capacity in [1_000_000_000.0, 2_500_000_000, 10_000_000_000] {
            let baseline = interface(speed: capacity)
            for (fraction, expected): (Double, PerformanceStatus) in [
                (0.50, .normal), (0.70, .warning), (0.85, .elevated), (0.95, .critical)
            ] {
                let bytes = UInt64(capacity / 8 * fraction)
                XCTAssertEqual(status([baseline], [interface(rx: bytes, speed: capacity)]), expected)
            }
        }
        XCTAssertEqual(status([interface(speed: 1_000_000_000)],
                              [interface(rx: 112_500_000, speed: 1_000_000_000)]), .elevated)
    }

    func testFullDuplexDirectionsAreAssessedIndependently() {
        let baseline = interface()
        XCTAssertEqual(status([baseline], [interface(rx: 87_500_000)]), .warning)
        XCTAssertEqual(status([baseline], [interface(tx: 106_250_000)]), .elevated)
        XCTAssertEqual(status([baseline], [interface(rx: 75_000_000, tx: 75_000_000)]), .normal)
        let assessment = assessNetworkInterfaces(previous: [baseline],
                                                  current: [interface(rx: 87_500_000)], elapsed: 2)[0]
        XCTAssertEqual(assessment.receiveBytesPerSecond, 43_750_000)
        XCTAssertEqual(assessment.status, .normal)
    }

    func testMultipleInterfacesAndUnknownCapacity() {
        let old = [interface("en8"), interface("en9", speed: 2_500_000_000)]
        let current = [interface("en8", rx: 87_500_000),
                       interface("en9", tx: 296_875_000, speed: 2_500_000_000)]
        XCTAssertEqual(status(old, current), .critical)
        XCTAssertEqual(status([interface("en8"), interface("en0", speed: nil)],
                              [interface("en8", rx: 87_500_000), interface("en0", speed: nil)]), .unknown)
        XCTAssertEqual(status([interface(fullDuplex: false)], [interface(fullDuplex: false)]), .unknown)
    }

    func testInterfaceChangesUnavailableCountersAndResetsRemainUnknown() {
        XCTAssertEqual(status([interface()], [interface("en9")]), .unknown)
        XCTAssertEqual(status([interface()], [interface(eligible: false)]), .unknown)
        XCTAssertEqual(status([interface()], [interface(countersAvailable: false)]), .unknown)
        XCTAssertEqual(status([interface(rx: 10)], [interface(rx: 9)]), .unknown)
        XCTAssertEqual(status([interface(tx: UInt64.max)], [interface(tx: 0)]), .unknown)
        XCTAssertEqual(status([interface()], [interface()], elapsed: .nan), .unknown)
        XCTAssertEqual(status([interface(speed: 1_000_000_000)],
                              [interface(speed: 2_500_000_000)]), .unknown)
        XCTAssertEqual(status([interface("utun0", type: .tunnel)],
                              [interface("utun0", type: .tunnel)]), .unknown)
    }

    func testInactiveInterfacesDoNotMaskActiveStatusUnlessTrafficOrStateChanges() {
        let inactive = interface("en1", speed: nil, mediaInactive: true)
        XCTAssertEqual(status([interface(), inactive], [interface(rx: 87_500_000), inactive]), .warning)
        XCTAssertEqual(status([interface(), inactive],
                              [interface(), interface("en1", rx: 1, speed: nil, mediaInactive: true)]), .unknown)
        XCTAssertEqual(status([interface(), inactive],
                              [interface(), interface("en1", speed: 1_000_000_000)]), .unknown)
        XCTAssertEqual(status([inactive], [inactive]), .unknown)
    }

    func testWiFiWithoutCapacityDoesNotMaskEthernetOrChangeSelection() {
        let ethernet = interface()
        let wifi = interface("en0", speed: nil, medium: .other)
        let current = [interface(rx: 87_500_000), interface("en0", rx: 100, speed: nil, medium: .other)]
        XCTAssertEqual(status([ethernet, wifi], current), .warning)
        XCTAssertEqual(status([ethernet], current), .warning)
        XCTAssertEqual(status([wifi], [wifi]), .unknown)
    }

    func testMultipleEthernetSelectsHighestUtilizationDeterministically() {
        let previous = [interface("en8"), interface("en9", speed: 10_000_000_000)]
        let current = [interface("en8", rx: 106_250_000),
                       interface("en9", tx: 875_000_000, speed: 10_000_000_000)]
        let assessments = assessNetworkInterfaces(previous: previous, current: current, elapsed: 1)
        let reading = NetworkReading(isAvailable: true, receiveBytesPerSecond: 50, transmitBytesPerSecond: 30,
                                     interfaces: current, interfaceAssessments: assessments)
        XCTAssertEqual(reading.status, .elevated)
        XCTAssertEqual(reading.statusAssessment?.identifier, "en8")
        XCTAssertEqual(reading.statusSourceLabel, "Status: Ethernet (en8)")

        let tied = [interface("en8", rx: 87_500_000),
                    interface("en9", tx: 875_000_000, speed: 10_000_000_000)]
        let reversed = assessNetworkInterfaces(previous: previous.reversed(), current: tied.reversed(), elapsed: 1)
        let tieReading = NetworkReading(isAvailable: true, receiveBytesPerSecond: 0, transmitBytesPerSecond: 0,
                                        interfaces: tied, interfaceAssessments: reversed)
        XCTAssertEqual(tieReading.statusAssessment?.identifier, "en8")
        XCTAssertEqual(status(previous, [current[0], interface("en9", speed: nil)]), .unknown)
    }

    func testNetworkCardPreservesAggregateAndShowsStatusSource() {
        let ethernet = interface()
        let current = interface(rx: 87_500_000)
        let assessments = assessNetworkInterfaces(previous: [ethernet], current: [current], elapsed: 1)
        let reading = NetworkReading(isAvailable: true, receiveBytesPerSecond: 120_000_000,
                                     transmitBytesPerSecond: 30_000_000, interfaces: [current],
                                     interfaceAssessments: assessments)
        let card = LiveMetricCard.network(NetworkModel(), history: HistoryIngestor(), readingOverride: reading)
        XCTAssertEqual(card.config.value, "150.00 MB/s")
        XCTAssertEqual(card.config.borderColor, .yellow)
        XCTAssertEqual(card.config.accentColor, MetricPalette.default.network)
        XCTAssertEqual(card.config.secondaryDetails.map(\.text),
                       ["Recv: 120.00 MB/s", "Xmit: 30.00 MB/s", "Status: Ethernet (en8)"])
        XCTAssertEqual(card.config.secondaryDetails[0].color, MetricPalette.default.incoming)
        XCTAssertEqual(card.config.secondaryDetails[1].color, MetricPalette.default.outgoing)
        let sample = NetworkSample(historyWallTime: Date(), monotonicTime: 1, isAvailable: true,
                                   receiveBytesPerSecond: 50, transmitBytesPerSecond: 20)
        let series = LiveMetricCard.networkGraphSeries(from: [sample], palette: .default)
        XCTAssertEqual(series.map(\.color), [MetricPalette.default.incoming, MetricPalette.default.outgoing])
        XCTAssertEqual(series.map { $0.samples.first?.value }, [50, 20])
    }
    func testInvalidMeasurementsCapacityAndFreshnessAreUnknown() {
        let thresholds = PerformanceThresholds.default
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(thresholds.assess(value), .unknown)
            XCTAssertEqual(thresholds.temperature(value), .unknown)
        }
        XCTAssertEqual(thresholds.assess(50, available: false), .unknown)
        XCTAssertEqual(thresholds.assess(50, stale: true), .unknown)
        XCTAssertEqual(thresholds.utilization(50, capacity: nil), .unknown)
        XCTAssertEqual(thresholds.utilization(50, capacity: 0), .unknown)
        XCTAssertEqual(thresholds.utilization(-1, capacity: 100), .unknown)
        XCTAssertEqual(thresholds.utilization(101, capacity: 100), .unknown)
        XCTAssertEqual(thresholds.temperature(-50), .unknown)
        XCTAssertEqual(thresholds.temperature(150), .unknown)
        XCTAssertEqual(PerformanceThresholds(warning: 85, elevated: 70, critical: 95).assess(1), .unknown)
    }

    func testStatusColors() {
        XCTAssertEqual([PerformanceStatus.normal, .warning, .elevated, .critical, .unknown].map(\.color),
                       [.green, .yellow, .orange, .red, .gray])
    }

    func testIndependentCardsAndUnknownCapacities() {
        let history = HistoryIngestor()
        let cpu = CPUModel()
        cpu.reading = CPUReading(isAvailable: true, utilization: 70)
        let memory = MemoryModel()
        memory.reading = MemoryReading(isAvailable: true, totalBytes: 100, usedBytes: 85, utilizationPercent: 85)
        let cpuCard = LiveMetricCard.cpu(cpu, history: history)
        let memoryCard = LiveMetricCard.memory(memory, history: history)
        XCTAssertEqual(cpuCard.config.borderColor, .yellow)
        XCTAssertEqual(memoryCard.config.borderColor, .orange)
        XCTAssertEqual(cpuCard.config.accentColor, MetricPalette.default.cpu)
        XCTAssertEqual(memoryCard.config.accentColor, MetricPalette.default.memory)
        XCTAssertEqual(LiveMetricCard.gpu(GPUModel(), history: history).config.borderColor, .gray)
        XCTAssertEqual(LiveMetricCard.disk(DiskModel(), history: history).config.borderColor, .gray)
        XCTAssertEqual(LiveMetricCard.network(NetworkModel(), history: history).config.borderColor, .gray)
        memory.reading = MemoryReading(isAvailable: true, totalBytes: nil, usedBytes: 85, utilizationPercent: 85)
        XCTAssertEqual(LiveMetricCard.memory(memory, history: history).config.borderColor, .gray)
    }

    func testGPUDeviceThresholdsAndIndependentSeries() {
        let model = GPUModel()
        let history = HistoryIngestor()
        let cases: [(Double, Color)] = [
            (0, .green), (69.9, .green), (70, .yellow), (84.9, .yellow),
            (85, .orange), (94.9, .orange), (95, .red), (100, .red)
        ]
        for (device, expected) in cases {
            let reading = GPUReading(isAvailable: true, deviceUtilization: device,
                                     rendererUtilization: 100, tilerUtilization: 0)
            let card = LiveMetricCard.gpu(model, history: history, readingOverride: reading)
            XCTAssertEqual(card.config.borderColor, expected)
            XCTAssertEqual(card.config.accentColor, Color(red: 216 / 255, green: 165 / 255, blue: 185 / 255))
            XCTAssertEqual(card.config.state, .active)
        }
        let deviceOnly = GPUReading(isAvailable: true, deviceUtilization: 85,
                                    rendererUtilization: nil, tilerUtilization: nil)
        let card = LiveMetricCard.gpu(model, history: history, readingOverride: deviceOnly)
        XCTAssertEqual(card.config.borderColor, .orange)
        XCTAssertEqual(card.config.value, "85")
        let sample = GPUSample(historyWallTime: Date(), monotonicTime: 1, isAvailable: true,
                               deviceUtilization: 70, rendererUtilization: 25, tilerUtilization: 10)
        let series = LiveMetricCard.gpuGraphSeries(from: [sample], palette: .default)
        XCTAssertEqual(series.map(\.id), ["gpu-device", "gpu-renderer", "gpu-tiler"])
        XCTAssertEqual(series.map(\.color), [MetricPalette.default.gpu, MetricPalette.default.cpu,
                                             MetricPalette.default.gpuTiler])
        XCTAssertEqual(series.map { $0.samples.first?.value }, [70, 25, 10])
    }

    func testGPUDeviceMissingInvalidOrUnavailableIsUnknown() {
        let model = GPUModel()
        let history = HistoryIngestor()
        for device: Double? in [nil, -1, 100.1, .nan, .infinity, -.infinity] {
            let reading = GPUReading(isAvailable: true, deviceUtilization: device,
                                     rendererUtilization: 80, tilerUtilization: 90)
            let card = LiveMetricCard.gpu(model, history: history, readingOverride: reading)
            XCTAssertEqual(card.config.borderColor, .gray)
            XCTAssertEqual(card.config.value, "N/A")
            XCTAssertEqual(card.config.state, .unavailable)
        }
        let unavailable = GPUReading(isAvailable: false, deviceUtilization: 40,
                                     rendererUtilization: 80, tilerUtilization: 90)
        XCTAssertEqual(LiveMetricCard.gpu(model, history: history, readingOverride: unavailable).config.borderColor, .gray)
    }

    func testDiskWithoutCapacityRemainsUnknownAndPreservesThroughput() {
        let model = DiskModel()
        let history = HistoryIngestor()
        for (read, write) in [(0.0, 0.0), (70_000_000, 30_000_000), (950_000_000, 50_000_000)] {
            let reading = DiskReading(isAvailable: true, readBytesPerSecond: read,
                                      writeBytesPerSecond: write, devices: nil)
            let card = LiveMetricCard.disk(model, history: history, readingOverride: reading)
            XCTAssertEqual(card.config.borderColor, .gray)
            XCTAssertEqual(card.config.accentColor, MetricPalette.default.disk)
            XCTAssertEqual(card.config.value, formatByteRate(read + write))
            XCTAssertEqual(card.config.secondaryDetails.map(\.color),
                           [MetricPalette.default.incoming, MetricPalette.default.outgoing])
        }
        let missing = DiskReading(isAvailable: false, readBytesPerSecond: nil,
                                  writeBytesPerSecond: nil, devices: nil)
        let card = LiveMetricCard.disk(model, history: history, readingOverride: missing)
        XCTAssertEqual(card.config.borderColor, .gray)
        XCTAssertEqual(card.config.state, .unavailable)
    }

    func testDiskDirectionalHistoryPreservesValuesAndGaps() {
        let now = Date()
        let samples = [
            DiskSample(historyWallTime: now, monotonicTime: 1, isAvailable: true,
                       readBytesPerSecond: 50, writeBytesPerSecond: 20),
            DiskSample(historyWallTime: now.addingTimeInterval(1), monotonicTime: 2, isAvailable: false,
                       readBytesPerSecond: nil, writeBytesPerSecond: nil)
        ]
        let series = LiveMetricCard.diskGraphSeries(from: samples, palette: .default)
        XCTAssertEqual(series.map(\.id), ["disk-read", "disk-write"])
        XCTAssertEqual(series.map(\.color), [MetricPalette.default.incoming, MetricPalette.default.outgoing])
        XCTAssertEqual(series[0].samples.map(\.value), [50, nil])
        XCTAssertEqual(series[1].samples.map(\.value), [20, nil])
    }

    func testTemperatureGraphColorsRecordedValuesNotAppleState() {
        let start = Date(timeIntervalSince1970: 1000)
        let values: [Double?] = [60, 70, 85, 95, 150, 60, nil, 60]
        let points = values.enumerated().map { index, value in
            GraphPoint(id: index, timestamp: start.addingTimeInterval(Double(index) * 10),
                       value: value, graphState: .critical)
        }
        let series = GraphSeries(id: "temp", displayName: "temp", samples: points, unit: "°C",
                                 yAxisMin: 0, yAxisMax: 100, color: .gray,
                                 colorStrategy: .temperature)
        let graph = HistoricalGraph(series: [series], timeRange: TimeRange(start: start, end: start.addingTimeInterval(60)),
                                    height: 80, renderingMode: .highResolution)
        XCTAssertEqual(graph.buildSegments(for: series, rendered: points, renderingMode: .highResolution).map(\.color),
                       [.green, .yellow, .orange, .red, .gray])
        let averaged = HistoricalGraph(series: [series], timeRange: TimeRange(start: start, end: start.addingTimeInterval(60)),
                                       height: 80)
        XCTAssertEqual(averaged.buildSegments(for: series, rendered: averaged.renderSamples(series)).map(\.color),
                       [.green, .yellow, .orange, .red, .gray])
    }

    func testAveragingPreservesTemperatureTransitionsWithinBucketAndGaps() {
        let start = Date(timeIntervalSince1970: 997.5)
        let values: [Double?] = [69, 70, 85, 95, nil, 60]
        let points = values.enumerated().map { index, value in
            GraphPoint(id: index, timestamp: start.addingTimeInterval(Double(index)), value: value)
        }
        let series = GraphSeries(id: "temp", displayName: "temp", samples: points, unit: "°C",
                                 yAxisMin: 0, yAxisMax: 100, color: .gray,
                                 colorStrategy: .temperature)
        let graph = HistoricalGraph(series: [series], timeRange: TimeRange(start: start, end: start.addingTimeInterval(30)),
                                    height: 80)
        let rendered = graph.renderSamples(series)
        XCTAssertEqual(rendered.map(\.value), values)
        XCTAssertEqual(graph.buildSegments(for: series, rendered: rendered).map(\.color),
                       [.green, .yellow, .orange])
    }

    #if DEBUG
    func testDiagnosticFixturesIncludeIndependentStatusesAndTransitions() {
        let statuses = StatusDiagnostics.sequence.map { PerformanceThresholds.default.utilization($0, capacity: 100) }
        XCTAssertEqual(statuses, [.unknown, .normal, .warning, .elevated, .critical,
                                  .elevated, .warning, .normal, .unknown])
        let scenario = StatusDiagnostics(step: 1, anchor: Date())
        XCTAssertEqual(scenario.temperatureCard(index: 0).config.borderColor, .green)
        XCTAssertEqual(scenario.temperatureCard(index: 1).config.borderColor, .yellow)
        XCTAssertEqual(scenario.temperatureCard(index: 2).config.borderColor, .orange)
        let disk = LiveMetricCard.disk(DiskModel(), history: HistoryIngestor())
        let missingCapacity = StatusDiagnostics(step: 6, anchor: Date()).card(disk, metric: .disk)
        XCTAssertEqual(missingCapacity.config.borderColor, .gray)
        XCTAssertEqual(missingCapacity.config.secondaryDetail, "simulated missing capacity")
    }

    func testGPUFixtureUsesLiveAdapterAcrossStatusTransitions() {
        let model = GPUModel()
        let history = HistoryIngestor()
        let steps = [7, 8, 0, 1, 2, 3, 4, 5, 7]
        let colors: [Color] = [.green, .yellow, .orange, .red, .orange, .yellow, .green, .gray, .green]
        for (step, color) in zip(steps, colors) {
            let fixture = StatusDiagnostics(step: step, anchor: Date())
            let card = LiveMetricCard.gpu(model, history: history, readingOverride: fixture.gpuReading)
            XCTAssertEqual(fixture.card(card, metric: .gpu).config.borderColor, color)
        }
    }

    func testDiskFixtureUsesThroughputAndSimulatedBorderTransitions() {
        let model = DiskModel()
        let history = HistoryIngestor()
        let steps = [3, 7, 8, 0, 1, 2, 3, 4, 3]
        let colors: [Color] = [.green, .yellow, .orange, .red, .orange, .yellow, .green, .gray, .green]
        for (step, color) in zip(steps, colors) {
            let fixture = StatusDiagnostics(step: step, anchor: Date())
            let liveCard = LiveMetricCard.disk(model, history: history, readingOverride: fixture.diskReading)
            XCTAssertEqual(liveCard.config.borderColor, .gray)
            let card = fixture.card(liveCard, metric: .disk)
            XCTAssertEqual(card.config.borderColor, color)
            XCTAssertEqual(card.config.value, liveCard.config.value)
            XCTAssertEqual(card.config.accentColor, MetricPalette.default.disk)
            if fixture.diskReading.isAvailable {
                XCTAssertEqual(card.config.secondaryDetails.map(\.color),
                               [MetricPalette.default.incoming, MetricPalette.default.outgoing])
            }
        }
    }

    func testNetworkFixtureUsesEthernetAssessmentAcrossStates() {
        let model = NetworkModel()
        let history = HistoryIngestor()
        for (step, color) in [(2, Color.green), (1, .yellow), (0, .orange), (8, .red), (3, .gray)] {
            let fixture = StatusDiagnostics(step: step, anchor: Date())
            let card = LiveMetricCard.network(model, history: history, readingOverride: fixture.networkReading)
            let displayed = fixture.card(card, metric: .network)
            XCTAssertEqual(displayed.config.borderColor, color)
            XCTAssertEqual(displayed.config.accentColor, MetricPalette.default.network)
            XCTAssertEqual(displayed.config.secondaryDetails.last?.text, "Status: Ethernet (en42)")
        }
    }
    #endif
}
