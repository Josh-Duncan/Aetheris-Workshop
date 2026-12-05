import SwiftUI
import Combine
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "CPUModel")

/// A live, observable model for aggregate host CPU utilization.
///
/// Creates a `CPUProvider` and samples it on a background loop. Each new
/// `CPUReading` is published via `@Published` so that SwiftUI can observe
/// it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
final class CPUModel: ObservableObject {
    private let provider = CPUProvider()
    private var cancellable: AnyCancellable?
    private var sampleCount = 0

    /// The most recently published CPU reading.
    @Published var reading: CPUReading = CPUReading(isAvailable: false, utilization: nil)

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "CPUModel.init - starting sampling")
        startSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "CPUModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "CPUModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "CPUModel.startSampling - creating timer")
        cancellable = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.sampleCount += 1
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog, "CPUModel.timer - sample #%d: isAvailable=%d, utilization=%@", self.sampleCount, sample.isAvailable ? "true" : "false", sample.utilization.map { String(format: "%.2f", $0) } ?? "nil")
                self.reading = sample
                os_log(.debug, log: modelLog, "CPUModel.timer - published reading: isAvailable=%d", sample.isAvailable ? 1 : 0)
            }
        os_log(.debug, log: modelLog, "CPUModel.startSampling - timer created and connected")
    }
}
