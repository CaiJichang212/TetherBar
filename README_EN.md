<div align="center">
  <img src="./Packaging/AppIcon.png" width="96" height="96" alt="Android-USB-Mac Icon" />
  <h1>Android-USB-Mac</h1>
  <p>
    <strong>One USB cable. Fast, rock-solid Android internet on your Mac.</strong>
  </p>
  <p>
    Ditch hot, battery-draining Wi-Fi hotspots · No SIP changes · Works seamlessly with your VPN or proxy
  </p>

  <p>
    <a href="./README.md">简体中文</a> | <strong>English</strong>
  </p>

  <p>
    <a href="https://github.com/CaiJichang212/Android-USB-Mac/releases/latest"><img src="https://img.shields.io/badge/Download-v1.0.2-blue?style=flat-square" alt="Download v1.0.2" /></a>
    <img src="https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 15+" />
    <a href="./LICENSE"><img src="https://img.shields.io/badge/Open%20Source-MIT-green?style=flat-square" alt="MIT License" /></a>
    <a href="https://github.com/CaiJichang212/Android-USB-Mac/stargazers"><img src="https://img.shields.io/github/stars/CaiJichang212/Android-USB-Mac?style=flat-square&logo=github" alt="GitHub Stars" /></a>
  </p>

  <p>
    <a href="#why">Why Use It</a> •
    <a href="#screenshots">Screenshots</a> •
    <a href="#features">Features</a> •
    <a href="#download">Download &amp; Setup</a> •
    <a href="#faq">FAQ</a> •
    <a href="#dev-docs">For Developers</a>
  </p>
</div>

---

macOS doesn't support Android USB tethering out of the box—plugging in your phone does nothing, and Wi-Fi hotspots **drain your battery, overheat your phone, and drop connections**.

**Android-USB-Mac** is a lightweight macOS menu bar app that gives your Mac stable, wired internet from your Android phone over USB—**without disabling macOS security or installing sketchy kernel drivers**—while keeping your phone charged.

> **Looking for architecture diagrams, source builds, or security details?** Check out the [Developer Edition README (`README_DEV_EN.md`)](./README_DEV_EN.md) ([简体中文](./README_DEV.md)).

<a id="why"></a>
## ✨ Why Android-USB-Mac?

| Everyday Frustration | With Android-USB-Mac |
| :--- | :--- |
| Wi-Fi hotspots overheat your phone and lag | **Plug & go**: Lower latency, rock-solid wired speeds, and your phone charges while connected |
| Old guides tell you to install `.kext` drivers or disable SIP | **Zero kernel hacks**: Runs purely in user space—your Mac stays completely secure |
| USB tethering breaks your Wi-Fi or fights with your VPN | **VPN & proxy friendly**: Leaves Wi-Fi untouched and coexists smoothly with Clash / FlClash / Mihomo, Surge, sing-box, WireGuard, and Tailscale |
| No idea how fast it's running or whether your VPN is active | **Clear at a glance**: Live speeds, total data used, active route, and VPN status right in the menu bar—plus one-click diagnostics |
| Messy leftover network settings after unplugging | **Clean & tidy**: Automatically cleans up when you unplug or quit |

<a id="screenshots"></a>
## 📸 Screenshots

| Menu Bar Status | Settings |
| :---: | :---: |
| <img src="./asset/运行截图1.png" width="320" alt="Android-USB-Mac menu bar popover showing live speeds, total traffic, RNDIS device, VPN TUN status, and IPv6 protection" /> | <img src="./asset/运行截图2.png" width="320" alt="Android-USB-Mac settings window with general options, DNS presets, IPv6 leak protection, and optional ADB auto-trigger" /> |
| Live connection status, up/down speed, total data, USB interface, and active VPN/proxy (FlClash shown) | Configure launch at login, USB priority, regional DNS presets, IPv6 leak protection, and optional ADB auto-enable |

<a id="features"></a>
## 🎯 Key Features

- **Native Menu Bar App**: Lives quietly in your top menu bar with instant access to connection health and live transfer speeds.
- **Broad Android Compatibility**: Supports both common Android USB tethering modes (RNDIS & CDC-NCM) while ignoring USB-C Ethernet docks and Apple devices.
- **Built for VPN & Proxy Users**: Automatically detects active TUN VPN/proxy clients, offers **Global / China / Device DHCP / Custom** DNS presets, and includes **IPv6 leak protection**.
- **One-Click Diagnostics**: Something not loading? Click **Run Diagnostics** to quickly pinpoint connection, DNS, or routing issues.
- **Thoughtful Automation**: Optional **launch at login**, **keep USB as highest network priority**, and **ADB auto-tethering** so you don't have to unlock your phone every time.

<a id="download"></a>
## 🚀 Download & Setup

### Download the Installer (Recommended)

Grab the latest `.dmg` for your Mac from **[GitHub Releases (v1.0.2)](https://github.com/CaiJichang212/Android-USB-Mac/releases/latest)**.

### Up and Running in 3 Steps

1. **Install**: Open the `.dmg`, drag `Android-USB-Mac` into **Applications**, and launch it (it asks for admin permission once to set up its helper).
2. **Plug in**: Connect your Android phone to your Mac with a data-capable USB cable.
3. **Enable tethering**: On your phone, turn on **Settings → Hotspot & tethering → USB tethering** (or let optional ADB auto-trigger do it for you).

Within seconds, the status dot turns green—you're online!

> **Requirements**: macOS 15.0 (Sequoia) or newer, Apple Silicon or Intel Mac.

<a id="faq"></a>
## ❓ FAQ

<details>
<summary><strong>1. Do I need to disable SIP (System Integrity Protection)?</strong></summary>
<p>No. Android-USB-Mac runs entirely in user space—no kernel extensions and no weakened boot security.</p>
</details>

<details>
<summary><strong>2. Do I need to turn off Wi-Fi on my Mac?</strong></summary>
<p>No. Your Wi-Fi and physical Ethernet settings are never modified. With "Keep USB as highest network priority" enabled, macOS automatically prefers your phone's USB connection.</p>
</details>

<details>
<summary><strong>3. Which DNS preset should I choose?</strong></summary>
<p>Use <strong>Global Public DNS (1.1.1.1, 8.8.8.8)</strong> outside China, or <strong>China Public DNS (223.5.5.5, 119.29.29.29)</strong> inside China for fast resolution and smooth compatibility with split-route VPN/proxy apps.</p>
</details>

<details>
<summary><strong>4. How do I completely uninstall it?</strong></summary>
<p>Run <code>sudo Packaging/uninstall-helper.sh</code> from the repository, then remove <code>/Applications/AndroidUSBMac.app</code>.</p>
</details>

<a id="dev-docs"></a>
## 🔧 Developer Documentation

Want the full technical breakdown—architecture, static-linking verification, security model, packaging scripts, or building from source?

- **[Developer Edition README (English)](./README_DEV_EN.md)** · **[开发者 / 专业版 README（中文）](./README_DEV.md)**
- [Security Model (SECURITY.md)](./SECURITY.md) · [Architecture (docs/architecture.md)](./docs/architecture.md) · [Docs Index (docs/README.md)](./docs/README.md)

---

## ⭐ Support

If **Android-USB-Mac** saves you from overheating Wi-Fi hotspots, consider giving it a **Star ⭐**!

Source code is open-source under the [MIT License](./LICENSE). For third-party static-linking notes regarding `libusb` (LGPL-2.1), see the [Developer Edition README](./README_DEV_EN.md#license).
