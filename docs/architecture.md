# `Android-USB-Mac` 技术架构设计文档

- **版本**：v3.0
- **日期**：2026-12-19
- **对应需求文档**：[requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md)（v1.0）
- **参考调研报告**：[research-report.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/archive/research-report.md)
- **核验修订依据**：[arch-review-v1.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/archive/arch-review-v1.md)（v2.0 一轮修订）+ [arch-review-v2.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/archive/arch-review-v2.md)（v3.0 二轮修订：完成全部 5 项 P0、5 项 P1 及 4 项 P2 修订）
- **目标平台**：MacBook Air M4（macOS 15.3 / Build 24D2059，`arm64`） + OPPO Find X9 Pro（ColorOS 15）

---

## 一、架构设计原则

1. **纯用户态、零内核入侵**：绝不依赖已被淘汰的 `.kext`、绝不关闭 SIP、不降低 Apple Silicon 启动安全策略，也不强依赖审批周期长且受限的 Apple `DriverKit` 商业 Entitlement。底层完全复用静态链接的 `libusb-1.0` 异步 USB 通信与 macOS XNU 内核原生自带的虚拟以太网对（`feth` / `if_fake`）+ `BPF`。
2. **L2 标准以太网优先于 L3 `utun`**：`Android-USB-Mac` 向上呈现为标准 macOS 有线以太网服务，而不是再创建一个 VPN `utun` 接口。这样可以与 Mac 端 **FlClash（TUN 虚拟网卡模式）** 彻底解耦，避免双 `utun` 抢占默认路由或互相劫持 DNS；同时通过默认配置公网 DNS 确保流量 100% 命中 FlClash `utun` 的 Fake-IP 与域名分流规则。
3. **最小权限与进程隔离**：UI 交互、系统通知与可选的 `adb` 触发逻辑运行在普通登录用户态 `.app` Bundle 中（复用用户个人 `~/.android/adbkey` 授权密钥）；仅 USB 接口声明、`feth`/`BPF` 帧桥接、`pf` IPv6 子锚点控制与 `SystemConfiguration` 持久化网络配置运行在 root `launchd` 特权守护进程中。
4. **对原 Wi-Fi 及实验网卡零触碰**：绝不关闭、重置或修改 `en0`（内置 Wi-Fi）及任何外接无线/有线网卡的硬件状态或配置。通过将 USB 虚拟网卡置于 `SystemConfiguration` 的 `ServiceOrder[0]`（最高服务优先级）、配合独立 `pf` 子锚点快拒公网 IPv6 泄漏，确保主出口不被无公网实验 AP 劫持，同时 100% 放行 `en0` 的局域网/链路本地与二层抓包通信。
5. **原子化生命周期与崩溃/休眠可自愈**：持久化维护运行态快照（区分自建虚拟服务与借用原生服务所有权），支持拔线逆序原子清理、合盖休眠/唤醒自愈、守护进程启动幂等自检以及用户一键重置网络状态，杜绝残留脏配置导致 Mac 断网。

---

## 二、技术栈选型与本机环境适配

基于当前开发机已核实的工具链（`macOS 15.3 / Build 24D2059`、`arm64`、`Xcode 16.4`、`Swift 6.1.2`、`CMake`、已存在 `/opt/homebrew/include/libusb-1.0` 与 `/opt/homebrew/lib/libusb-1.0.a`，本机未安装 `pkg-config`、Rust 工具链与 `adb`），制定如下安全、低摩擦、高性能技术栈：

| 模块层级 | 技术选型 | 选型理由与安全约束 |
| :--- | :--- | :--- |
| **MenuBar App（UI / 可选 ADB）** | Swift 6.1 + SwiftUI（`MenuBarExtra` + `@Observable`，部署目标 `macOS 15.0+`） | 原生适配 Apple Silicon 与 macOS 15 视觉规范；经打包脚本封装为带 `Info.plist`（`LSUIElement = true`）的签名 `/Applications/AndroidUSBMac.app` Bundle，确保 `UNUserNotificationCenter` 与 `SMAppService.mainApp` 正常工作且不在 Dock 留图标 |
| **Privileged Helper 控制面** | Swift 6.1（`SystemConfiguration` / `IOKit` / `Foundation` / BSD Socket） | 与 App 共享 `SharedIPC` 协议模型（全量 `Codable & Sendable & Equatable`）；严格适配 Swift 6.1 Strict Concurrency（自定义 `SerialExecutor` Actor 隔离 C 回调） |
| **RNDIS ↔ BPF 高速数据面** | **C17 静态库（`CRNDISBridge`）** + **静态链接 `libusb-1.0.a`** | SwiftPM 原生支持 C Target 桥接，热路径零 ARC 抖动，精确控制 160B XNU 结构体、`BPF_WORDALIGN` 与 `xucred`；**严禁动态链接用户可写的 Homebrew `.dylib`**，彻底消除 root 提权漏洞（LPE）与 `brew upgrade` 断裂风险 |
| **构建与打包流水线** | Swift Package Manager (`Package.swift`) + `Packaging/bundle-app.sh` | 无需 `pkg-config` 或 Rust 工具链：`CRNDISBridge` 指定 `-I/opt/homebrew/include/libusb-1.0`，`HelperDaemon` 显式链接 `/opt/homebrew/lib/libusb-1.0.a` 及 `IOKit`/`CoreFoundation`/`Security`/`objc`；安装至 `root:wheel` `0755` `/Library/PrivilegedHelperTools/com.androidusbmac.helper` |
| **可选 ADB 增强** | 外部调用系统或 Homebrew `adb`（`brew install android-platform-tools`） | 仅在用户开启「可选 ADB 自动触发」时按需探测调用，**MVP 默认流程零依赖** |

### Swift 6.1 严格并发（Strict Concurrency）隔离契约
- `Package.swift` 声明 `// swift-tools-version: 6.1` 时默认启用 **Swift 6 Language Mode**（完整编译期数据竞争安全检查）。单纯把普通 `class` 绑定至 `DispatchQueue` 无法通过 `@Sendable` 闭包静态隔离检查，因此采用**自定义 `SerialExecutor` 的 `actor`** 统一封装控制面：
  - 实现绑定在 `let controlQueue = DispatchQueue(label: "com.androidusbmac.helper.control")` 上的 `final class DispatchQueueExecutor: SerialExecutor`，令核心状态机 `actor HelperCoordinator` 显式使用该 `unownedExecutor`；
  - `IONotificationPortSetDispatchQueue`、`SCDynamicStoreSetDispatchQueue` 与 `DispatchSource` 统一挂载至同一 `controlQueue`，在 C 回调入口通过 `coordinator.assumeIsolated { ... }` 零开销切入 Actor 隔离域（无需任何 `@unchecked Sendable` 逃生舱）；
  - `HelperDaemon` 入口采用 `@main struct HelperDaemonMain { static func main() { ... dispatchMain() } }`，规避 `main.swift` 顶层全局变量并发隔离报错；
  - `SharedIPC` 所有跨进程模型显式声明 `public struct ...: Codable, Sendable, Equatable`。
- `CRNDISBridge` 数据面**绝不在收发包热路径回调 Swift**，仅向外暴露幂等启停 C 函数、无锁原子统计快照拉取接口 `rndis_bridge_read_stats()`，以及单次底层断链致命错误通知回调（经由控制面 `controlQueue` 消费）。

---

## 三、总体分层架构与数据/控制面拓扑

```mermaid
flowchart TB
    subgraph PHONE["OPPO Find X9 Pro (ColorOS 15, 免 Root / 免 APK)"]
        CELL["5G 移动网络基带"]
        TETHER["Android Tethering (rndis0 / 原生 ncm0)"]
        ADBD["可选 adbd (USB 调试)"]
        CELL --> TETHER
    end

    subgraph MAC_USER["Mac 用户态应用 (AndroidUSBMac.app, 登录用户)"]
        UI["SwiftUI 菜单栏 UI / 设置 / 诊断视图"]
        ADBCTL["ADBTriggerController (复用 ~/.android/adbkey)"]
        IPCC["IPC Client (Unix Domain Socket)"]
        UI --> IPCC
        UI --> ADBCTL
        IPCC --> ADBCTL
    end

    subgraph MAC_HELPER["Mac 特权守护进程 (com.androidusbmac.helper, root launchd)"]
        IPCS["IPC Server (launchd Socket Activation + xucred 鉴权)"]
        USBMON["USBDeviceMonitor (IOUSBHostDevice / IORegisterForSystemPower)"]
        BRIDGE["CRNDISBridge (静态 libusb-1.0.a / RNDIS 状态机 / BPF)"]
        NETCFG["NetworkConfigManager (sysctl / feth / SCPreferences / pf 锚点)"]
        PROBE["ConnectivityProbe (IP_BOUND_IF 双探针 + 路由表检测)"]
        STATE["StateStore (/var/db/android-usb-mac/state.json)"]
        IPCS --> NETCFG
        IPCS --> USBMON
        USBMON --> BRIDGE
        USBMON --> NETCFG
        NETCFG --> STATE
        PROBE --> IPCS
    end

    subgraph MAC_OS["Mac XNU 内核与现有网络生态 (对 en0 零修改)"]
        FETHY["fethY (如 feth11, BPF 后端注入端)"]
        FETHX["fethX (如 feth10, ServiceOrder[0] + 公网 DNS)"]
        PFANCHOR["pf 子锚点 com.apple/com.androidusbmac (快拒公网 IPv6)"]
        FLCLASH["Mac FlClash (utun, auto-detect-interface: true)"]
        APPS["浏览器 / 桌面 GUI / 终端 CLI"]
        WIFI["en0 内置 Wi-Fi / 外接网卡 (攻防实验专用, 零修改)"]
        FETHY <--> FETHX
        FETHX <--> FLCLASH
        FLCLASH <--> APPS
        PFANCHOR -. "防 en0 公网 IPv6 泄漏" .- WIFI
    end

    TETHER -- "USB Bulk (RNDIS / CDC-NCM)" --> BRIDGE
    ADBD -. "可选触发 svc usb setFunctions rndis" .- ADBCTL
    BRIDGE <-->|"/dev/bpf*"| FETHY
    IPCC <-->|"命令 / 状态推送 / ADB 协作"| IPCS
    TETHER -. "若为原生 CDC-NCM (AppleUSBNCM -> enX)" .-> FLCLASH
```

**核心数据面路径（MVP RNDIS 主通道）**：
`OPPO 5G` → `rndis0` → `USB Bulk` → `libusb-1.0.a` 异步传输池 → `CRNDISBridge`（RNDIS 拆/组包）→ `/dev/bpf*` → `fethY` ↔ `fethX`（`ServiceOrder[0]` + 公网 DNS）→ **Mac FlClash (`utun`)** → 浏览器 / 桌面软件 / 终端 CLI。

---

## 四、核心子系统详细设计

### 4.1 USB 设备发现与双协议路由（`USBDeviceMonitor`）

1. **事件驱动热插拔与现代类匹配**：
   - 基于 `IOKit`（`IOServiceAddMatchingNotification` 监听 **`kIOUSBHostDeviceClassName` / `"IOUSBHostDevice"`**，而非遗留的 `kIOUSBDeviceClassName`）实现零轮询低功耗挂载/移除发现，通知绑定至控制面串行队列；
   - 优先高亮识别 **OPPO Vendor ID `0x22d9`**，同时兼容其他通用 Android 厂商 VID，避免插上其他安卓测试机时不可用。
2. **RNDIS 复合设备接口描述符匹配与保护**：
   - 使用 `libusb 1.0.29` 原生 API **`libusb_get_active_interface_association_descriptors(dev, &iad_array)`** 与 `libusb_free_interface_association_descriptors(iad_array)` 精确匹配 `(bFirstInterface, bInterfaceCount)`（替代仅能扫描首接口之前描述符的脆弱 `config->extra` 手工解析），命中以下任一 `(Class, SubClass, Protocol)` 组合且配对 Data 类 `(0x0A, 0x00, 0x00)` 时，判定为 **RNDIS 共享设备**：
     - `(0xE0, 0x01, 0x03)`（Wireless Controller / RF / RNDIS）
     - `(0x02, 0x02, 0xFF)`（CDC ACM Vendor-specific RNDIS）
     - `(0xEF, 0x04, 0x01)`（Miscellaneous / RNDIS over Ethernet）
     - `(0xEF, 0x01, 0x01)`（Linux `rndis_host` 兼容变体）
   - 显式排除 ADB 接口 `(0xFF, 0x42, 0x01)`；
   - **复合设备（`RNDIS + MTP + ADB`）无损声明约束（显式关闭 `auto_detach`）**：macOS 下 `libusb` 开启 `auto_detach` 且目标接口存在活跃驱动时，底层实际上会调用 `USBDeviceReEnumerate` 执行**整机重枚举抢占**，会直接掐断同设备的 `adbd` 与 `MTP`。因此必须显式保持 **`libusb_set_auto_detach_kernel_driver(h, 0)`**：声明前先调用 `libusb_kernel_driver_active(h, ctrl_if)` 检查——若已被第三方系统驱动（如 `RNDISaurus`）接管并生成了 `IONetworkInterface`（`enX`），直接走 `borrowedNativeService` 借用置顶模式而非强抢整机设备；否则仅对匹配到的 **Control 接口与 Data 接口** 共同调用 `libusb_claim_interface`（若 Data 接口 `altsetting 0` 端点数为 0 则切换至 `altsetting 1`）。**严禁调用 `libusb_set_configuration` 或 `libusb_reset_device`**，避免打断同设备的 `adbd` 或被 `ptpcamerad` 拒接报 `kIOReturnExclusiveAccess`。
3. **原生 CDC-NCM / CDC-ECM 自动识别与异步接口反查**：
   - 若检测到 `(0x02, 0x0D, 0x00)`（CDC-NCM）或 `(0x02, 0x06, 0x00)`（CDC-ECM），**绝不调用 `libusb_claim_interface` 抢占接口**，完全交由 macOS 内置 DriverKit 驱动 `AppleUSBNCM` / `AppleUSBECM` 接管；
   - 由于 `AppleUSBNCM` 挂载后需异步 `300ms–1500ms` 才会创建 `IONetworkInterface`，`USBDeviceMonitor` 需监听 `IOServiceMatching("IONetworkInterface")`（带 2 秒超时退避），按父节点 `locationID` 反查对应的 `BSD Name`（如 `en5`），随后交由 `NetworkConfigManager` 以**借用原生服务模式**置顶。

### 4.2 高性能 RNDIS ↔ `feth`/`BPF` 数据面（`CRNDISBridge`）

1. **RNDIS 控制面握手与串行事件机**（经 Control Endpoint `SEND_ENCAPSULATED_COMMAND` / `GET_ENCAPSULATED_RESPONSE` 与 Interrupt IN `RESPONSE_AVAILABLE`）：
   - **统一串行状态机**：初始化、OID 读写、每 10 秒的 `REMOTE_NDIS_KEEPALIVE_MSG`、断开前补发的 `REMOTE_NDIS_HALT_MSG` 以及 Interrupt IN 监听，**全部统一纳入线程 1 的异步 `libusb` 事件循环串行处理**（严禁在独立线程发起同步 `libusb_control_transfer`）；解析响应时按 `MessageType` 分发，自动过滤跳过手机主动上报的 `REMOTE_NDIS_INDICATE_STATUS_MSG`（无 `RequestId` 字段），避免控制状态机错位；
   - **`INITIALIZE` 非对称 `MaxTransferSize` 约束**：
     - Mac 在 `REMOTE_NDIS_INITIALIZE_MSG`（版本 `1.0`）中宣告 `host_max_transfer_size = 32768`（32 KB），**该值决定手机发给 Mac 的 Bulk IN（RX）聚合上限**，RX `libusb_transfer` 缓冲必须固定按 `host_max_transfer_size` 分配；
     - 手机在 `INITIALIZE_CMPLT` 中返回的 `dev_max_transfer_size`（Android/Linux `rndis.c` 默认常为 `1580` 字节）与 `max_packets_per_transfer`（常为 `1`）**仅用于约束 Bulk OUT（TX）方向**（默认单帧单包发送：`44 + eth_len <= dev_max_transfer_size`）。严禁将 RX 缓冲缩容至手机返回值，否则触发 `LIBUSB_TRANSFER_OVERFLOW`；
   - **`OID_802_3_PERMANENT_ADDRESS` 正确语义与 MAC 绑定**：
     - Android `rndis.c` 对 `OID_802_3_PERMANENT_ADDRESS` 返回的是 **`host_mac`（手机 USB 驱动为 Mac 宿主机侧网卡分配的 MAC 地址）**，而非手机自身 `rndis0` 的 MAC；
     - 校验返回的 6 字节 `host_mac` 非全 0 且为单播（首字节最低位为 0），合法则通过 `SIOCSIFLLADDR` 赋给面向 macOS 系统的 `fethX`（防止 OPPO Find X9 Pro 天玑 9400 硬件 Tethering Offload 按 `host_mac` 过滤单播帧）；若不合法则回退为确定性 `02:xx:xx:xx:xx:xx`。面向 BPF 的 `fethY` 保留内核生成的另一独立 MAC（确保 `fethX != fethY`）；
   - 发送 `REMOTE_NDIS_SET_MSG` 设置 `OID_GEN_CURRENT_PACKET_FILTER`，启用 `DIRECTED | BROADCAST | ALL_MULTICAST | PROMISCUOUS`（按需回退），使 DHCP 与 ARP 帧正常通过。

2. **`feth` 虚拟以太网对、内核开关自检与 macOS 15.3 160B ABI**：
   - **内核 `net.link.fake` 六项开关自检**：创建 `feth` 之前，必须读取原值并确保：
     - `net.link.fake.hwcsum == 0`（关闭伪硬件校验和卸载，否则 XNU 发出无真实软件校验和的 TCP/UDP 包会被手机静默丢弃）；
     - `net.link.fake.bsd_mode == 1` 且 `net.link.fake.nxattach == 0`（确保走传统 BSD/BPF 路径而非 Skywalk nexus 路径，避免 BPF 读不到包）；
     - `net.link.fake.tso_support == 0`、`net.link.fake.fcs == 0`、`net.link.fake.trailer_length == 0`（防止外部工具开启 TSO 后内核下发 `>1514B` 超大帧超出手机 `dev_max_transfer_size`，或附加 FCS/trailer 破坏以太网帧边界）。
   - **显式单元号动态分配**：不硬编码 `feth0`/`feth1`（防与虚拟机/容器/ZeroTier 冲突报 `EEXIST`）；统一固定采用 `for (unit = 10; unit < 98; unit += 2)` 显式单元号调用 `SIOCIFCREATE` 遇 `EEXIST` 递增分配相邻 `(fethX, fethY)`，并将分配结果持久化至 `state.json`；
   - **XNU 私有 `SIOCSDRVSPEC` 160 字节 peer 绑定（非不存在的 `SIOCSIFPEER`）**：
     macOS 15.3 内核 `fake_ioctl` 严格校验 `ifd_len == 0xa0`（160 字节），`feth_bpf.c` 必须定义如下结构体并通过 `ioctl(sock, SIOCSDRVSPEC, &ifd)` 绑定 peer（同时保留 `posix_spawn("/sbin/ifconfig", ["ifconfig", hostIf, "peer", bpfIf])` 作为未来跨大版本返回 `EINVAL` 时的安全回退）：
     ```c
     #define IF_FAKE_S_CMD_SET_PEER 1
     struct if_fake_request {
         uint64_t iffr_reserved[4];           /* 32 bytes, offset 0x00 */
         union {
             char     iffru_buf[128];         /* 128 bytes, total sizeof == 160 (0xa0) */
             char     iffru_peer_name[IFNAMSIZ]; /* offset 0x20 */
             uint32_t iffru_dequeue_stall;
         } iffr_u;
     };
     _Static_assert(sizeof(struct if_fake_request) == 0xa0, "XNU if_fake_request ABI mismatch");
     ```
   - 绑定 peer 后，对 `fethX` 赋 `host_mac`、两端设 `MTU = 1500` 并同时 `IFF_UP`（`feth` 仅在绑定 peer 且双端 `IFF_UP` 后链路状态才会变为 `IFM_ACTIVE`）；销毁时对两接口分别调用 `SIOCIFDESTROY`。

3. **BPF 严格初始化顺序与帧格式约束（绑定至 `fethY`）**：
   macOS 15.3 默认 `debug.bpf_maxbufsize = 524288`（512 KB），且 `BIOCSBLEN` / `BIOCPROMISC` 有严格调用时序与缓冲长度契约，必须按以下顺序执行：
   1. 遍历打开 `/dev/bpf0`..`/dev/bpf255`（跳过 `EBUSY`）；
   2. **先于 `BIOCSETIF`** 调用 `u_int blen = 524288; ioctl(fd, BIOCSBLEN, &blen);`，并**读回内核实际写入的 `blen`**（或再调 `BIOCGBLEN`），按该精确值 `malloc` 读缓冲；此后每次 `read(bpf_fd, buf, blen)` 传入的长度**必须严格等于 `blen`**（不匹配会直接报 `EINVAL`）；
   3. 依次设置 `BIOCIMMEDIATE = 1`（即时唤醒）、`BIOCSHDRCMPLT = 1`（保留原始源 MAC）、**`BIOCSSEESENT = 0`**（禁止读回本进程 `write()` 注入的帧，杜绝 L2 回环风暴）；
   4. 调用 `BIOCSETIF` 绑定至 `fethY`；
   5. **晚于 `BIOCSETIF`** 调用无参 `ioctl(fd, BIOCPROMISC, NULL)`（`_IO('B', 105)`）启用混杂模式捕获 ARP/DHCP 帧；
   6. 通过 `fcntl(fd, F_SETFL, flags | O_NONBLOCK)` 将 `bpf_fd` 设为非阻塞模式（macOS 默认 `BIOCSRTIMEOUT == 0` 会无限期阻塞 `read()`），配合自唤醒管道交由 `poll()`/`kqueue()` 调度。

4. **双线程异步并发模型与精确拆装包**：
   - **线程 1（USB 异步事件与控制面线程，高优先级）**：
     - 循环执行 `libusb_handle_events_timeout_completed()`；启动时预提交 **16–32 个异步 RX `libusb_transfer`**（每个缓冲大小为 `host_max_transfer_size`）形成接收流水线；
     - **RNDIS 多包聚合拆解（防 `+8` 错位与 `uint32_t` 溢出）**：遵循 `[MS-RNDIS]` 2.2.21，`DataOffset` 是从消息第 8 字节起算的偏移（标准无 OOB 值为 `36`，帧起始地址为 `buf + offset + 8 + data_offset`）：
       ```c
       // 循环条件：offset + 44 <= transferred
       if (msg_type != REMOTE_NDIS_PACKET_MSG || msg_len < 44 || msg_len > transferred - offset) break;
       if (data_offset < 36 || data_offset > msg_len - 8 || data_len > msg_len - 8 - data_offset) break;
       const uint8_t *eth_frame = buf + offset + 8 + data_offset;
       // 每次 write(bpf_fd, eth_frame, data_len) 仅写入单个不含 bpf_hdr 的裸以太网帧
       offset += msg_len; // MessageLength 已含尾部对齐 padding；遇全 0 尾块即终止本 transfer 解析
       ```
     - 回调内校验以太网帧长 **`14 <= data_len && data_len <= 1518`**（防 XNU `bpfwrite` 报 `EMSGSIZE`），完成拆包与单帧 `write(bpf_fd, ...)` 后立刻重提交该 RX transfer（越界帧计入 `drops`）。
   - **线程 2（BPF 读线程，可唤醒非阻塞）**：
     - 创建自唤醒管道 `stop_pipe[2]`，`bpf_fd` 已设 `O_NONBLOCK`（配合 `BIOCIMMEDIATE = 1`）；线程 2 使用 **`poll()` / `kqueue()` 同时监听 `{ bpf_fd, stop_pipe[0] }`**，就绪后再以精确长度 `blen` 调用 `read(bpf_fd, buf, blen)`；
     - 返回块中包含 1～N 个带 `struct bpf_hdr` 头的以太网帧，按 `p += BPF_WORDALIGN(bh->bh_hdrlen + bh->bh_caplen)`（4 字节对齐）循环提取裸帧 `(uint8_t *)bh + bh->bh_hdrlen`（长度 `bh->bh_caplen`）；
     - 封装前校验 **`44 + bh->bh_caplen <= dev_max_transfer_size`**（超限计入 `drops`，严禁越界写缓冲），从预分配 **TX 缓冲池**取槽封装 44 字节 `REMOTE_NDIS_PACKET_MSG` 头（**`DataOffset = 36`**，`MessageLength = 44 + bh->bh_caplen`），为所有异步 TX `libusb_transfer` 统一设置 **`LIBUSB_TRANSFER_ADD_ZERO_PACKET`**（解决 `44 + eth_len` 恰好为 USB 2.0 `512B` / USB 3.x `1024B` 整数倍时无 ZLP 引发的 `dwc3` 控制器数秒卡顿），异步提交至 Bulk OUT 端点（TX 池满时短暂背压等待而非无限分配内存）。
   - **确定性无锁停机与异步排空序列（杜绝死锁与 Use-After-Free）**：
     1. 向 `stop_pipe[1]` 写入 1 字节，线程 2 立即从 `poll()`/`kqueue()` 唤醒退出并安全 `pthread_join`，确保不再提交新 TX transfer；
     2. 设置原子停机标志后调用 **`libusb_interrupt_event_handler(ctx)`** 唤醒线程 1；
     3. 若非物理拔线（`!= LIBUSB_ERROR_NO_DEVICE`），在线程 1 内提交 `200ms` 短超时 `REMOTE_NDIS_HALT_MSG`；
     4. 对全部在途 RX / TX / Interrupt transfer 调用 **`libusb_cancel_transfer()`**，持续驱动 `libusb_handle_events_timeout_completed()` **直至 `in_flight_count == 0`**（确保所有 `LIBUSB_TRANSFER_CANCELLED` 回调排空，避免 `IOUSBHost` 回调写入已释放内存触发 `EXC_BAD_ACCESS`）；
     5. 退出并 `pthread_join` 线程 1，最后依次释放 transfer 缓冲池、`libusb_release_interface`、`libusb_close` 与 `close(bpf_fd)` / `close(stop_pipe[...])`。
   - **统计采集**：热路径仅使用原子整数（`atomic_uint64_t`）累加 `rx_bytes`、`tx_bytes`、`rx_packets`、`tx_packets`、`drops`，由控制面每 1 秒通过 `rndis_bridge_read_stats()` 拉取计算速率。

### 4.3 macOS 网络服务注册、公网 DNS 与双网卡隔离（`NetworkConfigManager`）

1. **严格建链顺序**：
   必须先完成「RNDIS 握手 → 创建 `fethX`/`fethY`、赋 `host_mac`、绑定 peer、双端 `IFF_UP` 确认 `IFM_ACTIVE`、启动 BPF 转发线程」，**最后**再执行 `SCPreferences` 注册与拉起 DHCP，确保 `IPConfiguration` 检测到有效载波。
2. **持久化 `SCPreferences` 三元组注册与 DHCP 双保险**：
   - 通过 `SCPreferencesCreate` + `SCPreferencesLock` 原子写入完整三处路径（清理时同样逆序删除这三处）：
     1. `/NetworkServices/<UUID>`：写入顶层 `UserDefinedName = "Android-USB-Mac"`，以及子字典：
        - `Interface`: `DeviceName = "<fethX>"`、`Hardware = "Ethernet"`、`Type = "Ethernet"`、`UserDefinedName = "Android-USB-Mac"`；
        - `IPv4`: `ConfigMethod = "DHCP"`；
        - `IPv6`: 默认 `ConfigMethod = "Off"`（避免伪网卡无上游 IPv6 时的无效 RA 等待与双栈抖动；保留后续可配置项）；
        - **`DNS`（防止穿透 FlClash TUN 的关键配置）**：默认显式写入国内高可用公网 IPv4 DNS **`ServerAddresses = ["223.5.5.5", "119.29.29.29"]`**（设置页支持自定义或切回 DHCP DNS）；
        - `Proxies`: 注册前先读取当前 `State:/Network/Global/Proxies`，若存在启用且指向本机回环（`127.0.0.1` / `localhost`）的代理配置，自动克隆继承至新服务字典（否则写 `{}`），兼容 FlClash 系统代理模式与 TUN 双开模式（避免置顶后清空 `127.0.0.1:7890` 全局系统代理）。
     2. **Set 软链接（`__LINK__`）**：调用 `SCPreferencesPathSetLink(prefs, "/Sets/<CurrentSet>/Network/Service/<UUID>", "/NetworkServices/<UUID>")`——`configd` 仅遍历此链接来实例化 `Setup:/Network/Service/<UUID>`，缺失将导致服务完全不生效；
     3. **锁死最高服务优先级**：读取 `/Sets/<CurrentSet>/Network/Global/IPv4/ServiceOrder`，移除已存在的本服务 UUID 后**固定插入索引 `0`**，随后执行 `SCPreferencesCommitChanges` 与 `SCPreferencesApplyChanges`。
   - **等待 `configd` 原生完成 DHCP（严禁混用 `ipconfig set` 反注销持久化服务）**：写全 `SCPreferences` 三元组（含 `__LINK__`）且 `fethX` 已处于 `IFM_ACTIVE` 时，`configd` 会原生驱动 `<UUID>` 完成 DHCP（含强制 ARP 冲突探测耗时约 **`1.5s–3.0s`**）。提交后监听 `SCDynamicStore` `State:/Network/Service/<UUID>/IPv4`，将等待超时放宽至 **`6s–8s`**。若超时仍未拿到租约，优先通过 `SCPreferencesPathSetValue` 触发一次该服务的 DHCP 重协商（在 Phase 0 `exp3_scprefs_test` 实测确认原生耗时）；**严禁在持久化 `<UUID>` 服务存活期对其混用 `ipconfig set <fethX> DHCP`**（会反注销 `<UUID>` 服务并替换为不在 `ServiceOrder[0]` 内且无公网 DNS 的临时服务）。
   - **原生 `CDC-NCM` 服务所有权隔离与 IPv4-only 基线**：若当前为系统 `AppleUSBNCM` 接管的 `enX`，`NetworkConfigManager` **绝不新建、也绝不删除**系统的 `/NetworkServices/<SystemUUID>`，仅备份原 `ServiceOrder` 索引、原 `DNS` 与原 **`previousIPv6`** 至 `state.json`，临时将其置顶、写入公网 DNS 并同步临时设为 **`IPv6 = ["ConfigMethod": "Off"]`**（防止 5G 原生公网 IPv6 直接穿透纯 IPv4 的 FlClash TUN），断开时精确还原。
3. **`pf` 独立子锚点防公网 IPv6 抢跑与泄漏（零修改 `en0`）**：
   - macOS 的 IPv4 `ServiceOrder[0]` 不控制 IPv6 路由表，且本机 FlClash TUN（`utun4`）为纯 IPv4 TUN、`inet6` 路由表无 `utun4` 路由。无论是 `en0` 连接开启 SLAAC/RA 的无公网实验路由器，还是 `CDC-NCM` 下运营商 5G 下发公网 IPv6，双栈流量均会绕过 FlClash 发生泄漏或 Happy Eyeballs 卡顿。
   - **解决方案**：严守“零修改 `en0` 配置”红线与“严禁刷写 `/etc/pf.conf` 主规则集”约束，将子锚点迁入系统 `/etc/pf.conf` 默认预挂载的 `anchor "com.apple/*"` 通配空间——命名 **`com.apple/com.androidusbmac`**。只要检测到 FlClash TUN 在线且未接管 IPv6 路由（或按配置开启），由 `HelperDaemon` 执行：
     ```pf
     block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }
     ```
     （`block return` 对 TCP 直接回 `TCP RST`、对 UDP 回 `ICMPv6 Unreachable`，双栈回退 `< 1ms` 且覆盖 NAT64 前缀；完全不触碰 `en0` 配置，100% 放行 `fe80::/10`、组播 `ff00::/8` 与局域网二层抓包/注入。）
   - **启用与引用计数 Token 回滚闭环**：macOS 默认 `pf` 处于 `Disabled` 状态，必须通过 **`pfctl -E -a com.apple/com.androidusbmac -f -`** 一步加载规则并递增启用引用计数，从 `stderr` 解析 `Token : <uint64>` 持久化为 `state.json -> pfToken: String?`；拔线、暂停、休眠或崩溃重启自检时依次执行 **`pfctl -a com.apple/com.androidusbmac -F all`** 与 **`pfctl -X <pfToken>`**（若跨重启内核 Token 已失效则忽略 `EINVAL`；**严禁调用 `pfctl -d`** 关停系统防火墙/共享的 `pf` 实例）。
4. **`SCDynamicStore` 动态监听与安全告警**：
   - 监听 `Setup:/Network/Global/IPv4`、`State:/Network/Global/IPv4` 及接口地址变化：
     - **优先级防漂移（带滑窗熔断）**：勾选「保持 USB 为最高网络优先级」时，若 `ServiceOrder[0]` 被外部变动且 USB 仍处于已连接状态，防抖（1s）自动重新置顶；增加滑窗熔断（**30 秒内连续触发 ≥ 3 次则暂停抢占并在 UI 弹告警**），防与企业 VPN 客户端互抢写风暴；
     - **通用前缀网段重叠告警（适配 Android 11+ 随机子网）**：通过 `getifaddrs()` 对 `fethX` 与所有活跃物理接口执行通用前缀重叠检测 `(ip1 & min(mask1, mask2)) == (ip2 & min(mask1, mask2))`；命中时在菜单栏告警并优先引导：**“检测到与实验网卡网段重叠，请在手机端关闭并重新打开一次「USB 网络共享」（ColorOS 将自动重新随机分配新网段）”**。

### 4.4 与 Mac 端 FlClash 共存机制与双探针诊断（`ConnectivityProbe`）

1. **零冲突共存与防 DNS 穿透原理**：
   - **为何必须配置公网 DNS（`223.5.5.5` / `119.29.29.29`）**：OPPO DHCP Option 6 下发的 DNS 为手机私网网关（如 `192.168.x.1`），而 FlClash TUN 拆分路由显式排除了全部 RFC 1918 私网（且 `fethX` 自身 `/24` 直连路由优先级更高）。若继承私网 DNS，查询包将 100% 绕过 FlClash `utun` 的 `dns-hijack: [any:53]` 直达手机运营商 DNS，导致 Fake-IP 与 `DOMAIN-SUFFIX`/`GEOSITE` 分流全面失效。写入公网 DNS 后：
     - **FlClash TUN 开启时**：发往 `223.5.5.5:53` 的包命中公网拆分路由进入 `utun`，被 `any:53` 100% 劫持并返回 `198.18.x.x` Fake-IP，分流零泄漏；
     - **FlClash TUN 关闭时（纯 5G 直连）**：发往 `223.5.5.5:53` 的包直接经默认网关 `fethX` 走 OPPO 5G 访问阿里公共 DNS，直连同样畅通。
   - **路由切换与存量长连接说明**：Mihomo 内核的 `auto-detect-interface: true` 通过 BSD `AF_ROUTE` 监听无 `RTF_IFSCOPE` 的 `0.0.0.0/0` 默认路由变更。`fethX` 置顶后新建代理连接会立即切至 `fethX`；若切换瞬间 `en0` 仍保持 `UP` 状态，此前已 `IP_BOUND_IF` 绑定在 `en0` 上的存量代理复用长连接可能短时冻结（30–60s），需通过双探针准确识别并提示用户。
2. **精确 FlClash TUN 判定与双探针诊断模型**：
   - **精确 FlClash TUN 在线检测（杜绝 `utun0`–`utun3` 假阳性）**：macOS 15.3 系统服务常驻 `utun0`～`utun3`（均为 `UP,RUNNING`），绝不能仅按 `utun*` 存在性判断。必须同时满足：① `utun*` 处于 `IFF_UP | IFF_RUNNING`；② 持有有效 `AF_INET` 地址（典型 `198.18.0.0/15` 或非空 IPv4）；③ 在 `sysctl(NET_RT_DUMP2)` 路由表中持有公网拆分路由（如 `1.0.0.0/8` 或 `0.0.0.0/1`）。
   - **底层链路探针（`USB Direct Probe`）**：Socket 经 `setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &fethX_idx, ...)` 强绑 `fethX` 时**严禁传入域名**（否则 `mDNSResponder` 经 FlClash `utun` 返回 `198.18.x.x` Fake-IP 会导致强绑发往 5G 基带 100% 超时黑洞）；必须仅探测 **DHCP 网关 IP** 与国内高可用公网 IPv4 字面量（**`223.5.5.5:443` / `119.29.29.29:443`** TCP 握手，零 DNS 解析），验证 **USB 5G 物理通道本身**；
   - **系统默认栈探针（`System Stack Probe`）**：不绑网卡，按正常 DNS + HTTP/HTTPS 流程默认探测国内外双通端点（如 `http://connectivitycheck.platform.hicloud.com/generate_204` 或 `https://www.qualcomm.cn/generate_204`），避免关闭 FlClash 纯 5G 直连时因墙外域名误报故障；仅在检测到 FlClash TUN 在线时附加海外连通性参考；
   - **精准排障提示**：
     - 底层探针通 + 系统探针首轮超时 + `en0` 在线 + FlClash TUN 在线：提示**“USB 5G 已就绪，存量代理连接仍在切换，可在 FlClash 点击「关闭连接」立即生效或等待自动重连”**；
     - 底层探针通 + 系统探针持续不通：提示**“USB 5G 通道正常，请检查 Mac 端 FlClash 节点或 DNS 设置”**。

### 4.5 可选 ADB 自动触发增强（`ADBTriggerController`）

1. **为何放在用户态 App 而非 root Helper**：
   - Android USB 调试授权密钥位于当前登录用户的 `~/.android/adbkey`；由 root Helper 调用 `adb` 会生成新密钥并在 OPPO 手机上反复弹出授权框、破坏信任关系。
2. **跨进程闭环触发、冷却期防循环与 ColorOS 15 兼容回退**：
   - **15 秒手动关闭冷却期（`recentDisconnectCooldown`）**：`HelperDaemon` 按设备 `SerialNumber` / 物理端口 `locationID` 记录最近一次从 `Connected` 退出的时间戳。若用户在手机通知栏**手动关闭**「USB 网络共享」导致设备重枚举为普通充电/MTP+ADB 模式，只要距上次 `Connected` 退出不足 **15 秒**，直接静默停留在 `WaitingUserToggle`，**绝不反手用 ADB 重新打开共享，也不弹通知打扰**；
   - **跨进程触发闭环**：超过冷却期且检测到 Android 设备无 RNDIS/NCM 接口时，若存在已连接的 App IPC 客户端且用户开启了 ADB 增强，Helper 下发 `adbTriggerRequested(usbSerial, locationID)`（若无活跃 IPC 客户端则直接转入 `WaitingUserToggle`，不挂死）；
   - **避免抢跑 macOS 配件授权弹窗**：App 收到触发请求后，先检查本地 `adb` 可用性（`/opt/homebrew/bin/adb`、`PATH` 或自定义路径），等待 `adb devices` 出现处于 `device`（已授权）状态的设备后再开始计时（避免 500ms 硬超时抢跑 Apple Silicon“允许配件连接？”系统弹窗）；
   - **命令与 ColorOS 15 `SecurityException` 平滑回退**：
     1. 优先执行 **`adb -s <serial> shell svc usb setFunctions rndis`**（Android `UsbManager.SETTABLE_FUNCTIONS` 仅允许单一功能位且不包含 `FUNCTION_ADB`，传入 `rndis,adb` 在 Android 9–15 上会 100% 抛 `IllegalArgumentException`；USB 调试已开启时传入 `rndis`，系统 `UsbDeviceManager` 会在内部自动保留 `,adb` 功能位），等待最多 3 秒观察接口出现；
     2. 若在未 Root 的 ColorOS 15 上返回非 0 退出码或 stderr 命中 `SecurityException`（`MANAGE_USB` 权限拦截），立即停止重试，可选执行公开标准隐式 Action **`adb -s <serial> shell am start -a android.settings.TETHER_SETTINGS`**（返回非 0 再回退 `-a android.settings.WIRELESS_SETTINGS`）辅助拉起手机共享设置页，避免硬编码内部类名在 ColorOS 15 上抛 `SecurityException` / `ActivityNotFoundException`；
     3. 无论何种失败（未装 `adb`、未开调试、未授权、被系统拦截或超时），App 均向 Helper 回报 `adbTriggerCompleted(outcome)`，并在 Mac 端仅弹出一次温和系统通知：“请在 OPPO 手机通知栏手动开启「USB 网络共享」”，绝不后台循环轰炸。

---

## 五、特权守护进程与安全 IPC 设计

MVP 阶段聚焦稳定性与零过度设计，**直接采用标准 `launchd` Daemon + `launchd` Socket Activation（Unix Domain Socket）+ 长度前缀 JSON 帧协议**（移除首期不需要的 `NSXPCConnection` 双后端抽象；待未来引入付费 Developer ID 签名公证时再按需演进至 `SMAppService.daemon`）。

| 设计维度 | MVP 落地规范 |
| :--- | :--- |
| **守护进程部署** | 二进制安装至 `/Library/PrivilegedHelperTools/com.androidusbmac.helper`（`root:wheel`，`0755`），静态链接 `libusb-1.0.a`；由 `/Library/LaunchDaemons/com.androidusbmac.helper.plist` 托管，**配置 `RunAtLoad = true` 与 `KeepAlive = true`**（确保断电崩溃重启后即使未打开菜单栏 App 也能立即执行 `state.json` 孤儿回滚与自动建链） |
| **Socket 托管与权限** | 由 `com.androidusbmac.helper.plist` 的 `Sockets` 字典创建 `/var/run/android-usb-mac.sock`，**严格使用十进制整数** `SockPathOwner = 0`、`SockPathGroup = 80`（`admin` GID，严禁写 `<string>admin</string>`）、`SockPathMode = 432`（八进制 `0660` 的十进制值，严禁写 `0660`）；`HelperIPCServer` 启动时调用 `<launch.h>` 的 **`launch_activate_socket("ipc", &fds, &cnt)`** 接管监听句柄 |
| **C 层客户端鉴权** | 在 `CRNDISBridge` 中定义 `#define __APPLE_API_UNSTABLE 1` 封装 `verify_peer_credentials(int fd)`：**`getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len)`**（严禁误传 `SOL_SOCKET`，其 `0x0001` 实为 `SO_DEBUG` 会致鉴权绕过），严格断言 `rc == 0 && len == sizeof(struct xucred) && cred.cr_version == XUCRED_VERSION`；每次 `accept()` 动态调用 `SCDynamicStoreCopyConsoleUser(store, &consoleUID, nil)` 并**显式过滤 `name == nil \|\| name == "loginwindow"`**（仅单独放行真实进程 `cred.cr_uid == 0` 用于 root 维护脚本）；对非 0 `ConsoleUserUID` 调用 **`<membership.h>` 的 `mbr_uid_to_uuid` + `mbr_gid_to_uuid(80)` + `mbr_check_membership`** 校验 `admin` 组资格（彻底规避 `xucred.cr_groups[16]` 截断误拒） |

```xml
<!-- /Library/LaunchDaemons/com.androidusbmac.helper.plist 关键契约 -->
<key>RunAtLoad</key>
<true/>
<key>KeepAlive</key>
<true/>
<key>Sockets</key>
<dict>
    <key>ipc</key>
    <dict>
        <key>SockFamily</key><string>Unix</string>
        <key>SockPathName</key><string>/var/run/android-usb-mac.sock</string>
        <key>SockPathOwner</key><integer>0</integer>
        <key>SockPathGroup</key><integer>80</integer> <!-- admin gid=80，严禁写 <string>admin</string> -->
        <key>SockPathMode</key><integer>432</integer> <!-- 八进制 0660 的十进制值，严禁写 0660 -->
    </dict>
</dict>
```

**完整双向 IPC 协议（4 字节大端长度前缀 + UTF-8 JSON）**：
- **App → Helper 命令**：
  - `setEnabled(Bool)`：开启/暂停接管；
  - `updateConfig(AppConfig)`：同步「保持最高优先级」「DNS 策略（默认公网 / 自定义 / DHCP）」「启用 `pf` IPv6 防泄漏」「是否启用 ADB 增强」等设置；
  - `adbTriggerCompleted(ADBTriggerOutcome)`：回报本次用户态 ADB 触发结果（成功 / 拦截回退 / 未授权 / 无 `adb` / 超时）；
  - `runDiagnostics()`：立即执行双探针诊断并返回结构化结果；
  - `resetNetworkState()`：触发幂等网络清理与回滚。
- **Helper → App 推送事件**：
  - `stateChanged(ConnectionSnapshot)`：状态机状态、设备型号、协议类型（RNDIS/NCM）、网卡名（`fethX`/`enX`）、获取到的 IPv4/网关/DNS、当前系统主出口 `PrimaryInterface`、`pf` 锚点状态与 FlClash TUN 精确在线态；
  - `adbTriggerRequested(usbSerial, locationID)`：请求用户态 App 执行单次 ADB 共享触发；
  - `metricsUpdated(TrafficMetrics)`：每秒实时 `rxBps`、`txBps`、累计流量、丢包计数；
  - `warningRaised(DiagnosticWarning)`：网段冲突（含重开共享建议）、存量代理连接切换提示、USB 断开异常等。

---

## 六、状态机、生命周期与崩溃/休眠自愈

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> DeviceDetected: "USB 接入 OPPO/Android 设备"
    DeviceDetected --> NegotiatingLink: "已发现 RNDIS / CDC-NCM 接口"
    DeviceDetected --> WaitingUserToggle: "冷却期内(15s) / 无活跃 IPC / 未开 ADB 增强"
    DeviceDetected --> AdbTriggering: "超冷却期 且 有活跃 App 且 开启 ADB 增强"
    AdbTriggering --> NegotiatingLink: "出现 RNDIS / NCM 接口"
    AdbTriggering --> WaitingUserToggle: "ColorOS 拦截 / 未授权 / 超时 (回退通知)"
    WaitingUserToggle --> NegotiatingLink: "用户手动开启 USB 共享"
    NegotiatingLink --> ConfiguringNetwork: "RNDIS 握手+feth/BPF就绪 或 原生 NCM enX就绪"
    ConfiguringNetwork --> Connected: "SCPreferences 三元组置顶 + DHCP 获取 IP + pf 锚点"
    Connected --> Disconnecting: "拔线 / 手机关共享 / 用户暂停 / 系统即将休眠"
    Disconnecting --> Idle: "逆序原子清理完成 (记录 15s 冷却时间戳)"
    NegotiatingLink --> Error: "握手 / feth / BPF 失败"
    ConfiguringNetwork --> Error: "DHCP / 服务注册失败"
    Error --> Idle: "清理状态并等待下次重试"
```

### 崩溃自愈、所有权隔离与休眠恢复（`StateStore`）
- **持久化快照路径**：`/var/db/android-usb-mac/state.json`，采用明确的所有权模型记录：
  - `registeredSetID: String`：记录注册时的网络位置 ID（如 `CurrentSet`），回滚时对 `registeredSetID` 与当前 `CurrentSet` **同时清理**，防连接期间切换 macOS 网络位置导致原 Set 残留悬空 `__LINK__`；
  - `serviceOwnership`：
    - `ownedVirtualService(uuid, hostIf, bpfIf)`：RNDIS 模式自建的 `fethX`/`fethY` 与 `SCPreferences` 服务；
    - `borrowedNativeService(uuid, bsdName, previousOrderIndex, previousDNS, previousIPv6)`：原生 `CDC-NCM` 模式借用的系统自有服务（绝不删除其服务实体，断开时精确还原 `ServiceOrder`、`DNS` 与 `IPv6`）；
  - `originalFakeSysctls`：修改前记录的 `hwcsum`、`bsd_mode`、`nxattach`、`tso_support`、`fcs`、`trailer_length` 原值；
  - `pfToken: String?`：加载 `com.apple/com.androidusbmac` 时由 `pfctl -E` 返回的启用引用计数 Token（跨重启失效时忽略 `EINVAL`）；
  - `protocolMode`（`rndis` / `ncm`）。
- **逆序原子清理步骤（拔线 / 退出 / 暂停 / 休眠前 / 一键重置）**：
  1. 若已加载 `pf` 锚点，依次执行 `pfctl -a com.apple/com.androidusbmac -F all` 与 `pfctl -X <pfToken>`（释放启用引用计数，严禁调用 `pfctl -d`；Token 失效则忽略 `EINVAL`）；
  2. RNDIS 模式下按 §4.2.4 确定性停机与异步排空序列执行：写 `stop_pipe[1]` 唤醒并 `pthread_join` BPF 读线程 → `libusb_interrupt_event_handler` 唤醒线程 1 → 非拔线态发 `200ms` 超时 `REMOTE_NDIS_HALT_MSG` → 取消全部在途 transfer 并排空至 `in_flight_count == 0` → 释放缓冲池、`libusb_release_interface`、`libusb_close` 与 `close(bpf_fd)`；
  3. 按 `serviceOwnership` 同时针对 `registeredSetID` 与当前 `CurrentSet` 回滚 `SCPreferences` 并提交应用：
     - `ownedVirtualService`：逆序移除 `ServiceOrder` 中的 `uuid`、删除 `/Sets/<SetID>/Network/Service/<UUID>`（`__LINK__`）及 `/NetworkServices/<UUID>`；
     - `borrowedNativeService`：保留系统服务实体，精确还原其原 `ServiceOrder` 位置、原 `DNS` 与原 `IPv6` 配置；
     （原 Wi-Fi `en0` 服务**全程零修改**，系统立即平滑回落）
  4. RNDIS 模式下调用 `SIOCIFDESTROY` 销毁 `fethX` 与 `fethY`；
  5. 调用 `if_nameindex()` 检查系统是否仍存在其他非本工具创建的 `feth*` 接口；**仅当系统无其他活跃 `feth*` 时**，才将 `net.link.fake.{hwcsum, bsd_mode, nxattach, tso_support, fcs, trailer_length}` 还原为 `originalFakeSysctls`，避免误伤其他虚拟网络工具；
  6. 清除 `state.json`。
- **合盖休眠与唤醒自愈（`IORegisterForSystemPower`）**：
  - `HelperDaemon` 注册系统电源事件监听并严格穷举应答契约：
    - `kIOMessageCanSystemSleep`：立即调用 `IOAllowPowerChange(rootPort, Int(bitPattern: messageArgument))` 放行（不做拆链，防被其他应用否决休眠时白断网；漏答会导致系统空闲休眠挂起 **30 秒**）；
    - `kIOMessageSystemWillSleep`：同步执行上述逆序原子清理（依赖确定性非阻塞停机在数百毫秒内完成），完成后再调用 `IOAllowPowerChange` 放行休眠，防止唤醒后置顶 `fethX` 沦为死网卡黑洞；
    - `kIOMessageSystemHasPoweredOn`：延迟 `500ms` 重新扫描 USB 总线按需重建链路；对 `kIOMessageSystemWillPowerOn`、`kIOMessageSystemHasPoweredOn`、`kIOMessageSystemWillNotSleep` **严禁调用 `IOAllowPowerChange`**；其余消息直接 `break`。
- **启动自检**：`com.androidusbmac.helper` 每次启动时（由 `RunAtLoad = true` 保证，无需等待用户打开 UI）首先读取 `state.json`，若发现上次异常崩溃或断电遗留的孤儿 `feth` 接口、`pf` 锚点或 `SCPreferences` 条目，立即执行一次幂等清理后再进入 `Idle` 监听态。

---

## 七、SwiftUI 菜单栏应用交互架构

- **菜单栏图标（`MenuBarExtra` `.window` 风格，`LSUIElement = true`）**：
  - 未连接 / 等待共享：线性 USB 图标（低对比度灰）；
  - 连接/协商中：脉动状态图标；
  - 已连接：实心高亮图标 + 可选紧凑实时速率（固定等宽数字字体避免图标抖动）；
  - 异常/告警：带小圆点徽标提示。
- **下拉面板（Popover，克制极简）**：
  1. 顶部栏：连接状态标题 + 一键开启/暂停 Toggle；
  2. 指标行：实时 `↓ / ↑` 速率（仅已连接时活跃）；
  3. 详情卡片：手机型号（如 `OPPO Find X9 Pro`）、协议（`RNDIS` / `CDC-NCM`）、USB 网卡与 IPv4/DNS、系统主默认出口（`PrimaryInterface`）、FlClash TUN 精确在线标识；
  4. 动态告警条（仅存在异常时渲染）：例如网段重叠提醒（附重开共享指引）、存量代理连接切换提示、手动开启共享提示、双探针排障结果；
  5. 底部快捷入口：`运行诊断`、`设置...`、`退出`。
- **设置窗口（`Settings` Scene）**：
  - **macOS 15 焦点与状态管理规范**：`MenuBarView` 中使用 `@Environment(\.openSettings) private var openSettings`（避免 `LSUIElement = true` 下 `SettingsLink` 打开的设置窗藏于前台应用背后失焦），点击“设置...”时依次执行 `NSApp.activate(ignoringOtherApps: true)`（必要时临时切 `.regular` 并在设置窗关闭时切回 `.accessory`）与 `openSettings()`，并收起 Popover；`AppViewModel` 明确标注 **`@MainActor @Observable final class AppViewModel`**（摒弃旧版 `ObservableObject`，严禁在 `@Observable` 类内使用 `@AppStorage`，持久化配置统一经 IPC 与 Helper 同步）。
  - 开机自动启动（`SMAppService.mainApp`，基于 `/Applications/AndroidUSBMac.app` 签名 Bundle）；
  - 保持 USB 为最高网络优先级（默认开启）；
  - DNS 配置策略：默认公网防穿透（`223.5.5.5, 119.29.29.29`，推荐用于 FlClash TUN）/ 自定义 IPv4 DNS / 继承 DHCP DNS；
  - USB 激活时自动开启 `pf` 公网 IPv6 防泄漏锚点（默认开启，零修改 `en0`）；
  - 可选增强：开启「尝试通过 ADB 自动开启 USB 网络共享」+ 显示当前 `adb` 检测状态与路径；
  - 维护工具：导出诊断日志、一键重置网络状态。

---

## 八、工程目录结构与模块边界

```text
Android-USB-Mac/
├── AGENTS.md                            # 大模型与协作者快速入口（红线约束 / 命令 / 索引）
├── README.md                            # 项目简介、环境前置依赖与快速开始
├── docs/
│   ├── README.md                        # 文档索引与架构章节 -> 代码模块映射
│   ├── requirements.md                  # 已确认需求文档 (v1.0)
│   ├── architecture.md                  # 本技术架构设计文档 (v3.0)
│   ├── runbooks/
│   │   └── phase0-verification.md       # 编码前最小可行性验证手册
│   └── archive/
│       ├── research-report.md           # 前期调研报告
│       ├── arch-review-v1.md            # v1.0 一轮实机核验报告
│       └── arch-review-v2.md            # v2.0 二轮实机核验报告
├── Package.swift                        # SwiftPM 工程定义 (macOS 15+, arm64, 静态链接 libusb-1.0.a)
├── Sources/
│   ├── CRNDISBridge/                    # C17 高性能数据面静态库
│   │   ├── include/
│   │   │   └── rndis_bridge.h           # 暴露给 Swift 的稳定 C ABI（启停 / 原子统计 / peer 鉴权）
│   │   ├── rndis_protocol.c             # RNDIS 串行控制状态机 / OID / 多包聚合拆装包 (DataOffset+8)
│   │   ├── usb_async.c                  # libusb-1.0.a 异步 RX/TX 池 / 原生 IAD API / auto_detach=0 / ZLP
│   │   ├── feth_bpf.c                   # net.link.fake 6 项校验 / 显式 feth10..98 / 160B SIOCSDRVSPEC / O_NONBLOCK BPF
│   │   ├── peer_auth.c                  # SOL_LOCAL + LOCAL_PEERCRED + mbr_check_membership + loginwindow 过滤
│   │   └── bridge_engine.c              # stop_pipe + poll/kqueue 双线程、libusb 取消排空与原子统计
│   ├── SharedIPC/                       # App 与 Helper 共享的数据模型与长度前缀 JSON IPC 协议 (全量 Sendable)
│   │   ├── IPCMessages.swift
│   │   ├── AppConfig.swift
│   │   └── ConnectionModels.swift
│   ├── HelperDaemon/                    # root launchd 特权守护进程 (@main + SerialExecutor Actor)
│   │   ├── HelperDaemonMain.swift       # @main 入口 + dispatchMain()
│   │   ├── HelperCoordinator.swift      # 自定义 DispatchQueueExecutor Actor 核心状态机
│   │   ├── USBDeviceMonitor.swift       # IOUSBHostDevice 热插拔 + NCM 异步反查 + 完整休眠应答契约
│   │   ├── NetworkConfigManager.swift   # SCPreferences 三元组 + 6s-8s DHCP + Proxies 继承 + com.apple/com.androidusbmac
│   │   ├── ConnectivityProbe.swift      # 纯 IP 字面量 Direct Probe + 双通 Stack Probe + 路由表检测
│   │   ├── StateStore.swift             # registeredSetID / pfToken / owned & borrowed 快照与幂等清理
│   │   └── HelperIPCServer.swift        # launch_activate_socket("ipc") 服务端
│   ├── AndroidUSBMacApp/                # 登录用户态 SwiftUI 菜单栏应用
│   │   ├── AndroidUSBMacApp.swift
│   │   ├── MenuBarView.swift            # MenuBarExtra + openSettings 聚焦激活
│   │   ├── SettingsView.swift
│   │   ├── ADBTriggerController.swift   # 可选用户态 ADB 触发 (rndis + TETHER_SETTINGS 隐式 Action 回退)
│   │   ├── HelperIPCClient.swift
│   │   └── AppViewModel.swift           # @MainActor @Observable
│   └── RNDISBridgeCLI/                  # Phase 1 数据面独立 CLI PoC 启动器
│       └── main.swift
├── Packaging/
│   ├── Info.plist                       # AndroidUSBMac.app 元数据 (CFBundleIdentifier, LSUIElement=true)
│   ├── bundle-app.sh                    # 复制至 /Applications/AndroidUSBMac.app 并稳定签名 (自签证书/带 identifier ad-hoc)
│   ├── com.androidusbmac.helper.plist   # RunAtLoad+KeepAlive + SockPathGroup=80 / SockPathMode=432
│   ├── install-helper.sh                # 一键安装 Helper (root:wheel 0755) 与加载 launchd
│   └── uninstall-helper.sh              # 干净卸载与网络/pf 引用计数回滚脚本
├── Tests/
│   ├── CRNDISBridgeTests/               # RNDIS DataOffset+8 / 溢出边界 / BPF_WORDALIGN 单测
│   ├── SharedIPCTests/                  # IPC 编解码、15s 冷却期与状态机流转单测
│   └── HelperDaemonTests/               # 状态机、冷却期、网段重叠与 state.json 幂等回滚纯逻辑单测
└── experiments/
    └── phase0/                          # 编码前硬件与内核最小验证实验代码（不纳入 Package.swift）
```

---

## 九、关键风险点与缓解策略

| 风险点 | 影响等级 | 缓解策略 |
| :--- | :---: | :--- |
| **XNU `if_fake_request` 160B ABI 跨大版本变动导致 `SIOCSDRVSPEC` 报 `EINVAL`** | 高 | 源码中 `_Static_assert(sizeof == 0xa0)` 严格校验，并保留 `posix_spawn("/sbin/ifconfig", [hostIf, "peer", bpfIf])` 自动回退 |
| **OPPO DHCP 私网 DNS 穿透 FlClash TUN 导致 Fake-IP 与分流失效** | 高 | `SCPreferences` 默认写入公网 DNS `223.5.5.5` / `119.29.29.29`，兼顾 FlClash TUN 劫持与纯 5G 直连；设置页支持按需切换 |
| **root Helper 动态链接用户可写 Homebrew `libusb.dylib` 引发本地提权（LPE）** | 高 | 强制静态链接 `/opt/homebrew/lib/libusb-1.0.a`，Helper 以 `root:wheel 0755` 安装至 `/Library/PrivilegedHelperTools/` |
| **公网 IPv6 绕过纯 IPv4 FlClash TUN 泄漏（`en0` 实验 AP 或 `CDC-NCM` 5G IPv6）** | 高 | 零修改 `en0`，由 Helper 通过 `pfctl -E -a com.apple/com.androidusbmac -f -` 加载 `block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }` 并持久化 `pfToken` 供 `-X` 回滚；`CDC-NCM` 借用模式同步临时关闭 `IPv6` |
| **RNDIS 协议细节踩坑（`DataOffset + 8`、RX `OVERFLOW`、整包无 ZLP 卡顿、单播 MAC 过滤、`auto_detach` 整机重枚举）** | 高 | RX 按 `host_max_transfer_size` 分配，TX 统一加 `LIBUSB_TRANSFER_ADD_ZERO_PACKET`，`host_mac` 绑定至 `fethX`，显式设 `auto_detach = 0` 并改用 `libusb 1.0.29` 原生 IAD API |
| **停机清理时 BPF 无限阻塞死锁或 `libusb` 异步回调 Use-After-Free** | 高 | `bpf_fd` 设 `O_NONBLOCK` 配合 `stop_pipe + poll/kqueue` 可唤醒退出；线程 1 执行 `libusb_interrupt_event_handler` + `libusb_cancel_transfer` 排空至 `in_flight_count == 0` 后再释放句柄 |
| **`feth` 无 IOKit 节点导致 `configd` DHCP 延迟，或混用 `ipconfig set` 反注销持久化服务** | 中 | 写全 `SCPreferences` 三元组（含 `__LINK__`）并将等待超时放宽至 `6s–8s`；严禁在 `<UUID>` 服务存活期调用 `ipconfig set <fethX> DHCP` |
| **手机手动关共享引发 ADB 重枚举死循环，或 ColorOS 15 抛 `SecurityException` / `IllegalArgumentException`** | 中 | 引入按设备 15 秒 `recentDisconnectCooldown` 冷却期；ADB 仅传单功能位 `svc usb setFunctions rndis`，遇拦截静默回退并可选拉起标准隐式 Action `android.settings.TETHER_SETTINGS` |
| **MacBook 合盖休眠死网卡黑洞或空闲休眠卡顿 30 秒** | 中 | 注册 `IORegisterForSystemPower`：对 `kIOMessageCanSystemSleep` 立即 `IOAllowPowerChange`，`kIOMessageSystemWillSleep` 原子清理后放行，唤醒 `500ms` 后重扫重建且严禁对唤醒消息调用 `IOAllowPowerChange` |
| **高吞吐下载下 BPF 缓冲与 `read()` 长度不匹配或丢包** | 中 | 严格遵循 `BIOCSBLEN`（512 KB 上限）→ 读回实际 `blen` → `BIOCSETIF` → `BIOCPROMISC` 时序；16–32 个异步 RX Transfer 流水线并暴露 `drops` 指标 |

---

## 十、分阶段实施路线图与验证矩阵

| 阶段 | 核心交付内容 | 实机验证标准（MacBook Air M4 + OPPO Find X9 Pro） |
| :--- | :--- | :--- |
| **Phase 0：编码前最小可行性验证（30–45 分钟）** | ① 30 行 C 小程序验证 `SIOCIFCREATE` 显式创建 `feth10`/`feth11` + 160B `SIOCSDRVSPEC` 绑定/销毁；② 真机 `ioreg` 与最小 `libusb` 探针（`auto_detach = 0` + 原生 IAD API）采集 OPPO Find X9 Pro 描述符、`MaxTransferSize`、`host_mac` 及 `adb shell svc usb setFunctions rndis` 实况；③ 实测完整 `SCPreferences` 三元组（含 `__LINK__` + `223.5.5.5`）原生 DHCP 耗时（目标 `6s–8s` 内完成，不调 `ipconfig set`）+ FlClash `utun` 路由/DNS 闭环 | 确认 160B `ioctl` 与 `status: active` 通过、钉死 OPPO 真机 RNDIS 实际参数与 ColorOS 15 ADB 行为、验证 `configd` DHCP 与 FlClash Fake-IP 零泄漏 |
| **Phase 1：数据面 CLI PoC** | 完成 `CRNDISBridge`（静态 `libusb-1.0.a` + `auto_detach = 0` + 原生 IAD API + RNDIS 串行控制面 + `DataOffset+8` 多包拆解 + ZLP + `feth` 6 项开关校验 + `O_NONBLOCK` BPF + `stop_pipe` 停机排空）及最小 CLI 启动器 | 无需关 SIP/装 `.kext`，插线点开 OPPO USB 共享后 `fethX` 拿到 IP 并可高速测速、连续传输与拔线清理无死锁/崩溃；`CRNDISBridgeTests` 边界单测通过 |
| **Phase 2：系统网络注册、防泄漏与 FlClash 联调** | 完成 `NetworkConfigManager`（`SCPreferences` 三元组、`6s–8s` 原生 DHCP 等待、`Proxies` 回环代理继承、公网 DNS、`com.apple/com.androidusbmac` `pfctl -E/-X` 引用计数闭环、`ServiceOrder` 防漂移熔断、崩溃快照自愈） | 断开/关闭 `en0`、连接无公网且发 RA 的实验 AP 或使用 `CDC-NCM` 时，外网、IPv4/IPv6 与 DNS 均稳定无泄漏；开启 Mac **FlClash TUN** 后浏览器与终端 CLI 均按既有规则 Fake-IP 分流上网 |
| **Phase 3：Helper + IPC + `.app` 菜单栏应用** | 完成 `HelperDaemon`（`@main` + `DispatchQueueExecutor` Actor + `IORegisterForSystemPower` 完整应答契约）、`launchd` Socket Activation（`RunAtLoad` + `KeepAlive` + `80`/`432`）+ `SOL_LOCAL` / `mbr_check_membership` 鉴权、`StateStore`（含 `registeredSetID` / `pfToken`）、`ConnectivityProbe`（纯 IP 字面量 Direct Probe + 双通 Stack Probe）与封装至 `/Applications/AndroidUSBMac.app` 的 SwiftUI 应用（`@Observable` + `openSettings` 聚焦） | 免敲命令点击开启/暂停；实时速率、主出口与 FlClash 状态准确；拔线/合盖休眠自动清理且空闲休眠不卡顿 30 秒，唤醒/连回原 Wi-Fi 立即恢复上网；断电重启无需开 UI 即可自愈 |
| **Phase 4：可选增强与完善** | 合入 `ADBTriggerController`（跨进程 IPC 闭环 + 15s 冷却期 + `rndis` + `TETHER_SETTINGS` 隐式 Action 回退）、原生 `CDC-NCM` 借用所有权与 IPv6 备份还原逻辑、日志导出与安装/卸载脚本 | 手机手动关共享不循环打扰；开启 USB 调试时可自动尝试触发共享并平滑回退；卸载脚本干净清除 Helper、plist、Socket 与全部网络/`pf` Token 痕迹 |
