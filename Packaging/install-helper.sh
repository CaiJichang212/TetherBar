#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: install-helper.sh must be run as root (e.g. sudo Packaging/install-helper.sh)." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

HELPER_SRC="${REPO_ROOT}/.build/release/HelperDaemon"
PLIST_SRC="${SCRIPT_DIR}/com.androidusbmac.helper.plist"

INSTALL_DIR="/Library/PrivilegedHelperTools"
INSTALL_BIN="${INSTALL_DIR}/com.androidusbmac.helper"
INSTALL_PLIST="/Library/LaunchDaemons/com.androidusbmac.helper.plist"
STATE_DIR="/var/db/android-usb-mac"
LABEL="com.androidusbmac.helper"

if [[ ! -f "${HELPER_SRC}" ]]; then
    echo "Error: ${HELPER_SRC} not found. Run Packaging/bundle-app.sh first." >&2
    exit 1
fi
if [[ ! -f "${PLIST_SRC}" ]]; then
    echo "Error: ${PLIST_SRC} not found." >&2
    exit 1
fi

echo "==> Verifying HelperDaemon does not dynamically link libusb"
otool_output="$(otool -L "${HELPER_SRC}")"
if printf '%s\n' "${otool_output}" | grep -Ei 'libusb.*\.dylib' >/dev/null; then
    echo "FATAL: HelperDaemon dynamically links a libusb dylib! Refusing to install as root." >&2
    printf '%s\n' "${otool_output}" | grep -Ei 'libusb.*\.dylib' >&2
    exit 1
fi

echo "==> Validating launchd plist"
plutil -lint "${PLIST_SRC}" >/dev/null

echo "==> Installing helper binary and launchd plist"
install -d -o root -g wheel -m 0755 "${INSTALL_DIR}"
install -o root -g wheel -m 0755 "${HELPER_SRC}" "${INSTALL_BIN}"
install -o root -g wheel -m 0644 "${PLIST_SRC}" "${INSTALL_PLIST}"

echo "==> Ensuring state directory ${STATE_DIR}"
install -d -o root -g wheel -m 0755 "${STATE_DIR}"

echo "==> Reloading launchd daemon ${LABEL}"
launchctl bootout "system/${LABEL}" 2>/dev/null || true
launchctl bootstrap system "${INSTALL_PLIST}"

echo "==> Installed and bootstrapped ${LABEL}"
