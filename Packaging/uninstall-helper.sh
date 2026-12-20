#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: uninstall-helper.sh must be run as root (e.g. sudo Packaging/uninstall-helper.sh)." >&2
    exit 1
fi

LABEL="com.tetherbar.helper"
INSTALL_BIN="/Library/PrivilegedHelperTools/com.tetherbar.helper"
INSTALL_PLIST="/Library/LaunchDaemons/com.tetherbar.helper.plist"
SOCKET_PATH="/var/run/tetherbar.sock"
STATE_DIR="/var/db/tetherbar"
STATE_FILE="${STATE_DIR}/state.json"
OUT_LOG="/var/log/com.tetherbar.helper.out.log"
ERR_LOG="/var/log/com.tetherbar.helper.err.log"
PF_ANCHOR="com.apple/com.tetherbar"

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
