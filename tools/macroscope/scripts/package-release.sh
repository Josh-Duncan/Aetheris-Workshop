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

# Read a single value from a plist. PlistBuddy reports a missing key or a
# missing plist through a non-zero exit; treat any failure as an empty value
# so the caller can reject it explicitly.
plist_value() {
    local plist="$1" key="$2" value
    if ! value=$(/usr/libexec/PlistBuddy -c "Print :${key}" "${plist}" 2>/dev/null); then
        value=""
    fi
    printf '%s' "${value}"
}

# Unique staging directory for this invocation. STAGING_ROOT only ever holds a
# directory mktemp created for this process, and the EXIT trap guarantees it is
# removed on every exit path, including failures.
STAGING_ROOT=""
cleanup_staging() {
    if [ -n "${STAGING_ROOT}" ] && [ -d "${STAGING_ROOT}" ]; then
        rm -rf "${STAGING_ROOT}"
    fi
}
trap cleanup_staging EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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

    # Check bundle metadata. The authoritative build identity lives in the
    # stamped identity file written by stamp-build-identity.sh; the Info.plist
    # must carry the same values.
    local info_plist="${APP_BUNDLE}/Contents/Info.plist"
    local identity_plist="${APP_BUNDLE}/Contents/Resources/MacroscopeBuildIdentity.plist"
    if [ ! -f "${identity_plist}" ]; then
        echo "ERROR: Stamped identity file not found: ${identity_plist}"
        return 1
    fi

    # Every identity field must appear in both plists with the same value. A
    # missing or blank value, or a difference between the two files, means the
    # identity mechanisms diverged; name the failed field in each message.
    local identity_keys=(
        CFBundleVersion
        MacroscopeGitRevision
        MacroscopeGitBranch
        MacroscopeBuildConfiguration
        MacroscopeBuildTimestamp
        MacroscopeBuildIdentity
        MacroscopeDevelopmentGate
    )
    local key info_value identity_value
    for key in "${identity_keys[@]}"; do
        info_value=$(plist_value "${info_plist}" "${key}")
        identity_value=$(plist_value "${identity_plist}" "${key}")
        if [ -z "${info_value}" ] || [ -z "${identity_value}" ]; then
            echo "ERROR: identity field '${key}' is missing or empty (Info.plist='${info_value}', identity file='${identity_value}')"
            errors=$((errors + 1))
        elif [ "${info_value}" != "${identity_value}" ]; then
            echo "ERROR: identity field '${key}' differs: Info.plist='${info_value}' != identity file='${identity_value}'"
            errors=$((errors + 1))
        fi
    done

    # The stamped configuration must match the configuration being packaged;
    # this script always builds Debug.
    local build_configuration
    build_configuration=$(plist_value "${identity_plist}" MacroscopeBuildConfiguration)
    if [ "${build_configuration}" != "Debug" ]; then
        echo "ERROR: Stamped build configuration '${build_configuration}' does not match the packaged configuration 'Debug'"
        errors=$((errors + 1))
    fi

    local version deploy_target build_id gate
    version=$(defaults read "${info_plist}" CFBundleShortVersionString 2>/dev/null || echo "")
    deploy_target=$(defaults read "${info_plist}" LSMinimumSystemVersion 2>/dev/null || echo "")
    build_id=$(plist_value "${identity_plist}" CFBundleVersion)
    gate=$(plist_value "${identity_plist}" MacroscopeDevelopmentGate)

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
    local archive_path

    mkdir -p "${output_dir}"
    # Resolve the output directory to a physical absolute path before any cd,
    # so the archive location cannot shift if the working directory changes.
    output_dir=$(cd "${output_dir}" && pwd -P)
    archive_path="${output_dir}/${archive_name}"

    if [ -f "${archive_path}" ]; then
        echo "ERROR: Archive already exists: ${archive_path}"
        exit 2
    fi

    echo "==> Creating archive: ${archive_path}"

    # Stage the bundle in a unique directory created for this invocation, so
    # cleanup can never touch unrelated files and concurrent runs cannot
    # collide. The EXIT trap removes it on every exit path, including failures.
    local staging
    staging=$(mktemp -d "${TMPDIR:-/tmp}/macroscope-release.XXXXXX")
    STAGING_ROOT="${staging}"

    cp -Rp "${APP_BUNDLE}" "${staging}/"

    chmod +x "${staging}/Macroscope.app/Contents/MacOS/Macroscope"

    cd "${staging}"
    zip -r "${archive_path}" "Macroscope.app" --symlinks
    cd "${PROJECT_ROOT}"

    rm -rf "${staging}"
    STAGING_ROOT=""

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
