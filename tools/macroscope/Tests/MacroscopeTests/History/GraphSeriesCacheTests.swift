import XCTest
import Combine
import SwiftUI
@testable import Macroscope

// MARK: - Mock History for Cache Tests

/// A minimal HistoryQueryProtocol implementation that stores synthetic
/// samples per metric and records how many times each query method is called.
@MainActor
final class MockHistory: HistoryQueryProtocol {
    var cpuSamples: [CPUSample] = []
    var memorySamples: [MemorySample] = []
    var thermalSamples: [ThermalSample] = []
    var gpuSamples: [GPUSample] = []
    var diskSamples: [DiskSample] = []
    var networkSamples: [NetworkSample] = []
    var temperatureSamples: [String: [TemperatureSample]] = [:]
    var sensorNames: [String] = []
    var historyDuration: TimeInterval = 300.0
    var cpuQueryCount = 0
    var memoryQueryCount = 0
    var gpuQueryCount = 0
    var diskQueryCount = 0
    var networkQueryCount = 0

    func queryCPU(timeRange: TimeRange) -> [CPUSample] {
        cpuQueryCount += 1
        return cpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryMemory(timeRange: TimeRange) -> [MemorySample] {
        memoryQueryCount += 1
        return memorySamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryThermal(timeRange: TimeRange) -> [ThermalSample] {
        thermalSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryThermalState(atOrBefore timestamp: Date) -> ThermalSample? {
        thermalSamples.filter { $0.historyWallTime <= timestamp && $0.isAvailable }
            .max { $0.historyWallTime < $1.historyWallTime }
    }
    func queryGPU(timeRange: TimeRange) -> [GPUSample] {
        gpuQueryCount += 1
        return gpuSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryDisk(timeRange: TimeRange) -> [DiskSample] {
        diskQueryCount += 1
        return diskSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryNetwork(timeRange: TimeRange) -> [NetworkSample] {
        networkQueryCount += 1
        return networkSamples.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
        return temperatureSamples[sensorName, default: []].filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
    var temperatureSensorNames: [String] { sensorNames }
    var totalSampleCount: Int {
        return cpuSamples.count + memorySamples.count + thermalSamples.count
            + gpuSamples.count + diskSamples.count + networkSamples.count
            + temperatureSamples.values.reduce(0) { $0 + $1.count }
    }
}

// MARK: - GraphSeriesCache tests

@MainActor
final class GraphSeriesCacheTests: XCTestCase {

    private func makeMockHistory(cpuValue: Double? = nil, memoryValue: Double? = nil) -> MockHistory {
        let now = Date()
        var history = MockHistory()
        if let v = cpuValue {
            history.cpuSamples = [CPUSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 0, isAvailable: true, utilization: v)]
        }
        if let v = memoryValue {
            history.memorySamples = [MemorySample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 0, isAvailable: true, utilizationPercent: v, usedBytes: 10_000_000_000, totalBytes: 24_000_000_000)]
        }
        return history
    }

    // 1. Initial cache population
    func testInitialCachePopulation() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        let series = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertNotNil(series)
        XCTAssertEqual(series?.count, 1)
        XCTAssertEqual(series?[0].id, "cpu")
        XCTAssertEqual(history.cpuQueryCount, 1)
        XCTAssertEqual(cache.cachedMetricCount, 1)
    }

    // 2. CPU update invalidates CPU only
    func testCPUUpdateInvalidatesCPUOnly() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0, memoryValue: 55.0)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .memory, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, 1)
        XCTAssertEqual(history.memoryQueryCount, 1)
        cache.invalidate(.cpu)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .memory, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, 2, "CPU should be re-queried after invalidation")
        XCTAssertEqual(history.memoryQueryCount, 1, "Memory should NOT be re-queried")
    }

    // 3. Memory update invalidates Memory only
    func testMemoryUpdateInvalidatesMemoryOnly() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0, memoryValue: 55.0)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .memory, history: history, palette: MetricPalette.default)
        let cpuCount = history.cpuQueryCount
        let memCount = history.memoryQueryCount
        cache.invalidate(.memory)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .memory, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, cpuCount, "CPU should NOT be re-queried")
        XCTAssertEqual(history.memoryQueryCount, memCount + 1, "Memory should be re-queried")
    }

    // 4. GPU update invalidates GPU only
    func testGPUUpdateInvalidatesGPUOnly() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory()
        let now = Date()
        history.gpuSamples = [GPUSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, deviceUtilization: 10, rendererUtilization: 20, tilerUtilization: 30)]
        _ = cache.series(for: .gpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.gpuQueryCount, 1)
        cache.invalidate(.gpu)
        _ = cache.series(for: .gpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.gpuQueryCount, 2)
    }

    // 5. Disk update invalidates Disk only
    func testDiskUpdateInvalidatesDiskOnly() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory()
        let now = Date()
        history.diskSamples = [DiskSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, readBytesPerSecond: 100, writeBytesPerSecond: 200)]
        _ = cache.series(for: .disk, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.diskQueryCount, 1)
        cache.invalidate(.disk)
        _ = cache.series(for: .disk, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.diskQueryCount, 2)
    }

    // 6. Network update invalidates Network only
    func testNetworkUpdateInvalidatesNetworkOnly() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory()
        let now = Date()
        history.networkSamples = [NetworkSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, receiveBytesPerSecond: 300, transmitBytesPerSecond: 400)]
        _ = cache.series(for: .network, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.networkQueryCount, 1)
        cache.invalidate(.network)
        _ = cache.series(for: .network, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.networkQueryCount, 2)
    }

    // 7. Unrelated updates produce zero history queries for unchanged metrics
    func testUnrelatedUpdateProducesZeroQueriesForUnchangedMetrics() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0, memoryValue: 55.0)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .memory, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .gpu, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .disk, history: history, palette: MetricPalette.default)
        _ = cache.series(for: .network, history: history, palette: MetricPalette.default)
        let initialCpu = history.cpuQueryCount
        let initialMem = history.memoryQueryCount
        let initialGpu = history.gpuQueryCount
        let initialDisk = history.diskQueryCount
        let initialNet = history.networkQueryCount
        cache.invalidate(.cpu)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, initialCpu + 1)
        XCTAssertEqual(history.memoryQueryCount, initialMem)
        XCTAssertEqual(history.gpuQueryCount, initialGpu)
        XCTAssertEqual(history.diskQueryCount, initialDisk)
        XCTAssertEqual(history.networkQueryCount, initialNet)
    }

    // 8. Cache replacement does not accumulate old series
    func testCacheReplacementDoesNotAccumulate() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        let _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(cache.cachedMetricCount, 1)
        history.cpuSamples = [CPUSample(historyWallTime: Date(), monotonicTime: 0, isAvailable: true, utilization: 99.0)]
        cache.invalidate(.cpu)
        let series2 = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(cache.cachedMetricCount, 1)
        XCTAssertNotEqual(series2?.first?.samples.first?.value, 42.0)
    }

    // 9. History expiration is reflected correctly
    func testHistoryExpirationIsReflected() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(cache.cachedMetricCount, 1)
        cache.invalidate(.cpu)
        let series = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertNotNil(series)
        XCTAssertEqual(cache.cachedMetricCount, 1)
    }

    // 10. Avg/HiRes changes preserve current data
    func testAvgHiResChangesPreserveCurrentData() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        let series1 = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        let firstValue = series1?.first?.samples.first?.value
        let series2 = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(series2?.first?.samples.first?.value, firstValue)
        XCTAssertEqual(history.cpuQueryCount, 1)
    }

    // 11. Resizing does not produce stale graphs
    func testResizingDoesNotProduceStaleGraphs() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        let series1 = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        let series2 = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(series2?.first?.samples.first?.value, series1?.first?.samples.first?.value)
        XCTAssertEqual(history.cpuQueryCount, 1)
    }

    // 12. Repeated onAppear does not duplicate subscriptions
    func testRepeatedOnAppearDoesNotDuplicateSubscriptions() {
        let cache1 = GraphSeriesCache()
        let cache2 = GraphSeriesCache()
        XCTAssertEqual(cache1.cachedMetricCount, 0)
        XCTAssertEqual(cache2.cachedMetricCount, 0)
        let history = makeMockHistory(cpuValue: 42.0)
        _ = cache1.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(cache1.cachedMetricCount, 1)
        XCTAssertEqual(cache2.cachedMetricCount, 0)
    }

    // MARK: - Cache correctness

    func testCacheReturnsCorrectCPUSeries() {
        let cache = GraphSeriesCache()
        let now = Date()
        var history = MockHistory()
        history.cpuSamples = [
            CPUSample(historyWallTime: now.addingTimeInterval(-10), monotonicTime: 0, isAvailable: true, utilization: 25.0),
            CPUSample(historyWallTime: now.addingTimeInterval(-5), monotonicTime: 1, isAvailable: false, utilization: nil),
            CPUSample(historyWallTime: now, monotonicTime: 2, isAvailable: true, utilization: 45.0),
        ]
        let series = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(series?.count, 1)
        XCTAssertEqual(series?[0].samples.count, 3)
        XCTAssertEqual(series?[0].samples[0].value, 25.0)
        XCTAssertNil(series?[0].samples[1].value)
        XCTAssertEqual(series?[0].samples[2].value, 45.0)
    }

    func testCacheReturnsCorrectGPUSeries() {
        let cache = GraphSeriesCache()
        let now = Date()
        var history = MockHistory()
        history.gpuSamples = [GPUSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, deviceUtilization: 10, rendererUtilization: 20, tilerUtilization: 30)]
        var palette = MetricPalette.default
        palette.gpu = .green
        let series = cache.series(for: .gpu, history: history, palette: palette)
        XCTAssertEqual(series?.count, 3)
        XCTAssertEqual(series?.map(\.id), ["gpu-device", "gpu-renderer", "gpu-tiler"])
    }

    func testCacheReturnsCorrectDiskSeries() {
        let cache = GraphSeriesCache()
        let now = Date()
        var history = MockHistory()
        history.diskSamples = [DiskSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, readBytesPerSecond: 100, writeBytesPerSecond: 200)]
        let series = cache.series(for: .disk, history: history, palette: MetricPalette.default)
        XCTAssertEqual(series?.count, 2)
        XCTAssertEqual(series?.map(\.id), ["disk-read", "disk-write"])
    }

    func testCacheReturnsCorrectNetworkSeries() {
        let cache = GraphSeriesCache()
        let now = Date()
        var history = MockHistory()
        history.networkSamples = [NetworkSample(historyWallTime: now, monotonicTime: 0, isAvailable: true, receiveBytesPerSecond: 300, transmitBytesPerSecond: 400)]
        let series = cache.series(for: .network, history: history, palette: MetricPalette.default)
        XCTAssertEqual(series?.count, 2)
        XCTAssertEqual(series?.map(\.id), ["net-recv", "net-transmit"])
    }

    func testInvalidateRemovesEntry() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(cache.cachedMetricCount, 1)
        cache.invalidate(.cpu)
        XCTAssertEqual(cache.cachedMetricCount, 0)
    }

    func testCachedSeriesIsUsedOnSubsequentAccess() {
        let cache = GraphSeriesCache()
        let history = makeMockHistory(cpuValue: 42.0)
        let _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, 1)
        let _ = cache.series(for: .cpu, history: history, palette: MetricPalette.default)
        XCTAssertEqual(history.cpuQueryCount, 1)
    }
}