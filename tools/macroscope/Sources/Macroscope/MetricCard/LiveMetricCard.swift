import SwiftUI

/// The availability state of a metric card.
enum MetricState: Sendable {
    /// A valid current value is available.
    case active
    /// No value is available yet (e.g. first sample not yet computed).
    case unavailable
}

/// Configuration for a LiveMetricCard.
///
/// The card is a reusable, geometry-aware SwiftUI component that presents a
/// single metric value with a title, unit, and optional secondary detail.
struct LiveMetricCardConfiguration {
    let title: String
    let value: String
    let unit: String
    let accentColor: Color
    let state: MetricState
    let secondaryDetail: String?
    let futureContent: (() -> AnyView)?



    init(
        title: String,
        value: String,
        unit: String,
        accentColor: Color = .blue,
        state: MetricState = .active,
        secondaryDetail: String? = nil,
        futureContent: (() -> AnyView)? = nil
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.accentColor = accentColor
        self.state = state
        self.secondaryDetail = secondaryDetail
        self.futureContent = futureContent
    }
}

/// A reusable, dynamically resizing metric-card component.
///
/// Key layout properties:
/// - Monospaced digits ensure stable numeric alignment across digit transitions.
/// - No fixed dimensions; the card uses flexible layouts.
/// - State-aware: switches between real value and "N/A" without footprint change.
struct LiveMetricCard: View {
    let config: LiveMetricCardConfiguration

    var body: some View {
        VStack(spacing: 4) {
            titleView
            Spacer(minLength: 6)
            valueRow
            Spacer(minLength: 4)
            if let detail = config.secondaryDetail {
                Text(detail)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            }
            if let content = config.futureContent {
                Spacer(minLength: 6)
                content()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.6))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(config.accentColor.opacity(0.35), lineWidth: 1)
                }
        }
    }

    private var titleView: some View {
        Text(config.title)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundColor(.secondary)
            .tracking(0.08)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var valueRow: some View {
        HStack(spacing: 3) {
            Text(config.value)
                .font(.system(size: 28, weight: .bold, design: .monospaced))
                .foregroundColor(
                    config.state == .unavailable ? .secondary : config.accentColor
                )
            if config.state == .active {
                Text(config.unit)
                    .font(.system(size: 26, weight: .regular, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

// MARK: - Convenience factories

extension LiveMetricCard {
    /// Creates a CPU metric card bound to a CPUModel.
    static func cpu(_ model: CPUModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let value: String
        if isAvailable, let util = model.reading.utilization {
            value = String(format: "%.1f", util)
        } else {
            value = "N/A"
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU",
                value: value,
                unit: "%",
                accentColor: .cyan,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: "aggregate host"
            )
        )
    }

    /// Creates a Memory metric card bound to a MemoryModel.
    ///
    /// Primary value: utilization percentage.
    /// Secondary detail: used / total in decimal GB (SI units, 1 GB = 10^9 bytes).
    static func memory(_ model: MemoryModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let value: String
        let secondaryDetail: String?
        if isAvailable,
           let util = model.reading.utilizationPercent,
           let used = model.reading.usedBytes,
           let total = model.reading.totalBytes {
            value = String(format: "%.1f", util)
            let usedGB = Double(used) / 1_000_000_000.0
            let totalGB = Double(total) / 1_000_000_000.0
            secondaryDetail = String(format: "%.1f GB / %.1f GB", usedGB, totalGB)
        } else {
            value = "N/A"
            secondaryDetail = nil
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory",
                value: value,
                unit: "%",
                accentColor: .purple,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: secondaryDetail
            )
        )
    }

    /// Creates a Thermal metric card bound to a ThermalModel.
    ///
    /// Primary value: the thermal state label (Nominal / Fair / Serious / Critical).
    /// Accent color reflects the severity: green → yellow → orange → red.
    /// Unknown or unavailable states render in gray with "N/A".
    static func thermal(_ model: ThermalModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let value: String
        let accentColor: Color
        if isAvailable {
            let state = model.reading.state
            value = ThermalProvider.thermalStateLabel(state)
            accentColor = ThermalStateColor.color(for: state)
        } else {
            value = "N/A"
            accentColor = .gray
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Thermal",
                value: value,
                unit: "",
                accentColor: accentColor,
                state: isAvailable ? .active : .unavailable
            )
        )
    }

    /// Creates a GPU metric card bound to a GPUModel.
    ///
    /// Primary value: Device utilization percentage (the most reliable field).
    /// Secondary detail shows all available utilization fields when present.
    /// The card title includes "Experimental" to indicate the undocumented source.
    /// Accent color is amber/orange to distinguish from other metrics.
    /// If no fields are available, renders "N/A" with gray accent.
    static func gpu(_ model: GPUModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let value: String
        let secondaryDetail: String?
        if isAvailable,
            let device = model.reading.deviceUtilization,
            let renderer = model.reading.rendererUtilization,
            let tiler = model.reading.tilerUtilization {
            value = String(format: "%.0f", device)
            secondaryDetail = String(
                format: "Device %.0f%%  Renderer %.0f%%  Tiler %.0f%%",
                device, renderer, tiler
            )
        } else if isAvailable,
                  let device = model.reading.deviceUtilization {
            value = String(format: "%.0f", device)
            secondaryDetail = String(format: "Device %.0f%%", device)
        } else {
            value = "N/A"
            secondaryDetail = nil
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "GPU — Experimental",
                value: value,
                unit: "%",
                accentColor: .orange,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: secondaryDetail
            )
        )
    }

    /// Creates a disk I/O metric card bound to a DiskModel.
    ///
    /// Primary value: total throughput = Read + Write (decimal SI, auto-scaled).
    /// Secondary detail shows separate Read and Write rates.
    /// Uses amber/orange accent to distinguish from other metrics.
    static func disk(_ model: DiskModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let readRate: String
        let writeRate: String
        if isAvailable {
            readRate = model.reading.readBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
            writeRate = model.reading.writeBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
        } else {
            readRate = "N/A"
            writeRate = "N/A"
        }
        let secondaryDetail: String?
        if isAvailable {
            secondaryDetail = "Read: \(readRate)\nWrite: \(writeRate)"
        } else {
            secondaryDetail = nil
        }
        // Primary value is total throughput: read + write, calculated from
        // unrounded numeric values and formatted only after the sum.
        let totalValue: String
        if isAvailable,
           let readRateRaw = model.reading.readBytesPerSecond,
           let writeRateRaw = model.reading.writeBytesPerSecond {
            totalValue = formatByteRate(readRateRaw + writeRateRaw)
        } else {
            totalValue = "N/A"
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Disk I/O",
                value: totalValue,
                unit: "",
                accentColor: .orange,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: secondaryDetail
            )
        )
    }

    /// Creates a network I/O metric card bound to a NetworkModel.
    ///
    /// Primary value: total throughput = Receive + Transmit (decimal SI, auto-scaled).
    /// Secondary detail shows separate Receive and Transmit rates.
    /// Uses blue/teal accent to distinguish from other metrics.
    static func network(_ model: NetworkModel) -> LiveMetricCard {
        let isAvailable = model.reading.isAvailable
        let receiveRate: String
        let transmitRate: String
        if isAvailable {
            receiveRate = model.reading.receiveBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
            transmitRate = model.reading.transmitBytesPerSecond.map { formatByteRate($0) } ?? "N/A"
        } else {
            receiveRate = "N/A"
            transmitRate = "N/A"
        }
        let secondaryDetail: String?
        if isAvailable {
            secondaryDetail = "Recv: \(receiveRate)\nXmit: \(transmitRate)"
        } else {
            secondaryDetail = nil
        }
        // Primary value is total throughput: receive + transmit, calculated from
        // unrounded numeric values and formatted only after the sum.
        let totalValue: String
        if isAvailable,
           let recvRateRaw = model.reading.receiveBytesPerSecond,
           let txRateRaw = model.reading.transmitBytesPerSecond {
            totalValue = formatByteRate(recvRateRaw + txRateRaw)
        } else {
            totalValue = "N/A"
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Network I/O",
                value: totalValue,
                unit: "",
                accentColor: .blue,
                state: isAvailable ? .active : .unavailable,
                secondaryDetail: secondaryDetail
            )
        )
    }

    /// Creates a die-temperature metric card for a specific sensor.
    ///
    /// Primary value: temperature in degrees Celsius.
    /// Title: the literal sensor name (e.g. "PMU tdie1").
    /// No CPU/GPU labels are assigned — sensor identities are preserved
    /// as discovered. Sensors that are unavailable show "N/A".
    static func temperature(_ model: TemperatureModel, sensorIndex: Int) -> LiveMetricCard {
        let reading: TemperatureSensorReading
        if sensorIndex < model.readings.count {
            reading = model.readings[sensorIndex]
        } else {
            reading = TemperatureSensorReading(
                name: "PMU tdie\(sensorIndex + 1)",
                smcKey: nil, celsius: nil,
                isAvailable: false, timestamp: Date()
            )
        }
        let isAvailable = reading.isAvailable
        let value: String
        if isAvailable, let celsius = reading.celsius {
            value = String(format: "%.1f", celsius)
        } else {
            value = "N/A"
        }
        return LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: reading.name,
                value: value,
                unit: "°C",
                accentColor: .green,
                state: isAvailable ? .active : .unavailable
            )
        )
    }
}

// MARK: - Thermal state colors

/// Maps each `ProcessInfo.ThermalState` to a human-readable color.
///
/// This is the single agreed exception to the three-sample color-confirmation
/// rule. The mapping is direct and immediate:
/// - Nominal  → Green
/// - Fair     → Yellow
/// - Serious  → Orange
/// - Critical → Red
/// - Unknown  → Gray
enum ThermalStateColor {
    static func color(for state: ProcessInfo.ThermalState) -> Color {
        switch state {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        @unknown default: return .gray
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 16) {
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "N/A", unit: "%",
                accentColor: .cyan, state: .unavailable, secondaryDetail: "initializing"
            )
        )
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "CPU", value: "7.4", unit: "%",
                accentColor: .cyan, state: .active, secondaryDetail: "4 logical processors"
            )
        )
        LiveMetricCard(
            config: LiveMetricCardConfiguration(
                title: "Memory", value: "12.8", unit: "GB",
                accentColor: .purple, state: .active, secondaryDetail: "of 24 GB physical"
            )
        )
    }
    .padding()
}
