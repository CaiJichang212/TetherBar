# Android-USB-Mac

面向 **MacBook Air M4（macOS 15.3+, `arm64`）+ OPPO Find X9 Pro（ColorOS 15）** 的纯用户态 macOS 菜单栏应用：通过 USB 稳定接入手机 5G 网络，完全隔离 Mac 原有 Wi-Fi（`en0`）与实验网卡，并与 Mac 端 **FlClash TUN** 无缝共存。

## 特性

- **纯用户态、零内核入侵**：免 `.kext`、免关闭 SIP、免降低启动安全策略。
- **标准 L2 虚拟以太网（`feth` / `BPF`）**：注册为系统标准以太网服务并置顶 `ServiceOrder[0]`，默认配置公网 DNS（`223.5.5.5` / `119.29.29.29`），避免穿透 FlClash TUN。
- **原 Wi-Fi 零修改**：不触碰 `en0`，配合独立 `pf` 子锚点 `com.apple/com.androidusbmac` 防止公网 IPv6 泄漏。
- **双协议与可选 ADB 增强**：主通道兼容 USB RNDIS，自动兼容原生 CDC-NCM；支持可选的用户态 ADB 自动触发共享及平滑回退。
- **原子清理与自愈**：支持拔线、崩溃重启（`state.json`）及合盖休眠/唤醒自愈。

## 文档入口

- [docs/README.md](docs/README.md) — 文档总索引与代码模块映射
- [docs/requirements.md](docs/requirements.md) — 需求文档（v1.0）
- [docs/architecture.md](docs/architecture.md) — 技术架构设计（v3.0）
- [docs/runbooks/phase0-verification.md](docs/runbooks/phase0-verification.md) — Phase 0 编码前最小验证手册
- [AGENTS.md](AGENTS.md) — 面向大模型与协作者的快速入口与红线约束

## 环境前置依赖

- macOS 15.3+（Apple Silicon `arm64`）
- Xcode 16.4+ / Swift 6.1+
- Homebrew `libusb`（需存在 `/opt/homebrew/include/libusb-1.0` 与 `/opt/homebrew/lib/libusb-1.0.a`）
- 可选：`brew install android-platform-tools`（仅用于可选 ADB 自动触发）

## 目录结构

```text
Android-USB-Mac/
├── AGENTS.md
├── README.md
├── Package.swift               # 待 Phase 1 初始化
├── docs/
│   ├── README.md
│   ├── requirements.md
│   ├── architecture.md
│   ├── runbooks/
│   └── archive/
├── Sources/
│   ├── CRNDISBridge/
│   ├── SharedIPC/
│   ├── HelperDaemon/
│   ├── AndroidUSBMacApp/
│   └── RNDISBridgeCLI/
├── Tests/
│   ├── CRNDISBridgeTests/
│   ├── SharedIPCTests/
│   └── HelperDaemonTests/
├── Packaging/
└── experiments/
    └── phase0/
```

## 当前状态

- 已完成：需求确认（v1.0）、技术架构设计与两轮核验（v3.0）、项目目录骨架整理。
- 进行中：Phase 0 编码前最小可行性验证（见 `experiments/phase0/` 与 [docs/runbooks/phase0-verification.md](docs/runbooks/phase0-verification.md)）。
