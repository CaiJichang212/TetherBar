#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

HELPER_SRC=""
PLIST_SRC="${SCRIPT_DIR}/com.androidusbmac.helper.plist"

INSTALL_DIR="/Library/PrivilegedHelperTools"
INSTALL_BIN="${INSTALL_DIR}/com.androidusbmac.helper"
INSTALL_PLIST="/Library/LaunchDaemons/com.androidusbmac.helper.plist"
STATE_DIR="/var/db/android-usb-mac"
LABEL="com.androidusbmac.helper"

usage() {
    cat <<'EOF'
Usage: sudo install-helper.sh [--helper <path>]

Options:
  --helper <path>   Path to HelperDaemon binary
                    (default: auto-detect .build/apple/Products/Release/HelperDaemon
                     or .build/release/HelperDaemon)
  -h, --help        Show this help message

Environment:
  SIGN_IDENTITY     Optional code signing identity for the installed helper binary
                    (non-"-" enables hardened runtime + timestamp)
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --helper)
            if [[ $# -lt 2 || -z "${2}" ]]; then
                echo "Error: $1 requires a file path argument." >&2
                exit 1
            fi
            HELPER_SRC="$2"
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

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: install-helper.sh must be run as root (e.g. sudo Packaging/install-helper.sh)." >&2
    exit 1
fi

if [[ -z "${HELPER_SRC}" ]]; then
    if [[ -f "${REPO_ROOT}/.build/apple/Products/Release/HelperDaemon" ]]; then
        HELPER_SRC="${REPO_ROOT}/.build/apple/Products/Release/HelperDaemon"
    else
        HELPER_SRC="${REPO_ROOT}/.build/release/HelperDaemon"
    fi
fi

if [[ ! -f "${HELPER_SRC}" ]]; then
    echo "Error: Helper binary not found at ${HELPER_SRC}. Run Packaging/bundle-app.sh first or pass --helper <path>." >&2
    exit 1
fi
if [[ ! -f "${PLIST_SRC}" ]]; then
    echo "Error: ${PLIST_SRC} not found." >&2
    exit 1
fi

echo "==> Verifying HelperDaemon links only system libraries (static libusb-1.0.a)"
non_system_dylibs="$(otool -L "${HELPER_SRC}" | awk '/^[[:space:]]+/ { dep=$1; if (dep !~ /^\/usr\/lib\// && dep !~ /^\/System\/Library\//) print dep }')"
if [[ -n "${non_system_dylibs}" ]]; then
    echo "FATAL: HelperDaemon dynamically links non-system libraries! Refusing to install as root." >&2
    printf '%s\n' "${non_system_dylibs}" >&2
    exit 1
fi

echo "==> Validating launchd plist"
plutil -lint "${PLIST_SRC}" >/dev/null

echo "==> Installing helper binary and launchd plist"
install -d -o root -g wheel -m 0755 "${INSTALL_DIR}"
install -o root -g wheel -m 0755 "${HELPER_SRC}" "${INSTALL_BIN}"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    CODESIGN_ARGS=(--force --sign "${SIGN_IDENTITY}" --identifier "${LABEL}")
    if [[ "${SIGN_IDENTITY}" != "-" ]]; then
        CODESIGN_ARGS+=(--options runtime --timestamp)
    fi
    echo "==> Signing ${INSTALL_BIN} (identity: ${SIGN_IDENTITY})"
    codesign "${CODESIGN_ARGS[@]}" "${INSTALL_BIN}"
fi

install -o root -g wheel -m 0644 "${PLIST_SRC}" "${INSTALL_PLIST}"

echo "==> Ensuring state directory ${STATE_DIR}"
install -d -o root -g wheel -m 0700 "${STATE_DIR}"

echo "==> Reloading launchd daemon ${LABEL}"
launchctl bootout "system/${LABEL}" 2>/dev/null || true
launchctl bootstrap system "${INSTALL_PLIST}"

echo "==> Installed and bootstrapped ${LABEL}"
