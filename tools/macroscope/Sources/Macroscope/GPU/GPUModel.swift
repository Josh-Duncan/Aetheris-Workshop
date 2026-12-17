import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "GPUModel")

/// A live, observable model for GPU utilization.
///
/// Creates a `GPUProvider` and samples it on a dedicated serial background
/// queue scheduled by a 500 ms main-runloop timer, so the `ioreg` subprocess
/// work never runs on the main thread. Each new `GPUReading` is published on
/// the main thread via `@Published` so that SwiftUI can observe it through
/// the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// **Experimental:** GPU telemetry source is undocumented IORegistry. Values
/// are presented with an experimental designation and must not be treated as
/// authoritative until validated across hardware generations.
final class GPUModel: ObservableObject {
    /// Sampling function executed on `sampleQueue`. Production uses the
    /// model's `GPUProvider`; tests inject deterministic fixtures. The
    /// `@Sendable` requirement guarantees the closure and its captures are
    /// safe to pass across the main-thread and sampling-queue boundary.
    private let sampler: @Sendable () -> GPUReading
    private var cancellable: AnyCancellable?
    private var sampleCount = 0
    /// Serial queue that owns GPU sampling so the `ioreg` subprocess work in
    /// `GPUProvider.sample()` never runs on the main thread.
    private let sampleQueue = DispatchQueue(label: "com.aetheris.Macroscope.gpu-sample")
    /// True while a sample is in flight; prevents the timer from starting
    /// overlapping sampling work or queueing a backlog of samples.
    private var isSampling = false
    /// Main-thread publishing callback for completed samples.
    ///
    /// The wrapped closure only ever executes on the main thread: it is
    /// invoked exclusively from the sampling queue's `DispatchQueue.main.async`
    /// completion. Every piece of model state it touches (`isSampling`,
    /// `sampleCount`, `reading`) is confined to the main thread, so the
    /// unchecked Sendable conformance cannot hide a data race.
    private struct MainThreadCallback: @unchecked Sendable {
        private let perform: (GPUReading) -> Void
        init(_ perform: @escaping (GPUReading) -> Void) { self.perform = perform }
        func call(_ reading: GPUReading) { perform(reading) }
    }
    private var onSampleReady: MainThreadCallback?

    /// The most recently published GPU reading.
    @Published var reading: GPUReading = GPUReading(
        isAvailable: false,
        deviceUtilization: nil,
        rendererUtilization: nil,
        tilerUtilization: nil
    )

    // MARK: - Lifecycle

    /// Creates a model backed by a live `GPUProvider` and begins sampling
    /// unless GPU sampling is disabled by `MACROSCOPE_GPU_DISABLED=1`.
    init() {
        let provider = GPUProvider()
        self.sampler = { provider.sample() }
        beginSamplingIfNeeded()
    }

    /// Creates a model with an injected sampling function.
    ///
    /// Test seam: allows tests to inject deterministic sampling behavior
    /// without launching an `ioreg` subprocess.
    init(sampler: @escaping @Sendable () -> GPUReading) {
        self.sampler = sampler
        beginSamplingIfNeeded()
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
                // Skip if a sample is already running — prevents overlapping
                // samples and unbounded queue buildup.
                guard !self.isSampling else { return }
                self.isSampling = true
                let sampler = self.sampler
                let callback = self.onSampleReady
                self.sampleQueue.async {
                    let reading = sampler()
                    DispatchQueue.main.async {
                        callback?.call(reading)
                    }
                }
            }
        os_log(.debug, log: modelLog, "GPUModel.startSampling - timer created and connected")
    }

    /// Configures the main-thread publishing callback and starts sampling
    /// unless GPU sampling is disabled by the `MACROSCOPE_GPU_DISABLED`
    /// environment variable.
    private func beginSamplingIfNeeded() {
        onSampleReady = MainThreadCallback { [weak self] reading in
            guard let self = self else { return }
            self.isSampling = false
            os_log(.debug, log: modelLog,
                   "GPUModel.timer - sample #%d: isAvailable=%d, device=%@, renderer=%@, tiler=%@",
                   self.sampleCount,
                   reading.isAvailable ? 1 : 0,
                   reading.deviceUtilization.map { String(format: "%.1f", $0) } ?? "nil",
                   reading.rendererUtilization.map { String(format: "%.1f", $0) } ?? "nil",
                   reading.tilerUtilization.map { String(format: "%.1f", $0) } ?? "nil")
            self.reading = reading
        }
        os_log(.debug, log: modelLog, "GPUModel.init - starting sampling")
        if ProcessInfo.processInfo.environment["MACROSCOPE_GPU_DISABLED"] != "1" {
            startSampling()
        } else {
            os_log(.debug, log: modelLog, "GPUModel.init - GPU sampling disabled by MACROSCOPE_GPU_DISABLED=1")
        }
    }
}
