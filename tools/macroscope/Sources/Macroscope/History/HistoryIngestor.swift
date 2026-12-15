import Combine
@preconcurrency import Foundation
import SwiftUI

/// Publishes changes relevant to the thermal history graph only.
@MainActor
final class ThermalHistoryUpdates: ObservableObject {
    @Published fileprivate(set) var revision = 0
}

/// Central coordinator that ingests telemetry from live models into
/// bounded in-memory history buffers.
///
/// **Architecture:**
/// - The ingestor subscribes to each model's `@Published` reading via
///   Combine. It does NOT create its own sampling timers.
/// - Each metric type has its own ring buffer with a fixed capacity.
/// - Temperature uses a separate `TemperatureHistory` because sensor
///   inventories vary across machines.
/// - Time-based pruning runs periodically to enforce retention.
/// - The query interface returns snapshots without exposing internal
///   buffers.
///
/// **Lifecycle:**
/// - The ingestor starts automatically when instantiated.
/// - Sampling continues until the ingestor is deinitialized.
/// - Cancellation is clean: all Combine subscriptions are cancelled.
@MainActor
final class HistoryIngestor: ObservableObject, HistoryQueryProtocol {
    private let config: HistoryConfig
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Per-metric ring buffers

    private let cpuBuffer: RingBuffer<CPUSample>
    private let memoryBuffer: RingBuffer<MemorySample>
    private let thermalBuffer: RingBuffer<ThermalSample>
    private var thermalStateBeforeRetention: ThermalSample?
    private let gpuBuffer: RingBuffer<GPUSample>
    private let diskBuffer: RingBuffer<DiskSample>
    private let networkBuffer: RingBuffer<NetworkSample>

    // MARK: - Temperature (variable sensor inventory)

    private var temperatureHistory: TemperatureHistory

    // MARK: - Retention timer

    private var retentionTimer: AnyCancellable?

    /// Observable separately so unrelated metric ingestion does not invalidate thermal graphs.
    let thermalUpdates = ThermalHistoryUpdates()

    // MARK: - Query interface

    var historyDuration: TimeInterval { config.durationSeconds }

    /// Returns CPU samples within the given time range.
    func queryCPU(timeRange: TimeRange) -> [CPUSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.cpu)
        let snapshot = cpuBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.cpu, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.cpu, startTime: start)
        return result
    }

    /// Returns memory samples within the given time range.
    func queryMemory(timeRange: TimeRange) -> [MemorySample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.memory)
        let snapshot = memoryBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.memory, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.memory, startTime: start)
        return result
    }

    /// Returns thermal samples within the given time range.
    func queryThermal(timeRange: TimeRange) -> [ThermalSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.thermal)
        let snapshot = thermalBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.thermal, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.thermal, startTime: start)
        return result
    }

    func queryThermalState(atOrBefore timestamp: Date) -> ThermalSample? {
        let start = HistoryDiagnostics.shared.recordQueryStart(.thermal)
        let snapshot = thermalBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.thermal, elements: snapshot.count)
        let candidates = snapshot + [thermalStateBeforeRetention].compactMap { $0 }
        let result = candidates.filter { $0.isAvailable && $0.historyWallTime <= timestamp }
            .max { $0.historyWallTime < $1.historyWallTime }
        HistoryDiagnostics.shared.recordQueryEnd(.thermal, startTime: start)
        return result
    }

    /// Returns GPU samples within the given time range.
    func queryGPU(timeRange: TimeRange) -> [GPUSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.gpu)
        let snapshot = gpuBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.gpu, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.gpu, startTime: start)
        return result
    }

    /// Returns disk I/O samples within the given time range.
    func queryDisk(timeRange: TimeRange) -> [DiskSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.disk)
        let snapshot = diskBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.disk, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.disk, startTime: start)
        return result
    }

    /// Returns network I/O samples within the given time range.
    func queryNetwork(timeRange: TimeRange) -> [NetworkSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.network)
        let snapshot = networkBuffer.snapshot()
        HistoryDiagnostics.shared.recordSnapshot(.network, elements: snapshot.count)
        let result = snapshot.filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
        HistoryDiagnostics.shared.recordQueryEnd(.network, startTime: start)
        return result
    }

    /// Returns temperature samples for a sensor within the given time range.
    func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
        let start = HistoryDiagnostics.shared.recordQueryStart(.temperature)
        let result = temperatureHistory.query(sensorName: sensorName, timeRange: timeRange)
        HistoryDiagnostics.shared.recordQueryEnd(.temperature, startTime: start)
        return result
    }

    /// Returns the names of all temperature sensors with history.
    var temperatureSensorNames: [String] {
        return temperatureHistory.discoveredSensorNames
    }

    /// Total sample count across all metric types.
    var totalSampleCount: Int {
        return cpuBuffer.size
            + memoryBuffer.size
            + thermalBuffer.size
            + gpuBuffer.size
            + diskBuffer.size
            + networkBuffer.size
            + temperatureHistory.totalSampleCount
    }

    // MARK: - Lifecycle

    /// Creates a history ingestor with no subscriptions active.
    ///
    /// Call `startSubscribing` to begin ingesting samples from live models.
    init(config: HistoryConfig = HistoryConfig()) {
        self.config = config
        self.cpuBuffer = RingBuffer(capacity: config.maxSamplesPerMetric)
        self.memoryBuffer = RingBuffer(capacity: config.maxSamplesPerMetric)
        self.thermalBuffer = RingBuffer(capacity: min(config.maxSamplesPerMetric, 3600))
        self.gpuBuffer = RingBuffer(capacity: config.maxSamplesPerMetric)
        self.diskBuffer = RingBuffer(capacity: min(config.capacity(samplingIntervalSeconds: 1), 3600))
        self.networkBuffer = RingBuffer(capacity: min(config.capacity(samplingIntervalSeconds: 1), 3600))
        self.temperatureHistory = TemperatureHistory(config: config)
    }

    /// Begins subscribing to all provided models and starts retention pruning.
    ///
    /// This must be called after initialization to activate ingestion.
    func startSubscribing(
        cpu cpuModel: CPUModel,
        memory memoryModel: MemoryModel,
        thermal thermalModel: ThermalModel,
        gpu gpuModel: GPUModel,
        disk diskModel: DiskModel,
        network networkModel: NetworkModel,
        temperature temperatureModel: TemperatureModel
    ) {
        startIngestion(cpu: cpuModel, memory: memoryModel, thermal: thermalModel,
                       gpu: gpuModel, disk: diskModel, network: networkModel,
                       temperature: temperatureModel)
        startRetentionPruning()
    }

    // MARK: - Ingestion

    private func startIngestion(
        cpu cpuModel: CPUModel,
        memory memoryModel: MemoryModel,
        thermal thermalModel: ThermalModel,
        gpu gpuModel: GPUModel,
        disk diskModel: DiskModel,
        network networkModel: NetworkModel,
        temperature temperatureModel: TemperatureModel
    ) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
            NSLog("HIST_START: subscribing to all models. Temp model readings count=\(temperatureModel.readings.count) isAnyAvailable=\(temperatureModel.isAnyAvailable)")
        }
        #endif
        cpuModel.$reading
            .sink { [weak self] reading in self?.ingestCPU(reading) }
            .store(in: &cancellables)
        memoryModel.$reading
            .sink { [weak self] reading in self?.ingestMemory(reading) }
            .store(in: &cancellables)
        thermalModel.$reading
            .sink { [weak self] reading in self?.ingestThermal(reading) }
            .store(in: &cancellables)
        gpuModel.$reading
            .sink { [weak self] reading in self?.ingestGPU(reading) }
            .store(in: &cancellables)
        diskModel.$reading
            .sink { [weak self] reading in self?.ingestDisk(reading) }
            .store(in: &cancellables)
        networkModel.$reading
            .sink { [weak self] reading in self?.ingestNetwork(reading) }
            .store(in: &cancellables)
        temperatureModel.$readings
            .sink { [weak self] readings in self?.ingestTemperature(readings) }
            .store(in: &cancellables)
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
            NSLog("HIST_START: all subscriptions established. cancellables count=\(cancellables.count)")
        }
        #endif
    }

    // MARK: - Per-metric ingestion

    func ingestCPU(_ reading: CPUReading, at timestamp: Date = Date()) {
        cpuBuffer.insert(CPUSample(
            historyWallTime: timestamp,
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            utilization: reading.utilization
        ))
    }

    private func ingestMemory(_ reading: MemoryReading) {
        memoryBuffer.insert(MemorySample(
            historyWallTime: Date(),
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            utilizationPercent: reading.utilizationPercent,
            usedBytes: reading.usedBytes,
            totalBytes: reading.totalBytes
        ))
    }

    func ingestThermal(_ reading: ThermalReading, at timestamp: Date = Date()) {
        if thermalBuffer.isFull {
            let oldest = thermalBuffer[0]
            if oldest.isAvailable,
               oldest.historyWallTime > (thermalStateBeforeRetention?.historyWallTime ?? .distantPast) {
                thermalStateBeforeRetention = oldest
            }
        }
        thermalBuffer.insert(ThermalSample(
            historyWallTime: timestamp,
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            state: reading.state
        ))
        thermalUpdates.revision += 1
    }

    private func ingestGPU(_ reading: GPUReading) {
        gpuBuffer.insert(GPUSample(
            historyWallTime: Date(),
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            deviceUtilization: reading.deviceUtilization,
            rendererUtilization: reading.rendererUtilization,
            tilerUtilization: reading.tilerUtilization
        ))
    }

    private func ingestDisk(_ reading: DiskReading) {
        diskBuffer.insert(DiskSample(
            historyWallTime: Date(),
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            readBytesPerSecond: reading.readBytesPerSecond,
            writeBytesPerSecond: reading.writeBytesPerSecond
        ))
    }

    private func ingestNetwork(_ reading: NetworkReading) {
        networkBuffer.insert(NetworkSample(
            historyWallTime: Date(),
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            receiveBytesPerSecond: reading.receiveBytesPerSecond,
            transmitBytesPerSecond: reading.transmitBytesPerSecond
        ))
    }

    func ingestTemperature(_ readings: [TemperatureSensorReading]) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACROSCOPE_GRAPH_DIAGNOSTICS"] == "1" {
            let avail = readings.filter { $0.isAvailable }.count
            let names = readings.map { $0.name }.joined(separator: ",")
            NSLog("HIST_INGEST_TEMP readings=\(readings.count) available=\(avail) names=[\(names)] sensorNamesAfter=\(temperatureHistory.discoveredSensorNames.count)")
        }
        #endif
        temperatureHistory.ingest(readings)
        thermalUpdates.revision += 1
    }

    // MARK: - Retention

    private func startRetentionPruning() {
        retentionTimer = Timer.publish(every: 30.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.pruneExpired() }
    }

    func pruneExpired(asOf now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-config.retentionWithBoundary)
        _ = cpuBuffer.pruneOlderThan(cutoff)
        _ = memoryBuffer.pruneOlderThan(cutoff)
        if let latest = thermalBuffer.snapshot().filter({ $0.isAvailable && $0.historyWallTime < cutoff })
            .max(by: { $0.historyWallTime < $1.historyWallTime }) {
            thermalStateBeforeRetention = latest
        }
        _ = thermalBuffer.pruneOlderThan(cutoff)
        _ = gpuBuffer.pruneOlderThan(cutoff)
        _ = diskBuffer.pruneOlderThan(cutoff)
        _ = networkBuffer.pruneOlderThan(cutoff)
        temperatureHistory.pruneExpired(asOf: now)
        if ProcessInfo.processInfo.environment["MACROSCOPE_RUNTIME_DIAGNOSTICS"] == "1" {
            NSLog("HISTORY_DIAGNOSTIC time=\(now.timeIntervalSince1970) cpu=\(cpuBuffer.size) memory=\(memoryBuffer.size) thermal=\(thermalBuffer.size) gpu=\(gpuBuffer.size) disk=\(diskBuffer.size) network=\(networkBuffer.size) sensors=\(temperatureHistory.discoveredSensorNames.count) temperatures=\(temperatureHistory.totalSampleCount) total=\(totalSampleCount)")
        }
    }
}