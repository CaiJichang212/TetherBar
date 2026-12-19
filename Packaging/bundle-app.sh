#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUTPUT_DIR="/Applications"
BUNDLE_ID="com.androidusbmac.app"
APP_NAME="AndroidUSBMac.app"

usage() {
    cat <<'EOF'
Usage: bundle-app.sh [--output <dir>]

Options:
  -o, --output <dir>   Destination directory for AndroidUSBMac.app (default: /Applications)
  -h, --help           Show this help message

Environment:
  SIGN_IDENTITY        Code signing identity (default: "-" ad-hoc)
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

APP_PATH="${OUTPUT_DIR}/${APP_NAME}"
INFO_PLIST="${SCRIPT_DIR}/Info.plist"
APP_BIN="${REPO_ROOT}/.build/release/AndroidUSBMacApp"
HELPER_BIN="${REPO_ROOT}/.build/release/HelperDaemon"

echo "==> Building release targets in ${REPO_ROOT}"
cd "${REPO_ROOT}"
swift build -c release --product AndroidUSBMacApp
swift build -c release --product HelperDaemon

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

echo "==> Verifying HelperDaemon does not dynamically link libusb"
otool_output="$(otool -L "${HELPER_BIN}")"
if printf '%s\n' "${otool_output}" | grep -Ei 'libusb.*\.dylib' >/dev/null; then
    echo "FATAL: HelperDaemon dynamically links a libusb dylib! Static linking of libusb-1.0.a is required." >&2
    printf '%s\n' "${otool_output}" | grep -Ei 'libusb.*\.dylib' >&2
    exit 1
fi
echo "    OK: no dynamic libusb dependency found."

echo "==> Assembling ${APP_PATH}"
mkdir -p "${OUTPUT_DIR}"
rm -rf "${APP_PATH}"
mkdir -p "${APP_PATH}/Contents/MacOS" "${APP_PATH}/Contents/Resources"

cp "${APP_BIN}" "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
chmod 755 "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
cp "${INFO_PLIST}" "${APP_PATH}/Contents/Info.plist"
chmod 644 "${APP_PATH}/Contents/Info.plist"

SIGN_ID="${SIGN_IDENTITY:--}"
echo "==> Signing ${APP_PATH} (identity: ${SIGN_ID}, identifier: ${BUNDLE_ID})"
codesign --force --sign "${SIGN_ID}" --identifier "${BUNDLE_ID}" "${APP_PATH}"

echo "==> Done: ${APP_PATH}"
echo "    Helper binary ready at: ${HELPER_BIN}"
