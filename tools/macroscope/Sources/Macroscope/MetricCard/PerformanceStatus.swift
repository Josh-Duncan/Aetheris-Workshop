import SwiftUI

/// Assesses measured utilization and die temperatures without inferring capacity.
enum PerformanceStatus: Equatable, Sendable {
    case normal, warning, elevated, critical, unknown

    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .yellow
        case .elevated: return .orange
        case .critical: return .red
        case .unknown: return .gray
        }
    }
}

/// Configurable application defaults, not hardware safety limits.
struct PerformanceThresholds {
    var warning: Double = 70
    var elevated: Double = 85
    var critical: Double = 95

    static let `default` = PerformanceThresholds()

    func assess(_ value: Double?, available: Bool = true, stale: Bool = false) -> PerformanceStatus {
        guard available, !stale, let value, value.isFinite,
              warning.isFinite, elevated.isFinite, critical.isFinite,
              warning < elevated, elevated < critical else { return .unknown }
        if value >= critical { return .critical }
        if value >= elevated { return .elevated }
        if value >= warning { return .warning }
        return .normal
    }

    func utilization(_ value: Double?, capacity: Double?, available: Bool = true, stale: Bool = false) -> PerformanceStatus {
        guard let value, let capacity, value.isFinite, capacity.isFinite,
              capacity > 0, value >= 0, value <= capacity else { return .unknown }
        return assess(value / capacity * 100, available: available, stale: stale)
    }

    func temperature(_ value: Double?, available: Bool = true, stale: Bool = false) -> PerformanceStatus {
        guard let value, value.isFinite, value > -50, value < 150 else { return .unknown }
        return assess(value, available: available, stale: stale)
    }
}
