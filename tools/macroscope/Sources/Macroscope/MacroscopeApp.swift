import Combine
import SwiftUI

/// Dashboard width requirements, including the horizontal inset around cards.
enum DashboardLayout {
    static let horizontalPadding: CGFloat = 24
    // Keep the existing supported floor while ensuring at least one card fits.
    static let minimumWindowWidth = max(340, MetricCardLayout.minimumWidth + 2 * horizontalPadding)

    static func columns(windowWidth: CGFloat) -> Int {
        let available = windowWidth - 2 * horizontalPadding
        if MetricCardLayout.canFitGraphs(availableWidth: available, columns: 4) { return 4 }
        if MetricCardLayout.canFitGraphs(availableWidth: available, columns: 3) { return 3 }
        return windowWidth >= 400 ? MetricCardLayout.columns(availableWidth: available, maximum: 2) : 1
    }
}

private let minHeight: CGFloat = 200

enum DashboardMetric: String, CaseIterable, Identifiable {
    case cpu, memory, thermal, gpu, disk, network
    var id: String { rawValue }
}

/// Gate 4 content view.
///
/// Displays six responsive live metric cards followed by PMU sensors.
struct ContentView: View {
    @StateObject private var cpuModel = CPUModel()
    @StateObject private var memoryModel = MemoryModel()
    @StateObject private var thermalModel = ThermalModel()
    @StateObject private var gpuModel = GPUModel()
    @StateObject private var tempModel = TemperatureModel()
    @StateObject private var diskModel = DiskModel()
    @StateObject private var networkModel = NetworkModel()
    @StateObject private var history = HistoryIngestor()
    @StateObject private var graphModes = GraphModeStore()
    @Environment(\.metricPalette) private var palette
    #if DEBUG
    @State private var simulationStep = {
        let raw = ProcessInfo.processInfo.environment["MACROSCOPE_SIMULATE_STATUS"]
        return min(max(Int(raw ?? "") ?? 0, 0), StatusDiagnostics.sequence.count - 1)
    }()
    @State private var simulationAnchor = Date()
    private var simulationEnabled: Bool {
        ProcessInfo.processInfo.environment["MACROSCOPE_SIMULATE_STATUS"] != nil
    }
    #endif
    // Graph presentation coordinator. Telemetry publications mark metrics
    // dirty; a 1 Hz timer rebuilds and publishes snapshots independently
    // of telemetry sampling cadence.
    @StateObject private var graphCoordinator = GraphPresentationCoordinator()
    @State private var graphSubscriptions = Set<AnyCancellable>()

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

                    #if DEBUG
                    if simulationEnabled {
                        HStack {
                            Button("Previous") {
                                simulationStep = (simulationStep + StatusDiagnostics.sequence.count - 1) % StatusDiagnostics.sequence.count
                            }
                            Text("SIMULATED TELEMETRY — step \(simulationStep + 1)/\(StatusDiagnostics.sequence.count)")
                            Button("Next") {
                                simulationStep = (simulationStep + 1) % StatusDiagnostics.sequence.count
                            }
                        }
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    #endif

                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(minimum: MetricCardLayout.minimumWidth),
                                                spacing: MetricCardLayout.spacing),
                            count: DashboardLayout.columns(windowWidth: geo.size.width)
                        ),
                        spacing: 16
                    ) {
                        ForEach(DashboardMetric.allCases) { metric in
                            metricCard(metric)
                        }
                    }

                    // ── Die temperature sensors ─────────────────
                    temperatureSection

                    Spacer(minLength: 16)
                }
                .padding(.horizontal, DashboardLayout.horizontalPadding)
                .padding(.top, 28)
                .padding(.bottom, 20)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .environmentObject(graphModes)
            .environmentObject(graphCoordinator)
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
            .onAppear {
                guard graphSubscriptions.isEmpty else { return }
                // Begin ingesting samples from live models after all @StateObject
                // properties are initialized. This avoids the SwiftUI restriction
                // that @StateObject properties cannot be referenced during init.
                history.startSubscribing(
                    cpu: cpuModel, memory: memoryModel, thermal: thermalModel,
                    gpu: gpuModel, disk: diskModel, network: networkModel,
                    temperature: tempModel
                )
                // Start the 1 Hz presentation coordinator.
                graphCoordinator.start(history: history, palette: palette)
                // Mark each metric dirty when its model publishes a new reading.
                // The coordinator rebuilds snapshots at the next 1 Hz tick,
                // not at telemetry cadence.
                cpuModel.$reading.sink {
                    graphCoordinator.markDirty(.cpu)
                    graphCoordinator.updateAvailability(for: .cpu, isAvailable: $0.isAvailable)
                }.store(in: &graphSubscriptions)
                memoryModel.$reading.sink {
                    graphCoordinator.markDirty(.memory)
                    graphCoordinator.updateAvailability(for: .memory, isAvailable: $0.isAvailable)
                }.store(in: &graphSubscriptions)
                gpuModel.$reading.sink {
                    graphCoordinator.markDirty(.gpu)
                    graphCoordinator.updateAvailability(for: .gpu, isAvailable: $0.isAvailable)
                }.store(in: &graphSubscriptions)
                diskModel.$reading.sink {
                    graphCoordinator.markDirty(.disk)
                    graphCoordinator.updateAvailability(for: .disk, isAvailable: $0.isAvailable)
                }.store(in: &graphSubscriptions)
                networkModel.$reading.sink {
                    graphCoordinator.markDirty(.network)
                    graphCoordinator.updateAvailability(for: .network, isAvailable: $0.isAvailable)
                }.store(in: &graphSubscriptions)
            }
        }
    }

    @ViewBuilder
    private func metricCard(_ metric: DashboardMetric) -> some View {
        #if DEBUG
        if simulationEnabled {
            let fixture = StatusDiagnostics(step: simulationStep, anchor: simulationAnchor)
            let card: LiveMetricCard = switch metric {
            case .cpu: LiveMetricCard.cpu(cpuModel, history: history, palette: palette, readingOverride: fixture.cpuReading)
            case .memory: LiveMetricCard.memory(memoryModel, history: history, palette: palette, readingOverride: fixture.memoryReading)
            case .thermal: LiveMetricCard.thermal(thermalModel, history: history, readingOverride: fixture.thermalReading)
            case .gpu: LiveMetricCard.gpu(gpuModel, history: history, palette: palette, readingOverride: fixture.gpuReading)
            case .disk: LiveMetricCard.disk(diskModel, history: history, palette: palette, readingOverride: fixture.diskReading)
            case .network: LiveMetricCard.network(networkModel, history: history, palette: palette, readingOverride: fixture.networkReading)
            }
            fixture.card(card, metric: metric, palette: palette)
        } else {
            liveMetricCard(metric)
        }
        #else
        liveMetricCard(metric)
        #endif
    }

    private func liveMetricCard(_ metric: DashboardMetric) -> LiveMetricCard {
        switch metric {
        case .cpu:
            return LiveMetricCard.cpu(
                cpuModel, history: history, palette: palette,
                graphSnapshot: graphCoordinator.snapshot(for: .cpu)
            )
        case .memory:
            return LiveMetricCard.memory(
                memoryModel, history: history, palette: palette,
                graphSnapshot: graphCoordinator.snapshot(for: .memory)
            )
        case .thermal:
            return LiveMetricCard.thermal(thermalModel, history: history)
        case .gpu:
            return LiveMetricCard.gpu(
                gpuModel, history: history, palette: palette,
                graphSnapshot: graphCoordinator.snapshot(for: .gpu)
            )
        case .disk:
            return LiveMetricCard.disk(
                diskModel, history: history, palette: palette,
                graphSnapshot: graphCoordinator.snapshot(for: .disk)
            )
        case .network:
            return LiveMetricCard.network(
                networkModel, history: history, palette: palette,
                graphSnapshot: graphCoordinator.snapshot(for: .network)
            )
        }
    }

    // MARK: - Temperature section

    @ViewBuilder
    private var temperatureSection: some View {
        let readings = tempModel.readings
        #if DEBUG
        let count = simulationEnabled ? 14 : readings.count
        #else
        let count = readings.count
        #endif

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
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: MetricCardLayout.minimumWidth),
                                       spacing: MetricCardLayout.spacing)],
                    spacing: 12
                ) {
                    ForEach(0..<count, id: \.self) { i in
                        #if DEBUG
                        if simulationEnabled {
                            StatusDiagnostics(step: simulationStep, anchor: simulationAnchor).temperatureCard(index: i)
                        } else {
                            LiveMetricCard.temperature(tempModel, sensorIndex: i)
                        }
                        #else
                        LiveMetricCard.temperature(tempModel, sensorIndex: i)
                        #endif
                    }
                }
            }
        }
    }
}


