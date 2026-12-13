#!/usr/bin/env bash
# package-release.sh — Build and package a portable Macroscope test release.
#
# Produces a self-contained .zip archive suitable for transfer to another
# Apple Silicon Mac. The archive contains only the Macroscope.app bundle.
#
# Output naming convention:
#   Macroscope-<version>-build<build>-Gate<gate>-arm64.zip
#
# Usage:
#   ./scripts/package-release.sh [output-dir]
#
# Arguments:
#   output-dir  Directory for the output zip (default: /tmp/macroscope-release)
#
# Exit codes:
#   0  Success
#   1  Build or validation failure
#   2  Archive already exists (use --force to overwrite)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
XCODE_PROJECT="${PROJECT_ROOT}/Macroscope.xcodeproj"
BUILD_DIR="/tmp/macroscope-xcode-build"
APP_BUNDLE="${BUILD_DIR}/Build/Products/Debug/Macroscope.app"

# Read version metadata from the Xcode project build settings.
read_project_metadata() {
    XCODE_OUTPUT=$(xcodebuild build \
        -project "${XCODE_PROJECT}" \
        -scheme Macroscope \
        -configuration Debug \
        -destination 'platform=macOS' \
        -derivedDataPath "${BUILD_DIR}" \
        -showBuildSettings \
        2>/dev/null | grep -E "^    (MARKETING_VERSION|CURRENT_PROJECT_VERSION|PRODUCT_BUNDLE_IDENTIFIER|MACOSX_DEPLOYMENT_TARGET) = " || true)

    MARKETING_VERSION=$(echo "${XCODE_OUTPUT}" | grep "MARKETING_VERSION" | awk '{print $NF}')
    CURRENT_PROJECT_VERSION=$(echo "${XCODE_OUTPUT}" | grep "CURRENT_PROJECT_VERSION" | awk '{print $NF}')
    BUNDLE_IDENTIFIER=$(echo "${XCODE_OUTPUT}" | grep "PRODUCT_BUNDLE_IDENTIFIER" | awk '{print $NF}')
    DEPLOYMENT_TARGET=$(echo "${XCODE_OUTPUT}" | grep "MACOSX_DEPLOYMENT_TARGET" | awk '{print $NF}')
}

# Validate the built app bundle.
validate_bundle() {
    local errors=0

    if [ ! -d "${APP_BUNDLE}" ]; then
        echo "ERROR: App bundle not found at ${APP_BUNDLE}"
        return 1
    fi

    # Check executable exists and is arm64.
    local exe="${APP_BUNDLE}/Contents/MacOS/Macroscope"
    if [ ! -x "${exe}" ]; then
        echo "ERROR: Executable not found or not executable: ${exe}"
        errors=$((errors + 1))
    else
        local arch
        arch=$(lipo -info "${exe}" 2>/dev/null | grep -o "arm64" || echo "")
        if [ -z "${arch}" ]; then
            echo "ERROR: Executable is not arm64: $(lipo -info "${exe}")"
            errors=$((errors + 1))
        else
            echo "    Architecture: ${arch}"
        fi
    fi

    # Check bundle metadata.
    local version build_id deploy_target gate
    version=$(defaults read "${APP_BUNDLE}/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "")
    build_id=$(defaults read "${APP_BUNDLE}/Contents/Info.plist" CFBundleVersion 2>/dev/null || echo "")
    deploy_target=$(defaults read "${APP_BUNDLE}/Contents/Info.plist" LSMinimumSystemVersion 2>/dev/null || echo "")
    gate=$(/usr/libexec/PlistBuddy -c 'Print :MacroscopeDevelopmentGate' "${APP_BUNDLE}/Contents/Info.plist")

    if [ "${version}" != "${MARKETING_VERSION}" ]; then
        echo "ERROR: Bundle version ${version} does not match project ${MARKETING_VERSION}"
        errors=$((errors + 1))
    fi
    if ! [[ "${build_id}" =~ ^[0-9]+$ ]] || [ "${build_id}" -le "${CURRENT_PROJECT_VERSION}" ]; then
        echo "ERROR: Bundle build ${build_id} is not a stamped development build"
        errors=$((errors + 1))
    fi
    if [ "${deploy_target}" != "27.0" ]; then
        echo "ERROR: Deployment target ${deploy_target} is not 27.0"
        errors=$((errors + 1))
    fi

    if [ ${errors} -gt 0 ]; then
        echo "ERROR: Bundle validation failed with ${errors} error(s)"
        return 1
    fi

    echo "    Version: ${version}"
    echo "    Build:   ${build_id}"
    echo "    Bundle:  ${BUNDLE_IDENTIFIER}"
    echo "    Deploy:  ${deploy_target}"
    BUILD_NUMBER="${build_id}"
    BUILD_GATE="${gate// /}"
    echo "==> Bundle validation PASSED"
    return 0
}

# Create the distribution archive.
create_archive() {
    local output_dir="$1"
    local archive_name="Macroscope-${MARKETING_VERSION}-build${BUILD_NUMBER}-${BUILD_GATE}-arm64.zip"
    local archive_path="${output_dir}/${archive_name}"

    mkdir -p "${output_dir}"

    if [ -f "${archive_path}" ]; then
        echo "ERROR: Archive already exists: ${archive_path}"
        exit 2
    fi

    echo "==> Creating archive: ${archive_path}"

    local staging="${output_dir}/.staging"
    rm -rf "${staging}"
    mkdir -p "${staging}"
    cp -Rp "${APP_BUNDLE}" "${staging}/"

    chmod +x "${staging}/Macroscope.app/Contents/MacOS/Macroscope"

    cd "${staging}"
    zip -r "${archive_path}" "Macroscope.app" --symlinks
    cd "${PROJECT_ROOT}"

    rm -rf "${staging}"

    local checksum
    checksum=$(shasum -a 256 "${archive_path}" | awk '{print $1}')

    echo "    Archive:  ${archive_path}"
    echo "    Size:     $(du -h "${archive_path}" | cut -f1)"
    echo "    SHA-256:  ${checksum}"
    echo "    Arch:     arm64"
    echo "    Gate:     ${BUILD_GATE}"
    echo "    Class:    Experimental"
    echo "==> Archive created successfully"
}

# ── Main ─────────────────────────────────────────────────────────────────

echo "==> Macroscope Release Packaging"
echo "    Project root: ${PROJECT_ROOT}"
echo ""

echo "==> Building Macroscope..."
read_project_metadata

if [ -z "${MARKETING_VERSION}" ]; then
    echo "ERROR: Could not read project metadata from Xcode build settings."
    exit 1
fi

echo "    Marketing version: ${MARKETING_VERSION}"
echo "    Build number:      ${CURRENT_PROJECT_VERSION}"
echo "    Bundle ID:         ${BUNDLE_IDENTIFIER}"
echo "    Deploy target:     ${DEPLOYMENT_TARGET}"
echo ""

xcodebuild build -project "${XCODE_PROJECT}" -scheme Macroscope -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "${BUILD_DIR}"

echo "==> Validating bundle..."
if ! validate_bundle; then
    echo "ERROR: Bundle validation failed."
    exit 1
fi
echo ""

local_output_dir="${1:-/tmp/macroscope-release}"
echo "==> Packaging release..."
create_archive "${local_output_dir}"
echo ""

echo "==> DONE"
echo "    Output: ${local_output_dir}/Macroscope-${MARKETING_VERSION}-build${BUILD_NUMBER}-${BUILD_GATE}-arm64.zip"
exit 0
