import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "GPUModel")

/// A live, observable model for GPU utilization.
///
/// Creates a `GPUProvider` and samples it on a 500 ms MainActor timer.
/// Each new `GPUReading` is published via `@Published` so that SwiftUI
/// can observe it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// **Experimental:** GPU telemetry source is undocumented IORegistry. Values
/// are presented with an experimental designation and must not be treated as
/// authoritative until validated across hardware generations.
final class GPUModel: ObservableObject {
    private let provider = GPUProvider()
    private var cancellable: AnyCancellable?
    private var sampleCount = 0

    /// The most recently published GPU reading.
    @Published var reading: GPUReading = GPUReading(
        isAvailable: false,
        deviceUtilization: nil,
        rendererUtilization: nil,
        tilerUtilization: nil
    )

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "GPUModel.init - starting sampling")
        if ProcessInfo.processInfo.environment["MACROSCOPE_GPU_DISABLED"] != "1" {
            startSampling()
        } else {
            os_log(.debug, log: modelLog, "GPUModel.init - GPU sampling disabled by MACROSCOPE_GPU_DISABLED=1")
        }
    }

    deinit {
        os_log(.debug, log: modelLog, "GPUModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "GPUModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "GPUModel.startSampling - creating timer")
        cancellable = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.sampleCount += 1
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog,
                       "GPUModel.timer - sample #%d: isAvailable=%d, device=%@, renderer=%@, tiler=%@",
                       self.sampleCount,
                       sample.isAvailable ? 1 : 0,
                       sample.deviceUtilization.map { String(format: "%.1f", $0) } ?? "nil",
                       sample.rendererUtilization.map { String(format: "%.1f", $0) } ?? "nil",
                       sample.tilerUtilization.map { String(format: "%.1f", $0) } ?? "nil")
                self.reading = sample
            }
        os_log(.debug, log: modelLog, "GPUModel.startSampling - timer created and connected")
    }
}
