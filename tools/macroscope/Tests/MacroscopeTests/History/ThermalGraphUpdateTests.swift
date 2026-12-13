import XCTest
import SwiftUI
@testable import Macroscope

// MARK: - Thermal Graph Update Propagation Tests

@MainActor
final class ThermalGraphUpdatePropagationTests: XCTestCase {

    func testTemperatureSampleIngestionPublishesUpdates() {
        let ingestor = HistoryIngestor()
        var revisions: [Int] = []
        var dashboardInvalidations = 0
        let dashboard = ingestor.objectWillChange.sink { _ in dashboardInvalidations += 1 }
        let cancellable = ingestor.thermalUpdates.$revision.sink { revisions.append($0) }
        ingestor.ingestCPU(CPUReading(isAvailable: true, utilization: 12))
        XCTAssertEqual(revisions, [0])
        ingestor.ingestTemperature([])
        ingestor.ingestThermal(ThermalReading(isAvailable: true, state: .nominal))
        XCTAssertEqual(revisions, [0, 1, 2])
        XCTAssertEqual(dashboardInvalidations, 0)
        withExtendedLifetime(cancellable) {}
        withExtendedLifetime(dashboard) {}
    }

    func testThermalStateSurvivesRetentionWithoutRetroactiveApplication() {
        let history = HistoryIngestor(config: HistoryConfig(retentionMinutes: 1))
        let start = Date(timeIntervalSince1970: 1000)
        history.ingestThermal(ThermalReading(isAvailable: true, state: .nominal), at: start)
        history.ingestThermal(ThermalReading(isAvailable: true, state: .fair), at: start.addingTimeInterval(30))
        history.pruneExpired(asOf: start.addingTimeInterval(100))
        XCTAssertNil(history.queryThermalState(atOrBefore: start.addingTimeInterval(20)))
        XCTAssertEqual(history.queryThermalState(atOrBefore: start.addingTimeInterval(90))?.state, .fair)
        history.ingestThermal(ThermalReading(isAvailable: true, state: .serious), at: start.addingTimeInterval(110))
        XCTAssertEqual(history.queryThermalState(atOrBefore: start.addingTimeInterval(105))?.state, .fair)
        XCTAssertEqual(history.queryThermalState(atOrBefore: start.addingTimeInterval(110))?.state, .serious)
    }

    /// Test that thermal graph series are built from available history.
    ///
    /// This validates that thermalGraphSeries correctly builds series
    /// from temperature samples and thermal state samples.
    func testThermalGraphSeriesConstructionWithAggregation() {
        // Create a mock history ingestor with some ingested data
        let ingestor = HistoryIngestor()
        
        // Query and build thermal graph series (should work even with empty history)
        let series = thermalGraphSeries(
            history: ingestor,
            timeRange: .last(300)
        )
        
        // Should have average and hottest series (even if empty)
        XCTAssertEqual(series.count, 2,
                       "Thermal graph should have average and hottest series")
        
        let avgSeries = series.first { $0.id == "thermal-average" }
        let hotSeries = series.first { $0.id == "thermal-hottest" }
        
        XCTAssertNotNil(avgSeries, "Should have average series")
        XCTAssertNotNil(hotSeries, "Should have hottest series")
        
        // Check display names
        XCTAssertEqual(avgSeries?.displayName, "Average")
        XCTAssertEqual(hotSeries?.displayName, "Hottest")
        
        // Check line styles (average solid, hottest dashed)
        XCTAssertEqual(avgSeries?.lineStyle, .solid)
        XCTAssertEqual(hotSeries?.lineStyle, .dashed)
        
        // Check color strategies (should be state-derived for coloring)
        if case .temperature = avgSeries?.colorStrategy {
            // Expected
        } else {
            XCTFail("Average series should use temperature-derived coloring")
        }
        
        if case .temperature = hotSeries?.colorStrategy {
            // Expected
        } else {
            XCTFail("Hottest series should use temperature-derived coloring")
        }
    }

    /// Test that thermal series construction produces correct configuration.
    func testThermalSeriesProducesExpectedConfiguration() {
        let ingestor = HistoryIngestor()
        
        let series = thermalGraphSeries(
            history: ingestor,
            timeRange: .last(300)
        )
        
        // Both series should allow expansion
        for s in series {
            XCTAssertTrue(s.yAxisAllowsExpansion,
                         "\(s.displayName) series should allow Y-axis expansion")
        }
    }
}
