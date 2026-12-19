# Android-USB-Mac — Agent Guide

本文件是大模型与协作者进入本仓库的**首读入口**。修改代码或设计前，请先阅读此文件并按需跳转到对应文档。

## 1. 项目定位

- **目标**：为 **MacBook Air M4（macOS 15.3+, `arm64`）+ OPPO Find X9 Pro（ColorOS 15）** 构建纯用户态 macOS 菜单栏应用，通过 USB 共享 5G 网络。
- **架构核心**：`libusb-1.0.a`（静态链接）+ RNDIS/CDC-NCM → `feth` / `BPF` 标准虚拟以太网对 → `SystemConfiguration`（`ServiceOrder[0]` + 公网 DNS）→ 与 Mac 端 **FlClash TUN** 零冲突共存。
- **进程边界**：
  - `AndroidUSBMacApp`（普通登录用户 `.app`）：SwiftUI 菜单栏 UI、设置、可选 ADB 触发（复用 `~/.android/adbkey`）。
  - `HelperDaemon`（root `launchd`）：USB 监测、`CRNDISBridge` 数据面、`SCPreferences` / `pf` 子锚点、`StateStore` 快照自愈、双探针诊断。

## 2. 不可违背的红线约束

1. **零内核入侵**：免 `.kext`、免关 SIP、免降启动安全、免强制 DriverKit 商业审批。
2. **零修改 `en0`**：绝不关闭、重置或改写内置 Wi-Fi（`en0`）及外接实验网卡配置；防公网 IPv6 泄漏只走 `pf` 子锚点 `com.apple/com.androidusbmac`。
3. **严禁动态链接用户可写 `libusb.dylib`**：root Helper 必须静态链接 `/opt/homebrew/lib/libusb-1.0.a`。
4. **严禁 `auto_detach = 1` 或 `libusb_reset_device`**：保持 `libusb_set_auto_detach_kernel_driver(h, 0)`，使用 `libusb 1.0.29` 原生 IAD API。
5. **严禁对持久化服务混用 `ipconfig set <fethX> DHCP`**：写全 `SCPreferences` 三元组（含 `__LINK__`）并等待 `configd` 原生完成 DHCP（6s–8s）。
6. **严禁调用 `pfctl -d`**：仅通过 `pfctl -E -a com.apple/com.androidusbmac -f -` 拿 `Token` 并在清理时用 `pfctl -a ... -F all` + `pfctl -X <pfToken>` 回滚。
7. **Swift 6.1 严格并发**：`HelperDaemon` 核心状态机使用自定义 `SerialExecutor`（`DispatchQueueExecutor`）的 `actor HelperCoordinator`，入口使用 `@main`；`SharedIPC` 全量 `Codable & Sendable & Equatable`。

## 3. 文档导航（按需读取）

| 场景 | 文档 | 状态 |
| :--- | :--- | :--- |
| 快速了解文档分工与模块映射 | [docs/README.md](docs/README.md) | 现行索引 |
| 产品边界、功能需求、验收标准 | [docs/requirements.md](docs/requirements.md) | **现行 (v1.0)** |
| 技术架构、C ABI、IPC、状态机、路线图 | [docs/architecture.md](docs/architecture.md) | **现行唯一真相源 (v3.0)** |
| 编码前真机验证（`feth` / `libusb` / DHCP） | [docs/runbooks/phase0-verification.md](docs/runbooks/phase0-verification.md) | 执行手册 |
| 前期调研 / 历史核验报告 | `docs/archive/*` | 历史归档（勿直接作为当前实现依据） |

## 4. 目录分工

- `Sources/CRNDISBridge/`：C17 静态库（RNDIS 协议、异步 USB、`feth`/`BPF`、`peer_auth`、双线程引擎）。
- `Sources/SharedIPC/`：App 与 Helper 共享协议模型（长度前缀 JSON 帧）。
- `Sources/HelperDaemon/`：root `launchd` 特权守护进程（Swift 6.1 Actor）。
- `Sources/AndroidUSBMacApp/`：SwiftUI 菜单栏应用（`@MainActor @Observable`）。
- `Sources/RNDISBridgeCLI/`：Phase 1 数据面独立 CLI PoC 启动器。
- `Tests/`：`CRNDISBridgeTests/`、`SharedIPCTests/`、`HelperDaemonTests/`。
- `Packaging/`：`Info.plist`、`bundle-app.sh`、`com.androidusbmac.helper.plist`、安装/卸载脚本。
- `experiments/phase0/`：硬件与内核最小验证实验代码（不纳入 `Package.swift`）。

## 5. 开发与验证命令

- 环境依赖：`macOS 15.3+`、`arm64`、`Xcode 16.4`、`Swift 6.1.2`、`/opt/homebrew/include/libusb-1.0`、`/opt/homebrew/lib/libusb-1.0.a`。
- 构建 / 测试（创建 `Package.swift` 后启用）：
  - `swift build`
  - `swift test`
- 打包与部署（创建脚本后启用）：
  - `Packaging/bundle-app.sh`
  - `sudo Packaging/install-helper.sh`
  - `sudo Packaging/uninstall-helper.sh`

## 6. 工作原则

- 涉及 `CRNDISBridge`、`SCPreferences`、`pf` 或 `IORegisterForSystemPower` 的改动，先核对 [docs/architecture.md](docs/architecture.md) 对应章节。
- `docs/archive/` 仅用于追溯历史决策原因，绝不恢复其中已废弃的方案（如 `utun`、`SIOCSIFPEER`、`auto_detach=1`、动态链接 `libusb.dylib`）。
