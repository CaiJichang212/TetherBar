<div align="center">
  <img src="./Packaging/AppIcon.png" width="96" height="96" alt="TetherBar Icon" />
  <h1>TetherBar (Developer Edition)</h1>
  <p>
    <strong>Pure user-space macOS menu bar app for Android USB tethering (RNDIS &amp; CDC-NCM) — zero kext, zero SIP changes, clean TUN VPN coexistence.</strong>
  </p>
  <p>
    <em>纯用户态 macOS 菜单栏 USB 网络共享工具 · 免 kext、免关 SIP、零冲突兼容任意 TUN 代理与 VPN</em>
  </p>

  <p>
    <a href="./README_DEV.md">简体中文</a> | <strong>English</strong> · <a href="./README_EN.md">← Back to User README</a>
  </p>

  <p>
    <a href="https://github.com/CaiJichang212/TetherBar/releases"><img src="https://img.shields.io/badge/Version-v1.4.1-blue?style=flat-square" alt="Version" /></a>
    <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=flat-square" alt="License" /></a>
    <a href="https://github.com/CaiJichang212/TetherBar/actions/workflows/ci.yml"><img src="https://github.com/CaiJichang212/TetherBar/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-15.0%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 15.0+" />
    <img src="https://img.shields.io/badge/Swift-6.1%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.1+" />
    <a href="https://github.com/CaiJichang212/TetherBar/stargazers"><img src="https://img.shields.io/github/stars/CaiJichang212/TetherBar?style=flat-square&logo=github" alt="GitHub Stars" /></a>
    <a href="https://github.com/CaiJichang212/TetherBar/network/members"><img src="https://img.shields.io/github/forks/CaiJichang212/TetherBar?style=flat-square&logo=git" alt="GitHub Forks" /></a>
  </p>

  <p>
    <a href="#features">Features</a> •
    <a href="#architecture">Architecture</a> •
    <a href="#benchmarks">Comparison</a> •
    <a href="#quick-start">Quick Start</a> •
    <a href="#dns-presets">DNS Presets</a> •
    <a href="#security">Security</a> •
    <a href="#cli-reference">Scripts &amp; Layout</a> •
    <a href="#releases">Releases</a> •
    <a href="#license">License</a>
  </p>
</div>

---

> **Elevator pitch**: Plug in your Android phone over USB → bridge via statically linked `libusb-1.0.a` and `feth/BPF` → register a standard macOS Ethernet service at `ServiceOrder[0]` that coexists cleanly with Mihomo/Clash, Surge, sing-box, WireGuard, Tailscale, and direct connections.

<a id="features"></a>
## ✨ Features

- **Pure User-Space, Zero Kernel Intrusion**: No `.kext` kernel extensions, no SIP weakening, no lowered boot security, and no DriverKit commercial entitlements required.
- **Dual-Protocol Support (RNDIS + CDC-NCM)**: Bridges Android USB RNDIS through statically linked `libusb-1.0.a` + macOS `feth` / `/dev/bpf*` virtual Ethernet pairs, and natively manages `AppleUSBNCM` (`CDC-NCM`) interfaces while excluding Apple devices and USB-C Ethernet docks/hubs.
- **Standard L2 Ethernet Service**: Writes the complete `SCPreferences` triad (including `__LINK__`) at `ServiceOrder[0]`, keeping built-in Wi-Fi and other physical Ethernet interfaces completely untouched.
- **Generic VPN / Proxy TUN Coexistence**: Dynamically detects active `utun` interfaces (split-route or default-route) and attributes the owning app/service; confines private-DNS bypass protection and optional IPv6 leak rules to the `com.apple/com.tetherbar` `pf` sub-anchor without ever calling `pfctl -d`.
- **Flexible DNS Presets**: Locale-aware default public DNS (**Global** `1.1.1.1 / 8.8.8.8`, **China** `223.5.5.5 / 119.29.29.29`), **Device DHCP**, or **Custom IPv4 DNS**.
- **Optional ADB Auto-Trigger**: Reuses `~/.android/adbkey` in user space to attempt enabling USB tethering with a cooldown guard, falling back gracefully to manual toggle prompts when restricted by the phone OS.
- **Atomic Cleanup & Self-Healing**: Persists state in root-only `state.json` to automatically clean up virtual interfaces, `SCPreferences` services, and `pf` rules across unplug, sleep/wake, or crash recovery.

---

<a id="architecture"></a>
## 📐 Architecture & Flow

```mermaid
flowchart LR
    Phone["Android Phone\nUSB RNDIS / CDC-NCM"] --> Bridge["CRNDISBridge (C17)\nstatic libusb-1.0.a"]
    Bridge -->|"feth / BPF"| NetCfg["HelperDaemon (root)\nSCPreferences + pf anchor"]
    NetCfg -->|"ServiceOrder[0]"| OS["macOS Network Stack\nDirect / Any TUN VPN"]
    App["TetherBarApp\nSwiftUI MenuBar"] <-->|"UNIX IPC\nLOCAL_PEERCRED"| NetCfg
```

---

<a id="benchmarks"></a>
## ⚡ Comparison

| Dimension | Legacy Driver / Tunnel Approach | TetherBar |
| :--- | :--- | :--- |
| **Kernel & SIP** | Deprecated `.kext` often requiring SIP or boot-security downgrades | Pure user-space; zero `.kext`, zero SIP changes, zero DriverKit certs |
| **Existing NICs** | Often requires disabling Wi-Fi or rewriting physical routes | Zero changes to built-in Wi-Fi (`en0`/`en1`) or physical Ethernet |
| **TUN VPN / Proxy** | Custom `utun` fights Surge/Mihomo/WireGuard for routes and DNS | Standard `feth` L2 Ethernet service + scoped `pf` sub-anchor |
| **Helper Supply Chain** | Dynamic user-writable `libusb.dylib` risks local privilege escalation | Static `libusb-1.0.a` verified via `otool -L` in bundle & CI |
| **Failure Recovery** | Lingering interfaces, stale services, or altered global `pf` state | `state.json` self-healing & reference-counted `pfctl -X <token>` rollback |

---

<a id="quick-start"></a>
## 🚀 Quick Start

### 1. Prerequisites

- **OS**: macOS 15.0+ (Sequoia), Apple Silicon (`arm64`) or Intel (`x86_64`)
- **Toolchain**: Xcode 16.3+ / Swift 6.1+
- **Dependencies**: `libusb` (static archive `libusb-1.0.a`) and optional `adb` (`brew install android-platform-tools`)

```bash
brew install libusb
```

### 2. Build & Bundle

```bash
# Optional: run unit tests
swift test

# Build release binaries and bundle /Applications/TetherBar.app
Packaging/bundle-app.sh
```

### 3. Install Privileged Helper (one-time `sudo`)

```bash
sudo Packaging/install-helper.sh
```

### 4. Launch

```bash
open /Applications/TetherBar.app
```

Connect your Android device over USB and enable **USB tethering** on the phone. The menu bar app will automatically establish the link and show status, IPv4, primary route, and any active VPN/proxy TUN interface.

> **Custom Signing & Uninstall**:
> Sign with a Developer ID certificate via `SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" Packaging/bundle-app.sh --arch universal --version 1.0`.
> To uninstall cleanly, run `sudo Packaging/uninstall-helper.sh && rm -rf /Applications/TetherBar.app`.

---

<a id="dns-presets"></a>
## 🌐 DNS Presets

When using a TUN-based VPN/proxy on macOS, private RFC 1918 DNS addresses issued by phone DHCP (such as `192.168.x.1`) typically bypass split-route TUN interfaces. Choose from four modes in **Settings**:

| Preset | Servers | Recommended For |
| :--- | :--- | :--- |
| **Global Public DNS** | `1.1.1.1`, `8.8.8.8` | Default outside `CN`; works with TUN VPN/proxy clients & direct internet |
| **China Public DNS** | `223.5.5.5`, `119.29.29.29` | Default for `CN` locale; low-latency local resolution + TUN DNS hijack compatibility |
| **Device DHCP** | Inherited from phone | Direct tethering when carrier/phone DNS is preferred |
| **Custom** | User-specified IPv4 list | Corporate, Pi-hole, or custom DNS resolvers |

---

<a id="security"></a>
## 🔒 Security & Privilege Model

- **Strict Process Separation**: Unprivileged menu bar app (`TetherBarApp`) is isolated from the root `launchd` daemon (`HelperDaemon`).
- **Static-Link Gate**: `HelperDaemon` is verified via `otool -L` during bundling, installation, and CI to link only `/usr/lib/*` and `/System/Library/*`.
- **IPC Peer Authentication**: `peer_auth.c` validates every caller with `SOL_LOCAL` + `LOCAL_PEERCRED`, active console user, and `admin` group checks.
- **Scoped Firewall Boundary**: Only touches the `com.apple/com.tetherbar` `pf` sub-anchor with reference-counted token rollback — never calls `pfctl -d`.

See [SECURITY.md](./SECURITY.md) for the full privilege boundary, hardening controls, and vulnerability reporting instructions.

---

<a id="cli-reference"></a>
## 🔧 Packaging Scripts & Project Layout

<details>
<summary><strong>Click to expand: Packaging/install flags and repository tree</strong></summary>

| Script | Flags / Purpose |
| :--- | :--- |
| `Packaging/bundle-app.sh` | `--arch host\|arm64\|x86_64\|universal` `--output <dir>` `--version <ver>` — Build & bundle `.app` |
| `Packaging/install-helper.sh` | `[--helper <path>]` — Install & start `com.tetherbar.helper` |
| `Packaging/uninstall-helper.sh` | Stop daemon, run `--cleanup-only`, flush `pf` sub-anchor & remove installed files |

```text
TetherBar/
├── Package.swift               # SwiftPM manifest (Swift 6.1, macOS 15+, C17, dynamic libusb prefix)
├── Sources/
│   ├── CRNDISBridge/           # C17 static library: RNDIS, async libusb, feth/BPF, peer_auth, TUN owner
│   ├── SharedIPC/              # Length-prefixed JSON IPC models & config (Codable, Sendable, Equatable)
│   ├── HelperDaemonCore/       # Privileged daemon logic (Swift 6.1 actor, SCPreferences, pf, probes)
│   ├── HelperDaemon/           # launchd @main entrypoint
│   ├── TetherBarApp/           # SwiftUI MenuBarExtra app & optional ADB trigger
│   └── RNDISBridgeCLI/         # Standalone CLI PoC for data-plane testing
├── Tests/                      # Unit tests (CRNDISBridgeTests, SharedIPCTests, HelperDaemonTests)
├── Packaging/                  # Info.plist, launchd plist, bundle/install/uninstall scripts
├── docs/                       # Requirements, v3.0 architecture, runbooks & engineering notes
├── experiments/phase0/         # Minimal kernel/USB verification probes
├── SECURITY.md                 # Security model & vulnerability reporting
└── LICENSE                     # MIT License
```

</details>

---

<a id="releases"></a>
## 📈 Releases

| Version | Highlights |
| :--- | :--- |
| **`v1.4.1`** | Redesigned brand logo and macOS app icon (**Docked T** geometric USB-C mark): updated `Packaging/AppIcon.png` and `Packaging/AppIcon.icns`, and added the full brand asset kit under `design/logo-kit/` (vector masters, menu bar template icons, multi-size exports, and brand guidelines) |
| **`v1.4`** | Rebranded to **TetherBar**: migrated Swift package, Bundle ID (`com.tetherbar.app`), privileged helper (`com.tetherbar.helper`), IPC socket (`/var/run/tetherbar.sock`), `pf` sub-anchor (`com.apple/com.tetherbar`), and packaging scripts; fixed a Swift 6 `@MainActor` + `DispatchSemaphore.wait()` deadlock in `HelperDaemon --cleanup-only` |
| **`v1.3`** | Refactored Settings window sizing with a custom `SettingsFittingFormLayout` to eliminate tab/disclosure height jitter; extracted ADB config row and traffic section subviews, added a native file picker for custom `adb` executables, and improved monospaced digit rendering, diagnostics button gating, and animation-free status message updates |
| **`v1.2`** | Simplified menu bar popover and split Settings into three tabs (General / Details / Advanced); refined paused/disconnected states, diagnostics banner and warning deduplication, per-tab status messages, and detailed ADB auto-trigger failure guidance |
| **`v1.0.2`** | Added user-friendly bilingual READMEs with live screenshots while preserving developer editions (`README_DEV.md` / `README_DEV_EN.md`) |
| **`v1.0.1`** | Added app icon and DMG packaging script for streamlined installation |
| **`v1.0`** | Initial public release: dual-protocol RNDIS/CDC-NCM user-space bridging, generic TUN ownership detection & multi-region dual probes, four DNS presets, static `libusb-1.0.a` supply-chain hardening, atomic `SCPreferences` / `pf` sub-anchor recovery, bilingual READMEs, and GitHub Actions macOS 15 CI |

Documentation: [docs/README.md](./docs/README.md) · [docs/requirements.md](./docs/requirements.md) · [docs/architecture.md](./docs/architecture.md) · [docs/retrospective.md](./docs/retrospective.md)

---

## 🤝 Contributing & Support

Run tests and release builds locally:

```bash
swift test
swift build -c release --product TetherBarApp
swift build -c release --product HelperDaemon
```

If this project helps you, consider leaving a **Star ⭐** to support ongoing development!

[![Star History Chart](https://api.star-history.com/svg?repos=CaiJichang212/TetherBar&type=Date)](https://star-history.com/#CaiJichang212/TetherBar&Date)

---

<a id="license"></a>
## 📄 License & Third-Party Notice

- This project's source code is licensed under the [MIT License](./LICENSE).
- **Third-Party Static Linking Notice (`libusb`)**: `HelperDaemon` statically links [`libusb`](https://github.com/libusb/libusb) (`libusb-1.0.a`), which is licensed under the **GNU Lesser General Public License v2.1 (LGPL-2.1)**. Building from source for personal use is unaffected. If you redistribute prebuilt `HelperDaemon` binaries with `libusb-1.0.a` statically linked, you are responsible for complying with LGPL-2.1 §6 (such as providing object files/build scripts allowing recipients to relink with a modified `libusb`, and accompanying LGPL-2.1 license text).
