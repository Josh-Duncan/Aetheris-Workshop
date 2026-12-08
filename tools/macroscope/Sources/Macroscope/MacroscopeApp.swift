import SwiftUI

/// Minimum usable window dimensions.
/// Below these, cards become difficult to read.
private let minWidth: CGFloat = 340
private let minHeight: CGFloat = 200

/// Threshold at which four cards sit side-by-side.
/// Below this width they reflow to fewer columns.
private let fourCardThreshold: CGFloat = 780

/// Threshold at which three cards sit side-by-side with GPU below.
private let threeCardThreshold: CGFloat = 540

/// Threshold at which two cards sit side-by-side per row.
private let twoCardThreshold: CGFloat = 400

/// Gate 4 content view.
///
/// Displays the Macroscope title with live CPU, Memory, Thermal, and GPU
/// metric cards. Below those, validated PMU tdie die-temperature sensors
/// are shown one card per sensor. All models start sampling automatically
/// on app launch; no user interaction is required. The window is freely
/// resizable — cards reflow from a four-column layout (wide) to three-then-
/// one, two-then-two, or stacked (narrow) without clipping.
struct ContentView: View {
    @StateObject private var cpuModel = CPUModel()
    @StateObject private var memoryModel = MemoryModel()
    @StateObject private var thermalModel = ThermalModel()
    @StateObject private var gpuModel = GPUModel()
    @StateObject private var tempModel = TemperatureModel()
    @StateObject private var diskModel = DiskModel()
    @StateObject private var networkModel = NetworkModel()
    @StateObject private var history = HistoryIngestor()

    var body: some View {
        // GeometryReader measures the available window space.
        // ScrollView is nested inside so it scrolls when content
        // exceeds the window height, keeping the first card
        // accessible at the top of the scrollable area.
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 20) {
                    // Application title — small, non-intrusive.
                    Text("Macroscope")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                        .tracking(0.1)

                    // ── Main telemetry cards ──────────────────────
                    if geo.size.width >= fourCardThreshold {
                        HStack(spacing: 20) {
                            LiveMetricCard.cpu(cpuModel)
                            LiveMetricCard.memory(memoryModel)
                            LiveMetricCard.thermal(thermalModel)
                            LiveMetricCard.gpu(gpuModel)
                        }
                    } else if geo.size.width >= threeCardThreshold {
                        VStack(spacing: 16) {
                            HStack(spacing: 20) {
                                LiveMetricCard.cpu(cpuModel)
                                LiveMetricCard.memory(memoryModel)
                                LiveMetricCard.thermal(thermalModel)
                            }
                            LiveMetricCard.gpu(gpuModel)
                        }
                    } else if geo.size.width >= twoCardThreshold {
                        VStack(spacing: 16) {
                            HStack(spacing: 20) {
                                LiveMetricCard.cpu(cpuModel)
                                LiveMetricCard.memory(memoryModel)
                            }
                            HStack(spacing: 20) {
                                LiveMetricCard.thermal(thermalModel)
                                LiveMetricCard.gpu(gpuModel)
                            }
                        }
                    } else {
                        VStack(spacing: 16) {
                            LiveMetricCard.cpu(cpuModel)
                            LiveMetricCard.memory(memoryModel)
                            LiveMetricCard.thermal(thermalModel)
                            LiveMetricCard.gpu(gpuModel)
                        }
                    }

                    // ── Disk I/O ──────────────────────────────
                    LiveMetricCard.disk(diskModel)

                    // ── Network I/O ───────────────────────────
                    LiveMetricCard.network(networkModel)

                    // ── Die temperature sensors ─────────────────
                    temperatureSection

                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 20)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            // Minimum usable window size.
            .frame(minWidth: minWidth, maxWidth: .infinity,
                   minHeight: minHeight, maxHeight: .infinity)
            .onAppear {
                // Begin ingesting samples from live models after all @StateObject
                // properties are initialized. This avoids the SwiftUI restriction
                // that @StateObject properties cannot be referenced during init.
                history.startSubscribing(
                    cpu: cpuModel, memory: memoryModel, thermal: thermalModel,
                    gpu: gpuModel, disk: diskModel, network: networkModel,
                    temperature: tempModel
                )
            }
        }
    }

    // MARK: - Temperature section

    @ViewBuilder
    private var temperatureSection: some View {
        let readings = tempModel.readings
        let count = readings.count

        VStack(alignment: .leading, spacing: 8) {
            Text("Die Temperatures (\(count) sensors)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .tracking(0.08)

            if count == 0 {
                LiveMetricCard(
                    config: LiveMetricCardConfiguration(
                        title: "No sensors", value: "N/A", unit: "°C",
                        accentColor: .gray, state: .unavailable
                    )
                )
            } else if count == 1 {
                LiveMetricCard.temperature(tempModel, sensorIndex: 0)
            } else if count == 2 {
                HStack(spacing: 20) {
                    LiveMetricCard.temperature(tempModel, sensorIndex: 0)
                    LiveMetricCard.temperature(tempModel, sensorIndex: 1)
                }
            } else if count <= 4 {
                HStack(spacing: 20) {
                    ForEach(0..<count, id: \.self) { i in
                        LiveMetricCard.temperature(tempModel, sensorIndex: i)
                    }
                }
            } else {
                // Multiple rows of up to 7 cards each.
                VStack(spacing: 12) {
                    ForEach(0..<Int((CGFloat(count) / 7.0).rounded(.up)), id: \.self) { row in
                        let start = row * 7
                        let end = min(start + 7, count)
                        HStack(spacing: 20) {
                            ForEach(start..<end, id: \.self) { i in
                                LiveMetricCard.temperature(tempModel, sensorIndex: i)
                            }
                        }
                    }
                }
            }
        }
    }
}


