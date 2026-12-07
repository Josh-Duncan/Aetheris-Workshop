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

    /// The most recently published network I/O reading.
    @Published var reading: NetworkReading = NetworkReading(
        isAvailable: false,
        receiveBytesPerSecond: nil,
        transmitBytesPerSecond: nil,
        interfaces: nil
    )

    // MARK: - Lifecycle

    init() {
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
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog,
                       "NetworkModel.timer - sample #%d: isAvailable=%d, receiveRate=%@, transmitRate=%@",
                       self.sampleCount,
                       sample.isAvailable ? 1 : 0,
                       sample.receiveBytesPerSecond.map { formatByteRate($0) } ?? "nil",
                       sample.transmitBytesPerSecond.map { formatByteRate($0) } ?? "nil")
                self.reading = sample
            }
        os_log(.debug, log: modelLog, "NetworkModel.startSampling - timer created and connected")
    }
}