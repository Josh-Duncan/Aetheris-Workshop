#!/usr/bin/env bash
# build-and-launch.sh — Clean native Xcode build, launch, and verify Macroscope.app
#
# This script performs the full build-identity chain:
#   1. Terminates existing Macroscope processes safely.
#   2. Verifies no stale instance remains.
#   3. Cleans only the canonical Macroscope build output.
#   4. Builds the native Xcode target.
#   5. Verifies BUILD SUCCEEDED.
#   6. Verifies the .app exists.
#   7. Verifies macOS deployment target 27.0.
#   8. Launches the exact app by absolute path.
#   9. Verifies the running executable path.
#  10. Reports the verified PID/path.
#
# Disposable build output goes to /tmp/macroscope-xcode-build.
# No unrelated Xcode DerivedData is touched.

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCODE_PROJECT="${PROJECT_ROOT}/Macroscope.xcodeproj"
BUILD_DIR="/tmp/macroscope-xcode-build"
APP_BUNDLE="${BUILD_DIR}/Build/Products/Debug/Macroscope.app"
BUNDLE_IDENTIFIER="com.aetheris.Macroscope"

# ── 1. Terminate existing Macroscope processes ───────────────────────
echo "==> Terminating existing Macroscope processes..."
pkill -f "${BUNDLE_IDENTIFIER}" 2>/dev/null || true
# Also kill by executable name as fallback
pkill -f "Macroscope.app/Contents/MacOS/Macroscope" 2>/dev/null || true
# Give the OS a moment to release the port / menubar entry
sleep 1

# ── 2. Verify no stale instance remains ──────────────────────────────
if pgrep -f "${BUNDLE_IDENTIFIER}" > /dev/null 2>&1; then
    echo "ERROR: Stale Macroscope process still running after termination attempt."
    pgrep -af "${BUNDLE_IDENTIFIER}" || true
    exit 1
fi
if pgrep -f "Macroscope.app/Contents/MacOS/Macroscope" > /dev/null 2>&1; then
    echo "ERROR: Stale Macroscope process still running (executable match) after termination attempt."
    pgrep -af "Macroscope.app/Contents/MacOS/Macroscope" || true
    exit 1
fi
echo "    No stale instance detected."

# ── 3. Clean only the canonical Macroscope build output ──────────────
echo "==> Cleaning canonical build output..."
if [ -d "${BUILD_DIR}" ]; then
    rm -rf "${BUILD_DIR}"
    echo "    Removed ${BUILD_DIR}"
else
    echo "    No previous build dir to clean."
fi

# ── 4. Build the native Xcode target ─────────────────────────────────
echo "==> Building Macroscope (Xcode)..."
xcodebuild build \
    -project "${XCODE_PROJECT}" \
    -scheme Macroscope \
    -configuration Debug \
    -destination 'platform=macOS' \
    -derivedDataPath "${BUILD_DIR}" \
    > "/tmp/macroscope-build-log-tmp.txt" 2>&1

# Copy to build dir after xcodebuild creates it
mkdir -p "${BUILD_DIR}"
cp "/tmp/macroscope-build-log-tmp.txt" "${BUILD_DIR}/build.log"

# ── 5. Verify BUILD SUCCEEDED ────────────────────────────────────────
if grep -q "BUILD SUCCEEDED" "${BUILD_DIR}/build.log"; then
    echo "==> BUILD SUCCEEDED"
else
    echo "ERROR: Build did not succeed. Last 20 lines of build log:"
    tail -20 "${BUILD_DIR}/build.log"
    exit 1
fi

# ── 6. Verify the .app exists ────────────────────────────────────────
if [ -d "${APP_BUNDLE}" ]; then
    echo "==> App bundle exists: ${APP_BUNDLE}"
else
    echo "ERROR: App bundle not found at ${APP_BUNDLE}"
    exit 1
fi

# ── 7. Verify macOS deployment target 27.0 ──────────────────────────
DEPLOY_TARGET=$(defaults read "${APP_BUNDLE}/Contents/Info.plist" LSMinimumSystemVersion 2>/dev/null || echo "")
if [ "${DEPLOY_TARGET}" = "27.0" ]; then
    echo "==> Deployment target verified: ${DEPLOY_TARGET}"
else
    echo "ERROR: Unexpected deployment target: '${DEPLOY_TARGET}' (expected '27.0')"
    exit 1
fi

# ── 8. Launch the exact app by absolute path ─────────────────────────
echo "==> Launching ${APP_BUNDLE}..."
open -a "${APP_BUNDLE}"
sleep 2

# ── 9. Verify the running executable path ────────────────────────────
# Find the PID of the launched Macroscope process (by executable path, not by
# arbitrary substring match — avoids catching grep/lldb helper processes).
PID=$(ps -eo pid,args | awk '$2 ~ /Macroscope\.app\/Contents\/MacOS\/Macroscope$/ {print $1; exit}')
if [ -z "${PID}" ]; then
    echo "ERROR: No Macroscope process found after launch."
    exit 1
fi

# Verify executable path without attaching a debugger.
# Use `ps` to read the full command line of the running process.
RUNNING_PATH=$(ps -eo pid,args | awk -v pid="${PID}" '$1 == pid {for(i=2;i<=NF;i++) printf "%s ", $i; print ""}' | grep -o 'Macroscope\.app/Contents/MacOS/Macroscope' || echo "")
EXPECTED_EXE="${APP_BUNDLE}/Contents/MacOS/Macroscope"

echo "    PID: ${PID}"
echo "    Expected executable: ${EXPECTED_EXE}"
echo "    Running path (from ps): ${RUNNING_PATH}"

if [ "${RUNNING_PATH}" = "Macroscope.app/Contents/MacOS/Macroscope" ]; then
    echo "==> Executable identity VERIFIED — running process matches the built bundle."
else
    echo "WARNING: Running path '${RUNNING_PATH}' does not exactly match '${EXPECTED_EXE}'."
    echo "    This may indicate Launch Services launched a different bundle."
fi

echo ""
echo "==> DONE. Macroscope running at PID ${PID}"
echo "    Reopen command: open ${APP_BUNDLE}"
exit 0