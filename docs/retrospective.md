# `Android-USB-Mac` XNU / macOS 工程排障与经验沉淀

本文档记录项目在 macOS 15 真机联调过程中定位并解决的 **6 个核心底层工程缺陷**（其中 3 个为 macOS/XNU 独有内核 ABI 行为），供维护者与社区贡献者参考，避免重复踩坑。

---

## 一、核心故障定位与修复全记录

### 问题 1：Darwin `/dev/bpf*` 上 `poll()` 返回 `POLLNVAL`，导致收发包恒为 0
- **现象**：首次运行 `RNDISBridgeCLI --run` 并注册 `SCPreferences` 后，`feth` 为 `status: active`，但仅拿到 `169.254.x.x`（Auto-IP），CLI 统计持续 `rx=0 B/s (0 pkts) tx=0 B/s (0 pkts)`。
- **根因**：`Sources/CRNDISBridge/bridge_engine.c` 线程 2 直接调用 `poll(pfds, 2, -1)` 监听 `bpf_fd`。macOS/XNU 对 `/dev/bpf*` 字符设备的 `poll()` 存在历史行为差异，会返回 `POLLNVAL` 而非 `POLLIN`，导致 `read(bpf_fd)` 从未执行。
- **修复**：
  - [bridge_engine.c](../Sources/CRNDISBridge/bridge_engine.c)：`bpf_thread_main` 改为原生 **`kqueue()`**（通过 `EV_RECEIPT` 校验注册结果），失败时自动回退 **`select()`**；同时新增按 `RNDIS_BRIDGE_DEBUG=1` 开启的 opt-in 调试日志，并在 [main.swift](../Sources/RNDISBridgeCLI/main.swift) 增加 `--debug` 参数和计时前缀。
  - [feth_bpf.c](../Sources/CRNDISBridge/feth_bpf.c)：将 `BIOCIMMEDIATE = 1` 调整至 `BIOCSETIF` 之后设置，确保立即唤醒在已绑定接口上生效。

### 问题 2：XNU `DLT_EN10MB` 的 `bh_hdrlen == 18 < sizeof(struct bpf_hdr) == 20`，静默丢弃全部以太网帧
- **现象**：切换到 `kqueue` 后，`feth` 仍停留在 `169.254.x.x`，无法完成 DHCP 租约。
- **根因**：在 macOS 15 SDK 实测验证：
  - `sizeof(struct bpf_hdr)` = **`20`**（结构体尾部含 2 字节填充）；
  - `offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(bh.bh_hdrlen)` = **`18`**；
  - 对 `DLT_EN10MB`（14B 以太网头），XNU 实际写入 `bh.bh_hdrlen = BPF_WORDALIGN(14 + 18) - 14 = 18`；
  - 原 `rndis_parse_bpf_chunk` 检查 `if (bh.bh_hdrlen < sizeof(struct bpf_hdr)) break;`，判定 `18 < 20`，丢弃了 100% 的真实 BPF 帧。
- **修复**：
  - [feth_bpf.c](../Sources/CRNDISBridge/feth_bpf.c)：定义 `RNDIS_BPF_HDR_MIN_SIZE`（`18`），替换三处 `sizeof(struct bpf_hdr)` 校验，并用 `memset` + `memcpy(..., RNDIS_BPF_HDR_MIN_SIZE)` 避免越界读取 2 字节。
  - [CRNDISBridgeTests.swift](../Tests/CRNDISBridgeTests/CRNDISBridgeTests.swift)：新增 `parseBPFChunkRealXNUHeaderLen` 回归单测。

### 问题 3：部分 Android 设备冷启动 DHCP 耗时约 9–10s，8s 超时偏紧且需过滤 `169.254.*`
- **现象**：实机测试中，从首包 DHCP DISCOVER 到手机返回 ACK 耗时约 **9–10 秒**；同时 `readDHCPState` 未过滤链路本地地址 `169.254.x.x`。
- **修复**：
  - [NetworkConfigManager.swift](../Sources/HelperDaemonCore/NetworkConfigManager.swift)：`defaultDHCPTimeoutSeconds` 从 `8.0s` 放宽至 **`15.0s`**（拿到有效 IP 仍每 250ms 立即返回）；`readDHCPState` 忽略 `169.254.` 前缀；`waitForDHCP` 将 `nudgeServiceDHCP` 推迟至 `min(timeout * 0.7, 10.0)` 后触发，避免中途打断正常握手。

### 问题 4：`HelperDaemon` 局部 `HelperCoordinator` 被 ARC 提前释放，导致循环崩溃
- **现象**：安装 `com.androidusbmac.helper` 后，手机已开共享但菜单栏始终显示「未连接」，`/var/log/com.androidusbmac.helper.err.log` 持续打印 `Incorrect actor executor assumption`。
- **根因**：`/Library/Logs/DiagnosticReports/com.androidusbmac.helper-*.ips` 崩溃栈指向 `dynamicStoreChangedCallback` → `Actor.assumeIsolated` → `swift_task_checkIsolated` → `SIGSEGV / SIGTRAP`。原因在于 [HelperDaemonMain.swift](../Sources/HelperDaemon/HelperDaemonMain.swift) 中 `let coordinator = HelperCoordinator(...)` 为 `main()` 局部变量，仅被 `Task { await coordinator.start() }` 临时持有；`start()` 返回后 ARC 立即释放了它，而 `SCDynamicStore` 与 `CRNDISBridge` 仍持有 `Unmanaged.passUnretained(self)`，触发 Use-After-Free。
- **修复**：
  - [HelperDaemonMain.swift](../Sources/HelperDaemon/HelperDaemonMain.swift)：通过模块级 `gRetainedRuntime` + `withExtendedLifetime((executor, coordinator)) { dispatchMain() }` 强持有守护进程核心对象全生命周期，并在启动时设置 `signal(SIGPIPE, SIG_IGN)`。
  - [HelperIPCServer.swift](../Sources/HelperDaemonCore/HelperIPCServer.swift)：对每个通过鉴权的客户端 socket 设置 `SO_NOSIGPIPE = 1`。
  - [HelperCoordinator.swift](../Sources/HelperDaemonCore/HelperCoordinator.swift)：在关键状态转换处输出 `[helper]` 日志到 `stderr`，并移除 `nonisolated deinit` 对非 `Sendable` 字段的非法访问。

### 问题 5：`HelperIPCClient` Actor 内同步阻塞 `poll()` 导致 `send()` 死锁隐患
- **现象**：审计发现 `Sources/AndroidUSBMacApp/HelperIPCClient.swift` 的 `readUntilDisconnected` 在 `actor` 隔离方法内同步循环调用 `Darwin.poll(&pfd, 1, 250)`，会长期霸占 Actor 执行器，阻塞 UI 发送开关/诊断/重置命令。
- **修复**：
  - [HelperIPCClient.swift](../Sources/AndroidUSBMacApp/HelperIPCClient.swift)：将阻塞的 `poll` + `read` 循环提取为 `nonisolated static readUntilDisconnectedOffActor(...)`，运行在 `DispatchQueue.global(qos: .utility)` 上，通过 `withCheckedContinuation` 和线程安全 `StopFlag` 协作退出，确保 `send()` 永远即时执行。

### 问题 6：XNU `NET_RT_DUMP2` 压缩 `RTA_NETMASK` 导致活跃 TUN 接口被漏判
- **现象**：TUN 代理客户端正常在线且转发流量，但 `sysctl(NET_RT_DUMP2)` 路由扫描始终返回无活跃 TUN。
- **根因**：直接 dump `sysctl(NET_RT_DUMP2)` 的 `utun` 路由原始字节显示：
  ```text
  bit=0 (RTA_DST)     sa_len=16 sa_fam=2   bytes=[16, 2, 0, 0, 1, 0, 0, 0, ...]
  bit=2 (RTA_NETMASK) sa_len=5  sa_fam=255 bytes=[5, 255, 255, 255, 255]
  ```
  XNU 对 `RTA_NETMASK` 会裁剪尾部零字节（`sa_len` 为 `5..8`）并将 `sa_family` 置为 `255` 或 `0`（而非 `AF_INET = 2`）。要求 `sa_len >= 16` 或 `sa_family == AF_INET` 会跳过所有真实掩码。
- **修复**：
  - [ConnectivityProbe.swift](../Sources/HelperDaemonCore/ConnectivityProbe.swift)：新增纯函数 `decodeBSDNetmask(from:)` 按 `sa_len` 解码压缩掩码，同时兼容分流路由与 `0.0.0.0/0` 默认路由，并结合 `SCDynamicStore` 与 `libproc` (`SOCKINFO_KERN_CTL` / `com.apple.net.utun_control`) 动态识别活跃 `utun` 归属应用。
  - [HelperDaemonTests.swift](../Tests/HelperDaemonTests/HelperDaemonTests.swift)：固化真实内核压缩掩码回归单测。

---

## 二、可复用的 macOS / XNU 开发 Checklist

1. **不要在 macOS `/dev/bpf*` 上使用 `poll()`**：统一使用 `kqueue()`（带 `EV_RECEIPT` 检查）并准备 `select()` 回退；`BIOCIMMEDIATE = 1` 应在 `BIOCSETIF` 之后设置。
2. **解析 `bpf_hdr` 不要用 `sizeof(struct bpf_hdr)` 做下界校验**：XNU `DLT_EN10MB` 的 `bh_hdrlen` 为 `18`，小于因尾部对齐填充产生的 `sizeof(struct bpf_hdr) == 20`。应使用 `offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(bh.bh_hdrlen)`。
3. **解析 `sysctl(NET_RT_DUMP2)` 的 `RTA_NETMASK` 必须按 `sa_len` 兼容压缩格式**：`sa_len` 可能只有 `5..8`，`sa_family` 常为 `255` 或 `0`，不能假设 `AF_INET` 与 `16` 字节长度。
4. **`Unmanaged.passUnretained(self)` + `dispatchMain()` 必须显式保活宿主对象**：Swift `main()` 中仅被异步 `Task` 捕获的局部变量会在 `start()` 返回后被 ARC 释放，导致 C 回调直接 UAF 崩溃。
5. **绝不在 Swift `actor` 隔离方法内跑阻塞 `poll()`/`read()` 循环**：阻塞 I/O 应下沉到 `nonisolated` 后台线程/`DispatchQueue` + 协作取消标记。
6. **DHCP 等待阈值需留足冷启动余量并过滤 `169.254.*`**：过滤 Link-Local Auto-IP 可避免误报已连接。
7. **单测必须覆盖真实内核字节布局**：每修复一个内核 ABI 坑，就把真实抓到的原始字节固化进回归单测。
