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
    pf_token="$(/usr/bin/python3 -c '
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
    token = data.get("pfToken")
    if isinstance(token, str) and token.strip():
        print(token.strip())
except Exception:
    pass
' "${STATE_FILE}" 2>/dev/null || true)"
    if [[ -n "${pf_token}" ]]; then
        echo "==> Releasing pf enable reference token"
        pfctl -X "${pf_token}" 2>/dev/null || true
    fi
fi

echo "==> Removing installed files and state directory"
rm -f "${INSTALL_PLIST}"
rm -f "${INSTALL_BIN}"
rm -f "${SOCKET_PATH}"
rm -rf "${STATE_DIR}"

echo "==> Uninstall complete"
