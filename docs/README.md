# 文档索引 (`docs/`)

本目录按 **「现行规范 / 执行手册 / 历史归档」** 三层组织。开发与大模型检索请优先阅读「现行规范」，仅在追溯决策背景时查阅「历史归档」。

## 1. 现行规范（Source of Truth）

| 文档 | 版本 | 用途 |
| :--- | :---: | :--- |
| [requirements.md](requirements.md) | v1.0 | 产品定位、硬性约束、功能范围、非目标边界与验收标准 |
| [architecture.md](architecture.md) | v3.0 | **唯一技术真相源**：分层架构、C ABI、Swift 并发契约、IPC、状态机、风险矩阵与路线图 |

## 2. 执行与排查手册 (`runbooks/`)

| 文档 | 用途 |
| :--- | :--- |
| [runbooks/phase0-verification.md](runbooks/phase0-verification.md) | 编码前最小可行性验证步骤（`feth` 160B `ioctl`、Android 真机描述符、`SCPreferences` 原生 DHCP 与 TUN 代理联调） |
| [retrospective.md](retrospective.md) | **实施进度、真机排障与复盘沉淀**（Phase 0–1 XNU 底层故障、v1.0 开源通用化与 TUN 重构复盘、可复用工程/开源 Checklist） |

## 3. 历史归档 (`archive/` — 只读溯源)

> 以下文档包含已被修订或废弃的早期讨论，**请勿直接作为当前实现依据**；一切设计以 [architecture.md](architecture.md)（v3.0）为准。

| 文档 | 原始文件名 | 说明 |
| :--- | :--- | :--- |
| [archive/research-report.md](archive/research-report.md) | `Android-USB-Mac_调研报告.md` | 前期方案调研报告 |
| [archive/arch-review-v1.md](archive/arch-review-v1.md) | `技术架构核验报告.md` | 架构 v1.0 一轮实机核验报告 |
| [archive/arch-review-v2.md](archive/arch-review-v2.md) | `技术架构核验报告2.md` | 架构 v2.0 二轮实机核验报告 |

## 4. 待审核方案 (`proposals/`)

| 文档 | 状态 | 用途 |
| :--- | :---: | :--- |
| [proposals/ui-optimization-plan.md](proposals/ui-optimization-plan.md) | 已实施 | `AndroidUSBMacApp` 面向普通用户的 UI 精简、去术语化与三标签页设置重构方案 |

## 5. `architecture.md` 章节 → 代码模块映射

| 架构章节 | 对应源码目录 / 文件 |
| :--- | :--- |
| `§2` Swift 6.1 并发与静态链接 | `Package.swift`, `Sources/HelperDaemonCore/HelperCoordinator.swift`, `Sources/HelperDaemonCore/DispatchQueueExecutor.swift`, `Sources/HelperDaemon/HelperDaemonMain.swift` |
| `§4.1` USB 发现与双协议路由 | `Sources/HelperDaemonCore/USBDeviceMonitor.swift`, `Sources/CRNDISBridge/usb_async.c` |
| `§4.2` RNDIS ↔ `feth`/`BPF` 数据面 | `Sources/CRNDISBridge/`（`rndis_protocol.c`, `feth_bpf.c`, `bridge_engine.c`, `include/rndis_bridge.h`） |
| `§4.3` 网络注册、公网 DNS 与 `pf` 锚点 | `Sources/HelperDaemonCore/NetworkConfigManager.swift` |
| `§4.4` TUN VPN/代理共存与双探针诊断 | `Sources/HelperDaemonCore/ConnectivityProbe.swift`, `Sources/CRNDISBridge/tun_owner.c` |
| `§4.5` 可选 ADB 自动触发增强 | `Sources/AndroidUSBMacApp/ADBTriggerController.swift` |
| `§5` 特权守护进程与安全 IPC | `Sources/SharedIPC/`, `Sources/CRNDISBridge/peer_auth.c`, `Sources/HelperDaemonCore/HelperIPCServer.swift`, `Packaging/com.androidusbmac.helper.plist` |
| `§6` 状态机、崩溃与休眠自愈 | `Sources/HelperDaemonCore/HelperCoordinator.swift`, `Sources/HelperDaemonCore/StateStore.swift` |
| `§7` SwiftUI 菜单栏应用交互 | `Sources/AndroidUSBMacApp/`（`AndroidUSBMacApp.swift`, `AppViewModel.swift`, `MenuBarView.swift`, `SettingsView.swift`） |
| `§10` Phase 1 数据面 PoC CLI | `Sources/RNDISBridgeCLI/` |
