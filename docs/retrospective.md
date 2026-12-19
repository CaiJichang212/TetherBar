# `Android-USB-Mac` 实施进度、排障与复盘沉淀

- **日期**：2026-12-20
- **目标平台**：MacBook Air M4（macOS 15.3 / Build 24D2059，`arm64`）+ OPPO Find X9 Pro（`PLG110` / ColorOS 15）
- **当前总体结论**：**核心链路与菜单栏应用已完成真机端到端跑通**——关闭 MacBook Wi-Fi（`en0`）后通过 USB 5G（`feth10`）+ Mac 端 **FlClash TUN**（`utun4` Fake-IP）可稳定访问外网（东京代理节点正常出站），`HelperDaemon` 已完成正式安装与自动接管，`swift build -c release` 零警告，`swift test` **26/26 全部通过**，静态链接 `/opt/homebrew/lib/libusb-1.0.a` 门禁通过。

---

## 一、任务执行进度总览

| 阶段 | 责任角色 / 方式 | 状态 | 关键交付与实测结果 |
| :--- | :--- | :---: | :--- |
| **Phase 0：编码前最小验证** | 前期实机探针 | ✅ 全部通过 | `exp1_feth_test`（160B `ioctl`）、`exp2_rndis_probe`（OPPO 双 PID 描述符 + 动态 `host_mac`）、`exp3_scprefs_test`（在 Step 4.2 联通后补齐闭环验收） |
| **Wave 1：工程骨架与冻结契约** | `foundation` | ✅ 完成 | `Package.swift`（Swift 6.1 / C17 / 静态 `libusb-1.0.a`）、冻结 `rndis_bridge.h`、`SharedIPC`（全量 `Codable & Sendable & Equatable`）、拆分 `HelperDaemonCore` + 薄 `HelperDaemon` 可测分层 |
| **Wave 2：4 路并发实现** | `crndis-bridge` / `helper-daemon` / `menubar-app` / `packaging` | ✅ 完成 | 零文件重叠并发交付 C17 数据面 + CLI、Swift 6.1 Actor 守护进程、SwiftUI `MenuBarExtra` 应用（含 `ANDROID_USB_MAC_PREVIEW_MODE` 隔离预览模式）及打包/安装/卸载脚本 |
| **Wave 3：零网络影响集成验收** | `verifier-code` / `verifier-ui` | ✅ 完成 | Release 构建通过、红线审计清零、`otool -L` 零动态 `libusb*.dylib`、`bundle-app.sh --output .build/stage` 签名通过、`peekaboo` 菜单栏探测正常 |
| **Wave 4 / Step 4.1：数据面 CLI** | 用户协助真机执行 | ✅ 通过 | `sudo .build/release/RNDISBridgeCLI --run` 成功创建 `feth10`/`feth11`、获取动态 `host_mac`、`dev_max_xfer=15800`、`max_pkts=10`，`Ctrl-C` 干净销毁无残留 |
| **Wave 4 / Step 4.2：DHCP + 关 Wi-Fi + FlClash 联调** | 用户协助真机执行 | ✅ 通过 | 修复 BPF `poll()` 与 `bh_hdrlen=18` 后，`feth10` 原生拿到 `10.57.62.189`、`PrimaryInterface=feth10`、DNS `223.5.5.5 / 119.29.29.29`、`dig @223.5.5.5 google.com +short` → `198.18.0.243`；**关闭 Wi-Fi 后** `curl https://www.google.com` 返回 `HTTP/2 200`，`ipinfo.io` 为东京代理出口 `43.133.177.230` |
| **Wave 4 / Step 4.3：正式安装与端到端联调** | 用户协助真机执行 | ⏳ 主流程通过 | `/Applications/AndroidUSBMac.app` 与 `com.androidusbmac.helper` 已安装运行，UI 实测已连接 `PLG110` / `feth10` / `10.57.62.181` / `pf 已开启`；**待重装最新构建**确认 `FlClash TUN` 实时识别与默认不显速率，并补测开关切换、拔插清理、合盖休眠/唤醒自愈 |
| **Wave 4 / Step 4.4：可选 ADB 增强与卸载回滚** | 待执行 | ⏳ 待验收 | 待实测 15s 手动关闭冷却期、ADB `rndis` 自动触发与回退、`sudo Packaging/uninstall-helper.sh` 完全回滚，以及直插高速 USB-C 口吞吐压测 |

---

## 二、分阶段并发开发流程复盘（`/swarm` + 安全护栏）

### 1. 架构与协作编排
- **Wave 1（串行冻结契约）**：先由单一 `foundation` 成员落地 `Package.swift`、`Sources/CRNDISBridge/include/rndis_bridge.h` 和 `Sources/SharedIPC/`，并将 `HelperDaemon` 拆分为 `HelperDaemonCore`（库目标，供 `HelperDaemonTests` 直接单测）+ `HelperDaemon`（仅含 `@main` 入口的薄可执行目标），同时放好最小可编译桩代码。
- **Wave 2（4 路零重叠并发）**：按目录严格切分所有权，同时启动：
  - `crndis-bridge`：`Sources/CRNDISBridge/*.c`、`Sources/RNDISBridgeCLI/`、`Tests/CRNDISBridgeTests/`
  - `helper-daemon`：`Sources/HelperDaemonCore/`、`Sources/HelperDaemon/`、`Tests/HelperDaemonTests/`
  - `menubar-app`：`Sources/AndroidUSBMacApp/`（16 个文件，遵循一文件一主类型）
  - `packaging`：`Packaging/*`
- **Wave 3（2 路并行安全验收）**：`verifier-code` 负责全量编译、单测、静态链接与红线审计；`verifier-ui` 使用 `bundle-app.sh --output .build/stage` 暂存打包，并在 `ANDROID_USB_MAC_PREVIEW_MODE=connected` 隔离模式下做 UI 检查（不触碰 `/Applications`、不连接真实 socket、不改网络）。
- **Wave 4（用户协助真机联调）**：遵循“当前正在使用本机热点 Wi-Fi 上网”的安全护栏——Waves 1–3 全程零 `sudo`、零 `launchctl`、零 `SCPreferences`、零 `pfctl`、零 `adb shell`；真实网络切换与特权安装均由用户分步执行并提供一键回滚命令。

### 2. macOS 开发技能与工具链利用
- **`swift-concurrency` 技能**：约束 Swift 6.1 严格并发模式，使用自定义 `DispatchQueueExecutor` 隔离 C 回调并避免随意使用 `@unchecked Sendable`；在修复阶段也快速识别了 `actor` 内阻塞 `poll()` 和 `nonisolated deinit` 访问非 `Sendable` 字段的问题。
- **`swiftui-pro` 技能**：指导一文件一主类型拆分、`@MainActor @Observable`（无 `@AppStorage`）、`foregroundStyle()`、无障碍按钮标签、`.formStyle(.grouped)` 与 `openSettings` 聚焦激活。
- **`otool -L` / `plutil -lint` / `bash -n`**：作为 CI 级静态门禁固化在 `Packaging/bundle-app.sh` 与 `install-helper.sh` 中，保证 root Helper 绝不动态链接用户可写的 `libusb*.dylib`。
- **`peekaboo` UI 检查**：验证了菜单栏 `Item-0` 存在与点击；同时发现当用户处于自动隐藏菜单栏的全屏 Space 时，不宜强制切屏抢夺焦点。

---

## 三、异常处理与错误解决全记录

本轮真机联调共定位并解决了 **6 个真实工程缺陷**（其中 3 个为 macOS/XNU 底层特有行为），并完成 1 项体验默认值调整：

### 问题 1：Darwin `/dev/bpf*` 上 `poll()` 返回 `POLLNVAL`，导致收发包恒为 0
- **现象**：Step 4.2 首次运行 `RNDISBridgeCLI --run` + `exp3_scprefs_test add feth10` 后，`feth10` 为 `status: active`，但仅拿到 `169.254.90.216`（Auto-IP），CLI 统计持续 `rx=0 B/s (0 pkts) tx=0 B/s (0 pkts)`。
- **诊断**：检查 `Sources/CRNDISBridge/bridge_engine.c` 发现线程 2 直接调用 `poll(pfds, 2, -1)` 监听 `b->bpf_fd`。macOS/XNU 对 `/dev/bpf*` 字符设备的 `poll()` 存在历史兼容缺陷，会返回 `POLLNVAL` 而非 `POLLIN`，导致 `read(bpf_fd)` 从未执行。
- **修复**：
  - [bridge_engine.c](../Sources/CRNDISBridge/bridge_engine.c)：`bpf_thread_main` 改为原生 **`kqueue()`**（通过 `EV_RECEIPT` 校验注册结果），若失败自动回退 **`select()`**；同时新增按 `RNDIS_BRIDGE_DEBUG=1` 开启的 opt-in 调试日志，并在 [main.swift](../Sources/RNDISBridgeCLI/main.swift) 增加 `--debug` 参数和 `[Ns]` 计时前缀。
  - [feth_bpf.c](../Sources/CRNDISBridge/feth_bpf.c)：将 `BIOCIMMEDIATE = 1` 调整至 `BIOCSETIF` 之后设置，确保立即唤醒在已绑定接口上生效。
- **结果**：重测日志确认 `backend=kqueue` 成功捕获并读出首个 `360` 字节 DHCP 包。

### 问题 2：XNU `DLT_EN10MB` 的 `bh_hdrlen == 18 < sizeof(struct bpf_hdr) == 20`，静默丢弃全部以太网帧
- **现象**：切换到 `kqueue` 后，`feth10` 仍停留在 `169.254.236.23`，无 DHCP 租约。
- **诊断**：在本机 macOS 15.3 SDK 实测验证：
  - `sizeof(struct bpf_hdr)` = **`20`**（结构体尾部含 2 字节填充）
  - `offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(bh.bh_hdrlen)` = **`18`**
  - 对 `DLT_EN10MB`（14B 以太网头），XNU 实际写入 `bh.bh_hdrlen = BPF_WORDALIGN(14 + 18) - 14 = 18`
  - 原 `rndis_parse_bpf_chunk` 检查 `if (bh.bh_hdrlen < sizeof(struct bpf_hdr)) break;`，判定 `18 < 20`，丢弃了 100% 的真实 BPF 帧。
- **修复**：
  - [feth_bpf.c](../Sources/CRNDISBridge/feth_bpf.c)：定义 `RNDIS_BPF_HDR_MIN_SIZE`（`18`），替换三处 `sizeof(struct bpf_hdr)` 校验，并用 `memset` + `memcpy(..., RNDIS_BPF_HDR_MIN_SIZE)` 避免越界读取 2 字节。
  - [CRNDISBridgeTests.swift](../Tests/CRNDISBridgeTests/CRNDISBridgeTests.swift)：新增 `parseBPFChunkRealXNUHeaderLen` 回归单测。
- **结果**：重测立即看到 `BPF read #1: 360 bytes, 1 frame(s)` → `TX #1: status=0 actual=386` → `RX #1: status=0 actual=396`，`feth10` 成功拿到 `10.57.62.189`，关 Wi-Fi 访问 Google 返回 `HTTP/2 200`。

### 问题 3：OPPO 冷启动 DHCP 耗时约 9–10s，原 8s 超时偏紧且未过滤 `169.254.*`
- **现象**：Step 4.2 实测中，从首包 DHCP DISCOVER（`[11s]`）到收到 OPPO 回包（`[20s]`）耗时约 **9–10 秒**，高于原设计文档估算的 `6s–8s`；同时 `readDHCPState` 未过滤链路本地地址 `169.254.x.x`。
- **修复**：
  - [NetworkConfigManager.swift](../Sources/HelperDaemonCore/NetworkConfigManager.swift)：`defaultDHCPTimeoutSeconds` 从 `8.0s` 放宽至 **`15.0s`**（拿到 IP 仍每 250ms 立即返回）；`readDHCPState` 忽略 `169.254.` 前缀；`waitForDHCP` 将 `nudgeServiceDHCP` 推迟至 `min(timeout * 0.7, 10.0)` 后触发，避免中途打断正常握手。

### 问题 4：`HelperDaemon` 局部 `HelperCoordinator` 被 ARC 提前释放，导致循环崩溃
- **现象**：Step 4.3 安装 `com.androidusbmac.helper` 后，手机已开共享但菜单栏始终显示「未连接」，`/var/log/com.androidusbmac.helper.err.log` 不断打印 `Incorrect actor executor assumption`。
- **诊断**：查看 `/Library/Logs/DiagnosticReports/com.androidusbmac.helper-*.ips` 崩溃栈：
  `dynamicStoreChangedCallback (HelperCoordinator.swift:783)` → `Actor.assumeIsolated` → `swift_task_checkIsolated` → `swift_getObjectType` → `SIGSEGV / SIGTRAP`。
  原因是 [HelperDaemonMain.swift](../Sources/HelperDaemon/HelperDaemonMain.swift) 中 `let coordinator = HelperCoordinator(...)` 为 `main()` 局部变量，仅被 `Task { await coordinator.start() }` 临时持有；`start()` 返回后 ARC 立刻释放了它，而 `SCDynamicStore` 与 `CRNDISBridge` 仍持有 `Unmanaged.passUnretained(self)`，触发 Use-After-Free 与 `launchd` 每 10 秒重启循环。
- **修复**：
  - [HelperDaemonMain.swift](../Sources/HelperDaemon/HelperDaemonMain.swift)：通过模块级 `gRetainedRuntime` + `withExtendedLifetime((executor, coordinator)) { dispatchMain() }` 强持有守护进程核心对象全生命周期，并在启动时设置 `signal(SIGPIPE, SIG_IGN)`。
  - [HelperIPCServer.swift](../Sources/HelperDaemonCore/HelperIPCServer.swift)：对每个通过鉴权的客户端 socket 设置 `SO_NOSIGPIPE = 1`。
  - [HelperCoordinator.swift](../Sources/HelperDaemonCore/HelperCoordinator.swift)：在关键状态转换处输出 `[helper]` 日志到 `stderr`；并移除了引发 Swift 6.1 编译错误的 `nonisolated deinit` 访问非 `Sendable` 字段 `dynamicStore` 的写法。
- **结果**：重装后守护进程稳定运行，菜单栏立即显示已连接 `PLG110` / `feth10` / `10.57.62.181` / `pf 已开启`。

### 问题 5：`HelperIPCClient` Actor 内同步阻塞 `poll()` 导致 `send()` 死锁隐患
- **现象**：代码审计发现 `Sources/AndroidUSBMacApp/HelperIPCClient.swift` 的 `readUntilDisconnected` 在 `actor` 隔离方法内同步循环调用 `Darwin.poll(&pfd, 1, 250)`，会长期霸占 Actor 执行器，导致 UI 发送开关/诊断/重置命令时阻塞。
- **修复**：
  - [HelperIPCClient.swift](../Sources/AndroidUSBMacApp/HelperIPCClient.swift)：将阻塞的 `poll` + `read` 循环提取为 `nonisolated static readUntilDisconnectedOffActor(...)`，运行在 `DispatchQueue.global(qos: .utility)` 上，通过 `withCheckedContinuation` 和线程安全 `StopFlag` 协作退出，确保 `send()` 永远即时执行。

### 问题 6：XNU `NET_RT_DUMP2` 压缩 `RTA_NETMASK` 导致 `FlClash TUN` 误判「未开启」
- **现象**：FlClash 仪表盘明确开启「虚拟网卡」并正常代理流量，但 `AndroidUSBMacApp` 下拉面板显示 `FlClash TUN: ● 未开启`。
- **诊断**：在本机直接 dump `sysctl(NET_RT_DUMP2)` 的 `utun4` 路由原始字节：
  ```text
  bit=0 (RTA_DST)     sa_len=16 sa_fam=2   bytes=[16, 2, 0, 0, 1, 0, 0, 0, ...]
  bit=2 (RTA_NETMASK) sa_len=5  sa_fam=255 bytes=[5, 255, 255, 255, 255]
  ```
  XNU 对 `RTA_NETMASK` 会裁剪尾部零字节（`sa_len` 为 `5..8`）并将 `sa_family` 置为 `255` 或 `0`（而非 `AF_INET = 2`）。原代码要求 `saOffset + MemoryLayout<sockaddr>.size <= msgEnd` 且 `sa_family == AF_INET`，把所有真实掩码全部跳过，导致 `isFlClashTUNActive()` 恒返回 `false`。
- **修复**：
  - [ConnectivityProbe.swift](../Sources/HelperDaemonCore/ConnectivityProbe.swift)：新增纯函数 `decodeBSDNetmask(from:)`，按 `sa_len` 解码压缩掩码而不依赖 `sa_family == AF_INET`，并修复 `RTA_*` 循环边界检查。
  - [HelperCoordinator.swift](../Sources/HelperDaemonCore/HelperCoordinator.swift)：在 `pollStatsOnce()`（每秒）和 `handleDynamicStoreChanged()` 中同步检测 `primaryInterface` / `flClashTUNActive` 变化并广播给 UI。
  - [HelperDaemonTests.swift](../Tests/HelperDaemonTests/HelperDaemonTests.swift)：新增 `decodeCompressedXNUnetmask` 回归单测。

### 附加调整与环境记录
- **默认配置调整**：按用户要求将 [AppConfig.swift](../Sources/SharedIPC/AppConfig.swift) 中 `showSpeedInMenuBar` 默认值改为 `false`（并在 [SharedIPCTests.swift](../Tests/SharedIPCTests/SharedIPCTests.swift) 增加断言）。
- **SwiftPM 沙箱限制**：当前环境沙箱阻止写入 `/var/folders/.../C/clang/ModuleCache`，因此 `swift build` / `swift test` / `Packaging/bundle-app.sh` 需要在非沙箱下执行。
- **全屏 Space 抓图限制**：`peekaboo` 在菜单栏自动隐藏的全屏 Space 下无法直接抓取弹出窗口，未强制切屏以保护用户当前操作现场。

---

## 四、可复用的工程经验与教训沉淀

### 1. macOS / XNU 底层网络与并发开发 Checklist
1. **不要在 macOS `/dev/bpf*` 上使用 `poll()`**：统一使用 `kqueue()`（带 `EV_RECEIPT` 检查）并准备 `select()` 回退；`BIOCIMMEDIATE = 1` 建议在 `BIOCSETIF` 之后设置。
2. **解析 `bpf_hdr` 永远不要用 `sizeof(struct bpf_hdr)` 做下界校验**：XNU `DLT_EN10MB` 的 `bh_hdrlen` 为 `18`，小于因尾部对齐填充产生的 `sizeof(struct bpf_hdr) == 20`。应使用 `offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(bh.bh_hdrlen)`。
3. **解析 `sysctl(NET_RT_DUMP2)` 的 `RTA_NETMASK` 必须按 `sa_len` 兼容压缩格式**：`sa_len` 可能只有 `5..8`，`sa_family` 常为 `255` 或 `0`，绝不能假设 `AF_INET` 和 `16` 字节长度。
4. **`Unmanaged.passUnretained(self)` + `dispatchMain()` 必须显式保活宿主对象**：Swift `main()` 中仅被异步 `Task` 捕获的局部变量会在 `start()` 返回后被 ARC 释放，导致 C 回调直接 UAF 崩溃（症状常表现为 `Incorrect actor executor assumption` 或 `swift_getObjectType` `SIGSEGV`）。
5. **绝不在 Swift `actor` 隔离方法内跑阻塞 `poll()`/`read()` 循环**：阻塞 I/O 应下沉到 `nonisolated` 后台线程/`DispatchQueue` + 协作取消标记，避免饿死同一 Actor 上的命令发送。
6. **DHCP 等待阈值需留足真机冷启动余量并过滤 `169.254.*`**：OPPO 真机冷启动 DHCP 实测约 9–10s；过滤 Link-Local Auto-IP 可避免误报已连接。

### 2. 多 Agent 并发开发（`/swarm`）最佳实践
- **先冻结契约，再并发开工**：Wave 1 锁定 `Package.swift`、C ABI 头文件、IPC 模型与可测库分层后，Wave 2 四路开发实现零合并冲突、一次编译通过。
- **文件所有权严格互斥**：每名并发作者仅编辑明确划定的目录，由独立 Verifier 做全量构建、红线审计与打包检查，大幅降低互相踩踏风险。
- **对用户活跃环境保持显式安全护栏**：当目标机正在使用同一网络进行开发时，所有会修改路由、`SCPreferences`、`pf` 或 `launchd` 的步骤必须推迟到最后，并始终配对给出「验证命令 + 一键回滚命令」。
- **单测必须覆盖真实内核字节布局**：本次 BPF `bh_hdrlen = 18` 与 `RTA_NETMASK` `sa_len = 5, sa_fam = 255` 两个 Bug 均在“理想化 mock 单测”下全绿，却在真实 XNU 内核数据下 100% 触发——**每修复一个内核 ABI 坑，就把真实抓到的原始字节固化进回归单测**。

### 3. 高效真机排障方法论
- 守护进程静默异常时，**第一时间检查 `/Library/Logs/DiagnosticReports/*.ips` 与 `stderr` 日志**，比盲猜代码路径快一个数量级。
- 涉及内核二进制结构（BPF、路由表）出现“静默为 0 / 恒 false”时，**直接写 10 行小脚本 dump 原始字节与结构体长度**，立刻真相大白。
- 为底层 C 数据面预留**零热路径开销的 opt-in `--debug` 开关**（按环境变量触发，仅打印前 N 包与错误），在 Step 4.2 排查中直接节省数轮试错。

---

## 五、后续收尾建议清单

- [ ] **重装最新构建**：执行 `Packaging/bundle-app.sh` → `sudo Packaging/install-helper.sh` → 重启 `AndroidUSBMac.app`，确认 `FlClash TUN` 显示已开启、菜单栏默认不显示速率。
- [ ] **完成 Step 4.3 剩余验收**：菜单栏开启/暂停开关切换与回滚、拔插数据线自动清理重连、合盖休眠/唤醒自愈（无 30s 卡顿）。
- [ ] **完成 Step 4.4 验收**：15s 手动关闭共享冷却期、ADB `rndis` 自动触发与回退、`sudo Packaging/uninstall-helper.sh` 完全回滚。
- [ ] **性能复核**：避开 Full-Speed Hub，直插 MacBook USB-C 口确认高速链路与吞吐表现。
- [ ] **仓库整理**：确认临时目录 `log/` 是否需要清理或加入 `.gitignore`，按阶段整理提交当前改动。
