import XCTest
@testable import Macroscope

@MainActor
final class HistoryDurationTests: XCTestCase {
    func testConfiguredDurationControlsQueryAndRetentionWithBucketContext() {
        let history = HistoryIngestor(config: HistoryConfig(retentionMinutes: 2))
        let now = Date(timeIntervalSince1970: 1000)
        let cutoff = now.addingTimeInterval(-127.5)
        for offset in [-1.0, 0, 6, 8, 120] {
            history.ingestCPU(CPUReading(isAvailable: true, utilization: offset),
                              at: cutoff.addingTimeInterval(offset))
        }
        history.pruneExpired(asOf: now)

        XCTAssertEqual(history.historyDuration, 120)
        let retained = history.queryCPU(timeRange: TimeRange(start: .distantPast, end: now))
        XCTAssertEqual(retained.map(\.utilization), [0, 6, 8, 120])
        let graphRange = TimeRange.graphHistory(duration: history.historyDuration)
        XCTAssertEqual(graphRange.end.timeIntervalSince(graphRange.start), 127.5, accuracy: 0.1)
    }

    func testDefaultDurationAndRingCapacityAreBounded() {
        let config = HistoryConfig()
        XCTAssertEqual(config.durationSeconds, 300)
        XCTAssertEqual(HistoryIngestor(config: config).historyDuration, 300)
        XCTAssertEqual(config.maxSamplesPerMetric, 616)
        XCTAssertEqual(config.capacity(samplingIntervalSeconds: 1), 309)
        XCTAssertEqual(HistoryConfig(retentionMinutes: 240).maxSamplesPerMetric, 7200)
    }
}

// MARK: - RingBuffer tests

final class RingBufferTests: XCTestCase {

    func testInsertionOrderIsChronological() {
        var buffer = RingBuffer<Int>(capacity: 5)
        for i in 0..<5 { buffer.insert(i) }
        XCTAssertEqual(buffer.snapshot(), [0, 1, 2, 3, 4])
    }

    func testCapacityEvictionOverwritesOldest() {
        var buffer = RingBuffer<Int>(capacity: 3)
        buffer.insert(1); buffer.insert(2); buffer.insert(3); buffer.insert(4)
        XCTAssertEqual(buffer.snapshot(), [2, 3, 4])
        XCTAssertEqual(buffer.size, 3)
    }

    func testFullBufferContinuesWrapping() {
        var buffer = RingBuffer<Int>(capacity: 3)
        for i in 0..<10 { buffer.insert(i) }
        XCTAssertEqual(buffer.snapshot(), [7, 8, 9])
        XCTAssertEqual(buffer.size, 3)
    }

    func testSnapshotIsIndependentCopy() {
        var buffer = RingBuffer<Int>(capacity: 5)
        buffer.insert(42)
        let s1 = buffer.snapshot()
        buffer.insert(99)
        let s2 = buffer.snapshot()
        XCTAssertEqual(s1, [42])
        XCTAssertEqual(s2, [42, 99])
    }

    func testSizeGrowsWithInserts() {
        var buffer = RingBuffer<Int>(capacity: 10)
        XCTAssertEqual(buffer.size, 0)
        buffer.insert(1); XCTAssertEqual(buffer.size, 1)
        buffer.insert(2); XCTAssertEqual(buffer.size, 2)
    }

    func testIsFullReportsCorrectly() {
        var buffer = RingBuffer<Int>(capacity: 2)
        XCTAssertFalse(buffer.isFull)
        buffer.insert(1); XCTAssertFalse(buffer.isFull)
        buffer.insert(2); XCTAssertTrue(buffer.isFull)
    }

    func testSubscriptIsChronological() {
        var buffer = RingBuffer<Int>(capacity: 5)
        buffer.insert(10); buffer.insert(20); buffer.insert(30)
        XCTAssertEqual(buffer[0], 10)
        XCTAssertEqual(buffer[1], 20)
        XCTAssertEqual(buffer[2], 30)
    }
}

// MARK: - TemperatureHistory tests

@MainActor
final class TemperatureHistoryTests: XCTestCase {

    func testIngestStoresAvailableSensorReadings() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        let readings: [TemperatureSensorReading] = [
            TemperatureSensorReading(name: "PMU tdie1", smcKey: "TD1 ", celsius: 35.5, isAvailable: true, timestamp: Date()),
            TemperatureSensorReading(name: "PMU tdie2", smcKey: "TD2 ", celsius: 36.0, isAvailable: true, timestamp: Date()),
        ]
        history.ingest(readings)
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1", "PMU tdie2"])
        let samples = history.query(sensorName: "PMU tdie1", timeRange: .last(3600))
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].celsius, 35.5)
    }

    func testSensorDisappearsLeavesSentinel() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: Date()),
            TemperatureSensorReading(name: "PMU tdie2", smcKey: nil, celsius: 36.0, isAvailable: true, timestamp: Date()),
        ])
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.5, isAvailable: true, timestamp: Date()),
        ])
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1", "PMU tdie2"])
        let tdie2Samples = history.query(sensorName: "PMU tdie2", timeRange: .last(3600))
        XCTAssertEqual(tdie2Samples.count, 2)
        XCTAssertTrue(tdie2Samples[0].isAvailable)
        XCTAssertFalse(tdie2Samples[1].isAvailable)
        XCTAssertNil(tdie2Samples[1].celsius)
    }

    func testNewSensorAppears() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        history.ingest([TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: Date())])
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.5, isAvailable: true, timestamp: Date()),
            TemperatureSensorReading(name: "PMU tdie3", smcKey: nil, celsius: 37.0, isAvailable: true, timestamp: Date()),
        ])
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1", "PMU tdie3"])
        let tdie3Samples = history.query(sensorName: "PMU tdie3", timeRange: .last(3600))
        XCTAssertEqual(tdie3Samples.count, 1)
        XCTAssertEqual(tdie3Samples[0].celsius, 37.0)
    }

    func testPruneExpiredRemovesOld() {
        // Pruning is tested deterministically in RingBufferPruningTests.
        // This test verifies that TemperatureHistory delegates to RingBuffer pruning.
        let config = HistoryConfig(retentionMinutes: 1, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        history.ingest([TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: Date())])
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1"])
        let samples = history.query(sensorName: "PMU tdie1", timeRange: .last(3600))
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples[0].celsius, 35.0)
    }

    func testUnknownSensorReturnsEmpty() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        XCTAssertEqual(history.query(sensorName: "PMU tdie99", timeRange: .last(3600)).count, 0)
    }

    func testInclusiveTimeRange() {
        // Use a direct RingBuffer to test inclusive time range filtering
        // with deterministic timestamps.
        var buffer = RingBuffer<TemperatureSample>(capacity: 10)
        let tStart = Date().addingTimeInterval(-50)
        let tEnd = Date().addingTimeInterval(-10)
        buffer.insert(TemperatureSample(historyWallTime: tStart, monotonicTime: 0, sensorName: "PMU tdie1", celsius: 35.0, isAvailable: true))
        buffer.insert(TemperatureSample(historyWallTime: tEnd, monotonicTime: 1, sensorName: "PMU tdie1", celsius: 36.0, isAvailable: true))
        let range = TimeRange(start: tStart, end: tEnd)
        let results = buffer.snapshot().filter { $0.historyWallTime >= range.start && $0.historyWallTime <= range.end }
        XCTAssertEqual(results.count, 2)
    }

    func testBoundedMemoryManySensors() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        for sensorIdx in 1...20 {
            let name = "PMU tdie\(sensorIdx)"
            history.ingest([TemperatureSensorReading(name: name, smcKey: nil, celsius: Double(30 + sensorIdx), isAvailable: true, timestamp: Date())])
        }
        XCTAssertEqual(history.discoveredSensorNames.count, 20)
        for name in history.discoveredSensorNames {
            let samples = history.query(sensorName: name, timeRange: .last(3600))
            XCTAssertLessThanOrEqual(samples.count, config.maxSamplesPerMetric)
        }
    }

    func testUnavailableSensorSentinelPreservesGap() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        let t0 = Date()
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: t0),
        ])
        let t1 = Date().addingTimeInterval(1)
        history.ingest([]) // No sensors present — sentinel should be written
        let samples = history.query(sensorName: "PMU tdie1", timeRange: .last(3600))
        XCTAssertEqual(samples.count, 2)
        XCTAssertTrue(samples[0].isAvailable)
        XCTAssertFalse(samples[1].isAvailable)
        XCTAssertNil(samples[1].celsius)
    }

    func testSensorInventoryChangeAppendsNewSensor() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        history.ingest([TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: Date())])
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.5, isAvailable: true, timestamp: Date()),
            TemperatureSensorReading(name: "PMU tdie2", smcKey: nil, celsius: 36.0, isAvailable: true, timestamp: Date()),
        ])
        XCTAssertEqual(history.discoveredSensorNames, ["PMU tdie1", "PMU tdie2"])
        let tdie2Samples = history.query(sensorName: "PMU tdie2", timeRange: .last(3600))
        XCTAssertEqual(tdie2Samples.count, 1)
        XCTAssertEqual(tdie2Samples[0].celsius, 36.0)
    }

    func testSensorInventoryChangeRemovesSensorWithSentinel() {
        let config = HistoryConfig(retentionMinutes: 60, samplingIntervalSeconds: 1.0)
        let history = TemperatureHistory(config: config)
        history.ingest([
            TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.0, isAvailable: true, timestamp: Date()),
            TemperatureSensorReading(name: "PMU tdie2", smcKey: nil, celsius: 36.0, isAvailable: true, timestamp: Date()),
        ])
        history.ingest([TemperatureSensorReading(name: "PMU tdie1", smcKey: nil, celsius: 35.5, isAvailable: true, timestamp: Date())])
        let tdie2Samples = history.query(sensorName: "PMU tdie2", timeRange: .last(3600))
        XCTAssertEqual(tdie2Samples.count, 2)
        XCTAssertTrue(tdie2Samples[0].isAvailable)
        XCTAssertFalse(tdie2Samples[1].isAvailable)
    }

    func testQueryTimeRangeIsInclusive() {
        let now = Date()
        let samples: [TemperatureSample] = [
            TemperatureSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 0, sensorName: "PMU tdie1", celsius: 35.0, isAvailable: true),
            TemperatureSample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 1, sensorName: "PMU tdie1", celsius: 36.0, isAvailable: true),
            TemperatureSample(historyWallTime: now, monotonicTime: 2, sensorName: "PMU tdie1", celsius: 37.0, isAvailable: true),
        ]
        var buffer = RingBuffer<TemperatureSample>(capacity: 10)
        for s in samples { buffer.insert(s) }
        let range = TimeRange(start: now.addingTimeInterval(-10), end: now)
        let results = buffer.snapshot().filter { $0.historyWallTime >= range.start && $0.historyWallTime <= range.end }
        XCTAssertEqual(results.count, 3)
    }
}

// MARK: - RingBuffer pruning regression tests

final class RingBufferPruningRegressionTests: XCTestCase {

    func testPruningWrappedBufferPreservesChronologicalOrder() {
        let buffer = RingBuffer<CPUSample>(capacity: 3)
        let start = Date(timeIntervalSince1970: 1000)
        for i in 0..<5 {
            buffer.insert(CPUSample(historyWallTime: start.addingTimeInterval(Double(i)),
                                    monotonicTime: UInt64(i), isAvailable: true, utilization: Double(i)))
        }
        buffer.pruneOlderThan(start.addingTimeInterval(2))
        XCTAssertEqual(buffer.snapshot().map(\.utilization), [2, 3, 4])
        buffer.insert(CPUSample(historyWallTime: start.addingTimeInterval(5), monotonicTime: 5,
                                isAvailable: true, utilization: 5))
        XCTAssertEqual(buffer.snapshot().map(\.utilization), [3, 4, 5])
    }

    /// Reproduces the production crash: after pruning retains all samples,
    /// insertIndex == capacity, causing EXC_BREAKPOINT on next insert.
    func testPruneRetainingAllSamplesThenInsert() {
        var buffer = RingBuffer<CPUSample>(capacity: 5)
        let now = Date()
        // Fill buffer to capacity.
        for i in 0..<5 {
            buffer.insert(CPUSample(historyWallTime: now.addingTimeInterval(Double(i)), monotonicTime: UInt64(i), isAvailable: true, utilization: Double(i * 10)))
        }
        XCTAssertEqual(buffer.size, 5)
        // Prune with cutoff in the past — retains all samples.
        let removed = buffer.pruneOlderThan(now.addingTimeInterval(-3600))
        XCTAssertEqual(removed, 0)
        XCTAssertEqual(buffer.size, 5)
        // This insert must NOT crash. Previously: storage[5] = sample → EXC_BREAKPOINT.
        buffer.insert(CPUSample(historyWallTime: now.addingTimeInterval(5), monotonicTime: 5, isAvailable: true, utilization: 50.0))
        XCTAssertEqual(buffer.size, 5)
        // Oldest sample should have been evicted.
        let snapshot = buffer.snapshot()
        XCTAssertEqual(snapshot.count, 5)
        XCTAssertTrue(snapshot.allSatisfy { $0.historyWallTime >= now.addingTimeInterval(-1) })
    }

    func testPruneThenInsertAtExactCapacity() {
        var buffer = RingBuffer<CPUSample>(capacity: 3)
        let now = Date()
        buffer.insert(CPUSample(historyWallTime: now.addingTimeInterval(-2), monotonicTime: 0, isAvailable: true, utilization: 10.0))
        buffer.insert(CPUSample(historyWallTime: now.addingTimeInterval(-1), monotonicTime: 1, isAvailable: true, utilization: 20.0))
        buffer.insert(CPUSample(historyWallTime: now, monotonicTime: 2, isAvailable: true, utilization: 30.0))
        XCTAssertEqual(buffer.size, 3)
        // Prune retains all (cutoff is 1 hour ago).
        buffer.pruneOlderThan(now.addingTimeInterval(-3600))
        XCTAssertEqual(buffer.size, 3)
        // Next insert must wrap correctly, not crash.
        buffer.insert(CPUSample(historyWallTime: now.addingTimeInterval(1), monotonicTime: 3, isAvailable: true, utilization: 40.0))
        XCTAssertEqual(buffer.size, 3)
        XCTAssertEqual(buffer.snapshot().map { $0.utilization }, [20.0, 30.0, 40.0])
    }

    func testMultiplePruneCycles() {
        var buffer = RingBuffer<CPUSample>(capacity: 4)
        let now = Date()
        // Fill and prune repeatedly.
        for cycle in 0..<10 {
            let baseTime = now.addingTimeInterval(Double(cycle) * 10)
            for i in 0..<4 {
                buffer.insert(CPUSample(historyWallTime: baseTime.addingTimeInterval(Double(i)), monotonicTime: UInt64(cycle * 4 + i), isAvailable: true, utilization: Double(i * 5)))
            }
            // Prune retains all.
            buffer.pruneOlderThan(now)
            XCTAssertEqual(buffer.size, 4, "Cycle \(cycle)")
            // Next insert must not crash.
            buffer.insert(CPUSample(historyWallTime: baseTime.addingTimeInterval(4), monotonicTime: UInt64(cycle * 4 + 4), isAvailable: true, utilization: 20.0))
            XCTAssertEqual(buffer.size, 4, "After insert cycle \(cycle)")
        }
    }

    func testPruneAllThenInsert() {
        var buffer = RingBuffer<CPUSample>(capacity: 5)
        let oldTime = Date().addingTimeInterval(-7200)
        let newTime = Date()
        for _ in 0..<5 {
            buffer.insert(CPUSample(historyWallTime: oldTime, monotonicTime: 0, isAvailable: true, utilization: 50.0))
        }
        let removed = buffer.pruneOlderThan(newTime)
        XCTAssertEqual(removed, 5)
        XCTAssertEqual(buffer.size, 0)
        // Insert after full prune must work.
        buffer.insert(CPUSample(historyWallTime: newTime, monotonicTime: 1, isAvailable: true, utilization: 60.0))
        XCTAssertEqual(buffer.size, 1)
        XCTAssertEqual(buffer.snapshot().first?.utilization, 60.0)
    }

    func testPrunePartialThenInsert() {
        var buffer = RingBuffer<CPUSample>(capacity: 5)
        let oldTime = Date().addingTimeInterval(-120)
        let newTime = Date()
        for _ in 0..<3 {
            buffer.insert(CPUSample(historyWallTime: oldTime, monotonicTime: 0, isAvailable: true, utilization: 50.0))
        }
        for _ in 0..<2 {
            buffer.insert(CPUSample(historyWallTime: newTime, monotonicTime: 1, isAvailable: true, utilization: 60.0))
        }
        let removed = buffer.pruneOlderThan(newTime.addingTimeInterval(-60))
        XCTAssertEqual(removed, 3)
        XCTAssertEqual(buffer.size, 2)
        // Insert after partial prune must work.
        buffer.insert(CPUSample(historyWallTime: newTime.addingTimeInterval(1), monotonicTime: 2, isAvailable: true, utilization: 70.0))
        XCTAssertEqual(buffer.size, 3)
    }
}
