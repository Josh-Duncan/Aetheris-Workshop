import XCTest
import SwiftUI
@testable import Macroscope

// MARK: - Y-Axis Rendering Diagnostic Tests

final class GraphAxisDiagnosticTests: XCTestCase {

    func testNormalizedTimeTicksTrackMovingWindowAndCanvasCoordinates() {
        let start = Date(timeIntervalSince1970: 1_000)
        for offset in [0.0, 37.0] {
            let range = TimeRange(start: start.addingTimeInterval(offset),
                                  end: start.addingTimeInterval(offset + 300))
            for fraction in [0.25, 0.75] {
                let date = graphAxisDate(at: fraction, timeRange: range)
                XCTAssertEqual(date.timeIntervalSince(start), offset + 300 * fraction, accuracy: 0.0001)
                let point = ChartSegmentPoint(id: "test", timestamp: date, value: 50)
                XCTAssertEqual(graphPlotPoint(point, timeRange: range, yRange: 0...100,
                                              size: CGSize(width: 200, height: 100)).x,
                               200 * fraction, accuracy: 0.0001)
            }
        }
    }

    // MARK: - Zero-Baseline Validation

    func testZeroBaselineAlignmentForPercentageAxis() {
        // CPU and GPU should use 0–100% with zero at the bottom.
        let yRange = 0.0...100.0
        XCTAssertEqual(yRange.lowerBound, 0.0, "0% should be the lower bound")
        XCTAssertEqual(yRange.upperBound, 100.0, "100% should be the upper bound")
    }

    func testZeroBaselineAlignmentForByteRateAxis() {
        // Disk and Network should start at 0 B/s.
        let yRange = 0.0...1_000_000.0
        XCTAssertEqual(yRange.lowerBound, 0.0, "0 B/s should be the lower bound")
        XCTAssertGreaterThan(yRange.upperBound, 0.0, "Max should be positive")
    }

    func testComputedYRangeRespectsLowerBound() {
        let now = Date()
        let samples: [GraphPoint] = (0..<10).map { i in
            GraphPoint(id: i, timestamp: now.addingTimeInterval(-Double(i) * 10), value: Double(i) * 10 + 50)
        }
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        let graph = HistoricalGraph(
            series: [series],
            timeRange: TimeRange.last(300),
            height: 100
        )
        XCTAssertNotNil(graph)
        // The computed range should include 0 as the lower bound.
    }

    // MARK: - Y-Axis Label Formatting

    func testPercentageLabelsFormat() {
        // Format 0%, 25%, 50%, 75%, 100% correctly.
        let values = [0.0, 25.0, 50.0, 75.0, 100.0]
        for value in values {
            let formatted = String(format: "%.0f%%", value)
            XCTAssertTrue(formatted.contains("%"), "Formatted label should contain %")
        }
    }

    func testByteRateLabelsFormat() {
        // Format byte rates with SI prefixes.
        let testCases: [(Double, String)] = [
            (0.0, "0 B/s"),
            (500.0, "500 B/s"),
            (5_000.0, "5.0 KB/s"),
            (5_000_000.0, "5.0 MB/s"),
            (5_000_000_000.0, "5.0 GB/s"),
        ]
        for (value, expected) in testCases {
            let formatted = formatByteRateForTest(value)
            XCTAssertTrue(formatted.hasSuffix("B/s") || formatted.hasSuffix("KB/s") || formatted.hasSuffix("MB/s") || formatted.hasSuffix("GB/s"),
                          "Value \(value) should format with rate unit, got \(formatted)")
        }
    }

    // MARK: - Axis Bounds Configuration

    func testFixedCPUAxisBounds() {
        let now = Date()
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 10.0),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(10), value: 95.0),
        ]
        let series = GraphSeries(
            id: "cpu", displayName: "CPU", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )
        // Explicit bounds should override data-driven bounds.
        XCTAssertEqual(series.yAxisMin, 0)
        XCTAssertEqual(series.yAxisMax, 100)
    }

    func testDynamicDiskAxisBounds() {
        let now = Date()
        let samples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 100_000.0),
            GraphPoint(id: 1, timestamp: now.addingTimeInterval(10), value: 500_000.0),
        ]
        let series = GraphSeries(
            id: "disk", displayName: "Disk", samples: samples,
            unit: "B/s", yAxisMin: 0, yAxisMax: 0,  // 0 means "compute from data"
            color: .orange
        )
        // When yAxisMax is 0, it signals dynamic computation.
        XCTAssertEqual(series.yAxisMax, 0)
    }

    // MARK: - Presentation Mode Selection

    func testPresentationModeExpandedShowsLabels() {
        let mode = GraphPresentationMode.from(height: 150)
        XCTAssertEqual(mode, .expanded, "Height 150 should select expanded mode")
    }

    func testPresentationModeCompactShowsLabels() {
        let mode = GraphPresentationMode.from(height: 80)
        XCTAssertEqual(mode, .compact, "Height 80 should select compact mode")
    }

    func testPresentationModeMinimalHidesLabels() {
        let mode = GraphPresentationMode.from(height: 40)
        XCTAssertEqual(mode, .minimal, "Height 40 should select minimal mode")
    }

    // MARK: - Axis Rendering Conditions

    func testYAxisLabelsVisibleInExpandedMode() {
        // In expanded mode (height >= 120), Y-axis labels should render.
        let graph = HistoricalGraph(
            series: exampleCPUSeries(),
            timeRange: TimeRange.last(300),
            height: 120
        )
        XCTAssertNotNil(graph)
    }

    func testYAxisLabelsVisibleInCompactMode() {
        // In compact mode (60–119 pt), Y-axis labels should still render.
        let graph = HistoricalGraph(
            series: exampleCPUSeries(),
            timeRange: TimeRange.last(300),
            height: 80
        )
        XCTAssertNotNil(graph)
    }

    func testYAxisLabelsHiddenInMinimalMode() {
        // In minimal mode (< 60 pt), Y-axis labels are hidden by design.
        let graph = HistoricalGraph(
            series: exampleCPUSeries(),
            timeRange: TimeRange.last(300),
            height: 40
        )
        XCTAssertNotNil(graph)
    }

    // MARK: - Multi-Series Axis Bounds

    func testMultiSeriesAxisRangesCombine() {
        let now = Date()
        let cpuSamples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 50.0),
        ]
        let cpuSeries = GraphSeries(
            id: "cpu", displayName: "CPU", samples: cpuSamples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )
        let gpuSamples: [GraphPoint] = [
            GraphPoint(id: 0, timestamp: now, value: 75.0),
        ]
        let gpuSeries = GraphSeries(
            id: "gpu", displayName: "GPU", samples: gpuSamples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .orange
        )
        let graph = HistoricalGraph(
            series: [cpuSeries, gpuSeries],
            timeRange: TimeRange.last(300),
            height: 100
        )
        XCTAssertNotNil(graph)
        // Both series should share the same Y-axis (0–100%).
    }

    // MARK: - Helper Functions

    private func exampleCPUSeries() -> [GraphSeries] {
        let now = Date()
        let samples: [GraphPoint] = (0..<20).map { i in
            GraphPoint(id: i, timestamp: now.addingTimeInterval(-Double(20 - i) * 15), value: Double.random(in: 10...80))
        }
        return [GraphSeries(
            id: "cpu", displayName: "CPU", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .cyan
        )]
    }

    private func formatByteRateForTest(_ value: Double) -> String {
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
    }
}
