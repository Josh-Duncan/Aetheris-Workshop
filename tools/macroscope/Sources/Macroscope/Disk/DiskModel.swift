import Combine
import SwiftUI
import os.log

private let modelLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "DiskModel")

/// A live, observable model for host-wide physical disk I/O throughput.
///
/// Creates a `DiskProvider` and samples it on a 1-second MainActor timer.
/// Each new `DiskReading` is published via `@Published` so that SwiftUI
/// can observe it through the standard `ObservableObject` mechanism.
///
/// Sampling begins automatically when the model is instantiated; no user
/// interaction is required. The model stops sampling when it is deinitialized.
///
/// Displayed units are decimal SI (1 KB/s = 1000 B/s, 1 MB/s = 10^6 B/s,
/// 1 GB/s = 10^9 B/s).
final class DiskModel: ObservableObject {
    private let provider = DiskProvider()
    private var cancellable: AnyCancellable?
    private var sampleCount = 0

    /// The most recently published disk I/O reading.
    @Published var reading: DiskReading = DiskReading(
        isAvailable: false,
        readBytesPerSecond: nil,
        writeBytesPerSecond: nil,
        devices: nil
    )

    // MARK: - Lifecycle

    init() {
        os_log(.debug, log: modelLog, "DiskModel.init - starting sampling")
        startSampling()
    }

    deinit {
        os_log(.debug, log: modelLog, "DiskModel.deinit - cancelling timer")
        cancellable?.cancel()
    }

    // MARK: - Sampling control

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
                let sample = self.provider.sample()
                os_log(.debug, log: modelLog,
                       "DiskModel.timer - sample #%d: isAvailable=%d, readRate=%@, writeRate=%@",
                       self.sampleCount,
                       sample.isAvailable ? 1 : 0,
                       sample.readBytesPerSecond.map { formatByteRate($0) } ?? "nil",
                       sample.writeBytesPerSecond.map { formatByteRate($0) } ?? "nil")
                self.reading = sample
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
