import SwiftUI
import Combine
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "MemoryModel")

/// A live, observable model for physical memory utilization.
///
/// Creates a `MemoryProvider` and samples it on a background loop. Each new
/// `MemoryReading` is published via `@Published` so that SwiftUI can observe
/// it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
final class MemoryModel: ObservableObject {
    private let provider = MemoryProvider()
    private var cancellable: AnyCancellable?

    /// The most recently published memory reading.
    @Published var reading: MemoryReading = MemoryReading(isAvailable: false, totalBytes: nil, usedBytes: nil, utilizationPercent: nil)

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "MemoryModel.init - starting sampling")
        startSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "MemoryModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "MemoryModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "MemoryModel.startSampling - creating timer")
        cancellable = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog, "MemoryModel.timer - isAvailable=%d, util=%@, used=%@, total=%@ ",
                       sample.isAvailable ? 1 : 0,
                       sample.utilizationPercent.map { String(format: "%.1f", $0) } ?? "nil",
                       sample.usedBytes.map { String(format: "%llu", $0) } ?? "nil",
                       sample.totalBytes.map { String(format: "%llu", $0) } ?? "nil")
                self.reading = sample
            }
        os_log(.debug, log: modelLog, "MemoryModel.startSampling - timer created and connected")
    }
}