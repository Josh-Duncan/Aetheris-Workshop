import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "TemperatureModel")

/// A live, observable model for PMU tdie die-temperature sensors.
///
/// Creates a `TemperatureProvider` and samples it on a background loop.
/// Each new set of readings is published via `@Published` so that SwiftUI
/// can observe it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// The sampling interval is 1 second — appropriate for thermal measurements
/// which change slowly compared to CPU utilization.
///
/// **Important:** Sensor identities are preserved as literal strings
/// (e.g. "PMU tdie1"). No CPU/GPU labels are assigned.
final class TemperatureModel: ObservableObject {
    private let provider = TemperatureProvider()
    private var cancellable: AnyCancellable?
    private var sampleCount = 0

    /// The most recently published temperature readings, one per sensor.
    @Published var readings: [TemperatureSensorReading] = []

    /// Whether at least one sensor has a valid reading.
    var isAnyAvailable: Bool {
        readings.contains { $0.isAvailable }
    }

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "TemperatureModel.init - starting sampling")
        startSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "TemperatureModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "TemperatureModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "TemperatureModel.startSampling - creating 1s timer")
        cancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.sampleCount += 1
                let samples = self.provider.sample()
                os_log(.debug, log: modelLog,
                       "TemperatureModel.timer - sample #%d: %d sensors, %d available",
                       self.sampleCount, samples.count,
                       samples.filter { $0.isAvailable }.count)
                self.readings = samples
            }
        os_log(.debug, log: modelLog, "TemperatureModel.startSampling - timer created and connected")
    }
}
