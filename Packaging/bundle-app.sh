#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUTPUT_DIR="/Applications"
BUNDLE_ID="com.androidusbmac.app"
APP_NAME="AndroidUSBMac.app"
ARCH_MODE="host"
APP_VERSION=""

usage() {
    cat <<'EOF'
Usage: bundle-app.sh [--output <dir>] [--arch <host|arm64|x86_64|universal>] [--version <ver>]

Options:
  -o, --output <dir>     Destination directory for AndroidUSBMac.app (default: /Applications)
  -a, --arch <mode>      Target architecture: host, arm64, x86_64, universal (default: host)
  -v, --version <ver>    Override CFBundleShortVersionString in Info.plist
  -h, --help             Show this help message

Environment:
  SIGN_IDENTITY          Code signing identity (default: "-" ad-hoc; non-"-" enables hardened runtime + timestamp)
  LIBUSB_PREFIX          Optional prefix containing include/libusb-1.0 and lib/libusb-1.0.a
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|--output)
            if [[ $# -lt 2 || -z "${2}" ]]; then
                echo "Error: $1 requires a directory argument." >&2
                exit 1
            fi
            OUTPUT_DIR="$2"
            shift 2
            ;;
        -a|--arch)
            if [[ $# -lt 2 || -z "${2}" ]]; then
                echo "Error: $1 requires an architecture argument." >&2
                exit 1
            fi
            ARCH_MODE="$2"
            shift 2
            ;;
        -v|--version)
            if [[ $# -lt 2 || -z "${2}" ]]; then
                echo "Error: $1 requires a version argument." >&2
                exit 1
            fi
            APP_VERSION="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

ARCH_FLAGS=()
case "${ARCH_MODE}" in
    host)
        ;;
    arm64)
        ARCH_FLAGS=(--arch arm64)
        ;;
    x86_64)
        ARCH_FLAGS=(--arch x86_64)
        ;;
    universal)
        ARCH_FLAGS=(--arch arm64 --arch x86_64)
        ;;
    *)
        echo "Error: Invalid --arch value '${ARCH_MODE}'. Expected host, arm64, x86_64, or universal." >&2
        exit 1
        ;;
esac

APP_PATH="${OUTPUT_DIR}/${APP_NAME}"
INFO_PLIST="${SCRIPT_DIR}/Info.plist"

echo "==> Building release targets in ${REPO_ROOT} (arch: ${ARCH_MODE})"
cd "${REPO_ROOT}"
if [[ ${#ARCH_FLAGS[@]} -gt 0 ]]; then
    swift build -c release "${ARCH_FLAGS[@]}" --product AndroidUSBMacApp
    swift build -c release "${ARCH_FLAGS[@]}" --product HelperDaemon
    BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
else
    swift build -c release --product AndroidUSBMacApp
    swift build -c release --product HelperDaemon
    BIN_DIR="$(swift build -c release --show-bin-path)"
fi

APP_BIN="${BIN_DIR}/AndroidUSBMacApp"
HELPER_BIN="${BIN_DIR}/HelperDaemon"

if [[ ! -f "${APP_BIN}" ]]; then
    echo "Error: Built app binary not found at ${APP_BIN}" >&2
    exit 1
fi
if [[ ! -f "${HELPER_BIN}" ]]; then
    echo "Error: Built helper binary not found at ${HELPER_BIN}" >&2
    exit 1
fi
if [[ ! -f "${INFO_PLIST}" ]]; then
    echo "Error: Info.plist not found at ${INFO_PLIST}" >&2
    exit 1
fi

echo "==> Verifying HelperDaemon links only system libraries (static libusb-1.0.a)"
non_system_dylibs="$(otool -L "${HELPER_BIN}" | awk '/^[[:space:]]+/ { dep=$1; if (dep !~ /^\/usr\/lib\// && dep !~ /^\/System\/Library\//) print dep }')"
if [[ -n "${non_system_dylibs}" ]]; then
    echo "FATAL: HelperDaemon dynamically links non-system libraries! Static linking of libusb-1.0.a is required." >&2
    printf '%s\n' "${non_system_dylibs}" >&2
    exit 1
fi
echo "    OK: only /usr/lib/* and /System/Library/* dependencies found."

if [[ -d "${APP_PATH}" ]] && pgrep -x "AndroidUSBMacApp" >/dev/null 2>&1; then
    echo "Warning: AndroidUSBMacApp is currently running while replacing ${APP_PATH}." >&2
    echo "         Quit and relaunch AndroidUSBMac.app after bundling so the updated binary takes effect." >&2
fi

echo "==> Assembling ${APP_PATH}"
mkdir -p "${OUTPUT_DIR}"
rm -rf "${APP_PATH}"
mkdir -p "${APP_PATH}/Contents/MacOS" "${APP_PATH}/Contents/Resources"

cp "${APP_BIN}" "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
chmod 755 "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
cp "${INFO_PLIST}" "${APP_PATH}/Contents/Info.plist"
chmod 644 "${APP_PATH}/Contents/Info.plist"

ICON_ICNS="${SCRIPT_DIR}/AppIcon.icns"
if [[ -f "${ICON_ICNS}" ]]; then
    cp "${ICON_ICNS}" "${APP_PATH}/Contents/Resources/AppIcon.icns"
    chmod 644 "${APP_PATH}/Contents/Resources/AppIcon.icns"
fi

if [[ -n "${APP_VERSION}" ]]; then
    echo "==> Setting CFBundleShortVersionString to ${APP_VERSION}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${APP_PATH}/Contents/Info.plist"
fi

SIGN_ID="${SIGN_IDENTITY:--}"
CODESIGN_ARGS=(--force --sign "${SIGN_ID}" --identifier "${BUNDLE_ID}")
if [[ "${SIGN_ID}" != "-" ]]; then
    CODESIGN_ARGS+=(--options runtime --timestamp)
fi
echo "==> Signing ${APP_PATH} (identity: ${SIGN_ID}, identifier: ${BUNDLE_ID})"
codesign "${CODESIGN_ARGS[@]}" "${APP_PATH}"

echo "==> Done: ${APP_PATH}"
echo "    Helper binary ready at: ${HELPER_BIN}"
