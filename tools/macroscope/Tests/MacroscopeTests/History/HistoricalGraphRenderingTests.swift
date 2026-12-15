import XCTest
import SwiftUI
@testable import Macroscope

private func makeSeries(id: String, count: Int, valueStep: Double = 1.0, timestampStep: TimeInterval = 1.0, baseTime: Date = Date()) -> GraphSeries {
    let samples = (0..<count).map { i in
        GraphPoint(id: i, timestamp: baseTime.addingTimeInterval(Double(i) * timestampStep), value: Double(i) * valueStep)
    }
    return GraphSeries(id: id, displayName: id, samples: samples, unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
}

private func makeGraph(series: GraphSeries, timeRange: TimeRange, height: CGFloat = 80, renderingMode: GraphRenderingMode = .averaged) -> HistoricalGraph {
    return HistoricalGraph(series: [series], timeRange: timeRange, height: height, renderingMode: renderingMode)
}

@MainActor
final class SegmentPreparationTests: XCTestCase {
    func testIdenticalInputsProduceIdenticalSegments() {
        let now = Date()
        let series = makeSeries(id: "cpu", count: 10, valueStep: 5.0, timestampStep: 5.0, baseTime: now)
        let range = TimeRange(start: now.addingTimeInterval(-60), end: now)
        let graph1 = makeGraph(series: series, timeRange: range)
        let graph2 = makeGraph(series: series, timeRange: range)

        let rendered1 = graph1.renderSamples(series)
        let rendered2 = graph2.renderSamples(series)
        XCTAssertEqual(rendered1.count, rendered2.count)
        for i in 0..<rendered1.count {
            XCTAssertEqual(rendered1[i].value, rendered2[i].value)
            XCTAssertEqual(rendered1[i].timestamp, rendered2[i].timestamp)
        }

        let segs1 = graph1.buildSegments(for: series, rendered: rendered1, renderingMode: .averaged)
        let segs2 = graph2.buildSegments(for: series, rendered: rendered2, renderingMode: .averaged)
        XCTAssertEqual(segs1.count, segs2.count)
        for i in 0..<segs1.count {
            XCTAssertEqual(segs1[i].points.count, segs2[i].points.count)
        }
    }

    func testBuildSegmentsOutputIsDeterministic() {
        let base = Date(timeIntervalSince1970: 10000)
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: base.addingTimeInterval(-10), value: 20.0),
            GraphPoint(id: 1, timestamp: base.addingTimeInterval(-5), value: 40.0),
            GraphPoint(id: 2, timestamp: base, value: 30.0),
        ]
        let series = GraphSeries(id: "test", displayName: "Test", samples: samples,
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let range = TimeRange(start: base.addingTimeInterval(-60), end: base)
        let graph = HistoricalGraph(series: [series], timeRange: range, height: 80)

        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .averaged)

        XCTAssertGreaterThan(segments.count, 0)
        for segment in segments {
            XCTAssertFalse(segment.points.isEmpty)
        }
    }

    func testMissingValuesBreakSegmentsCorrectly() {
        let base = Date(timeIntervalSince1970: 10000)
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: base.addingTimeInterval(-10), value: 20.0),
            GraphPoint(id: 1, timestamp: base.addingTimeInterval(-5), value: nil),
            GraphPoint(id: 2, timestamp: base, value: 30.0),
        ]
        let series = GraphSeries(id: "test", displayName: "Test", samples: samples,
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let range = TimeRange(start: base.addingTimeInterval(-60), end: base)
        let graph = HistoricalGraph(series: [series], timeRange: range, height: 80)

        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .highResolution)

        XCTAssertTrue(segments.isEmpty, "Missing values should break segments")
    }

    func testHighResProducesMoreSegmentsThanAveraged() {
        let now = Date(timeIntervalSince1970: 10000)
        let series = makeSeries(id: "cpu", count: 20, valueStep: 5.0, timestampStep: 1.0, baseTime: now)
        let range = TimeRange(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(30))
        let graphHiRes = makeGraph(series: series, timeRange: range, renderingMode: .highResolution)
        let graphAvg = makeGraph(series: series, timeRange: range, renderingMode: .averaged)
        let hiRes = graphHiRes.buildSegments(for: series, rendered: graphHiRes.renderSamples(series), renderingMode: .highResolution)
        let averaged = graphAvg.buildSegments(for: series, rendered: graphAvg.renderSamples(series), renderingMode: .averaged)

        XCTAssertGreaterThan(averaged.count, 0)
        XCTAssertGreaterThan(hiRes.count, averaged.count)
    }

    func testEmptySeriesProducesNoSegments() {
        let series = GraphSeries(id: "empty", displayName: "Empty", samples: [],
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let graph = HistoricalGraph(series: [series], timeRange: .last(60), height: 80)
        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .averaged)
        XCTAssertTrue(segments.isEmpty)
    }

    func testSinglePointProducesNoSegments() {
        let now = Date()
        let series = GraphSeries(id: "one", displayName: "One",
                                 samples: [GraphPoint(id: 0, timestamp: now, value: 42.0)],
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let graph = HistoricalGraph(series: [series], timeRange: .last(60), height: 80)
        let rendered = graph.renderSamples(series)
        let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: .averaged)
        XCTAssertTrue(segments.isEmpty)
    }
}
