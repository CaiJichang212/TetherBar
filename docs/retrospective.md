# `Android-USB-Mac` 工程复盘、排障与开源通用化经验沉淀

本文档系统记录项目从底层打通到开源通用化发布的完整演进过程，覆盖两个核心里程碑：
1. **Phase 0–1 底层联调**：macOS 15 / XNU 环境下定位并解决的 **6 个核心内核与并发缺陷**；
2. **v1.0 开源通用化与 TUN 指标重构**：四阶段并行协作流程、audit 与独立验证中拦截解决的 **7 类工程/安全/兼容性问题**，以及可复用的工程、开源与协作 Checklist。

---

## 一、当前项目执行进度与协作流程复盘

### 1. 总体进度总览

| 阶段 | 核心内容 | 状态 | 关键提交 / 标签 |
| :--- | :--- | :---: | :--- |
| **Phase 0–1（底层验证与主链路）** | `feth`/`BPF` 数据面、`libusb-1.0.a` 静态链接、root `HelperDaemon`、SwiftUI 菜单栏 App 与真机 XNU 排障 | ✅ 已完成 | 基础提交至 `1897c57` |
| **v1.0 开源通用化与 TUN 重构** | 移除 `FlClash` / OPPO / 中国区硬编码、新增通用 `TUNInterfaceInfo` 动态归属识别、防扩展坞与 iPhone 误劫持、安全与跨架构加固、全仓隐私脱敏与开源基础文件 | ✅ 已完成 | `d420be7` → `1eb4eaa` → `94f499d` → `8cb7f83` → `ad471e7` → `416cb93` → `d74a5d4` → `278c242` |
| **v1.0 – v1.0.2 发布完善** | 双语用户/开发 README、运行截图、应用图标迭代、DMG 打包脚本与版本递增 | ✅ 已完成 | 标签 `v1.0` / `v1.0.1` / `v1.0.2`（当前 `HEAD`: `9d066f4`） |

**验证门禁结果（v1.0 开源重构合入前独立验证）：**
- **编译**：`swift build` 与 `swift build -c release` 全量目标 **0 errors, 0 warnings**（C17 + Swift 6.1 严格并发）。
- **单测**：`swift test` **30/30 通过**（覆盖 6 个测试套件：`CRNDISBridgeTests`、`SharedIPCTests`、`ConnectivityProbe Classifier Tests`、`Network Config Helper Tests`、`StateStore Persistence Tests`、`Cooldown & State Machine Tests`）。
- **静态链接红线**：`otool -L .build/release/{HelperDaemon,AndroidUSBMacApp,RNDISBridgeCLI}` 确认 **仅依赖 `/usr/lib/*` 与 `/System/Library/*`**（静态链接 `libusb-1.0.a`）。
- **打包与脚本校验**：`bash -n Packaging/*.sh` 与 `plutil -lint Packaging/*.plist`（及 `plutil -extract pfToken raw` JSON 提取验证）全部通过。
- **隐私扫描**：全仓活跃文档、源码、打包脚本、实验代码与测试完成 PII 扫描（0 个人路径、真实设备序列号、公网 IPv6 前缀、代理出口 IP 或硬件 MAC 残留）。

### 2. 四阶段端到端执行流程

1. **阶段 1 — 三路并行只读审计**：按模块边界拆分为「`SharedIPC` + `AndroidUSBMacApp`」「`CRNDISBridge` + `HelperDaemonCore` + `Tests`」「`Package.swift` + `Packaging` + `docs` + 隐私卫生」三组只读审计，先一次性摸清所有硬编码、兼容性、安全与隐私债，避免零散修补导致同一批核心文件反复返工。
2. **阶段 2 — 决策对齐与契约锁定**：就高影响产品权衡与用户达成一致（一次全量修复范围、全球/中国/DHCP/自定义 DNS 预设与区域默认策略、无 TUN 时展示中性「`无（直连）`」、补齐 MIT `LICENSE`/`SECURITY.md`/CI），并先冻结 `SharedIPC` 公共契约（`TUNInterfaceInfo`、`activeTUNInterfaces`、`DNSPolicy`、`IPCConstants`）。
3. **阶段 3 — 无重叠文件所有权并行改造**：先落地 `SharedIPC` 契约，再并行推进 App UI、C 数据面/Daemon 与构建打包/文档，实现零文件冲突与最小协调开销。
4. **阶段 4 — 独立只读验证者闭环**：引入只读验证者审查全部 `git diff`、执行编译/测试/静态链接/脚本/隐私门禁；发现缺陷后**不越权直接修改**，而是携带精确 `file:line` 回推对应模块作者修复并二次复验通过。

---

## 二、底层内核与并发故障定位与修复（Phase 0–1）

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

## 三、开源通用化过程中的异常处理与错误解决（v1.0 重构）

### 问题 7：硬编码 `FlClash TUN` 布尔状态导致漏检默认路由 VPN 且误标其他客户端
- **现象**：菜单栏与协议模型写死 `flClashTUNActive: Bool` 与 `"FlClash TUN • 在线 (utun)"`；使用 WireGuard / 企业 VPN 等 `0.0.0.0/0` 默认路由时会漏检，使用其他分流代理（Clash Verge、Surge、sing-box、Tailscale 等）会被误标为 `FlClash`；直连用户看到「未开启」易误解为功能异常。
- **解决**：
  - [ConnectionModels.swift](../Sources/SharedIPC/ConnectionModels.swift)：移除 `flClashTUNActive`，新增 `TUNInterfaceInfo`（含 `interfaceName`、`ownerName`、`ipv4Address`）及 `activeTUNInterfaces: [TUNInterfaceInfo]`。
  - [tun_owner.c](../Sources/CRNDISBridge/tun_owner.c) & [ConnectivityProbe.swift](../Sources/HelperDaemonCore/ConnectivityProbe.swift)：同时检测分流路由、`0.0.0.0/0` 默认路由与 `PrimaryInterface` 为 `utun*` 的接口；通过 `SCDynamicStore`（NetworkExtension VPN `UserDefinedName`）+ `libproc`（`SOCKINFO_KERN_CTL` + `com.apple.net.utun_control` + `kcsi_unit == unit + 1` → `.app` / 进程名）两层动态反查归属，并加 10s TTL 缓存避免 1s 轮询反复扫描进程。
  - [MenuBarDetailsCardView.swift](../Sources/AndroidUSBMacApp/MenuBarDetailsCardView.swift)：标题改为通用 **`VPN / 代理 TUN`**，支持多接口 `+N` 与 `.help(...)` 详情提示，无活跃 TUN 时显示中性 **`无（直连）`**。

### 问题 8：CDC-NCM/ECM 误劫持 USB-C 扩展坞与有线网卡，以及验证拦截的 iPhone PTP 绕过缺陷
- **现象与二次缺陷**：
  - 早期 `rndis_scan_candidates()` 匹配全部 CDC-NCM / CDC-ECM 设备，无过滤规则时会把用户插上的 USB-C 扩展坞、有线网卡或 iPhone/iPad 自动接管，强行提权到 `ServiceOrder[0]`、覆写 DNS 并关闭 IPv6。
  - 首轮修复按“存在 Android 伴随接口（ADB `0xFF/0x42/0x01` 或 MTP/PTP `0x06/0x01/0x01`）则豁免排除”处理后，**独立验证环节发现 Apple iPhone/iPad（`VID 0x05AC`）同样暴露 PTP (`06/01/01`) 接口**，会导致 Apple 设备绕过排除逻辑。
- **解决**：
  - [usb_async.c](../Sources/CRNDISBridge/usb_async.c)：在 `rndis_usb_should_exclude_ncm_ecm()` 中将 `vid == 0x05AC` 置于 `has_android_companion` 判断之前**无条件排除**；对常见有线网卡/雷电扩展坞芯片 VID 执行 CDC-NCM/ECM 排除（仅在具备 Android 伴随接口时放行）；RNDIS 维持零白名单全厂商兼容。
  - [CRNDISBridgeTests.swift](../Tests/CRNDISBridgeTests/CRNDISBridgeTests.swift)：固化 `rndis_usb_should_exclude_ncm_ecm(0x05AC, 1) == 1` 回归单测。

### 问题 9：ADB 自动开启链路因未上报 ADB-only 候选设备而成为死代码
- **现象**：部分 Android 手机插入时默认未开启 USB 网络共享，`inspect_device()` 在未发现 RNDIS/NCM 接口时直接返回 `0`，忽略了 ADB 接口（`0xFF/0x42/0x01`），导致 `HelperCoordinator` 中的 `.adbTriggering` / `.waitingUserToggle` 分支对普通 Android 设备不可达。
- **解决**：在 [usb_async.c](../Sources/CRNDISBridge/usb_async.c) 扫描阶段识别并上报 ADB-only 候选（`ctrl_interface = -1, is_native_ncm_ecm = 0`），并在 `rndis_usb_open_and_claim()` 与 [main.swift](../Sources/RNDISBridgeCLI/main.swift) 的 `--run` 中增加守卫，避免尝试对无数据接口的候选设备执行打开/声明，打通通用 Android 自动触发与手动引导路径。

### 问题 10：单一地区与特定硬件假设（中国区 DNS/探针、`en0`、厂商偏置、无条件禁 IPv6）
- **现象**：默认写死中国区 DNS（`223.5.5.5, 119.29.29.29`）与国内探针 URL；假设内置 Wi-Fi 恒为 `en0`（在 Mac mini / Mac Studio / 外接网卡场景不成立）；代码与文案写死特定厂商 VID / 品牌名 / 5G；且在未开启 PF 防护且无 TUN 时仍强制设置 USB 服务 `IPv6 = Off`。
- **解决**：
  - [AppConfig.swift](../Sources/SharedIPC/AppConfig.swift)：`DNSPolicy` 拆分为 `.publicGlobal`、`.publicChina`、`.dhcp`、`.custom`，提供 `localeDefault()` 并兼容解码旧版 `"publicDefault"` JSON。
  - [ConnectivityProbe.swift](../Sources/HelperDaemonCore/ConnectivityProbe.swift)：直连探针改为全球优先 + 中国兜底；HTTP 协议栈探针改为全球与中国均可达的 `http://captive.apple.com/hotspot-detect.html`（兜底 `cp.cloudflare.com` / `www.gstatic.com`）；移除 TUN 绑定海外参考逻辑，用通用活跃物理网卡探测替代硬编码 `en0`。
  - [USBDeviceMonitor.swift](../Sources/HelperDaemonCore/USBDeviceMonitor.swift) & [HelperCoordinator.swift](../Sources/HelperDaemonCore/HelperCoordinator.swift) & [NetworkConfigManager.swift](../Sources/HelperDaemonCore/NetworkConfigManager.swift)：移除厂商 VID 偏置与品牌/5G 写死文案；将 `IPv6 = Off` 门控在 `config.enablePFIPv6Protection || !activeTUNs.isEmpty` 条件下。

### 问题 11：跨架构构建、无 Xcode CLT 卸载与系统接口演进脆弱性
- **现象**：`Package.swift` 写死 `/opt/homebrew`（Intel Mac 使用 `/usr/local`）；`uninstall-helper.sh` 依赖 `/usr/bin/python3`（未装 Xcode CLT 的 MacBook 会弹窗报错）；`location_id` 4-bit 打包在大端口 xHCI Hub（端口 ≥ 16）下会被截断；`net.link.fake.*` sysctl 任一项 `ENOENT` 即整体失败；`SIOCSDRVSPEC` 仅对 `-EINVAL` 回退 `ifconfig`。
- **解决**：
  - [Package.swift](../Package.swift)：动态探测 `LIBUSB_PREFIX` / `HOMEBREW_PREFIX` / `/opt/homebrew` / `/usr/local` / `/opt/local`，保持强制静态链接 `libusb-1.0.a`。
  - [uninstall-helper.sh](../Packaging/uninstall-helper.sh)：改用系统内置 `/usr/bin/plutil -extract pfToken raw` 解析 JSON（零 CLT 依赖）并清理helper日志；[install-helper.sh](../Packaging/install-helper.sh) 与 [bundle-app.sh](../Packaging/bundle-app.sh) 支持 `--arch`、`--helper`、`--version`、公证参数与严格系统 dylib 白名单校验。
  - [USBDeviceMonitor.swift](../Sources/HelperDaemonCore/USBDeviceMonitor.swift)：当 `locationID` 匹配失败时增加 IOKit 祖先 `(idVendor, idProduct, USB Serial Number)` 回退匹配，并将 CDC-NCM 等待超时从 `2.0s` 放宽至 `5.0s`。
  - [feth_bpf.c](../Sources/CRNDISBridge/feth_bpf.c)：新增 `present_mask` 按项容忍 `ENOENT`，并将 `/sbin/ifconfig peer` 回退放宽至除 `-EPERM`/`-EACCES` 外的所有 `SIOCSDRVSPEC` 错误。

### 问题 12：特权进程安全边界、隐私泄露与文档-代码漂移
- **现象**：非 `launchd` 回退路径在所有构建模式下都可能以 root 在全局可写的 `/tmp` 创建 socket；`/var/db/android-usb-mac/state.json` 未显式限制权限；`peer_auth.c` 硬编码 `gid == 80`；诊断日志直接导出完整 USB 序列号；仓库文档/实验/测试残留本机绝对路径、真实设备序列号、公网 IPv6 前缀、代理出口 IP 与硬件 MAC 地址；此外**独立验证还捕获了 `SECURITY.md` 与 `README.md` 误写未使用宏 `LOCAL_PEERPID` 的文档漂移问题**。
- **解决**：
  - [HelperIPCServer.swift](../Sources/HelperDaemonCore/HelperIPCServer.swift)：将 `/tmp` dev socket 回退严格限定在 `#if DEBUG`。
  - [StateStore.swift](../Sources/HelperDaemonCore/StateStore.swift)：显式强制状态目录 `0700` 与 `state.json` `0600`。
  - [peer_auth.c](../Sources/CRNDISBridge/peer_auth.c)：改用线程安全 `getgrnam_r("admin", ...)` 解析组 ID（仅在返回 `NULL` 时回退 `80`）。
  - [AppViewModel.swift](../Sources/AndroidUSBMacApp/AppViewModel.swift)：诊断导出默认掩码脱敏 `usbSerial`（仅保留后 4 位）。
  - 完成全仓文档、实验脚本与测试数据 PII 脱敏，补齐 [LICENSE](../LICENSE)（MIT）、[SECURITY.md](../SECURITY.md) 与 [ci.yml](../.github/workflows/ci.yml)，并修正 `SECURITY.md` / `README.md` 中关于 `SOL_LOCAL` + `LOCAL_PEERCRED` 的准确描述。

### 问题 13：桌面端交互与环境适配缺陷
- **现象**：`SettingsWindowHelper` 匹配窗口标题漏判 `"Settings"` 且 `&&`/`||` 运算符优先级有误；`ADBTriggerController` 未检索 Android Studio SDK 与 MacPorts `adb` 路径，fallback 可能误选模拟器 `emulator-*`；开机启动报错文案泄露内部脚本名。
- **解决**：
  - [SettingsWindowHelper.swift](../Sources/AndroidUSBMacApp/SettingsWindowHelper.swift)：优先通过 SwiftUI 设置窗口标识符判定，并修复条件括号与中英文标题兜底。
  - [ADBTriggerController.swift](../Sources/AndroidUSBMacApp/ADBTriggerController.swift) & [AppViewModel.swift](../Sources/AndroidUSBMacApp/AppViewModel.swift)：补全 `~/Library/Android/sdk/platform-tools/adb` 与 `/opt/local/bin/adb` 路径及波浪号展开，fallback 过滤 `emulator-*`，并将开机启动提示改为面向普通用户的引导文案。

---

## 四、可复用的工程、开源与协作经验 Checklist

### 1. macOS / XNU 底层与网络开发 Checklist
1. **不要在 macOS `/dev/bpf*` 上使用 `poll()`**：统一使用 `kqueue()`（带 `EV_RECEIPT` 检查）并准备 `select()` 回退；`BIOCIMMEDIATE = 1` 应在 `BIOCSETIF` 之后设置。
2. **解析 `bpf_hdr` 不要用 `sizeof(struct bpf_hdr)` 做下界校验**：XNU `DLT_EN10MB` 的 `bh_hdrlen` 为 `18`，小于因尾部对齐填充产生的 `sizeof(struct bpf_hdr) == 20`。应使用 `offsetof(struct bpf_hdr, bh_hdrlen) + sizeof(bh.bh_hdrlen)`。
3. **解析 `sysctl(NET_RT_DUMP2)` 的 `RTA_NETMASK` 必须按 `sa_len` 兼容压缩格式**：`sa_len` 可能只有 `5..8`，`sa_family` 常为 `255` 或 `0`，不能假设 `AF_INET` 与 `16` 字节长度。
4. **`Unmanaged.passUnretained(self)` + `dispatchMain()` 必须显式保活宿主对象**：Swift `main()` 中仅被异步 `Task` 捕获的局部变量会在 `start()` 返回后被 ARC 释放，导致 C 回调直接 UAF 崩溃。
5. **绝不在 Swift `actor` 隔离方法内跑阻塞 `poll()`/`read()` 循环**：阻塞 I/O 应下沉到 `nonisolated` 后台线程/`DispatchQueue` + 协作取消标记。
6. **DHCP 等待阈值需留足冷启动余量并过滤 `169.254.*`**：过滤 Link-Local Auto-IP 可避免误报已连接。
7. **单测必须覆盖真实内核字节布局**：每修复一个内核 ABI 坑，就把真实抓到的原始字节固化进回归单测。
8. **root 进程 `libproc` 扫描必须配合 TTL 缓存**：通过 `PROC_PIDFDSOCKETINFO` 反查 `utun` 归属是高开销操作，应只在活跃接口集合变化或缓存 TTL（如 10s）过期时刷新，绝不在 1s 统计轮询里无缓存全量扫进程。
9. **基于 USB 接口类排除硬件时警惕跨生态共有接口**：如 PTP (`06/01/01`) 同时存在于 Android 与 Apple iPhone/iPad，对已知非目标生态应优先按 VID 硬排除，再检查伴随接口豁免。
10. **对私有 `sysctl` 与 `ioctl` 做好按项容错与降级**：记录每项 `sysctl` 存在掩码（容忍 `ENOENT`），并为私有 `ioctl` 保留除权限错误外的 CLI 回退路径，避免小版本 macOS 升级导致整体不可用。

### 2. 个人工具转开源发布 Checklist
1. **彻底消除单机 / 单厂商 / 单地区假设**：避免写死特定客户端名、厂商 VID、网卡名（`en0`）、单一地区 DNS/探针或个人路径；配置模型变更时保留旧字段向后兼容解码。
2. **构建与卸载脚本零 CLT、跨架构可移植**：动态解析 Homebrew/MacPorts/环境变量依赖前缀（兼容 `arm64` 与 `x86_64`）；卸载脚本避免依赖 `/usr/bin/python3`，优先使用 macOS 内置工具（如 `plutil`）。
3. **严守特权守护进程安全与开源合规**：禁止无条件在 `/tmp` 创建 root socket；状态文件显式限制 `0700`/`0600`；强制静态链接防 dylib 劫持并配合 CI `otool -L` 门禁；若静态链接 LGPL 库（如 `libusb-1.0.a`），须在 README 明确说明合规/重链接要求。
4. **发布前执行全仓 PII 扫描与文档一致性核对**：检查源码、测试 fixture、实验脚本与 docs 中的本机绝对路径、真实序列号、IP/MAC 与私人环境信息；核对安全文档与实际系统调用/宏定义保持一致。

### 3. 多模块并行协作与验证经验
1. **先全景只读审计，再一次性重构**：跨层重构前先分域盘点所有硬编码与隐私债，可显著减少核心文件二次返工。
2. **先冻结公共契约，再分片并行编码**：当 UI、Daemon、C 库与测试跨模块联动时，先把 `SharedIPC` 数据模型与常量定型，再按严格不重叠的文件所有权并行开发。
3. **独立只读验证者做“代码 + 门禁 + 文档”三检闭环**：验证者只报告精确位置而不越权改码，能高效拦截诸如“iPhone PTP 绕过排除”与“文档误写 `LOCAL_PEERPID`”这类作者容易忽略的盲区。
