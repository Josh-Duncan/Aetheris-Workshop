import Foundation

/// Authoritative application metadata source for Macroscope.
///
/// All version, build, development-gate, and release-classification values
/// are read from a single location so that the About window, tests, and
/// build tooling always agree. The marketing version and build number come
/// from the application bundle metadata; the development gate and release
/// classification are maintained here as the single source of truth for
/// development-milestone tracking.
///
/// Versioning policy (permanent requirement for all future gates):
///   - CFBundleShortVersionString (marketing version) represents the
///     application release version and does not change for every gate.
///   - CFBundleVersion (build number) identifies a specific distributable
///     build and must increase for each new distributable build.
///   - developmentGate identifies the validated implementation milestone
///     and is updated when a new gate is human-accepted.
///   - releaseClassification identifies Experimental, Beta, Release
///     Candidate, or Stable status.
struct ApplicationMetadata {

    // MARK: - Bundle resolution

    /// Resolves the Macroscope application bundle.
    ///
    /// In a native app context `Bundle.main` is sufficient. In a test
    /// bundle context (XCTest or Swift Package tests) the main bundle is
    /// the test runner, so we search for the Macroscope bundle by name.
    private static var macroscopeBundle: Bundle {
        // Fast path: running as the actual application.
        if Bundle.main.infoDictionary?["CFBundleIdentifier"] as? String == "com.aetheris.Macroscope" {
            return .main
        }
        // Test/SPM context: locate the Macroscope bundle by executable name.
        if let bundle = Bundle.bundle(forExecutableNamed: "Macroscope") {
            return bundle
        }
        // Fallback: return the main bundle so tests still execute.
        return .main
    }

    #if DEBUG
    /// Exposed for testing: the bundle that metadata is read from.
    static func _testBundle() -> Bundle {
        return macroscopeBundle
    }
    #endif

    // MARK: - Marketing version

    /// The application's marketing version, read from the bundle.
    /// Represents the release version; does not change for every gate.
    static var marketingVersion: String {
        macroscopeBundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    // MARK: - Build identity resolution

    /// Resolves build-identity metadata, preferring the stamped identity
    /// file embedded inside the app bundle over the bundle Info.plist.
    ///
    /// The stamp-build-identity script writes this file unconditionally
    /// into Macroscope.app/Contents/Resources/ during every build. In
    /// incremental builds Xcode may re-run ProcessInfoPlist after the stamp
    /// phase and overwrite Info.plist; the stamped file under Resources/
    /// survives that reordering because ProcessInfoPlist only touches
    /// Info.plist.
    private static var buildIdentityDictionary: [String: Any]? {
        // Primary: read the stamped identity file embedded inside the bundle.
        let bundleURL = URL(fileURLWithPath: macroscopeBundle.bundlePath)
        let stampedURL = bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("Resources")
            .appendingPathComponent("MacroscopeBuildIdentity.plist")
        if let data = try? Data(contentsOf: stampedURL),
           let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            return dict
        }
        // Fallback: metadata is already in the bundle Info.plist.
        if let info = macroscopeBundle.infoDictionary,
           info["MacroscopeBuildIdentity"] != nil {
            return info
        }
        return nil
    }

    // MARK: - Build number

    /// The current build number, read from the bundle or stamped identity file.
    /// Must increase for each new distributable build.
    static var buildNumber: String {
        buildIdentityDictionary?["CFBundleVersion"] as? String
            ?? macroscopeBundle.infoDictionary?["CFBundleVersion"] as? String
            ?? "0"
    }

    // MARK: - Development gate

    /// The current development milestone.
    /// Updated when a new gate is human-accepted.
    private static let defaultDevelopmentGate = "Gate 7C"
    static var developmentGate: String {
        buildIdentityDictionary?["MacroscopeDevelopmentGate"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeDevelopmentGate"] as? String
            ?? defaultDevelopmentGate
    }

    static var gitRevision: String {
        buildIdentityDictionary?["MacroscopeGitRevision"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeGitRevision"] as? String
            ?? "unknown"
    }

    static var gitBranch: String {
        buildIdentityDictionary?["MacroscopeGitBranch"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeGitBranch"] as? String
            ?? "unknown"
    }

    static var buildConfiguration: String {
        buildIdentityDictionary?["MacroscopeBuildConfiguration"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeBuildConfiguration"] as? String
            ?? "unknown"
    }

    static var buildTimestamp: String {
        buildIdentityDictionary?["MacroscopeBuildTimestamp"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeBuildTimestamp"] as? String
            ?? "unknown"
    }

    static var buildIdentity: String {
        buildIdentityDictionary?["MacroscopeBuildIdentity"] as? String
            ?? macroscopeBundle.infoDictionary?["MacroscopeBuildIdentity"] as? String
            ?? "unknown"
    }

    // MARK: - Release classification

    /// The current release classification.
    /// Values: Experimental, Beta, Release Candidate, Stable.
    static let releaseClassification = "Experimental"

    // MARK: - Bundle identity

    /// The application bundle identifier, read from the bundle.
    static var bundleIdentifier: String {
        macroscopeBundle.infoDictionary?["CFBundleIdentifier"] as? String ?? "unknown"
    }

    // MARK: - Display strings

    /// Human-readable version line for the About window.
    /// Format: "Version X.Y.Z (Build N)"
    static var versionLine: String {
        "Version \(marketingVersion) (Build \(buildNumber))"
    }

    /// Human-readable gate/classification line for the About window.
    /// Format: "Classification · Gate N"
    static var gateLine: String {
        "\(releaseClassification) · \(developmentGate)"
    }

    /// Full About-window title line.
    static var aboutTitle: String {
        "Macroscope"
    }
}

// MARK: - Bundle helper

private extension Bundle {
    /// Finds a bundle whose executable name matches the given string.
    ///
    /// Searches the main bundle and all known resource directories.
    /// Returns `nil` when no matching bundle is found.
    static func bundle(forExecutableNamed name: String) -> Bundle? {
        // Check the main bundle first.
        if let info = main.infoDictionary,
           info["CFBundleExecutable"] as? String == name {
            return main
        }
        // Search bundled resources (useful in test contexts).
        if let url = main.resourceURL,
           let bundle = Bundle(url: url.appendingPathComponent("\(name).app/Contents/MacOS/..")) {
            return bundle
        }
        // Search the executable's directory for a sibling .app bundle.
        let execURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments.first ?? "")
        if let appBundle = Bundle(url: execURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) {
            return appBundle
        }
        return nil
    }
}
