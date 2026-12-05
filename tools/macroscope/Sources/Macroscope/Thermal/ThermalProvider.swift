import Foundation
import os.log

private let thermalLog = OSLog(subsystem: "com.aetheris.Macroscope", category: "Thermal")

/// A single thermal state reading from the provider.
///
/// Metric semantics:
/// - `state`: the current `ProcessInfo.ThermalState` of the system.
///   This is a categorical system condition, NOT a temperature measurement.
///   Values: nominal, fair, serious, critical.
/// - `isAvailable`: always `true` on supported platforms (macOS 10.10.3+).
///   Set to `false` only for unknown or unmapped raw values.
struct ThermalReading: Sendable {
    let isAvailable: Bool
    let state: ProcessInfo.ThermalState
}

/// Reads the current macOS thermal state from `ProcessInfo.processInfo.thermalState`.
///
/// This is a categorical system condition API — it does NOT return actual
/// temperatures, fan RPMs, or sensor values. It reports the system's
/// thermal management level as observed by the operating system.
///
/// - Returns `ThermalReading` with `isAvailable = true` when the platform
///   supports the API and the raw value maps to a known state.
/// - Returns `ThermalReading(isAvailable: false, state: .nominal)` for
///   unknown or future raw values that the OS may introduce.
final class ThermalProvider {
    func sample() -> ThermalReading {
        // Access thermalState first — required before observing the notification.
        let rawState = ProcessInfo.processInfo.thermalState
        let mappedState = ThermalProvider.mapRawState(rawState)
        let isAvailable = mappedState != nil

        if let state = mappedState {
            os_log(.debug, log: thermalLog,
                   "ThermalProvider.sample - thermal state: \(state.rawValue) (\(ThermalProvider.thermalStateLabel(state)))")
        } else {
            os_log(.debug, log: thermalLog,
                   "ThermalProvider.sample - unknown raw thermal state: %ld", rawState.rawValue)
        }

        return ThermalReading(
            isAvailable: isAvailable,
            state: isAvailable ? mappedState! : .nominal
        )
    }

    // MARK: - Raw state mapping

    /// Maps a raw `NSProcessInfoThermalState` value to a Swift `ProcessInfo.ThermalState`.
    ///
    /// Known values: 0 = nominal, 1 = fair, 2 = serious, 3 = critical.
    /// Any unrecognized value is treated as unavailable to avoid silently
    /// presenting an incorrect label.
    static func mapRawState(_ raw: ProcessInfo.ThermalState) -> ProcessInfo.ThermalState? {
        switch raw {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default:
            os_log(.debug, log: thermalLog,
                   "ThermalProvider.mapRawState - encountered unknown thermal state: %ld", raw.rawValue)
            return nil
        }
    }

    /// Returns a human-readable label for a thermal state.
    static func thermalStateLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}