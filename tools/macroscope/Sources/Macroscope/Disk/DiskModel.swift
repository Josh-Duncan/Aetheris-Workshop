import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "DiskModel")

/// A live, observable model for host-wide physical disk I/O throughput.
///
/// Creates a `DiskProvider` and samples it on a dedicated serial background
/// queue scheduled by a 1-second main-runloop timer, so the `ioreg` subprocess
/// work never runs on the main thread. Each new `DiskReading` is published on
/// the main thread via `@Published` so that SwiftUI can observe it through
/// the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// Displayed units are decimal SI (1 KB/s = 1000 B/s, 1 MB/s = 10^6 B/s,
/// 1 GB/s = 10^9 B/s).
final class DiskModel: ObservableObject {
    /// Sampling function executed on `sampleQueue`. Production uses the
    /// model's `DiskProvider`; tests inject deterministic fixtures. The
    /// `@Sendable` requirement guarantees the closure and its captures are
    /// safe to pass across the main-thread and sampling-queue boundary.
    private let sampler: @Sendable () -> DiskReading
    private var cancellable: AnyCancellable?
    private var sampleCount = 0
    /// Serial queue that owns disk sampling so the `ioreg` subprocess work in
    /// `DiskProvider.sample()` never runs on the main thread.
    private let sampleQueue = DispatchQueue(label: "com.aetheris.Macroscope.disk-sample")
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
        private let perform: (DiskReading) -> Void
        init(_ perform: @escaping (DiskReading) -> Void) { self.perform = perform }
        func call(_ reading: DiskReading) { perform(reading) }
    }
    private var onSampleReady: MainThreadCallback?

    /// The most recently published disk I/O reading.
    @Published var reading: DiskReading = DiskReading(
        isAvailable: false,
        readBytesPerSecond: nil,
        writeBytesPerSecond: nil,
        devices: nil
    )

    // MARK: - Lifecycle

    /// Creates a model backed by a live `DiskProvider` and begins sampling.
    init() {
        let provider = DiskProvider()
        self.sampler = { provider.sample() }
        beginSampling()
    }

    /// Creates a model with an injected sampling function.
    ///
    /// Test seam: allows tests to inject deterministic sampling behavior
    /// without launching an `ioreg` subprocess.
    init(sampler: @escaping @Sendable () -> DiskReading) {
        self.sampler = sampler
        beginSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "DiskModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    /// Configures the main-thread publishing callback and starts the
    /// sampling timer.
    private func beginSampling() {
        onSampleReady = MainThreadCallback { [weak self] reading in
            guard let self = self else { return }
            self.isSampling = false
            os_log(.debug, log: modelLog,
                   "DiskModel.timer - sample #%d: isAvailable=%d, readRate=%@, writeRate=%@",
                   self.sampleCount,
                   reading.isAvailable ? 1 : 0,
                   reading.readBytesPerSecond.map { formatByteRate($0) } ?? "nil",
                   reading.writeBytesPerSecond.map { formatByteRate($0) } ?? "nil")
            self.reading = reading
        }
        os_log(.debug, log: modelLog, "DiskModel.init - starting sampling")
        startSampling()
    }

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "DiskModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "DiskModel.startSampling - creating timer")
        cancellable = Timer.publish(every: 1.0, on: .main, in: .common)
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
        os_log(.debug, log: modelLog, "DiskModel.startSampling - timer created and connected")
    }
}

// MARK: - Formatting

/// Formats a byte rate as a human-readable string with appropriate SI unit.
///
/// Uses decimal SI units: B/s, KB/s (10^3), MB/s (10^6), GB/s (10^9).
func formatByteRate(_ bytesPerSecond: Double) -> String {
    let absRate = abs(bytesPerSecond)
    if absRate >= 1_000_000_000.0 {
        return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000.0)
    } else if absRate >= 1_000_000.0 {
        return String(format: "%.2f MB/s", bytesPerSecond / 1_000_000.0)
    } else if absRate >= 1_000.0 {
        return String(format: "%.2f KB/s", bytesPerSecond / 1_000.0)
    } else {
        return String(format: "%.0f B/s", bytesPerSecond)
    }
}
