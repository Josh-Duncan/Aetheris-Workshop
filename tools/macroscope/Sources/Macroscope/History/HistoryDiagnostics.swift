import Foundation

/// Low-overhead diagnostic collector for history query instrumentation.
///
/// Enabled by setting `MACROSCOPE_HISTORY_DIAGNOSTICS=1` in the process
/// environment. When enabled, collects per-metric query counts, snapshot
/// counts, elements copied, accumulated and maximum query durations.
/// Emits a summary every 30 seconds via NSLog.
@MainActor
final class HistoryDiagnostics {
    /// Per-metric measurement categories.
    enum MetricKind: String, CaseIterable {
        case cpu, memory, thermal, gpu, disk, network, temperature
    }

    /// Accumulated statistics for a single metric kind.
    struct MetricStats {
        var queryCount: Int = 0
        var snapshotCount: Int = 0
        var elementsCopied: Int = 0
        var accumulatedDurationNanoseconds: UInt64 = 0
        var maxDurationNanoseconds: UInt64 = 0
    }

    private var stats: [MetricKind: MetricStats] = [:]
    private var lastReportTime: Date = Date()

    // MARK: - Public API

    /// Whether diagnostics are enabled via environment variable.
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["MACROSCOPE_HISTORY_DIAGNOSTICS"] == "1"
    }

    /// Shared singleton instance.
    static let shared = HistoryDiagnostics()

    /// Captures the start of a history query for the given metric.
    /// Returns a monotonic timestamp to pass to `recordQueryEnd`.
    /// No-op when disabled.
    func recordQueryStart(_ metric: MetricKind) -> UInt64 {
        guard Self.isEnabled else { return 0 }
        _ = stats[metric]
        return monotonicNowNanoseconds()
    }

    /// Records a ring-buffer snapshot for the given metric.
    /// No-op when disabled.
    func recordSnapshot(_ metric: MetricKind, elements: Int) {
        guard Self.isEnabled else { return }
        var s = stats[metric, default: .init()]
        s.snapshotCount += 1
        s.elementsCopied += elements
        stats[metric] = s
    }

    /// Completes timing for a history query and aggregates the result.
    /// No-op when disabled. Emits a summary every 30 seconds.
    func recordQueryEnd(_ metric: MetricKind, startTime: UInt64) {
        guard Self.isEnabled else { return }
        let duration = monotonicNowNanoseconds() - startTime
        var s = stats[metric, default: .init()]
        s.queryCount += 1
        s.accumulatedDurationNanoseconds += duration
        s.maxDurationNanoseconds = max(s.maxDurationNanoseconds, duration)
        stats[metric] = s
        maybeEmitSummary()
    }

    // MARK: - Summary emission

    private func maybeEmitSummary() {
        let now = Date()
        guard now.timeIntervalSince(lastReportTime) >= 30 else { return }
        lastReportTime = now

        var hasData = false
        for metric in MetricKind.allCases {
            if (stats[metric]?.queryCount ?? 0) > 0 {
                hasData = true
                break
            }
        }
        guard hasData else { return }

        var line = "HISTORY_DIAGNOSTIC time=\(now.timeIntervalSince1970)"
        for metric in MetricKind.allCases {
            let s = stats[metric]
            guard let s, s.queryCount > 0 else { continue }
            let avgUs = Double(s.accumulatedDurationNanoseconds) / Double(s.queryCount) / 1000.0
            let maxUs = Double(s.maxDurationNanoseconds) / 1000.0
            let totMs = Double(s.accumulatedDurationNanoseconds) / 1_000_000.0
            line += " \(metric.rawValue)=q\(s.queryCount) snap\(s.snapshotCount) cp\(s.elementsCopied) tot\(String(format: "%.2f", totMs))ms max\(String(format: "%.2f", maxUs))us avg\(String(format: "%.2f", avgUs))us"
        }
        NSLog(line)

        // Reset counters after emitting so the next window is independent.
        stats.removeAll()
    }
}

