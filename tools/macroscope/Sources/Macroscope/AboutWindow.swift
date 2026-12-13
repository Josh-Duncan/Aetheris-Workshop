import SwiftUI

/// Native macOS About window for Macroscope.
///
/// Displays application name, version, build number, development gate,
/// and release classification. All values are read from the single
/// ApplicationMetadata source — no duplicated version constants.
struct AboutWindow: View {
    var body: some View {
        VStack(spacing: 12) {
            // Application name
            Text(ApplicationMetadata.aboutTitle)
                .font(.title2)
                .fontWeight(.semibold)

            // Version and build — from bundle metadata
            Text(ApplicationMetadata.versionLine)
                .font(.body)
                .foregroundColor(.secondary)

            // Gate and release classification — from maintained source
            Text(ApplicationMetadata.gateLine)
                .font(.subheadline)
                .foregroundColor(.secondary)

            Text("\(ApplicationMetadata.gitBranch) · \(ApplicationMetadata.gitRevision) · \(ApplicationMetadata.buildConfiguration)")
                .font(.caption)
                .foregroundColor(.secondary)
            Text(ApplicationMetadata.buildTimestamp)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(ApplicationMetadata.buildIdentity)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(24)
        .fixedSize()
    }
}
