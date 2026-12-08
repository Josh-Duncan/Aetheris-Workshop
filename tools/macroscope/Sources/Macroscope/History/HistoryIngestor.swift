import Combine
@preconcurrency import Foundation
import SwiftUI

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

    private let cpuBuffer = RingBuffer<CPUSample>(capacity: 7200)
    private let memoryBuffer = RingBuffer<MemorySample>(capacity: 7200)
    private let thermalBuffer = RingBuffer<ThermalSample>(capacity: 3600)
    private let gpuBuffer = RingBuffer<GPUSample>(capacity: 7200)
    private let diskBuffer = RingBuffer<DiskSample>(capacity: 3600)
    private let networkBuffer = RingBuffer<NetworkSample>(capacity: 3600)

    // MARK: - Temperature (variable sensor inventory)

    private var temperatureHistory: TemperatureHistory

    // MARK: - Retention timer

    private var retentionTimer: AnyCancellable?

    // MARK: - Query interface

    /// Returns CPU samples within the given time range.
    func queryCPU(timeRange: TimeRange) -> [CPUSample] {
        return cpuBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns memory samples within the given time range.
    func queryMemory(timeRange: TimeRange) -> [MemorySample] {
        return memoryBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns thermal samples within the given time range.
    func queryThermal(timeRange: TimeRange) -> [ThermalSample] {
        return thermalBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns GPU samples within the given time range.
    func queryGPU(timeRange: TimeRange) -> [GPUSample] {
        return gpuBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns disk I/O samples within the given time range.
    func queryDisk(timeRange: TimeRange) -> [DiskSample] {
        return diskBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns network I/O samples within the given time range.
    func queryNetwork(timeRange: TimeRange) -> [NetworkSample] {
        return networkBuffer.snapshot().filter {
            $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end
        }
    }

    /// Returns temperature samples for a sensor within the given time range.
    func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
        return temperatureHistory.query(sensorName: sensorName, timeRange: timeRange)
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
    init() {
        self.config = HistoryConfig()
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
    }

    // MARK: - Per-metric ingestion

    private func ingestCPU(_ reading: CPUReading) {
        cpuBuffer.insert(CPUSample(
            historyWallTime: Date(),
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

    private func ingestThermal(_ reading: ThermalReading) {
        thermalBuffer.insert(ThermalSample(
            historyWallTime: Date(),
            monotonicTime: monotonicNowNanoseconds(),
            isAvailable: reading.isAvailable,
            state: reading.state
        ))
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

    private func ingestTemperature(_ readings: [TemperatureSensorReading]) {
        temperatureHistory.ingest(readings)
    }

    // MARK: - Retention

    private func startRetentionPruning() {
        retentionTimer = Timer.publish(every: 30.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.pruneExpired() }
    }

    private func pruneExpired() {
        let cutoff = Date().addingTimeInterval(-config.retentionMinutes * 60.0)
        _ = cpuBuffer.pruneOlderThan(cutoff)
        _ = memoryBuffer.pruneOlderThan(cutoff)
        _ = thermalBuffer.pruneOlderThan(cutoff)
        _ = gpuBuffer.pruneOlderThan(cutoff)
        _ = diskBuffer.pruneOlderThan(cutoff)
        _ = networkBuffer.pruneOlderThan(cutoff)
        temperatureHistory.pruneExpired()
    }
}