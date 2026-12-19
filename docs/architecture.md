# `Android-USB-Mac` 技术架构设计文档

- **版本**：v1.0
- **日期**：2026-12-19
- **对应需求文档**：[requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md)（v1.0）
- **参考调研报告**：[Android-USB-Mac_调研报告.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/Android-USB-Mac_调研报告.md)
- **目标平台**：MacBook Air M4（macOS 15.3，`arm64`） + OPPO Find X9 Pro（ColorOS）

---

## 一、架构设计原则

1. **纯用户态、零内核入侵**：绝不依赖已被淘汰的 `.kext`、绝不关闭 SIP、不降低 Apple Silicon 启动安全策略，也不强依赖审批周期长且受限的 Apple `DriverKit` 商业 Entitlement。底层完全复用 `libusb-1.0` 异步 USB 通信与 macOS XNU 内核原生自带的虚拟以太网对（`feth` / `if_fake`）+ `BPF`。
2. **L2 标准以太网优先于 L3 `utun`**：`Android-USB-Mac` 向上呈现为标准 macOS 有线以太网服务，而不是再创建一个 VPN `utun` 接口。这样可以与 Mac 端 **FlClash（TUN 虚拟网卡模式）** 彻底解耦，避免双 `utun` 抢占默认路由或互相劫持 DNS。
3. **最小权限与进程隔离**：UI 交互与可选的 `adb` 触发逻辑运行在普通登录用户态（复用用户个人 `~/.android/adbkey` 授权密钥）；仅 USB 接口声明、`feth`/`BPF` 帧桥接与 `SystemConfiguration` 持久化网络配置运行在 root `launchd` 特权守护进程中。
4. **对原 Wi-Fi 及实验网卡零触碰**：绝不关闭、重置或修改 `en0`（内置 Wi-Fi）及任何外接无线/有线网卡的硬件状态或配置。仅通过将 USB 虚拟网卡置于 `SystemConfiguration` 的 `ServiceOrder[0]`（最高服务优先级）及只读告警机制确保主出口不被实验 AP 劫持。
5. **原子化生命周期与崩溃可自愈**：持久化维护运行态快照，支持拔线逆序原子清理、守护进程启动幂等自检以及用户一键重置网络状态，杜绝残留脏配置导致 Mac 断网。

---

## 二、技术栈选型与本机环境适配

基于当前开发机已核实的工具链（`macOS 15.3 / Build 24D2059`、`arm64`、`Xcode 16.4`、`Swift 6.1.2`、`CMake`、已安装 `/opt/homebrew/include/libusb-1.0`，当前无 Rust 工具链且未安装 `adb`），制定如下低摩擦、高性能技术栈：

| 模块层级 | 技术选型 | 选型理由 |
| :--- | :--- | :--- |
| **MenuBar App（UI / 可选 ADB）** | Swift 6.1 + SwiftUI（`MenuBarExtra`，部署目标 `macOS 15.0+`） | 原生适配 Apple Silicon 与 macOS 15 视觉规范，零 Electron 内存膨胀，直接复用系统通知与 `SMAppService` |
| **Privileged Helper 控制面** | Swift 6.1（`SystemConfiguration` / `IOKit` / `Foundation` / BSD Socket） | 与 App 共享 `SharedIPC` 协议模型，类型安全地调用 macOS 系统配置框架 |
| **RNDIS ↔ BPF 高速数据面** | **C17 / C++20 静态库（`CRNDISBridge`）** + `libusb-1.0` | SwiftPM 原生支持 C Target 直接桥接，热路径零 ARC / GC 抖动，易精确控制内存池、结构体对齐与 BPF `ioctl` |
| **构建与依赖管理** | Swift Package Manager (`Package.swift`) + Xcode 16.4 | 无需额外引入 Rust / Cargo 工具链，直接通过 `pkgConfig` 或头文件/库搜索路径链接 Homebrew `libusb-1.0` |
| **可选 ADB 增强** | 外部调用系统或 Homebrew `adb`（`brew install android-platform-tools`） | 仅在用户开启「可选 ADB 自动触发」时按需探测调用，**MVP 默认流程零依赖** |

---

## 三、总体分层架构与数据/控制面拓扑

```mermaid
flowchart TB
    subgraph PHONE["OPPO Find X9 Pro (ColorOS, 免 Root / 免 APK)"]
        CELL["5G 移动网络基带"]
        TETHER["Android Tethering (rndis0 / 原生 ncm0)"]
        ADBD["可选 adbd (USB 调试)"]
        CELL --> TETHER
    end

    subgraph MAC_USER["Mac 用户态进程 (AndroidUSBMac.app, 登录用户)"]
        UI["SwiftUI 菜单栏 UI / 设置 / 诊断视图"]
        ADBCTL["ADBTriggerController (复用 ~/.android/adbkey)"]
        IPCC["IPC Client"]
        UI --> IPCC
        UI --> ADBCTL
    end

    subgraph MAC_HELPER["Mac 特权守护进程 (AndroidUSBMacHelper, root launchd)"]
        IPCS["IPC Server (XPC / Unix Domain Socket)"]
        USBMON["USBDeviceMonitor (IOKit / libusb 热插拔)"]
        BRIDGE["CRNDISBridge (异步 Bulk 池 / RNDIS 状态机 / BPF)"]
        NETCFG["NetworkConfigManager (sysctl / feth / SCPreferences)"]
        PROBE["ConnectivityProbe (IP_BOUND_IF 双探针)"]
        STATE["StateStore (/var/db/android-usb-mac/state.json)"]
        IPCS --> NETCFG
        IPCS --> USBMON
        USBMON --> BRIDGE
        USBMON --> NETCFG
        NETCFG --> STATE
        PROBE --> IPCS
    end

    subgraph MAC_OS["Mac XNU 内核与现有网络生态 (对 en0 零修改)"]
        FETH1["feth1 (后端注入端)"]
        FETH0["feth0 (Android-USB-Mac 服务, ServiceOrder 置顶)"]
        FLCLASH["Mac FlClash (utun, auto-detect-interface: true)"]
        APPS["浏览器 / 桌面 GUI / 终端 CLI"]
        WIFI["en0 内置 Wi-Fi / 外接网卡 (攻防实验专用, 完全隔离)"]
        FETH1 <--> FETH0
        FETH0 <--> FLCLASH
        FLCLASH <--> APPS
    end

    TETHER -- "USB Bulk (RNDIS / CDC-NCM)" --> BRIDGE
    ADBD -. "可选触发 svc usb setFunctions rndis" .- ADBCTL
    BRIDGE <--> "/dev/bpf*" FETH1
    IPCC <-->|"命令 / 状态推送"| IPCS
    TETHER -. "若为原生 CDC-NCM (AppleUSBNCM 接管)" .-> FETH0
```

**核心数据面路径（MVP RNDIS 主通道）**：
`OPPO 5G` → `rndis0` → `USB Bulk` → `libusb` 异步传输池 → `CRNDISBridge`（RNDIS 拆/组包）→ `/dev/bpf*` → `feth1` ↔ `feth0`（`ServiceOrder[0]`）→ **Mac FlClash (`utun`)** → 浏览器 / 桌面软件 / 终端 CLI。

---

## 四、核心子系统详细设计

### 4.1 USB 设备发现与双协议路由（`USBDeviceMonitor`）

1. **事件驱动热插拔**：
   - 基于 `IOKit`（`IOServiceAddMatchingNotification` 监听 `kIOUSBDeviceClassName` 的挂载/移除事件）实现零轮询低功耗发现；
   - 优先高亮识别 **OPPO Vendor ID `0x22d9`**，同时兼容其他通用 Android 厂商 VID，避免插上其他安卓测试机时不可用。
2. **RNDIS 三类标准接口描述符匹配**：
   - 枚举设备的 USB Interface Association / Control Interface，命中以下任一 `(bInterfaceClass, bInterfaceSubClass, bInterfaceProtocol)` 组合且配对 Data 类 `(0x0A, 0x00, 0x00)` 时，判定为 **RNDIS 共享设备**：
     - `(0xE0, 0x01, 0x03)`（Wireless Controller / RF / RNDIS）
     - `(0x02, 0x02, 0xFF)`（CDC ACM Vendor-specific RNDIS）
     - `(0xEF, 0x04, 0x01)`（Miscellaneous / RNDIS over Ethernet）
3. **原生 CDC-NCM / CDC-ECM 自动识别与无冲突放行**：
   - 若检测到 `(0x02, 0x0D, 0x00)`（CDC-NCM）或 `(0x02, 0x06, 0x00)`（CDC-ECM），**绝不调用 `libusb_claim_interface` 抢占接口**；
   - 交由 macOS 内置 `AppleUSBNCM` / `AppleUSBECM` 驱动生成原生 `enX` 接口，随后通过 `IOKit` `locationID` 反查对应 `BSD Name`（如 `en5`），直接复用 `NetworkConfigManager` 将其服务优先级置顶并纳入健康监控。

### 4.2 高性能 RNDIS ↔ `feth`/`BPF` 数据面（`CRNDISBridge`）

1. **RNDIS 控制面握手序列**（经 Control Endpoint `SEND_ENCAPSULATED_COMMAND` / `GET_ENCAPSULATED_RESPONSE`）：
   - 发送 `REMOTE_NDIS_INITIALIZE_MSG`（协议版本 `1.0`，协商 `MaxTransferSize` 目标 `32768`–`65536` 字节，取手机端返回值与本地上限的较小值）；
   - 发送 `REMOTE_NDIS_QUERY_MSG` 查询 `OID_802_3_PERMANENT_ADDRESS`（获取手机虚拟网卡 MAC 地址）与 `OID_GEN_LINK_SPEED`；
   - 发送 `REMOTE_NDIS_SET_MSG` 设置 `OID_GEN_CURRENT_PACKET_FILTER`，启用 `DIRECTED | BROADCAST | ALL_MULTICAST | PROMISCUOUS`（按需回退），使 DHCP 与 ARP 帧正常通过；
   - 周期性响应/发起 `REMOTE_NDIS_KEEPALIVE_MSG`（如每 10s），异常超时立即触发链路重连状态机。
2. **`feth` 虚拟以太网对与关键内核参数**：
   - 在创建接口**之前**，必须执行 `sysctlbyname("net.link.fake.hwcsum", ...)` 设为 **`0`**（关闭伪硬件校验和卸载）。若未关闭，XNU 内核发出的 TCP/UDP 包不会填充真实软件校验和，进入 OPPO 内核栈后会被直接静默丢弃；
   - 创建 `feth0`（面向 macOS 网络栈）与 `feth1`（面向 `BPF` 桥接端），调用 `SIOCIFCREATE` / `SIOCSIFPEER`（或对应 `if_fake` ioctl）将两者绑定为 peer；
   - 将 `feth0` 与 `feth1` 设为 `MTU = 1500`、分配确定性本地管理单播 MAC 地址（`02:xx:xx:xx:xx:xx`，避免与手机端 MAC 相同导致 L2 过滤）并 `IFF_UP`。
3. **BPF 关键配置（绑定至 `feth1`）**：
   - `BIOCSBLEN`：设为 `524288`（512 KB，高吞吐场景可升至 1 MB），减少高码率下内核态丢包；
   - `BIOCIMMEDIATE = 1`：有帧到达立即唤醒读取，消除默认的缓冲等待延迟；
   - `BIOCSHDRCMPLT = 1`：保留以太网帧原始源 MAC 地址，避免被内核重写；
   - **`BIOCSSEESENT = 0`**：**极其关键**，禁止 BPF 读回刚刚由本进程 `write()` 注入 `feth1` 的帧，从根本上杜绝 L2 回环死循环；
   - `BIOCPROMISC = 1`：确保完整捕获广播/组播与 ARP/DHCP 帧。
4. **零拷贝倾向异步并发模型**：
   - **线程 1（USB 异步事件线程，高优先级）**：循环执行 `libusb_handle_events_timeout_completed()`；启动时预提交 **16–32 个异步 RX `libusb_transfer`** 形成接收流水线，回调内完成拆包与写入 `BPF` 后立刻重提交该 transfer；
   - **RNDIS 多包聚合拆包（Multi-Packet Aggregation）**：单次 Bulk RX 传输内可能包含多个紧邻对齐的 `rndis_packet_msg`。拆包器必须使用循环偏移解析，并严格校验 `msg_type == REMOTE_NDIS_PACKET_MSG`、`msg_length >= 44`、`data_offset + data_length <= msg_length`、`offset + msg_length <= transferred`，防越界崩溃；
   - **线程 2（BPF 读线程）**：阻塞读取 `/dev/bpf*` 批量以太网帧，从预分配 **TX 缓冲池**取槽封装 44 字节 `rndis_packet_msg` 头并异步提交至 USB Bulk OUT 端点（当 TX 池满时做短暂背压等待而非无限分配内存）；
   - **统计采集**：热路径仅使用原子整数（`atomic_uint64_t`）累加 `rx_bytes`、`tx_bytes`、`rx_packets`、`tx_packets`、`drops`，由控制面每 1 秒采样一次计算速率。

### 4.3 macOS 网络服务注册与双网卡隔离（`NetworkConfigManager`）

1. **为什么不能只跑 `ipconfig set feth0 DHCP`**：
   - 临时 DHCP 虽然能让接口拿到 IP，但不会在 macOS `SystemConfiguration` 中创建持久网络服务；一旦 Mac 原有 Wi-Fi 断开、关闭或切到监听模式，系统级 `mDNSResponder` 会认为当前没有活跃主网络服务而拒绝解析域名，导致浏览器与 CLI 全部报 `Could not resolve host`。
2. **持久化 `SCPreferences` 注册与置顶方案**：
   - 通过 `SCPreferencesCreate` + `SCPreferencesLock` 原子写入以下配置：
     - 在 `/NetworkServices/<UUID>` 创建名为 `Android-USB-Mac` 的服务实体；
     - `Interface`: `DeviceName = "feth0"`、`Hardware = "Ethernet"`、`Type = "Ethernet"`、`UserDefinedName = "Android-USB-Mac"`；
     - `IPv4`: `ConfigMethod = "DHCP"`；
     - `IPv6`: 默认设为 `ConfigMethod = "Off"`（避免伪网卡无上游 IPv6 时的无效 RA 等待与双栈抖动；保留后续可配置项）；
     - `DNS`: 留空以自动继承 DHCP 下发 DNS。
   - **锁死最高服务优先级**：读取当前 Set 的 `/Sets/<CurrentSet>/Network/Global/IPv4/ServiceOrder`，移除已存在的本服务 UUID 后**固定插入索引 `0`**，随后执行 `SCPreferencesCommitChanges` 与 `SCPreferencesApplyChanges`。
   - **严守边界**：绝不修改 `en0` 或其他非本工具创建的网络服务字典项。
3. **`SCDynamicStore` 动态监听与安全告警**：
   - 监听 `Setup:/Network/Global/IPv4`、`State:/Network/Global/IPv4` 及 `State:/Network/Interface/en0/IPv6`：
     - **优先级防漂移**：当用户勾选「保持 USB 为最高网络优先级」时，若检测到 `ServiceOrder[0]` 被外部变动且 USB 仍处于已连接状态，自动防抖（1s）将其重新置顶；
     - **网段重叠告警**：若发现 `feth0`（常见 `192.168.42.x` 或 `10.x.x.x`）与 `en0` 实验 AP 恰好处于同一子网，立即在菜单栏触发告警（提示修改实验 AP 网段以免局部 ARP/路由歧义）；
     - **原 Wi-Fi IPv6 残留只读告警**：若检测到原 Wi-Fi 在连接实验 AP 时下发了公网 IPv6 默认路由，发出只读提醒（恪守不篡改 `en0` 的约束）。

### 4.4 与 Mac 端 FlClash 共存机制与双探针诊断（`ConnectivityProbe`）

1. **零冲突共存原理**：
   - FlClash 开启 TUN（虚拟网卡模式）时，依靠 `auto-detect-interface: true` 动态读取 macOS 当前主默认出口网卡；
   - 由于 `Android-USB-Mac` 将标准以太网服务 `feth0` 固定在 `ServiceOrder[0]`，Mac 的主默认路由（`State:/Network/Global/IPv4 -> PrimaryInterface`）即变为 `feth0`，**FlClash 的代理出站与 `DIRECT` 直连流量会自动经由 OPPO 5G 发出**，与原有 Wi-Fi 状态完全脱钩；
   - 建议用户的 FlClash 配置保持 `auto-detect-interface: true`（切勿在配置中硬编码 `interface-name: en0`）。
2. **双探针诊断模型**：
   - **底层链路探针（`USB Direct Probe`）**：创建 Socket 并通过 `setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &feth0_idx, ...)` 强制绑定 `feth0`，探测 USB 网关可达性及轻量公网 IP 连通性（证明 **USB 5G 通道本身**是否通畅）；
   - **系统默认栈探针（`System Stack Probe`）**：不绑网卡，按正常 DNS + HTTPS/TCP 流程探测，并**只读遍历** `getifaddrs()` 观测活跃 `utun*` 接口存在性（辅助判断当前是否处于 FlClash TUN 接管态）；
   - 当「底层探针通、系统探针不通」时，UI 能精准提示：**“USB 5G 通道正常，请检查 Mac 端 FlClash 节点或 DNS 设置”**，大幅降低排障成本。

### 4.5 可选 ADB 自动触发增强（`ADBTriggerController`）

1. **为何放在用户态 App 而非 root Helper**：
   - Android USB 调试授权密钥存储在当前登录用户的 `~/.android/adbkey` 中；若由 root Helper 调用 `adb`，会生成新的 root 密钥并在 OPPO 手机上反复弹出「是否允许 USB 调试」授权框，甚至破坏现有信任关系。
2. **单次触发与优雅回退流程**：
   - 当 `USBDeviceMonitor` 上报“已检测到 OPPO 手机插入，且 500ms 内未发现 RNDIS/CDC-NCM 共享接口”时，若用户已在设置中开启「尝试通过 ADB 自动开启共享」：
     1. 检查本机是否存在可执行 `adb`（依次检查 `/opt/homebrew/bin/adb`、`PATH` 或用户自定义路径）；
     2. 执行 `adb devices` 获取处于 `device`（已授权）状态的设备序列号；
     3. 若存在已授权设备，执行 `adb -s <serial> shell svc usb setFunctions rndis`；
     4. 等待最多 **3 秒** 观察是否出现新的 RNDIS/NCM 接口；
     5. 任意环节失败（未装 `adb`、手机未开 USB 调试、未授权、或 ColorOS 系统拦截），**立即放弃本次自动重试**，并通过 macOS 系统通知温和提示：“请在 OPPO 手机通知栏手动开启「USB 网络共享」”，绝不后台循环轰炸。

---

## 五、特权守护进程与安全 IPC 设计

考虑到本地个人开发（可能无付费 Apple Developer ID）与未来正式公证分发的双重场景，IPC 层采用抽象协议 `HelperTransport` 实现双后端适配：

| 模式 | 守护进程注册机制 | IPC 传输通道 | 客户端鉴权方式 |
| :--- | :--- | :--- | :--- |
| **本地开发 / 自用模式（MVP 首期）** | 标准 `launchd` plist（`/Library/LaunchDaemons/com.androidusbmac.helper.plist`），提供一键安装/卸载脚本 | Unix Domain Socket（`/var/run/android-usb-mac.sock`，权限 `0660`，属组设当前控制台用户） | 读取 `LOCAL_PEERCRED` / `LOCAL_PEERPID` 校验调用方 UID 与可信路径 |
| **正式签名分发模式（后续演进）** | `SMAppService.daemon(plistName:)`（macOS 13+ 原生推荐） | `NSXPCConnection`（Mach Service） | 校验 `auditToken` 与 Team ID 代码签名约束 |

**精简 IPC 协议（JSON over Length-Prefixed Frame / XPC Codable）**：
- **App → Helper 命令**：
  - `setEnabled(Bool)`：开启/暂停接管；
  - `updateConfig(AppConfig)`：同步「保持最高优先级」「IPv6 策略」「是否启用诊断探活」等设置；
  - `runDiagnostics()`：立即执行双探针诊断并返回结构化结果；
  - `resetNetworkState()`：触发幂等网络清理与回滚。
- **Helper → App 推送事件**：
  - `stateChanged(ConnectionSnapshot)`：状态机状态、设备型号、协议类型（RNDIS/NCM）、网卡名（`feth0`/`enX`）、获取到的 IPv4/网关/DNS、当前系统主出口 `PrimaryInterface`；
  - `metricsUpdated(TrafficMetrics)`：每秒实时 `rxBps`、`txBps`、累计流量、丢包计数；
  - `warningRaised(DiagnosticWarning)`：如网段冲突、原 Wi-Fi 残留 IPv6 默认路由、USB 断开异常等。

---

## 六、状态机、生命周期与崩溃自愈

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> DeviceDetected: "USB 接入 OPPO/Android 设备"
    DeviceDetected --> AdbTriggering: "无共享接口 且 已开启 ADB 增强"
    AdbTriggering --> NegotiatingLink: "出现 RNDIS / NCM 接口"
    AdbTriggering --> WaitingUserToggle: "被 ColorOS 拦截 / 未授权 / 超时"
    DeviceDetected --> WaitingUserToggle: "未开启 USB 共享"
    WaitingUserToggle --> NegotiatingLink: "用户手动开启 USB 共享"
    NegotiatingLink --> ConfiguringNetwork: "RNDIS 握手成功 或 原生 NCM 就绪"
    ConfiguringNetwork --> Connected: "SCPreferences 置顶 + DHCP 获取 IP"
    Connected --> Disconnecting: "拔线 / 关闭共享 / 用户暂停"
    Disconnecting --> Idle: "逆序原子清理完成"
    NegotiatingLink --> Error: "握手/BPF 失败"
    ConfiguringNetwork --> Error: "DHCP/服务注册失败"
    Error --> Idle: "清理状态并等待下次重试"
```

### 崩溃自愈与幂等清理（`StateStore`）
- **持久化快照路径**：`/var/db/android-usb-mac/state.json`，记录：
  - `serviceUUID`（本工具创建的 `SCPreferences` 服务 UUID）；
  - `virtualInterfaces`（如 `["feth0", "feth1"]`）；
  - `originalHwcsum`（修改 `net.link.fake.hwcsum` 前的原值）；
  - `protocolMode`（`rndis` / `ncm`）。
- **逆序原子清理步骤（拔线 / 退出 / 暂停 / 一键重置）**：
  1. 停止 `CRNDISBridge` 异步 I/O 线程并释放 `libusb` 接口句柄；
  2. 关闭 `/dev/bpf*` 描述符；
  3. 从 `SCPreferences` 的 `ServiceOrder` 及 `/NetworkServices` 中移除本工具记录的 `serviceUUID` 并提交应用（原 Wi-Fi 等服务**完全未被修改**，系统立即自动平滑回落）；
  4. 销毁 `feth0` / `feth1` 虚拟接口；
  5. 若无其他使用场景，恢复 `net.link.fake.hwcsum` 为 `originalHwcsum`；
  6. 清除 `state.json`。
- **启动自检**：`AndroidUSBMacHelper` 每次启动时首先读取 `state.json`，若发现上次异常崩溃或断电遗留的孤儿 `feth` 接口或 `SCPreferences` 条目，立即先执行一次上述幂等清理，再进入 `Idle` 监听态。

---

## 七、SwiftUI 菜单栏应用交互架构

- **菜单栏图标（`MenuBarExtra` `.window` 风格）**：
  - 未连接 / 等待共享：线性 USB 图标（低对比度灰）；
  - 连接/协商中：脉动状态图标；
  - 已连接：实心高亮图标 + 可选紧凑实时速率（固定等宽字体避免图标抖动）；
  - 异常/告警：带小圆点徽标提示。
- **下拉面板（Popover，克制极简）**：
  1. 顶部栏：连接状态标题 + 一键开启/暂停 Toggle；
  2. 指标行：实时 `↓ / ↑` 速率（仅已连接时活跃）；
  3. 详情卡片：手机型号（如 `OPPO Find X9 Pro`）、协议（`RNDIS` / `CDC-NCM`）、USB 网卡与 IPv4、系统主默认出口（`PrimaryInterface`）、FlClash TUN 在线只读标识；
  4. 动态告警条（仅存在异常时渲染）：例如网段冲突提醒、手动开启共享提示、双探针排障结果；
  5. 底部快捷入口：`运行诊断`、`设置...`、`退出`。
- **设置窗口（`Settings` Scene）**：
  - 开机自动启动（`SMAppService.mainApp`）；
  - 保持 USB 为最高网络优先级（默认开启）；
  - 当 USB 激活时关闭该 USB 接口的 IPv6（默认开启，防无效等待）；
  - 可选增强：开启「尝试通过 ADB 自动开启 USB 网络共享」+ 显示当前 `adb` 检测状态与路径；
  - 维护工具：导出诊断日志、一键重置网络状态。

---

## 八、工程目录结构与模块边界

```text
Android-USB-Mac/
├── docs/
│   ├── requirements.md                  # 已确认需求文档 (v1.0)
│   ├── architecture.md                  # 本技术架构设计文档 (v1.0)
│   └── Android-USB-Mac_调研报告.md       # 前期调研报告
├── Package.swift                        # SwiftPM 工程定义 (macOS 15+, arm64)
├── Sources/
│   ├── CRNDISBridge/                    # C/C++ 高性能数据面静态库
│   │   ├── include/
│   │   │   └── rndis_bridge.h           # 暴露给 Swift 的稳定 C ABI 接口
│   │   ├── rndis_protocol.c             # RNDIS 初始化 / OID / 多包聚合拆装包
│   │   ├── usb_async.c                  # libusb-1.0 异步 RX/TX 缓冲池管理
│   │   ├── feth_bpf.c                   # sysctl hwcsum / feth0-1 创建 / BPF 配置
│   │   └── bridge_engine.c              # 双线程主循环、背压控制与原子统计
│   ├── SharedIPC/                       # App 与 Helper 共享的数据模型与 IPC 协议
│   │   ├── IPCMessages.swift
│   │   ├── AppConfig.swift
│   │   └── ConnectionModels.swift
│   ├── HelperDaemon/                    # root launchd 特权守护进程
│   │   ├── main.swift
│   │   ├── USBDeviceMonitor.swift       # IOKit 热插拔 + RNDIS / CDC-NCM 识别
│   │   ├── NetworkConfigManager.swift   # SCPreferences 持久化服务与 ServiceOrder 置顶
│   │   ├── ConnectivityProbe.swift      # IP_BOUND_IF 双探针与 FlClash utun 观测
│   │   ├── StateStore.swift             # 快照持久化与崩溃幂等清理
│   │   └── HelperIPCServer.swift
│   └── AndroidUSBMacApp/                # 登录用户态 SwiftUI 菜单栏应用
│       ├── AndroidUSBMacApp.swift
│       ├── MenuBarView.swift
│       ├── SettingsView.swift
│       ├── ADBTriggerController.swift   # 可选用户态 ADB 自动触发与回退
│       ├── HelperIPCClient.swift
│       └── AppViewModel.swift
├── Packaging/
│   ├── com.androidusbmac.helper.plist   # launchd 守护进程配置模板
│   ├── install-helper.sh                # 开发态一键安装/更新 Helper
│   └── uninstall-helper.sh              # 干净卸载与网络回滚脚本
└── Tests/
    ├── CRNDISBridgeTests/               # RNDIS 多包拆解与边界 fuzz 单元测试
    └── SharedIPCTests/                  # IPC 编解码与状态机流转单元测试
```

---

## 九、关键风险点与缓解策略

| 风险点 | 影响等级 | 缓解策略 |
| :--- | :---: | :--- |
| **`feth` 未关闭 `net.link.fake.hwcsum` 导致发包被手机静默丢弃** | 高 | 在 `feth_bpf.c` 创建 `feth` 对前强制设为 `0` 并记录原值；失败直接中止建链并报错 |
| **`BPF` 未设 `BIOCSSEESENT=0` 引发 L2 回环风暴** | 高 | 初始化阶段强断言设置 `BIOCSSEESENT=0` 与 `BIOCIMMEDIATE=1`，单元测试与实机联调均覆盖 |
| **ColorOS 在部分版本拦截 `adb shell svc usb setFunctions rndis`** | 中 | ADB 定位为**可选增强**，单次尝试 3s 超时即刻优雅回退并发送通知引导手动点开，不阻断 MVP 流程 |
| **原 Wi-Fi 连上无公网实验 AP 且下发公网 IPv6 默认路由** | 中 | `feth0` 默认关闭 IPv6；`SCDynamicStore` 实时只读检测 `en0` IPv6 异常并在菜单栏提示（遵循不修改 `en0` 原则） |
| **高吞吐下载下 BPF 缓冲溢出导致重传或速率波动** | 中 | `BIOCSBLEN` 预置 512KB–1MB，USB RX 使用 16–32 个异步 Transfer 流水线，统计 `drops` 暴露在诊断信息中便于调优 |
| **无付费 Developer ID 导致 `SMAppService` 无法直接注册 Helper** | 中 | MVP 开发期采用 `launchd` plist + `install-helper.sh` + Unix Domain Socket 方案，抽象 `HelperTransport` 以便后续无痛切换至 `SMAppService` + XPC |

---

## 十、分阶段实施路线图与验证矩阵

| 阶段 | 核心交付内容 | 实机验证标准（MacBook Air M4 + OPPO Find X9 Pro） |
| :--- | :--- | :--- |
| **Phase 1：数据面 CLI PoC** | 完成 `CRNDISBridge`（RNDIS 握手 + 多包拆解 + `feth0`/`feth1` + `BPF`）及最小 CLI 启动器 | 无需关 SIP/装 `.kext`，插线点开 OPPO USB 共享后 `feth0` 拿到 IP 并可高速测速、连续传输稳定不掉线；`CRNDISBridgeTests` 边界单测通过 |
| **Phase 2：系统网络注册与隔离** | 完成 `NetworkConfigManager`（`SCPreferences` 服务注册、`ServiceOrder[0]` 置顶、崩溃快照自愈） | 断开/关闭 `en0` Wi-Fi 或连接无公网实验 AP 时，外网与 DNS 依旧稳定；开启 Mac **FlClash TUN** 后浏览器与终端 CLI 均按既有规则分流上网 |
| **Phase 3：Helper + IPC + 菜单栏 App** | 完成 `HelperDaemon`、Unix Socket IPC、`StateStore`、`ConnectivityProbe` 与 SwiftUI `AndroidUSBMacApp` | 免敲命令点击开启/暂停；实时速率与主出口状态准确；拔线自动清理且重新连回原 Wi-Fi 立即恢复上网；异常断连重启可自愈 |
| **Phase 4：可选增强与完善** | 合入 `ADBTriggerController`、原生 `CDC-NCM` 无冲突放行逻辑、日志导出与打包/卸载脚本 | 开启 USB 调试时可自动尝试触发共享，失败/未授权平滑回退提示；卸载脚本干净清除所有系统痕迹 |
