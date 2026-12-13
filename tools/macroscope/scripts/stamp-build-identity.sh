#!/bin/bash
set -euo pipefail

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
source_file="${SRCROOT}/Sources/Macroscope/ApplicationMetadata.swift"
sequence_dir="${HOME}/Library/Application Support/Macroscope"
sequence_db="${sequence_dir}/development-build-sequence.sqlite3"

test -f "$plist" || { echo "error: Missing built Info.plist: $plist" >&2; exit 1; }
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

set_string() {
    if /usr/libexec/PlistBuddy -c "Print :$1" "$plist" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :$1 $2" "$plist"
    else
        /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$plist"
    fi
}
set_string CFBundleVersion "$number"
set_string MacroscopeGitRevision "$revision"
set_string MacroscopeGitBranch "$branch"
set_string MacroscopeBuildConfiguration "$CONFIGURATION"
set_string MacroscopeBuildTimestamp "$timestamp"
set_string MacroscopeBuildIdentity "$identity"
set_string MacroscopeDevelopmentGate "$gate"
echo "Macroscope build $number ($identity), $revision $branch $CONFIGURATION $timestamp"
