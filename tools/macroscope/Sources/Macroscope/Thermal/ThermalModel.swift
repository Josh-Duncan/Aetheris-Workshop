import Combine
import Foundation
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "ThermalModel")

/// A live, observable model for the system thermal state.
///
/// Observes `ProcessInfo.processInfo.thermalState` via the documented
/// `ProcessInfo.thermalStateDidChangeNotification` notification. The model:
///
/// - Reads the current thermal state immediately at initialization.
/// - Subscribes to state-change notifications and publishes updates on the
///   MainActor so SwiftUI can observe them safely.
/// - Stops observation in `deinit` to avoid duplicate observers.
///
/// Thermal state is a categorical system condition (nominal / fair / serious /
/// critical). It is NOT a temperature measurement and does not imply fan RPM
/// or actual sensor values.
final class ThermalModel: ObservableObject {
    private let provider = ThermalProvider()
    private var cancellables: [AnyCancellable] = []

    /// The most recently published thermal reading.
    @Published var reading: ThermalReading = ThermalReading(isAvailable: false, state: .nominal)

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "ThermalModel.init - reading initial state")
        // Read current state immediately so the UI has a value before any
        // notification fires. Accessing thermalState is also required before
        // registering for the notification.
        reading = provider.sample()
        os_log(.debug, log: modelLog, "ThermalModel.init - initial state: isAvailable=%d, state=%d",
               reading.isAvailable ? 1 : 0, reading.state.rawValue)
        startObserving()
    }

    deinit {
        os_log(.debug, log: modelLog, "ThermalModel.deinit - cancelling all subscriptions")
        for c in cancellables { c.cancel() }
    }

    // MARK: - Observation

    private func startObserving() {
        guard cancellables.isEmpty else {
            os_log(.debug, log: modelLog, "ThermalModel.startObserving - already observing")
            return
        }
        os_log(.debug, log: modelLog, "ThermalModel.startObserving - subscribing to thermalStateDidChangeNotification")
        let notificationHandle = NotificationCenter.default
            .publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog, "ThermalModel.notification - isAvailable=%d, state=%d",
                       sample.isAvailable ? 1 : 0, sample.state.rawValue)
                self.reading = sample
            }
        cancellables.append(notificationHandle)
        os_log(.debug, log: modelLog, "ThermalModel.startObserving - notification observer connected")
    }
}