#if DEBUG
import SwiftUI

/// Opt-in, deterministic dashboard fixtures. Live providers are never overwritten.
@MainActor
struct StatusDiagnostics {
    static let sequence: [Double?] = [nil, 60, 70, 85, 95, 85, 70, 60, nil]
    let step: Int
    let anchor: Date

    func value(offset: Int) -> Double? {
        Self.sequence[(step + offset) % Self.sequence.count]
    }

    var cpuReading: CPUReading {
        let value = value(offset: 0)
        return CPUReading(isAvailable: value != nil, utilization: value)
    }

    var memoryReading: MemoryReading {
        let value = value(offset: 1)
        return MemoryReading(isAvailable: value != nil, totalBytes: value == nil ? nil : 100,
                             usedBytes: value.map(UInt64.init), utilizationPercent: value)
    }

    var gpuReading: GPUReading {
        let value = value(offset: 3)
        return GPUReading(isAvailable: value != nil, deviceUtilization: value,
                          rendererUtilization: value == nil ? nil : 35,
                          tilerUtilization: value == nil ? nil : 15)
    }

    var diskReading: DiskReading {
        let value = value(offset: 4)
        return DiskReading(isAvailable: value != nil,
                           readBytesPerSecond: value.map { $0 * 1_000_000 },
                           writeBytesPerSecond: value.map { $0 * 250_000 }, devices: nil)
    }

    var networkReading: NetworkReading {
        let value = value(offset: 5)
        let link = NetworkLink(bitsPerSecond: 1_000_000_000, fullDuplex: true)
        let baseline = NetworkInterfaceStats(identifier: "en42", interfaceType: .physical, isEligible: true,
                                             exclusionReason: nil, receivedBytes: 0, transmittedBytes: 0,
                                             link: link, medium: .ethernet)
        let current = NetworkInterfaceStats(identifier: "en42", interfaceType: .physical, isEligible: true,
                                            exclusionReason: nil,
                                            receivedBytes: UInt64((value ?? 0) * 1_250_000),
                                            transmittedBytes: 1_000_000, countersAvailable: value != nil,
                                            link: link, medium: .ethernet)
        let wifi = NetworkInterfaceStats(identifier: "en43", interfaceType: .physical, isEligible: true,
                                         exclusionReason: nil, receivedBytes: 0, transmittedBytes: 0,
                                         medium: .other)
        return NetworkReading(isAvailable: true,
                              receiveBytesPerSecond: Double(current.receivedBytes) + 2_000_000,
                              transmitBytesPerSecond: 4_000_000, interfaces: [current, wifi],
                              interfaceAssessments: assessNetworkInterfaces(previous: [baseline, wifi],
                                                                          current: [current, wifi], elapsed: 1))
    }

    var thermalReading: ThermalReading {
        switch thermalStatus {
        case .normal: return ThermalReading(isAvailable: true, state: .nominal)
        case .warning: return ThermalReading(isAvailable: true, state: .fair)
        case .elevated: return ThermalReading(isAvailable: true, state: .serious)
        case .critical: return ThermalReading(isAvailable: true, state: .critical)
        case .unknown: return ThermalReading(isAvailable: false, state: .nominal)
        }
    }

    func card(_ card: LiveMetricCard, metric: DashboardMetric, palette: MetricPalette = .default) -> LiveMetricCard {
        let offset: Int
        switch metric {
        case .cpu: offset = 0
        case .memory: offset = 1
        case .thermal: offset = 2
        case .gpu: offset = 3
        case .disk: offset = 4
        case .network: offset = 5
        }
        let value = value(offset: offset)
        let missingCapacity = metric == .disk && step == 6
        let status = PerformanceThresholds.default.utilization(value, capacity: missingCapacity ? nil : 100)
        let color = card.config.accentColor
        let usesLiveAdapter = metric == .cpu || metric == .memory || metric == .thermal || metric == .gpu || metric == .network
        let border = usesLiveAdapter ? card.config.borderColor : status.color
        let label: String
        if metric == .thermal || metric == .gpu || metric == .disk || metric == .network {
            label = card.config.value
        } else if let value {
            label = String(format: "%.1f", value)
        } else {
            label = "N/A"
        }
        let isAvailable = metric == .thermal ? thermalStatus != .unknown
            : (metric == .network ? card.config.state == .active : value != nil)
        let graph: () -> AnyView = {
            if metric == .thermal {
                return AnyView(ThermalGraphView(history: DiagnosticHistory(anchor: anchor), enableStateColoring: true))
            }
            if metric == .gpu {
                let samples = [30.0, 45, 35, 55, 40, 65].enumerated().map { index, value in
                    GPUSample(historyWallTime: anchor.addingTimeInterval(Double(index - 6) * 40),
                              monotonicTime: UInt64(index), isAvailable: true, deviceUtilization: value,
                              rendererUtilization: value - 15, tilerUtilization: value - 25)
                }
                return AnyView(GraphToggleableGraph(series: LiveMetricCard.gpuGraphSeries(from: samples, palette: palette),
                                                    timeRange: .last(defaultGraphWindow), height: 80, tileId: "gpu"))
            }
            if metric == .disk {
                let samples = [30.0, 45, 35, 55, 40, 65].enumerated().map { index, value in
                    DiskSample(historyWallTime: anchor.addingTimeInterval(Double(index - 6) * 40),
                               monotonicTime: UInt64(index), isAvailable: true,
                               readBytesPerSecond: value * 1_000_000, writeBytesPerSecond: value * 250_000)
                }
                return AnyView(GraphToggleableGraph(series: LiveMetricCard.diskGraphSeries(from: samples, palette: palette),
                                                    timeRange: .last(defaultGraphWindow), height: 80, tileId: "disk"))
            }
            if metric == .network {
                let samples = [30.0, 45, 35, 55, 40, 65].enumerated().map { index, value in
                    NetworkSample(historyWallTime: anchor.addingTimeInterval(Double(index - 6) * 40),
                                  monotonicTime: UInt64(index), isAvailable: true,
                                  receiveBytesPerSecond: value * 1_000_000,
                                  transmitBytesPerSecond: value * 250_000)
                }
                return AnyView(GraphToggleableGraph(series: LiveMetricCard.networkGraphSeries(from: samples, palette: palette),
                                                    timeRange: .last(defaultGraphWindow), height: 80, tileId: "network"))
            }
            let points = [60.0, 70, 85, 95, 70, 60].enumerated().map { index, value in
                GraphPoint(id: index, timestamp: anchor.addingTimeInterval(Double(index - 6) * 40), value: value)
            }
            let series = GraphSeries(id: "simulated-\(metric.rawValue)", displayName: "Simulated",
                                     samples: points, unit: "%", yAxisMin: 0, yAxisMax: 100,
                                     color: card.config.accentColor)
            return AnyView(GraphToggleableGraph(series: [series], timeRange: .last(defaultGraphWindow),
                                                height: 80, tileId: metric.rawValue))
        }
        return LiveMetricCard(config: LiveMetricCardConfiguration(
            title: card.config.title, value: label,
            unit: metric == .thermal || metric == .disk || metric == .network ? "" : "%",
            accentColor: color, borderColor: border,
            state: isAvailable ? .active : .unavailable,
            secondaryDetail: metric == .gpu ? card.config.secondaryDetail
                : (missingCapacity ? "simulated missing capacity" : "simulated utilization"),
            secondaryDetails: metric == .disk || metric == .network ? card.config.secondaryDetails : [],
            futureContent: graph
        ))
    }

    func temperatureCard(index: Int) -> LiveMetricCard {
        let value = value(offset: index)
        return LiveMetricCard.temperature(TemperatureSensorReading(
            name: "PMU tdie\(index + 1)", smcKey: nil, celsius: value,
            isAvailable: value != nil, timestamp: anchor
        ))
    }

    private var thermalStatus: PerformanceStatus {
        [.critical, .normal, .warning, .elevated, .unknown][step % 5]
    }

}

/// Fixed sample history for visual checks; it never touches the live history buffers.
@MainActor
private struct DiagnosticHistory: HistoryQueryProtocol {
    let anchor: Date
    var historyDuration: TimeInterval { defaultGraphWindow }
    var temperatureSensorNames: [String] { ["simulated-1", "simulated-2"] }
    var totalSampleCount: Int { 12 }

    func queryCPU(timeRange: TimeRange) -> [CPUSample] { [] }
    func queryMemory(timeRange: TimeRange) -> [MemorySample] { [] }
    func queryThermal(timeRange: TimeRange) -> [ThermalSample] { [] }
    func queryGPU(timeRange: TimeRange) -> [GPUSample] { [] }
    func queryDisk(timeRange: TimeRange) -> [DiskSample] { [] }
    func queryNetwork(timeRange: TimeRange) -> [NetworkSample] { [] }

    func queryTemperature(sensorName: String, timeRange: TimeRange) -> [TemperatureSample] {
        let values = sensorName == "simulated-1" ? [55.0, 65, 75, 85, 95, 55] : [65.0, 75, 85, 95, 105, 65]
        return values.enumerated().map { index, value in
            TemperatureSample(historyWallTime: anchor.addingTimeInterval(Double(index - 6) * 40),
                              monotonicTime: UInt64(index), sensorName: sensorName,
                              celsius: value, isAvailable: true)
        }.filter { $0.historyWallTime >= timeRange.start && $0.historyWallTime <= timeRange.end }
    }
}
#endif
