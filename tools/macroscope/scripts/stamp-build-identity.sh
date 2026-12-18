#!/bin/bash
set -euo pipefail

source_file="${SRCROOT}/Sources/Macroscope/ApplicationMetadata.swift"
sequence_dir="${HOME}/Library/Application Support/Macroscope"
sequence_db="${sequence_dir}/development-build-sequence.sqlite3"

case "${CURRENT_PROJECT_VERSION:-}" in
    ''|*[!0-9]*) echo "error: CURRENT_PROJECT_VERSION must be a nonnegative integer" >&2; exit 1 ;;
esac
initial_number=$((CURRENT_PROJECT_VERSION + 1))
mkdir -p "$sequence_dir"
number=$(/usr/bin/sqlite3 -cmd '.timeout 30000' "$sequence_db" \
    "BEGIN IMMEDIATE; CREATE TABLE IF NOT EXISTS build_sequence (id INTEGER PRIMARY KEY CHECK (id = 1), value INTEGER NOT NULL); INSERT INTO build_sequence VALUES (1, $initial_number) ON CONFLICT(id) DO UPDATE SET value = MAX(value + 1, $initial_number) RETURNING value; COMMIT;")
revision=$(/usr/bin/git -C "$SRCROOT" rev-parse --short=12 HEAD)
branch=$(/usr/bin/git -C "$SRCROOT" symbolic-ref --quiet --short HEAD || true)
if [ -z "$branch" ]; then branch="detached"; fi
timestamp=$(/bin/date '+%Y-%m-%dT%H:%M:%S%z')
identity=$(/usr/bin/uuidgen)
gate=$(/usr/bin/sed -n 's/^[[:space:]]*private static let defaultDevelopmentGate = "\(.*\)"$/\1/p' "$source_file")
test -n "$gate" || { echo "error: Could not identify the development gate" >&2; exit 1; }

# Write stamped metadata inside the .app bundle so copying the app
# preserves its identity. Xcode's ProcessInfoPlist only touches
# Info.plist, so a sibling file inside Contents/ survives reordering.
stamped_file="${TARGET_BUILD_DIR}/Macroscope.app/Contents/MacroscopeBuildIdentity.plist"
mkdir -p "$(dirname "$stamped_file")"
cat > "$stamped_file" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleVersion</key>
    <string>${number}</string>
    <key>MacroscopeGitRevision</key>
    <string>${revision}</string>
    <key>MacroscopeGitBranch</key>
    <string>${branch}</string>
    <key>MacroscopeBuildConfiguration</key>
    <string>${CONFIGURATION}</string>
    <key>MacroscopeBuildTimestamp</key>
    <string>${timestamp}</string>
    <key>MacroscopeBuildIdentity</key>
    <string>${identity}</string>
    <key>MacroscopeDevelopmentGate</key>
    <string>${gate}</string>
</dict>
</plist>
PLIST

echo "Macroscope build $number ($identity), $revision $branch $CONFIGURATION $timestamp"
