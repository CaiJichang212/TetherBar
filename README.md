# Android-USB-Mac

A pure user-space macOS menu bar application for sharing Android mobile/tethered internet over USB (RNDIS & native CDC-NCM) without kernel extensions, without disabling SIP, without modifying existing Wi-Fi/Ethernet interfaces, and with clean coexistence alongside macOS TUN-based VPN/proxy clients.

> 支持 **macOS 15.0+（Apple Silicon & Intel）** 与主流 Android 手机的纯用户态 USB 网络共享工具：免 `.kext`、免关 SIP、不修改现有 Wi-Fi / 有线网卡配置，兼容任意 TUN 代理与 VPN 客户端（如 Mihomo/Clash、Surge、sing-box、WireGuard、Tailscale、企业 VPN 或直连）。

---

## Features

- **Pure User-Space, Zero Kernel Intrusion**: No `.kext`, no SIP weakening, no lowered boot security, and no DriverKit commercial entitlements required.
- **Dual-Protocol Support (RNDIS + CDC-NCM)**: Bridges Android USB RNDIS through `libusb-1.0` + macOS `feth` / `/dev/bpf*` virtual Ethernet pairs, and natively manages `AppleUSBNCM` (`CDC-NCM`) interfaces when exposed by the device, while excluding Apple devices and USB-C Ethernet docks/hubs.
- **Standard L2 Ethernet Service**: Registers the USB link as a standard macOS `SystemConfiguration` Ethernet service at `ServiceOrder[0]`, keeping existing Wi-Fi and secondary Ethernet interfaces completely untouched.
- **Generic VPN / Proxy TUN Coexistence**: Dynamically detects active `utun` interfaces (split-route or default-route) and attributes the owning app/VPN service automatically; prevents private-DNS bypass and optional IPv6 leaks via a scoped `pf` sub-anchor (`com.apple/com.androidusbmac`) without ever calling `pfctl -d`.
- **Flexible DNS Presets**: Locale-aware default public DNS (**Global** `1.1.1.1 / 8.8.8.8`, **China** `223.5.5.5 / 119.29.29.29`), **Device DHCP**, or **Custom IPv4 DNS**.
- **Optional ADB Auto-Trigger**: Optionally triggers USB tethering via user-space `adb` (reusing `~/.android/adbkey`) with a cooldown guard and graceful fallback to manual toggle if restricted by the phone OS.
- **Atomic Cleanup & Self-Healing**: Automatically cleans up virtual interfaces, `SCPreferences`, and `pf` rules on unplug, sleep/wake, or crash restart (`state.json`).

---

## Requirements

- **macOS**: macOS 15.0+ (Sequoia), Apple Silicon (`arm64`) or Intel (`x86_64`)
- **Build Toolchain**: Xcode 16.3+ / Swift 6.1+
- **`libusb` (static archive)**: `brew install libusb`
  - `Package.swift` automatically discovers `libusb-1.0.a` and `include/libusb-1.0` via `LIBUSB_PREFIX`, `HOMEBREW_PREFIX`, `/opt/homebrew`, `/usr/local`, or `/opt/local`.
- **Optional**: `adb` (via `brew install android-platform-tools` or Android Studio SDK `~/Library/Android/sdk/platform-tools/adb`) if you want optional ADB auto-tethering.
- **Admin Privileges (one-time install)**: Installing the `launchd` helper requires `sudo`; daily operation from the menu bar requires an admin macOS account (`admin` group) and no password prompts.

---

## Quick Start (Build & Install)

```bash
# 1. Install build dependency
brew install libusb

# 2. Run tests (optional)
swift test

# 3. Build release binaries & bundle /Applications/AndroidUSBMac.app
#    Supports: --arch host|arm64|x86_64|universal  --output <dir>  --version <ver>
Packaging/bundle-app.sh

# 4. Install and start the privileged root helper (one-time sudo)
sudo Packaging/install-helper.sh

# 5. Launch the menu bar app
open /Applications/AndroidUSBMac.app
```

Connect your Android device over USB and enable **USB tethering** on the phone. The menu bar app will automatically establish the link and display status, IPv4, primary route, and any active VPN/proxy TUN interface.

### Custom Signing / Prebuilt Helper

```bash
# Sign with a Developer ID certificate (automatically enables hardened runtime + timestamp)
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" Packaging/bundle-app.sh --arch universal --version 1.0.0
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" sudo -E Packaging/install-helper.sh
```

### Uninstall

```bash
sudo Packaging/uninstall-helper.sh
rm -rf /Applications/AndroidUSBMac.app
```

`uninstall-helper.sh` stops the `launchd` daemon, runs `--cleanup-only`, flushes the `com.apple/com.androidusbmac` `pf` sub-anchor, releases its `pfctl -X` reference token (using built-in macOS `plutil`, no Xcode CLT required), and removes installed binaries, socket, state directory, and helper logs.

---

## DNS Presets

When using a TUN-based VPN/proxy on macOS, private RFC 1918 DNS addresses issued by phone DHCP (such as `192.168.x.1`) typically bypass split-route TUN interfaces. `Android-USB-Mac` provides four DNS modes in **Settings**:

| Preset | Servers | Recommended For |
| :--- | :--- | :--- |
| **Global Public DNS** | `1.1.1.1`, `8.8.8.8` | Default outside `CN`; works with TUN VPN/proxy clients & direct internet |
| **China Public DNS** | `223.5.5.5`, `119.29.29.29` | Default for `CN` locale; low-latency local resolution + TUN DNS hijack compatibility |
| **Device DHCP** | Inherited from phone | Direct tethering when carrier/phone DNS is preferred |
| **Custom** | User-specified IPv4 list | Corporate, Pi-hole, or custom DNS resolvers |

---

## Security & Privilege Model

`Android-USB-Mac` separates the unprivileged SwiftUI menu bar app from the root `launchd` helper (`com.androidusbmac.helper`). The root helper statically links `libusb-1.0.a` (verified via `otool -L` to depend only on `/usr/lib/*` and `/System/Library/*`), authenticates IPC callers via `SOL_LOCAL` + `LOCAL_PEERCRED` (with active console-user and `admin` group checks), and confines firewall changes to the `com.apple/com.androidusbmac` `pf` sub-anchor.

See [SECURITY.md](SECURITY.md) for the full privilege boundary, hardening controls, and vulnerability reporting instructions.

---

## Project Structure

```text
Android-USB-Mac/
├── Package.swift               # SwiftPM manifest (Swift 6.1, macOS 15+, C17, dynamic libusb prefix)
├── Sources/
│   ├── CRNDISBridge/           # C17 static library: RNDIS, async libusb, feth/BPF, peer_auth, TUN owner
│   ├── SharedIPC/              # Length-prefixed JSON IPC models & config (Codable, Sendable, Equatable)
│   ├── HelperDaemonCore/       # Privileged daemon logic (Swift 6.1 actor, SCPreferences, pf, probes)
│   ├── HelperDaemon/           # launchd @main entrypoint
│   ├── AndroidUSBMacApp/       # SwiftUI MenuBarExtra app & optional ADB trigger
│   └── RNDISBridgeCLI/         # Standalone CLI PoC for data-plane testing
├── Tests/                      # Unit tests (CRNDISBridgeTests, SharedIPCTests, HelperDaemonTests)
├── Packaging/                  # Info.plist, launchd plist, bundle/install/uninstall scripts
├── docs/                       # Requirements, architecture, runbooks, and engineering notes
├── experiments/phase0/         # Minimal kernel/USB verification probes
├── SECURITY.md                 # Security model & vulnerability reporting
└── LICENSE                     # MIT License
```

---

## Documentation

- [docs/README.md](docs/README.md) — Documentation index & module mapping
- [docs/requirements.md](docs/requirements.md) — Product scope & acceptance criteria
- [docs/architecture.md](docs/architecture.md) — Technical architecture (v3.0)
- [docs/runbooks/phase0-verification.md](docs/runbooks/phase0-verification.md) — Kernel/USB verification runbook
- [docs/retrospective.md](docs/retrospective.md) — XNU/macOS engineering notes & troubleshooting findings
- [AGENTS.md](AGENTS.md) — Contributor & AI agent engineering guide

---

## License & Third-Party Notice

- This project's source code is licensed under the [MIT License](LICENSE).
- **Third-Party Static Linking Notice (`libusb`)**: `HelperDaemon` statically links [`libusb`](https://github.com/libusb/libusb) (`libusb-1.0.a`), which is licensed under the **GNU Lesser General Public License v2.1 (LGPL-2.1)**. Building from source for personal use is unaffected. If you redistribute prebuilt `HelperDaemon` binaries with `libusb-1.0.a` statically linked, you are responsible for complying with LGPL-2.1 §6 (such as providing object files/build scripts allowing recipients to relink with a modified `libusb`, and accompanying LGPL-2.1 license text).
