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

# The built Info.plist and the authoritative identity file both live inside the
# app bundle. Xcode's ProcessInfoPlist writes the template values into
# Info.plist; this phase runs after it and overwrites them with the stamped
# identity, so the bundle metadata and the identity file always carry the same
# values and copying the app preserves its identity.
#
# The identity file is placed under Contents/Resources/ rather than directly
# under Contents/. The code-signing tool treats a file sitting at the top level
# of Contents/ (other than the recognized Info.plist and PkgInfo) as a code
# object that must itself be signed; a .plist is not a signable code object, so
# signing the bundle fails with "code object is not signed at all". Under
# Contents/Resources/ the file is treated as a sealed resource, which is the
# correct home for bundle metadata.
app_contents="${TARGET_BUILD_DIR}/Macroscope.app/Contents"
info_plist="${app_contents}/Info.plist"
test -f "$info_plist" || { echo "error: Missing built Info.plist: $info_plist" >&2; exit 1; }

set_string() {
    if /usr/libexec/PlistBuddy -c "Print :$1" "$info_plist" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :$1 $2" "$info_plist"
    else
        /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$info_plist"
    fi
}
set_string CFBundleVersion "$number"
set_string MacroscopeGitRevision "$revision"
set_string MacroscopeGitBranch "$branch"
set_string MacroscopeBuildConfiguration "$CONFIGURATION"
set_string MacroscopeBuildTimestamp "$timestamp"
set_string MacroscopeBuildIdentity "$identity"
set_string MacroscopeDevelopmentGate "$gate"

# A file inside Contents/Resources/ survives any ProcessInfoPlist reordering
# because ProcessInfoPlist only touches Info.plist. ApplicationMetadata reads
# this file first, so it is the authoritative record of the build identity.
stamped_file="${app_contents}/Resources/MacroscopeBuildIdentity.plist"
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
