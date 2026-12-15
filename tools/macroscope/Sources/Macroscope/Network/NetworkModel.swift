import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "NetworkModel")

/// A live, observable model for host-wide network receive and transmit throughput.
///
/// Creates a `NetworkProvider` and samples it on a 1-second MainActor timer.
/// Each new `NetworkReading` is published via `@Published` so that SwiftUI
/// can observe it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// Displayed units are decimal SI (1 KB/s = 1000 B/s, 1 MB/s = 10^6 B/s,
/// 1 GB/s = 10^9 B/s). Primary value is total throughput = Receive + Transmit.
final class NetworkModel: ObservableObject {
    private let provider = NetworkProvider()
    private var cancellable: AnyCancellable?
    private var sampleCount = 0
    /// Serial queue ensures only one sample runs at a time.
    private let sampleQueue = DispatchQueue(label: "com.aetheris.Macroscope.network-sample")
    /// True while a sample is in flight; prevents the timer from queueing overlapping work.
    private var isSampling = false
    /// Thread-safe callback for publishing results on the main thread.
    /// Wrapped in @unchecked Sendable so it can be passed across queue boundaries
    /// without triggering region-isolation diagnostics.
    private struct MainThreadCallback: @unchecked Sendable {
        private let perform: (NetworkReading) -> Void
        init(_ perform: @escaping (NetworkReading) -> Void) { self.perform = perform }
        func call(_ reading: NetworkReading) { perform(reading) }
    }
    private var onSampleReady: MainThreadCallback?

    /// The most recently published network I/O reading.
    @Published var reading: NetworkReading = NetworkReading(
        isAvailable: false,
        receiveBytesPerSecond: nil,
        transmitBytesPerSecond: nil,
        interfaces: nil
    )

    // MARK: - Lifecycle

    init() {
        self.onSampleReady = MainThreadCallback { [weak self] reading in
            guard let self = self else { return }
            self.isSampling = false
            os_log(.debug, log: modelLog,
                   "NetworkModel.timer - sample #%d: isAvailable=%d, receiveRate=%@, transmitRate=%@",
                   self.sampleCount,
                   reading.isAvailable ? 1 : 0,
                   reading.receiveBytesPerSecond.map { formatByteRate($0) } ?? "nil",
                   reading.transmitBytesPerSecond.map { formatByteRate($0) } ?? "nil")
            self.reading = reading
        }
        os_log(.debug, log: modelLog, "NetworkModel.init - starting sampling")
        startSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "NetworkModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

    private func startSampling() {
        guard cancellable == nil else {
            os_log(.debug, log: modelLog, "NetworkModel.startSampling - already started")
            return
        }
        os_log(.debug, log: modelLog, "NetworkModel.startSampling - creating timer")
        cancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.sampleCount += 1
                // Skip if a sample is already running — prevents unbounded queue buildup.
                guard !self.isSampling else { return }
                self.isSampling = true
                let provider = self.provider
                let callback = self.onSampleReady
                self.sampleQueue.async {
                    let sample = provider.sample()
                    DispatchQueue.main.async {
                        callback?.call(sample)
                    }
                }
            }
        os_log(.debug, log: modelLog, "NetworkModel.startSampling - timer created and connected")
    }
}