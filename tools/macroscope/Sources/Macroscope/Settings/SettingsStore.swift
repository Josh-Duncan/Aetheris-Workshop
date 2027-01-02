// SettingsStore — typed persistence gateway for Macroscope user settings.
//
// This file owns the UserDefaults-backed settings API. GraphRenderingMode is
// the first persisted setting; future settings follow the same typed
// raw-value pattern so the stored plist stays decoupled from enum types.

import Combine
import Foundation

/// A typed, singleton settings store backed by `UserDefaults.standard`.
///
/// SettingsStore owns the schema version and exposes a typed API for the
/// persisted settings. Storing raw values rather than enum instances keeps the
/// plist clean and decoupled from the enum type, so a renamed or removed case
/// can never crash the load.
@MainActor
final class SettingsStore: ObservableObject {
    /// The shared singleton instance.
    static let shared = SettingsStore()

    /// The schema version this build writes on first launch.
    ///
    /// Exposed as a static constant so future migrations have an anchor.
    static let currentSchemaVersion: Int = 1

    private let defaults: UserDefaults

    /// Key under which the schema version is stored.
    private static let schemaVersionKey = "settingsVersion"

    /// Key under which the graph-mode dictionary is stored.
    private static let graphModesKey = "graphModes"

    /// Key under which the window full-screen flag is stored.
    private static let windowFullScreenKey = "windowFullScreen"

    /// Creates a settings store and ensures the schema version key exists.
    ///
    /// If the schema version key is absent, the current version is written.
    /// - Parameter defaults: The user defaults domain to persist into.
    ///   Defaults to `.standard` for production use.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.schemaVersionKey) == nil {
            defaults.set(Self.currentSchemaVersion, forKey: Self.schemaVersionKey)
        }
    }

    /// Reads the persisted graph-mode dictionary.
    ///
    /// Returns an empty dictionary if no modes have been persisted.
    func graphModes() -> [String: String] {
        defaults.dictionary(forKey: Self.graphModesKey) as? [String: String] ?? [:]
    }

    /// Persists the raw value for a single tile's graph mode.
    ///
    /// - Parameters:
    ///   - rawValue: The raw value string of the graph rendering mode.
    ///   - tile: The tile identifier whose mode is being set.
    func setGraphMode(_ rawValue: String, forTile tile: String) {
        var modes = graphModes()
        modes[tile] = rawValue
        defaults.set(modes, forKey: Self.graphModesKey)
    }

    /// Reads the persisted window full-screen flag.
    ///
    /// Returns false when the key has never been written, matching the
    /// store-raw-values, default-at-read-time discipline.
    func windowIsFullScreen() -> Bool {
        defaults.bool(forKey: Self.windowFullScreenKey)
    }

    /// Persists the window full-screen flag.
    ///
    /// - Parameter value: Whether the main window should be restored full screen.
    func setWindowIsFullScreen(_ value: Bool) {
        defaults.set(value, forKey: Self.windowFullScreenKey)
    }
}