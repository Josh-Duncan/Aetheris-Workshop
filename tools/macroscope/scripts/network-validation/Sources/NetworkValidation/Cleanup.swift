import Foundation

// MARK: - Cleanup Manager

/// Manages harness-owned artifact lifecycle with manifest-based safety.
enum CleanupManager {
    static let artifactsPrefix = ".macroscope-validation"
    static let manifestFilename = "manifest.json"

    /// Creates the harness-owned directory and returns its path.
    static func createRunDirectory(shareRoot: URL, runId: String) throws -> URL {
        let base = shareRoot.appendingPathComponent(artifactsPrefix)
        let runDir = base.appendingPathComponent(runId)
        try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
        return runDir
    }

    /// Writes the run manifest to the run directory.
    static func writeManifest(_ manifest: RunManifest, at directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(manifest)
        let manifestURL = directory.appendingPathComponent(manifestFilename)
        try data.write(to: manifestURL)
    }

    /// Reads and validates a manifest from disk.
    static func readManifest(at directory: URL) -> RunManifest? {
        let manifestURL = directory.appendingPathComponent(manifestFilename)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: manifestURL.path),
              attributes[.type] as? FileAttributeType != .typeSymbolicLink else { return nil }
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(RunManifest.self, from: data) else {
            return nil
        }
        return manifest
    }

    /// Returns all files in the run directory (non-recursive).
    static func listArtifacts(in directory: URL) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return items.filter { !$0.lastPathComponent.hasPrefix(".") || $0.lastPathComponent == manifestFilename }
    }

    /// Safely removes only files positively identified as belonging to the given run.
    /// A missing, corrupt, mismatched, or ambiguous manifest is fail-closed.
    static func safeCleanup(runDirectory: URL, manifest: RunManifest) -> (cleaned: Int, errors: [String]) {
        var cleaned = 0
        var errors: [String] = []

        guard FileManager.default.fileExists(atPath: runDirectory.path) else {
            return (0, ["Run directory does not exist: \(runDirectory.path)"])
        }

        let manifestURL = runDirectory.appendingPathComponent(manifestFilename)
        guard let diskManifest = readManifest(at: runDirectory) else {
            return (0, ["Missing or corrupted ownership manifest; preserving uncertain artifacts"])
        }
        guard diskManifest.runId == manifest.runId,
              diskManifest.runId == runDirectory.lastPathComponent,
              diskManifest.runDirectory == runDirectory.path,
              !diskManifest.shareRoot.isEmpty else {
            return (0, ["Manifest does not match run directory; preserving uncertain artifacts"])
        }
        guard let ownedPath = diskManifest.testFileRemote, !ownedPath.isEmpty else {
            return (0, ["Manifest does not identify a removable remote artifact; preserving run directory"])
        }
        let ownedURL = URL(fileURLWithPath: ownedPath)
        guard isOwnedArtifact(ownedURL, runDirectory: runDirectory) else {
            return (0, ["Manifest artifact is outside the run directory or ambiguous; preserving uncertain artifacts"])
        }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: ownedURL.path),
           attributes[.type] as? FileAttributeType == .typeSymbolicLink {
            return (0, ["Owned artifact is a symlink; preserving uncertain artifacts"])
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: ownedURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return (0, ["Owned artifact is missing or is a directory; preserving run directory"])
        }
        do {
            try FileManager.default.removeItem(at: ownedURL)
            cleaned += 1
        } catch {
            errors.append("Failed to remove owned artifact: \(error.localizedDescription)")
        }
        do {
            try FileManager.default.removeItem(at: manifestURL)
            cleaned += 1
        } catch {
            errors.append("Failed to remove manifest: \(error.localizedDescription)")
        }
        do {
            let remaining = try FileManager.default.contentsOfDirectory(atPath: runDirectory.path)
            if remaining.isEmpty {
                try FileManager.default.removeItem(at: runDirectory)
                cleaned += 1
            } else {
                errors.append("Run directory is not empty; preserving remaining artifacts")
            }
        } catch {
            errors.append("Cannot verify run directory is empty: \(error.localizedDescription)")
        }

        return (cleaned, errors)
    }

    private static func isOwnedArtifact(_ artifact: URL, runDirectory: URL) -> Bool {
        let runPath = runDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let artifactPath = artifact.resolvingSymlinksInPath().standardizedFileURL.path
        return artifactPath.hasPrefix(runPath + "/")
    }

    /// Recovers artifacts from an interrupted run by reading the manifest.
    /// Returns the manifest if found, nil otherwise.
    static func recoverInterruptedRun(shareRoot: URL) -> RunManifest? {
        let base = shareRoot.appendingPathComponent(artifactsPrefix)
        guard let items = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return nil }
        for item in items.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard item.hasDirectoryPath,
                  let manifest = readManifest(at: item) else { continue }
            return manifest
        }
        return nil
    }
}
