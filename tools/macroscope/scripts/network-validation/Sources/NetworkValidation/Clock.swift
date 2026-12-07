import Foundation
import Darwin

// MARK: - Clock

/// Monotonic and wall-clock time source shared by all experiment records.
enum Clock {
    static let start = continuousTime()

    static func continuousTime() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000.0
    }

    static func elapsed() -> Double { continuousTime() - start }

    static func utcNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}

// MARK: - Cancellation

/// Thread-safe bounded experiment cancellation state.
final class CancellationState: @unchecked Sendable {
    struct Request {
        let timestamp: String
        let elapsed: Double
        let phase: String?
        let reason: String
    }

    private let condition = NSCondition()
    private var request: Request?
    private var phase: String?

    var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return request != nil
    }

    var cancellationRequest: Request? {
        condition.lock()
        defer { condition.unlock() }
        return request
    }

    func setPhase(_ name: String?) {
        condition.lock()
        phase = name
        condition.unlock()
    }

    func cancel(reason: String = "SIGINT") {
        condition.lock()
        if request == nil {
            request = Request(timestamp: Clock.utcNow(), elapsed: Clock.elapsed(), phase: phase, reason: reason)
            condition.broadcast()
        }
        condition.unlock()
    }

    func wait(seconds: Double) {
        condition.lock()
        if request == nil && seconds > 0 {
            _ = condition.wait(until: Date(timeIntervalSinceNow: seconds))
        }
        condition.unlock()
    }
}

// MARK: - Arguments

/// Validates and stores command-line experiment configuration.
struct Arguments: Sendable {
    enum Mode: String, Sendable {
        case smoke, upload, download, bidirectional, sequential
    }

    var share: URL
    var mode: Mode = .smoke
    var fileSize: Int64 = 256_000_000  // 256 MB default for smoke
    var outputDirectory: URL
    var samplingInterval: Double = 0.5

    static func parse(_ argv: [String], projectRoot: URL) -> Arguments? {
        var args = Arguments(share: URL(fileURLWithPath: "/"), outputDirectory: projectRoot.appendingPathComponent("network-results", isDirectory: true))
        var i = 1
        while i < argv.count {
            let key = argv[i]
            guard i + 1 < argv.count || key == "--help" || key == "-h" else {
                fputs("Missing value for \(key)\n", stderr)
                return nil
            }
            switch key {
            case "--help", "-h":
                usage()
                return nil
            case "--share":
                args.share = URL(fileURLWithPath: argv[i + 1], isDirectory: true)
                i += 2
            case "--mode":
                guard let m = Mode(rawValue: argv[i + 1]) else {
                    fputs("Invalid mode: \(argv[i + 1]). Must be smoke, upload, download, bidirectional, or sequential.\n", stderr)
                    return nil
                }
                args.mode = m
                i += 2
            case "--size":
                guard let v = Int64(argv[i + 1]), v >= 256_000_000 else {
                    fputs("Size must be at least 256 MB.\n", stderr)
                    return nil
                }
                args.fileSize = v
                i += 2
            case "--output-dir", "--output":
                args.outputDirectory = URL(fileURLWithPath: argv[i + 1], isDirectory: true)
                i += 2
            case "--sampling-interval", "--interval":
                guard let v = Double(argv[i + 1]), v > 0 else {
                    fputs("Sampling interval must be positive.\n", stderr)
                    return nil
                }
                args.samplingInterval = v
                i += 2
            default:
                fputs("Unknown argument: \(key)\n", stderr)
                return nil
            }
        }
        return args
    }

    static func usage() {
        print("""
        network-validation — Native network throughput validation harness

        Usage:
          network-validation --share <mounted-directory> [options]

        Options:
          --share <directory>      Required. Path to an already-mounted network share root.
          --mode <mode>            smoke | upload | download | bidirectional | sequential
                                   Default: smoke
          --size <bytes>           Test file size in bytes (minimum 256 MB). Default: 256000000
          --output-dir <dir>       Directory for JSONL output and artifacts. Default: ./network-results
          --sampling-interval <s>  Counter-sampling cadence in seconds. Default: 0.5

        Safety:
          - The share path is accepted at runtime only; never stored in project files.
          - All test artifacts live beneath <share>/.macroscope-validation/<run-id>/.
          - Cleanup removes only harness-owned artifacts identified by manifest.
          - No credentials, no sudo, no network configuration changes.

        Examples:
          network-validation --share /Volumes/home --mode smoke
          network-validation --share /Volumes/home --mode sequential --size 2000000000
          network-validation --share /Volumes/home --mode upload --size 500000000 \
            --output-dir /tmp/net-test --sampling-interval 0.25
        """)
    }
}
