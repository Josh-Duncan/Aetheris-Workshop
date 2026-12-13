import XCTest
@testable import Macroscope

// MARK: - Averaging Bucket Stability Tests

@MainActor
final class AveragingBucketStabilityTests: XCTestCase {

    /// Test that averaged bucket boundaries remain stable as time progresses.
    ///
    /// **Problem 1 Regression:** Previously, bucket boundaries moved with
    /// timeRange.end (which was Date.now), causing completed buckets to
    /// be recalculated with different boundaries as time advanced.
    ///
    /// **Fix:** Use fixed, epoch-aligned bucket boundaries.
    func testAveragingBucketsRemainStable() {
        // Create a fixed time window: 0-100 seconds
        let startTime = Date(timeIntervalSince1970: 0)
        let endTime = startTime.addingTimeInterval(100)
        let timeRange = TimeRange(start: startTime, end: endTime)
        
        // Create fixed samples at known times
        var samples: [GraphPoint] = []
        for second in stride(from: 0, to: 100, by: 10) {
            samples.append(GraphPoint(
                id: second / 10,
                timestamp: startTime.addingTimeInterval(Double(second)),
                value: Double(50 + second)
            ))
        }
        
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        // Render with fixed height
        let graph1 = HistoricalGraph(series: [series], timeRange: timeRange, height: 100)
        let rendered1 = graph1.renderSamples(series)
        
        // Now simulate time advancing by 10 seconds, but keeping the same samples
        // (no new samples arrive). The rendered points should be IDENTICAL.
        let laterEndTime = timeRange.end.addingTimeInterval(10)
        let laterTimeRange = TimeRange(start: timeRange.start, end: laterEndTime)
        
        let graph2 = HistoricalGraph(series: [series], timeRange: laterTimeRange, height: 100)
        let rendered2 = graph2.renderSamples(series)
        
        // Compare the rendered points
        XCTAssertEqual(rendered1.count, rendered2.count,
                       "Rendering should produce same number of points")
        
        for (p1, p2) in zip(rendered1, rendered2) {
            XCTAssertEqual(p1.timestamp, p2.timestamp,
                           "Timestamps should remain stable as time advances")
            // For optional values, compare directly (both should be nil or both should be equal)
            if let v1 = p1.value, let v2 = p2.value {
                XCTAssertEqual(v1, v2, accuracy: 0.001,
                               "Values should remain stable")
            } else {
                XCTAssertNil(p1.value, "Should be nil when p2 is nil")
                XCTAssertNil(p2.value, "Should be nil when p1 is nil")
            }
        }
    }

    /// Test that averaging with new samples appended maintains old bucket stability.
    ///
    /// **Scenario:** Given 10 samples from time 0-90s, averaging buckets are
    /// computed. Then a new sample arrives at time 95s. The old bucket values
    /// should not change.
    func testNewSamplesDoNotAlterPreviousBuckets() {
        let startTime = Date(timeIntervalSince1970: 0)
        let timeRange = TimeRange(
            start: startTime,
            end: startTime.addingTimeInterval(100)
        )
        
        // Initial 10 samples
        var samples1: [GraphPoint] = []
        for second in stride(from: 0, to: 100, by: 10) {
            samples1.append(GraphPoint(
                id: second / 10,
                timestamp: startTime.addingTimeInterval(Double(second)),
                value: Double(50)
            ))
        }
        
        let series1 = GraphSeries(
            id: "test", displayName: "Test", samples: samples1,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graph1 = HistoricalGraph(series: [series1], timeRange: timeRange, height: 100)
        let rendered1 = graph1.renderSamples(series1)
        
        // Add a new sample at time 95s
        var samples2 = samples1
        samples2.append(GraphPoint(
            id: 10,
            timestamp: startTime.addingTimeInterval(95),
            value: 50
        ))
        
        let series2 = GraphSeries(
            id: "test", displayName: "Test", samples: samples2,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graph2 = HistoricalGraph(series: [series2], timeRange: timeRange, height: 100)
        let rendered2 = graph2.renderSamples(series2)
        
        let minLength = min(rendered1.count - 1, rendered2.count - 1)
        XCTAssertGreaterThan(minLength, 0)
        for i in 0..<minLength {
            XCTAssertEqual(rendered1[i].timestamp, rendered2[i].timestamp,
                           "Bucket \(i) timestamp should not change when new sample added")
            XCTAssertEqual(rendered1[i].value, rendered2[i].value,
                           "Bucket \(i) value should not change when new sample added")
        }
    }

    /// Test that high-resolution rendering matches the original samples exactly.
    func testHighResolutionRenderingPreservesExactSamples() {
        let startTime = Date()
        let timeRange = TimeRange(
            start: startTime,
            end: startTime.addingTimeInterval(100)
        )
        
        var samples: [GraphPoint] = []
        for second in stride(from: 0, to: 100, by: 15) {
            samples.append(GraphPoint(
                id: second / 15,
                timestamp: startTime.addingTimeInterval(Double(second)),
                value: Double(50 + second)
            ))
        }
        
        let series = GraphSeries(
            id: "test", displayName: "Test", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graph = HistoricalGraph(
            series: [series],
            timeRange: timeRange,
            height: 100,
            renderingMode: .highResolution
        )
        let rendered = graph.renderSamples(series)
        
        // High-resolution should return all original samples
        XCTAssertEqual(rendered.count, samples.count,
                       "High-resolution should preserve all samples")
        
        for (orig, rendered) in zip(samples, rendered) {
            XCTAssertEqual(orig.timestamp, rendered.timestamp,
                           "Timestamp should match original")
            if let ov = orig.value, let rv = rendered.value {
                XCTAssertEqual(ov, rv, accuracy: 0.001,
                               "Value should match original")
            }
        }
    }

    /// Test that averaging and high-resolution preserve visible shape.
    ///
    /// A spike pattern should remain recognizable in both rendering modes.
    func testSpikePatternsPreservedAcrossModes() {
        let startTime = Date()
        let timeRange = TimeRange(
            start: startTime,
            end: startTime.addingTimeInterval(60)
        )
        
        // Create a spike pattern: low, low, HIGH, low, low
        var samples: [GraphPoint] = []
        let values = [10.0, 10.0, 90.0, 10.0, 10.0]
        for (index, value) in values.enumerated() {
            samples.append(GraphPoint(
                id: index,
                timestamp: startTime.addingTimeInterval(Double(index * 15)),
                value: value
            ))
        }
        
        let series = GraphSeries(
            id: "spike", displayName: "Spike", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graphAveraged = HistoricalGraph(
            series: [series],
            timeRange: timeRange,
            height: 100,
            renderingMode: .averaged
        )
        let avgRendered = graphAveraged.renderSamples(series)
        
        let graphHiRes = HistoricalGraph(
            series: [series],
            timeRange: timeRange,
            height: 100,
            renderingMode: .highResolution
        )
        let hiResRendered = graphHiRes.renderSamples(series)
        
        // Both should include the spike somewhere
        let maxAvg = avgRendered.compactMap { $0.value }.max() ?? 0
        let maxHiRes = hiResRendered.compactMap { $0.value }.max() ?? 0
        
        XCTAssertTrue(maxAvg > 50, "Averaged should capture the spike")
        XCTAssertTrue(maxHiRes > 50, "High-res should capture the spike")
    }

    /// Test that sparse data (< 2 points) falls back to original samples.
    func testSparseDataFallback() {
        let startTime = Date()
        let timeRange = TimeRange(
            start: startTime,
            end: startTime.addingTimeInterval(600) // 10 minutes
        )
        
        // Only 1 available sample in the whole 10-minute range
        let samples: [GraphPoint] = [
            GraphPoint(
                id: 0,
                timestamp: startTime.addingTimeInterval(300), // middle of range
                value: 42.0
            )
        ]
        
        let series = GraphSeries(
            id: "sparse", displayName: "Sparse", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graph = HistoricalGraph(series: [series], timeRange: timeRange, height: 100)
        let rendered = graph.renderSamples(series)
        
        // With only 1 point, the fallback to original samples should activate
        XCTAssertEqual(rendered.count, samples.count,
                       "Should fall back to original samples for sparse data")
        XCTAssertEqual(rendered[0].value, samples[0].value,
                       "Value should match original sparse sample")
    }

    /// Test that completed buckets with missing data render gaps correctly.
    func testGapsInHistoryMaintainedThroughAveraging() {
        let startTime = Date()
        let timeRange = TimeRange(
            start: startTime,
            end: startTime.addingTimeInterval(60)
        )
        
        // Gap pattern: value, nil (gap), value
        var samples: [GraphPoint] = []
        samples.append(GraphPoint(id: 0, timestamp: startTime.addingTimeInterval(0), value: 50.0))
        samples.append(GraphPoint(id: 1, timestamp: startTime.addingTimeInterval(20), value: nil))
        samples.append(GraphPoint(id: 2, timestamp: startTime.addingTimeInterval(40), value: 50.0))
        
        let series = GraphSeries(
            id: "gap", displayName: "Gap", samples: samples,
            unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue
        )
        
        let graph = HistoricalGraph(series: [series], timeRange: timeRange, height: 100)
        let rendered = graph.renderSamples(series)
        
        // Rendered should include nil values representing the gap
        let nilCount = rendered.filter { $0.value == nil }.count
        XCTAssertTrue(nilCount > 0, "Should maintain gap (nil values) in averaged output")
    }

    func testGapInsideOneBucketBreaksBothRenderingModes() {
        let start = Date(timeIntervalSince1970: 3000)
        let points = [
            GraphPoint(id: 0, timestamp: start, value: 10),
            GraphPoint(id: 1, timestamp: start.addingTimeInterval(1), value: nil),
            GraphPoint(id: 2, timestamp: start.addingTimeInterval(2), value: 30),
            GraphPoint(id: 3, timestamp: start.addingTimeInterval(9), value: 40)
        ]
        let series = GraphSeries(id: "gap", displayName: "Gap", samples: points,
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        for mode in [GraphRenderingMode.averaged, .highResolution] {
            let graph = HistoricalGraph(series: [series],
                                        timeRange: TimeRange(start: start, end: start.addingTimeInterval(20)),
                                        height: 80, renderingMode: mode)
            let rendered = graph.renderSamples(series)
            XCTAssertTrue(rendered.contains { $0.value == nil })
            let segments = graph.buildSegments(for: series, rendered: rendered, renderingMode: mode)
            XCTAssertFalse(segments.contains {
                $0.points.first!.timestamp < start.addingTimeInterval(1)
                    && $0.points.last!.timestamp > start.addingTimeInterval(1)
            })
        }
    }

    func testRollingWindowPreservesCompletedBucketAndHighResolutionSamples() {
        let start = Date(timeIntervalSince1970: 3000)
        let points = (0...40).map {
            GraphPoint(id: $0, timestamp: start.addingTimeInterval(Double($0)), value: Double($0))
        }
        let series = GraphSeries(id: "rolling", displayName: "Rolling", samples: points,
                                 unit: "%", yAxisMin: 0, yAxisMax: 100, color: .blue)
        let first = HistoricalGraph(series: [series],
                                    timeRange: TimeRange(start: start, end: start.addingTimeInterval(35)),
                                    height: 80)
        let later = HistoricalGraph(series: [series],
                                    timeRange: TimeRange(start: start.addingTimeInterval(3), end: start.addingTimeInterval(38)),
                                    height: 120)
        let before = first.renderSamples(series).filter { $0.timestamp < start.addingTimeInterval(30) }
        let after = later.renderSamples(series).filter { $0.timestamp < start.addingTimeInterval(30) }
        XCTAssertEqual(before.map(\.timestamp), after.map(\.timestamp))
        XCTAssertEqual(before.map(\.value), after.map(\.value))
        XCTAssertEqual(before.map(\.chartIdentity), after.map(\.chartIdentity))
        let highRes = HistoricalGraph(series: [series], timeRange: first.timeRange,
                                       height: 80, renderingMode: .highResolution).renderSamples(series)
        XCTAssertEqual(highRes.map(\.timestamp), points.map(\.timestamp))
        XCTAssertEqual(highRes.map(\.value), points.map(\.value))
        XCTAssertEqual(later.renderSamples(series).last?.timestamp, points.last?.timestamp)
        XCTAssertEqual(later.renderSamples(series).last?.value, 39)
    }
}
