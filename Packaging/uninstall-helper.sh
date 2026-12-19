#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: uninstall-helper.sh must be run as root (e.g. sudo Packaging/uninstall-helper.sh)." >&2
    exit 1
fi

LABEL="com.androidusbmac.helper"
INSTALL_BIN="/Library/PrivilegedHelperTools/com.androidusbmac.helper"
INSTALL_PLIST="/Library/LaunchDaemons/com.androidusbmac.helper.plist"
SOCKET_PATH="/var/run/android-usb-mac.sock"
STATE_DIR="/var/db/android-usb-mac"
STATE_FILE="${STATE_DIR}/state.json"
OUT_LOG="/var/log/com.androidusbmac.helper.out.log"
ERR_LOG="/var/log/com.androidusbmac.helper.err.log"
PF_ANCHOR="com.apple/com.androidusbmac"

echo "==> Stopping launchd daemon ${LABEL}"
launchctl bootout "system/${LABEL}" 2>/dev/null || true

if [[ -x "${INSTALL_BIN}" ]]; then
    echo "==> Running helper cleanup routine"
    "${INSTALL_BIN}" --cleanup-only || true
fi

echo "==> Cleaning up pf sub-anchor ${PF_ANCHOR}"
pfctl -a "${PF_ANCHOR}" -F all 2>/dev/null || true

if [[ -f "${STATE_FILE}" ]]; then
    pf_token="$(/usr/bin/plutil -extract pfToken raw -o - "${STATE_FILE}" 2>/dev/null || true)"
    pf_token="$(printf '%s' "${pf_token}" | tr -d '\r\n' | xargs 2>/dev/null || true)"
    if [[ -n "${pf_token}" ]]; then
        echo "==> Releasing pf enable reference token"
        pfctl -X "${pf_token}" 2>/dev/null || true
    fi
fi

echo "==> Removing installed files, logs, and state directory"
rm -f "${INSTALL_PLIST}"
rm -f "${INSTALL_BIN}"
rm -f "${SOCKET_PATH}"
rm -f "${OUT_LOG}" "${ERR_LOG}"
rm -rf "${STATE_DIR}"

echo "==> Uninstall complete"
