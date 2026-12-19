# Android-USB-Mac — Agent Guide

本文件是大模型与协作者进入本仓库的**首读入口**。修改代码或设计前，请先阅读此文件并按需跳转到对应文档。

## 1. 项目定位

- **目标**：为 **macOS 15.0+（Apple Silicon `arm64` & Intel `x86_64`）+ Android 设备（USB RNDIS / CDC-NCM）** 构建纯用户态 macOS 菜单栏应用，通过 USB 稳定共享手机网络。
- **架构核心**：`libusb-1.0.a`（静态链接）+ RNDIS/CDC-NCM → `feth` / `BPF` 标准虚拟以太网对 → `SystemConfiguration`（`ServiceOrder[0]` + 可配置公网/DHCP DNS）→ 与 macOS 端**任意 TUN VPN/代理客户端**（Mihomo/Clash、Surge、sing-box、WireGuard、Tailscale 等）及直连模式零冲突共存。
- **进程边界**：
  - `AndroidUSBMacApp`（普通登录用户 `.app`）：SwiftUI 菜单栏 UI、设置、可选 ADB 触发（复用 `~/.android/adbkey`）。
  - `HelperDaemon`（root `launchd`）：USB 监测、`CRNDISBridge` 数据面、`SCPreferences` / `pf` 子锚点、`StateStore` 快照自愈、通用 TUN 归属识别与双探针诊断。

## 2. 不可违背的红线约束

1. **零内核入侵**：免 `.kext`、免关 SIP、免降启动安全、免强制 DriverKit 商业审批。
2. **零修改现有物理网卡**：绝不关闭、重置或改写内置 Wi-Fi（如 `en0`/`en1`）及其他物理网卡配置；防公网 IPv6 泄漏只走 `pf` 子锚点 `com.apple/com.androidusbmac`。
3. **严禁动态链接用户可写 `libusb.dylib`**：root Helper 必须静态链接 `libusb-1.0.a`（由 `Package.swift` 动态解析 `LIBUSB_PREFIX` / `HOMEBREW_PREFIX` / `/opt/homebrew` / `/usr/local` / `/opt/local`），且 `otool -L` 仅允许 `/usr/lib/*` 与 `/System/Library/*`。
4. **严禁 `auto_detach = 1` 或 `libusb_reset_device`**：保持 `libusb_set_auto_detach_kernel_driver(h, 0)`，使用 `libusb 1.0.29+` 原生 IAD API。
5. **严禁对持久化服务混用 `ipconfig set <fethX> DHCP`**：写全 `SCPreferences` 三元组（含 `__LINK__`）并等待 `configd` 原生完成 DHCP。
6. **严禁调用 `pfctl -d`**：仅通过 `pfctl -E -a com.apple/com.androidusbmac -f -` 拿 `Token` 并在清理时用 `pfctl -a ... -F all` + `pfctl -X <pfToken>` 回滚。
7. **Swift 6.1 严格并发**：`HelperDaemon` 核心状态机使用自定义 `SerialExecutor`（`DispatchQueueExecutor`）的 `actor HelperCoordinator`，入口使用 `@main`；`SharedIPC` 全量 `Codable & Sendable & Equatable`。

## 3. 文档导航（按需读取）

| 场景 | 文档 | 状态 |
| :--- | :--- | :--- |
| 快速了解文档分工与模块映射 | [docs/README.md](docs/README.md) | 现行索引 |
| 产品边界、功能需求、验收标准 | [docs/requirements.md](docs/requirements.md) | **现行 (v1.0)** |
| 技术架构、C ABI、IPC、状态机、路线图 | [docs/architecture.md](docs/architecture.md) | **现行唯一真相源 (v3.0)** |
| 编码前真机验证（`feth` / `libusb` / DHCP） | [docs/runbooks/phase0-verification.md](docs/runbooks/phase0-verification.md) | 执行手册 |
| 排障记录与 XNU 工程沉淀 | [docs/retrospective.md](docs/retrospective.md) | 工程笔记 |
| 前期调研 / 历史核验报告 | `docs/archive/*` | 历史归档（勿直接作为当前实现依据） |

## 4. 目录分工

- `Sources/CRNDISBridge/`：C17 静态库（RNDIS 协议、异步 USB、`feth`/`BPF`、`peer_auth`、TUN 归属查询、双线程引擎）。
- `Sources/SharedIPC/`：App 与 Helper 共享协议模型（长度前缀 JSON 帧、`TUNInterfaceInfo`、`DNSPolicy`、`IPCConstants`）。
- `Sources/HelperDaemonCore/` + `Sources/HelperDaemon/`：root `launchd` 特权守护进程（Swift 6.1 Actor）。
- `Sources/AndroidUSBMacApp/`：SwiftUI 菜单栏应用（`@MainActor @Observable`）。
- `Sources/RNDISBridgeCLI/`：Phase 1 数据面独立 CLI PoC 启动器。
- `Tests/`：`CRNDISBridgeTests/`、`SharedIPCTests/`、`HelperDaemonTests/`。
- `Packaging/`：`Info.plist`、`bundle-app.sh`、`com.androidusbmac.helper.plist`、安装/卸载脚本。
- `experiments/phase0/`：硬件与内核最小验证实验代码（不纳入 `Package.swift`）。

## 5. 开发与验证命令

- 环境依赖：`macOS 15.0+`（`arm64` / `x86_64`）、`Xcode 16.3+` / `Swift 6.1+`、Homebrew `libusb`（提供 `include/libusb-1.0/libusb.h` 与 `lib/libusb-1.0.a`，亦可通过 `LIBUSB_PREFIX` 指定）。
- 构建 / 测试：
  - `swift build`
  - `swift test`
- 打包与部署：
  - `Packaging/bundle-app.sh [--arch host|arm64|x86_64|universal] [--output <dir>] [--version <ver>]`
  - `sudo Packaging/install-helper.sh [--helper <path>]`
  - `sudo Packaging/uninstall-helper.sh`

## 6. 工作原则

- 涉及 `CRNDISBridge`、`SCPreferences`、`pf` 或 `IORegisterForSystemPower` 的改动，先核对 [docs/architecture.md](docs/architecture.md) 对应章节。
- `docs/archive/` 仅用于追溯历史决策原因，绝不恢复其中已废弃的方案（如 `utun`、`SIOCSIFPEER`、`auto_detach=1`、动态链接 `libusb.dylib`）。
