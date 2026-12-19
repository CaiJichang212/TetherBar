#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUTPUT_DIR="${REPO_ROOT}/dist"
ARCH_MODE="host"
APP_VERSION=""
SKIP_BUILD=0

usage() {
    cat <<'EOF'
Usage: build-dmg.sh [--output <dir>] [--arch <host|arm64|x86_64|universal>] [--version <ver>] [--skip-build]

Options:
  -o, --output <dir>     Destination directory for the .dmg (default: ./dist)
  -a, --arch <mode>      Target architecture: host, arm64, x86_64, universal (default: host)
  -v, --version <ver>    Override version string (default: CFBundleShortVersionString in Info.plist)
  --skip-build           Reuse an existing Release build in .build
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
        --skip-build)
            SKIP_BUILD=1
            shift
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

INFO_PLIST="${SCRIPT_DIR}/Info.plist"
if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${INFO_PLIST}")"
fi

if [[ "${ARCH_MODE}" == "host" ]]; then
    ARCH_LABEL="$(uname -m)"
else
    ARCH_LABEL="${ARCH_MODE}"
fi

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/androidusbmac-dmg.XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

DMG_NAME="AndroidUSBMac-${APP_VERSION}-${ARCH_LABEL}.dmg"
DMG_PATH="${OUTPUT_DIR}/${DMG_NAME}"
VOL_NAME="Android-USB-Mac ${APP_VERSION}"

mkdir -p "${OUTPUT_DIR}"

if [[ "${SKIP_BUILD}" -eq 0 ]]; then
    echo "==> Building and bundling AndroidUSBMac.app (${ARCH_MODE}, v${APP_VERSION})"
    "${SCRIPT_DIR}/bundle-app.sh" --output "${STAGE_DIR}" --arch "${ARCH_MODE}" --version "${APP_VERSION}"
else
    echo "==> Skipping swift build; assembling from existing Release products"
    if [[ -f "${REPO_ROOT}/.build/apple/Products/Release/HelperDaemon" ]]; then
        BIN_DIR="${REPO_ROOT}/.build/apple/Products/Release"
    else
        BIN_DIR="${REPO_ROOT}/.build/release"
    fi
    APP_BIN="${BIN_DIR}/AndroidUSBMacApp"
    HELPER_BIN="${BIN_DIR}/HelperDaemon"
    APP_PATH="${STAGE_DIR}/AndroidUSBMac.app"
    mkdir -p "${APP_PATH}/Contents/MacOS" "${APP_PATH}/Contents/Resources"
    cp "${APP_BIN}" "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
    chmod 755 "${APP_PATH}/Contents/MacOS/AndroidUSBMacApp"
    cp "${INFO_PLIST}" "${APP_PATH}/Contents/Info.plist"
    chmod 644 "${APP_PATH}/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${APP_PATH}/Contents/Info.plist"
    if [[ -f "${SCRIPT_DIR}/AppIcon.icns" ]]; then
        cp "${SCRIPT_DIR}/AppIcon.icns" "${APP_PATH}/Contents/Resources/AppIcon.icns"
        chmod 644 "${APP_PATH}/Contents/Resources/AppIcon.icns"
    fi
    SIGN_ID="${SIGN_IDENTITY:--}"
    CODESIGN_ARGS=(--force --sign "${SIGN_ID}" --identifier "com.androidusbmac.app")
    if [[ "${SIGN_ID}" != "-" ]]; then
        CODESIGN_ARGS+=(--options runtime --timestamp)
    fi
    codesign "${CODESIGN_ARGS[@]}" "${APP_PATH}"
fi

# Locate built HelperDaemon binary (static libusb-1.0.a)
if [[ -f "${REPO_ROOT}/.build/apple/Products/Release/HelperDaemon" ]]; then
    HELPER_BIN="${REPO_ROOT}/.build/apple/Products/Release/HelperDaemon"
elif [[ -f "${REPO_ROOT}/.build/release/HelperDaemon" ]]; then
    HELPER_BIN="${REPO_ROOT}/.build/release/HelperDaemon"
else
    echo "Error: Could not find built HelperDaemon binary." >&2
    exit 1
fi

echo "==> Verifying HelperDaemon links only system libraries"
non_system_dylibs="$(otool -L "${HELPER_BIN}" | awk '/^[[:space:]]+/ { dep=$1; if (dep !~ /^\/usr\/lib\// && dep !~ /^\/System\/Library\//) print dep }')"
if [[ -n "${non_system_dylibs}" ]]; then
    echo "FATAL: HelperDaemon dynamically links non-system libraries!" >&2
    printf '%s\n' "${non_system_dylibs}" >&2
    exit 1
fi

echo "==> Staging DMG contents"
ln -s /Applications "${STAGE_DIR}/Applications"

HELPER_STAGE="${STAGE_DIR}/Install Helper"
mkdir -p "${HELPER_STAGE}"
cp "${HELPER_BIN}" "${HELPER_STAGE}/HelperDaemon"
chmod 755 "${HELPER_STAGE}/HelperDaemon"
cp "${SCRIPT_DIR}/com.androidusbmac.helper.plist" "${HELPER_STAGE}/com.androidusbmac.helper.plist"
cp "${SCRIPT_DIR}/install-helper.sh" "${HELPER_STAGE}/install-helper.sh"
cp "${SCRIPT_DIR}/uninstall-helper.sh" "${HELPER_STAGE}/uninstall-helper.sh"
chmod 755 "${HELPER_STAGE}/install-helper.sh" "${HELPER_STAGE}/uninstall-helper.sh"

cat > "${HELPER_STAGE}/README-INSTALL.txt" <<'EOF'
Android-USB-Mac 安装说明 / Installation Guide
=============================================

1. 将 AndroidUSBMac.app 拖入 Applications（应用程序）文件夹。
   Drag AndroidUSBMac.app into your Applications folder.

2. （一次性）安装特权 Helper 守护进程（已静态链接 libusb-1.0.a，无需 Homebrew/Xcode）：
   (One-time) Install the privileged Helper daemon (statically linked with libusb-1.0.a):

   在终端中执行 / Run in Terminal:
     sudo ./install-helper.sh --helper ./HelperDaemon

3. 如果 macOS 提示“已损坏”或“无法验证开发者”（因为开源版本采用 ad-hoc 本地签名），请执行：
   If macOS Gatekeeper warns about an unidentified developer (ad-hoc signed open-source build):

     xattr -cr /Applications/AndroidUSBMac.app

4. 启动应用 / Launch:
     open /Applications/AndroidUSBMac.app

5. 用 USB 数据线连接 Android 手机并开启“USB 网络共享”。
   Connect your Android phone via USB and enable "USB tethering".

卸载 / Uninstall:
  sudo ./uninstall-helper.sh && rm -rf /Applications/AndroidUSBMac.app
EOF

echo "==> Creating DMG at ${DMG_PATH}"
rm -f "${DMG_PATH}"
hdiutil create \
    -volname "${VOL_NAME}" \
    -srcfolder "${STAGE_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

if command -v shasum >/dev/null 2>&1; then
    (cd "${OUTPUT_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")
    echo "==> SHA256 written to ${DMG_PATH}.sha256"
fi

ls -lh "${DMG_PATH}"
echo "==> Done: ${DMG_PATH}"
