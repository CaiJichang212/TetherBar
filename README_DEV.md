<div align="center">
  <img src="./Packaging/AppIcon.png" width="96" height="96" alt="TetherBar Icon" />
  <h1>TetherBar（开发者 / 专业版）</h1>
  <p>
    <strong>纯用户态 macOS 菜单栏 USB 网络共享工具 · 免 kext、免关 SIP、零冲突兼容任意 TUN 代理与 VPN</strong>
  </p>
  <p>
    <em>Pure user-space macOS menu bar app for Android USB tethering (RNDIS &amp; CDC-NCM) — zero kext, zero SIP changes, clean TUN VPN coexistence.</em>
  </p>

  <p>
    <strong>简体中文</strong> | <a href="./README_DEV_EN.md">English</a> · <a href="./README.md">← 返回用户简洁版 README</a>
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
    <a href="#features">核心特性</a> •
    <a href="#architecture">架构流程</a> •
    <a href="#benchmarks">方案对比</a> •
    <a href="#quick-start">快速开始</a> •
    <a href="#dns-presets">DNS 策略</a> •
    <a href="#security">安全模型</a> •
    <a href="#cli-reference">目录与脚本</a> •
    <a href="#releases">版本演进</a> •
    <a href="#license">开源协议</a>
  </p>
</div>

---

> **一句话定位**：连接 Android 手机 USB 共享网络 → 经静态链接 `libusb-1.0.a` 与 `feth/BPF` 桥接 → 注册标准 macOS 以太网服务（`ServiceOrder[0]`），实现与 Mihomo/Clash、Surge、sing-box、WireGuard、Tailscale 及直连模式的零冲突共存。

<a id="features"></a>
## ✨ 核心特性

- **纯用户态，零内核入侵**：无需 `.kext` 内核扩展、无需关闭 SIP、无需降低启动安全策略，也无需申请商业 DriverKit 授权。
- **双协议支持（RNDIS + CDC-NCM）**：Android USB RNDIS 经静态 `libusb-1.0.a` + macOS `feth` / `/dev/bpf*` 虚拟以太网对桥接；原生 `AppleUSBNCM`（CDC-NCM）直接纳管，同时自动排除 Apple 设备与 USB-C 网卡扩展坞。
- **标准 L2 以太网服务**：通过 `SCPreferences` 写全三元组（含 `__LINK__`）注册为 `ServiceOrder[0]` 标准以太网服务，绝不关闭、重置或改写内置 Wi-Fi 与其他物理网卡。
- **通用 VPN / TUN 零冲突共存**：动态识别活跃 `utun` 接口（分流或默认路由）并自动归属所属应用/服务；仅使用作用域受限的 `pf` 子锚点 `com.apple/com.tetherbar` 防私网 DNS 旁路与可选 IPv6 泄漏，绝不调用 `pfctl -d`。
- **灵活 DNS 预设**：内置区域感知默认公网 DNS（**Global** `1.1.1.1 / 8.8.8.8`、**China** `223.5.5.5 / 119.29.29.29`）、**Device DHCP** 与 **Custom IPv4** 四种模式。
- **可选 ADB 自动触发**：复用用户现有的 `~/.android/adbkey` 在用户态尝试自动开启手机 USB 网络共享，带冷却保护；若系统限制则优雅回退至手动开启提示。
- **原子清理与快照自愈**：基于根用户专属 `state.json` 在拔线、休眠唤醒或守护进程异常重启后自动清理虚拟网卡、`SCPreferences` 服务与 `pf` 规则。

---

<a id="architecture"></a>
## 📐 架构与工作流

```mermaid
flowchart LR
    Phone["Android Phone\nUSB RNDIS / CDC-NCM"] --> Bridge["CRNDISBridge (C17)\nstatic libusb-1.0.a"]
    Bridge -->|"feth / BPF"| NetCfg["HelperDaemon (root)\nSCPreferences + pf anchor"]
    NetCfg -->|"ServiceOrder[0]"| OS["macOS Network Stack\nDirect / Any TUN VPN"]
    App["TetherBarApp\nSwiftUI MenuBar"] <-->|"UNIX IPC\nLOCAL_PEERCRED"| NetCfg
```

---

<a id="benchmarks"></a>
## ⚡ 方案对比

| 维度 | 传统驱动 / 隧道方案 | TetherBar |
| :--- | :--- | :--- |
| **内核与安全性** | 依赖已废弃 `.kext`，常需关闭 SIP 或降级启动安全 | 纯用户态实现，免 `.kext`、免关 SIP、免商业 DriverKit |
| **现有物理网卡** | 常需手动关闭 Wi-Fi 或修改物理网卡路由 | 零修改内置 Wi-Fi（`en0`/`en1`）及其他有线网卡 |
| **TUN 代理 / VPN 兼容** | 自建 `utun` 易与 Surge/Mihomo/WireGuard 抢路由与 DNS | 标准 `feth` L2 以太网服务 + 作用域 `pf` 子锚点零冲突共存 |
| **root Helper 供应链** | 动态链接用户可写 `libusb.dylib` 存在提权风险 | 静态链接 `libusb-1.0.a`，构建与 CI 强制 `otool -L` 校验 |
| **异常退出恢复** | 残留虚拟接口、失效服务或破坏全局 `pf` 状态 | `state.json` 快照自愈，`pfctl -X <token>` 引用计数回滚 |

---

<a id="quick-start"></a>
## 🚀 快速开始

### 1. 环境准备

- **系统**：macOS 15.0+（Sequoia），支持 Apple Silicon（`arm64`）与 Intel（`x86_64`）
- **工具链**：Xcode 16.3+ / Swift 6.1+
- **依赖**：`libusb`（提供静态库 `libusb-1.0.a`）与可选的 `adb`（`brew install android-platform-tools`）

```bash
brew install libusb
```

### 2. 构建并打包应用

```bash
# 可选：运行单元测试
swift test

# 编译 Release 并打包到 /Applications/TetherBar.app
Packaging/bundle-app.sh
```

### 3. 安装特权 Helper（一次性 `sudo`）

```bash
sudo Packaging/install-helper.sh
```

### 4. 启动使用

```bash
open /Applications/TetherBar.app
```

用数据线连接 Android 手机并开启 **USB 网络共享**，菜单栏将自动建立连接并展示 IPv4、主路由及活跃 TUN 接口状态。

> **自定义签名与卸载**：
> 使用开发者证书签名可执行 `SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" Packaging/bundle-app.sh --arch universal --version 1.0`。
> 完整卸载请运行 `sudo Packaging/uninstall-helper.sh && rm -rf /Applications/TetherBar.app`。

---

<a id="dns-presets"></a>
## 🌐 DNS 策略预设

使用基于 TUN 的代理/VPN 客户端时，手机 DHCP 下发的私网 DNS（如 `192.168.x.1`）往往会绕过分流 TUN。你可以在应用 **Settings** 中切换以下预设：

| 预设 | DNS 服务器 | 推荐场景 |
| :--- | :--- | :--- |
| **Global Public DNS** | `1.1.1.1`, `8.8.8.8` | 非 `CN` 地区默认；兼容 TUN VPN/代理与直连 |
| **China Public DNS** | `223.5.5.5`, `119.29.29.29` | `CN` 地区默认；低延迟国内解析并兼容 TUN DNS 劫持 |
| **Device DHCP** | 继承手机 DHCP 下发 | 直连共享且希望沿用运营商或手机 DNS 时 |
| **Custom** | 自定义 IPv4 列表 | 企业内网 DNS、Pi-hole 或私有解析服务 |

---

<a id="security"></a>
## 🔒 安全与权限模型

- **双进程权限隔离**：无特权菜单栏应用 `TetherBarApp` 与 root `launchd` 守护进程 `HelperDaemon` 严格分离。
- **静态链接校验**：`HelperDaemon` 仅允许依赖 `/usr/lib/*` 与 `/System/Library/*`（构建、打包与 CI 均执行 `otool -L` 门禁）。
- **IPC 对端鉴权**：`peer_auth.c` 通过 `SOL_LOCAL` + `LOCAL_PEERCRED`、活跃控制台用户与 `admin` 组校验每一次连接。
- **受控防火墙边界**：仅操作 `com.apple/com.tetherbar` `pf` 子锚点并持有引用计数 Token，绝不执行 `pfctl -d`。

完整威胁模型与漏洞披露流程见 [SECURITY.md](./SECURITY.md)。

---

<a id="cli-reference"></a>
## 🔧 打包脚本与目录结构

<details>
<summary><strong>点击展开：打包/安装脚本参数与仓库目录树</strong></summary>

| 脚本 | 常用参数 / 作用 |
| :--- | :--- |
| `Packaging/bundle-app.sh` | `--arch host\|arm64\|x86_64\|universal` `--output <dir>` `--version <ver>` — 构建并打包 `.app` |
| `Packaging/install-helper.sh` | `[--helper <path>]` — 安装并启动 `com.tetherbar.helper` |
| `Packaging/uninstall-helper.sh` | 停止守护进程、执行 `--cleanup-only`、清理 `pf` 子锚点与残留文件 |

```text
TetherBar/
├── Package.swift               # SwiftPM 清单（Swift 6.1, macOS 15+, C17, 动态解析 libusb 前缀）
├── Sources/
│   ├── CRNDISBridge/           # C17 静态库：RNDIS、异步 libusb、feth/BPF、peer_auth、TUN 归属查询
│   ├── SharedIPC/              # 长度前缀 JSON 帧与共享模型（Codable, Sendable, Equatable）
│   ├── HelperDaemonCore/       # 特权守护进程核心（Swift 6.1 Actor、SCPreferences、pf、双探针）
│   ├── HelperDaemon/           # launchd @main 入口
│   ├── TetherBarApp/           # SwiftUI MenuBarExtra 应用与可选 ADB 触发
│   └── RNDISBridgeCLI/         # 数据面独立 CLI PoC 工具
├── Tests/                      # CRNDISBridgeTests / SharedIPCTests / HelperDaemonTests
├── Packaging/                  # Info.plist、launchd plist 与打包/安装/卸载脚本
├── docs/                       # 需求文档、v3.0 架构文档、验证手册与 XNU 排障沉淀
├── experiments/phase0/         # 最小硬件与内核验证实验
├── SECURITY.md                 # 安全模型与漏洞反馈指南
└── LICENSE                     # MIT 开源协议
```

</details>

---

<a id="releases"></a>
## 📈 版本演进

| 版本 | 核心里程碑 |
| :--- | :--- |
| **`v1.4.1`** | 重绘品牌 Logo 与 macOS 应用图标（**Docked T** 三段式 USB-C 插接 T 标）：同步更新 `Packaging/AppIcon.png` 与 `Packaging/AppIcon.icns`，并纳入完整品牌视觉资产包 `design/logo-kit/`（矢量母版、菜单栏模板图、多尺寸导出与使用规范） |
| **`v1.4`** | 品牌正式升级为 **TetherBar**：全量迁移包名、Bundle ID（`com.tetherbar.app`）、Helper（`com.tetherbar.helper`）、Socket（`/var/run/tetherbar.sock`）、`pf` 子锚点（`com.apple/com.tetherbar`）及打包脚本；修复 `HelperDaemon --cleanup-only` 在 Swift 6 `@MainActor` 下与 `DispatchSemaphore.wait()` 死锁的问题 |
| **`v1.3`** | 重构设置窗口自适应布局（`SettingsFittingFormLayout`），消除切页与折叠时的高度抖动；拆分 ADB 配置行与流量统计子视图，新增原生文件选择器支持挑选自定义 `adb` 路径，并优化实时数字等宽显示、诊断按钮可用态与无动画状态消息刷新 |
| **`v1.2`** | 重构精简菜单栏弹窗并拆分三标签设置窗口（通用 / 连接详情 / 高级）；优化暂停与未连接状态显示、诊断横幅与告警去重、状态提示按标签页隔离，并细分 ADB 自动开启失败指引 |
| **`v1.0.2`** | 新增面向个人用户的通俗版双语 README 与实机运行截图，保留开发者专业版文档（`README_DEV.md` / `README_DEV_EN.md`） |
| **`v1.0.1`** | 新增应用图标与 DMG 打包脚本，优化发布体验 |
| **`v1.0`** | 首个完整正式版：RNDIS/CDC-NCM 双协议用户态桥接、通用 TUN 归属检测与多区域双探针、四种 DNS 策略预设、静态 `libusb-1.0.a` 供应链加固、`SCPreferences` 与 `pf` 子锚点原子清理自愈、双语文档与 GitHub Actions macOS 15 CI |

相关文档：[docs/README.md](./docs/README.md) · [docs/requirements.md](./docs/requirements.md) · [docs/architecture.md](./docs/architecture.md) · [docs/retrospective.md](./docs/retrospective.md)

---

## 🤝 参与贡献与支持

运行本地测试与构建检查：

```bash
swift test
swift build -c release --product TetherBarApp
swift build -c release --product HelperDaemon
```

如果这个项目对你有帮助，欢迎点一颗 **Star ⭐** 支持持续迭代！

[![Star History Chart](https://api.star-history.com/svg?repos=CaiJichang212/TetherBar&type=Date)](https://star-history.com/#CaiJichang212/TetherBar&Date)

---

<a id="license"></a>
## 📄 开源协议与第三方声明

- 本项目源代码基于 [MIT License](./LICENSE) 开源。
- **第三方静态链接声明（`libusb`）**：`HelperDaemon` 静态链接了 [`libusb`](https://github.com/libusb/libusb)（`libusb-1.0.a`），其许可协议为 **GNU Lesser General Public License v2.1 (LGPL-2.1)**。个人从源码编译使用不受影响；若对外分发包含静态链接 `libusb-1.0.a` 的预编译 `HelperDaemon` 二进制文件，需自行遵循 LGPL-2.1 §6 要求（例如随附目标文件或构建脚本以支持接收方重新链接修改后的 `libusb`，并提供 LGPL-2.1 协议文本）。
