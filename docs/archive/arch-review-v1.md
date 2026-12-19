以下为基于目标开发机（MacBook Air M4，`macOS 15.3 / Build 24D2059`，`arm64`，`Xcode 16.4 / Swift 6.1.2`，本机实跑 FlClash `utun4` 路由表与 `preferences.plist` 实况）对 [architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md)（对照 [requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md)、[Android-USB-Mac_调研报告.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/Android-USB-Mac_%E8%B0%83%E7%A0%94%E6%8A%A5%E5%91%8A.md) 与 [result.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/.gemini-task/20261219-154508/result.md)）的严格挑刺与可落地性核验报告。

---

## 一、P0 级问题（技术错误 / 无法落地，必须修改）

### P0-1：存在幻觉 `ioctl` 宏 `SIOCSIFPEER`，且遗漏 XNU 私有结构体 `if_fake_request`（macOS 15.3 下严格校验 160 字节）与接口名冲突处理
1. **对应章节定位**：§4.2.2 `feth` 虚拟以太网对与关键内核参数（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L116-L118)）
2. **问题与实证依据**：
   - **幻觉 API**：核查本机 SDK 头文件 `MacOSX.sdk/usr/include/sys/sockio.h`，内核仅有 `SIOCIFCREATE`（`_IOWR('i', 120, struct ifreq)`）、`SIOCIFDESTROY`（`_IOW('i', 121, struct ifreq)`）和 `SIOCSDRVSPEC`（`_IOW('i', 123, struct ifdrv)`），**根本不存在 `SIOCSIFPEER`**；且 `bsd/net/if_fake_var.h` 为 XNU 内核私有头文件，未随公开 macOS SDK 导出。
   - **macOS 15.3 二进制 ABI 严格长度校验**：对本机 `/sbin/ifconfig`（`arm64e` `setifpeer` 函数）反汇编并对照 `apple-oss-distributions/xnu` `bsd/net/if_fake_var.h` 实证，`feth` 绑定 peer 走的是 `SIOCSDRVSPEC`，其中 `ifd_cmd = 1`（`IF_FAKE_S_CMD_SET_PEER`），**`ifd_len` 在 macOS 15.3 上必须精确等于 `0xa0`（160 字节）**，`iffru_peer_name` 位于偏移 `+0x20`（前 32 字节为 `uint64_t iffr_reserved[4]`，后 128 字节为 `iffru_buf[128]` union）。若开发者照搬旧版博客 64 字节定义，XNU `fake_ioctl` 会因 `ifd_len != sizeof(struct if_fake_request)` 直接返回 `EINVAL`。
   - **硬编码 `feth0`/`feth1` 冲突风险**：若本机已有虚拟机/容器/ZeroTier 占用了 `feth0`，硬编码 `SIOCIFCREATE("feth0")` 会直接报 `EEXIST` 失败。
3. **可直接落地的修正方案**：
   - 动态选择空闲单元号（如从 `feth10`/`feth11` 起探测或传入 `"feth"` 读取 `SIOCIFCREATE` 回写的 `ifr_name`，持久化进 `state.json`）。
   - 在 `feth_bpf.c` 中明确定义与 macOS 15.3 内核一致的 160 字节请求体（并保留 `posix_spawn("/sbin/ifconfig", ["ifconfig", hostIf, "peer", bpfIf])` 作为跨大版本 `EINVAL` 时的安全回退）：
     ```c
     #define IF_FAKE_S_CMD_SET_PEER 1
     struct if_fake_request {
         uint64_t iffr_reserved[4];        /* 32 bytes, offset 0x00 */
         union {
             char     iffru_buf[128];      /* 128 bytes, total sizeof == 160 (0xa0) */
             char     iffru_peer_name[IFNAMSIZ]; /* offset 0x20 */
             uint32_t iffru_dequeue_stall;
         } iffr_u;
     };
     _Static_assert(sizeof(struct if_fake_request) == 0xa0, "XNU if_fake_request ABI mismatch");
     ```
     绑定时填充 `struct ifdrv ifd = { .ifd_cmd = IF_FAKE_S_CMD_SET_PEER, .ifd_len = sizeof(iffr), .ifd_data = &iffr }` 并调用 `ioctl(sock, SIOCSDRVSPEC, &ifd)`；销毁时对两接口分别调用 `SIOCIFDESTROY`。

---

### P0-2：RNDIS 协议层存在三处规范性错误（`DataOffset` 漏加 8 字节、`MaxTransferSize` 收发方向混淆引发 `OVERFLOW`、`OID_802_3_PERMANENT_ADDRESS` 语义写反）
1. **对应章节定位**：§4.2.1 RNDIS 控制面握手序列、§4.2.2 MAC 地址分配、§4.2.4 多包拆装包（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L110-L118)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L127-L128)）
2. **问题与实证依据**：
   - **错误 1（`DataOffset` 基准偏移错 8 字节 + 整数溢出）**：根据微软 `[MS-RNDIS]` 2.2.21 规范，`REMOTE_NDIS_PACKET_MSG`（44 字节头）中 `DataOffset` 定义为**从该消息第 8 字节（`DataOffset` 字段自身起始位置）到载荷的字节偏移**（无 OOB 时标准值为 `36`，以太网帧位于 `(uint8_t *)msg + 8 + data_offset`）。文档第 127 行写为 `data_offset + data_length <= msg_length` **漏加了 8 字节且未防 `uint32_t` 加法回绕**，直接照写会产生 8 字节越界读取或将以太网目的 MAC 错位 8 字节导致 100% 废包；TX 封装时 `DataOffset` 也必须填 `36` 而非 `44`。
   - **错误 2（`MaxTransferSize` 非对称方向搞混导致 RX 爆缓冲）**：核查 Android/Linux 内核 `drivers/usb/gadget/function/rndis.c` (`rndis_init_response`)，手机在 `INITIALIZE_CMPLT` 中返回的 `MaxTransferSize` 默认仅为 `mtu + 14 + 44 + 22 = 1580` 字节（且 `MaxPacketsPerTransfer = 1`），代表**手机允许 Mac 单次 Bulk OUT（TX）发给手机的上限**；而手机发给 Mac 的 **Bulk IN（RX）多包聚合上限则由 Mac 在 `INITIALIZE_MSG` 中宣告的值（如 `32768`）决定**。若按文档第 111 行“取手机端返回值与本地上限的较小值”来分配 RX 缓冲（变成 `1580` 字节），手机一旦发来 >1580 字节的聚合下行帧，`libusb` 会立即报 `LIBUSB_TRANSFER_OVERFLOW` 中断接收。
   - **错误 3（`OID_802_3_PERMANENT_ADDRESS` 对象颠倒）**：Linux 内核 `rndis.c` 对 `OID_802_3_PERMANENT_ADDRESS` 返回的是 `host_mac`（即**手机 USB 网卡驱动指定分配给 Mac 宿主端 `feth` 网卡自身的 MAC 地址**），并非文档第 112 行所写的“手机虚拟网卡（`rndis0`）MAC 地址”。若按第 118 行避开此地址另造随机 `02:xx:...`，在 OPPO Find X9 Pro（天玑 9400 硬件 Tethering Offload）上存在硬件卸载路径按 `host_mac` 过滤单播帧的兼容性隐患。
3. **可直接落地的修正方案**：
   - **RX 多包拆解严格不等式**（同时兼容 `[MS-RNDIS]` 8 字节对齐 padding）：
     ```c
     // 循环条件：offset + 44 <= transferred
     // 合法性校验（防 32 位无符号溢出）：
     if (msg_type != REMOTE_NDIS_PACKET_MSG || msg_len < 44 || msg_len > transferred - offset) break;
     if (data_offset < 36 || data_offset > msg_len - 8 || data_len > msg_len - 8 - data_offset) break;
     const uint8_t *eth_frame = buf + offset + 8 + data_offset;
     offset += msg_len; // MessageLength 已包含尾部对齐 padding；若遇全 0 尾块则终止本次 transfer 解析
     ```
   - **非对称缓冲约束**：RX `libusb_transfer` 缓冲固定按 Host 在 `INITIALIZE_MSG` 发送的 `host_max_transfer_size`（推荐 `32768`）分配；手机返回的 `dev_max_transfer_size` 与 `max_packets_per_transfer` 仅用于约束 TX 方向（默认单帧单包发送：`44 + eth_len <= dev_max_transfer_size`）。
   - **MAC 绑定**：将 `OID_802_3_PERMANENT_ADDRESS` 返回的 6 字节 `host_mac`（校验非全 0 且非组播，否则回退 `02:xx:...`）通过 `SIOCSIFLLADDR` 赋给**面向系统的 `feth0`**；**面向 BPF 的 `feth1`** 保持内核默认生成的另一独立 MAC（确保 `feth0 != feth1`）。

---

### P0-3：BPF 配置顺序错误、`read()` 缓冲大小不匹配必报 `EINVAL`、遗漏 `BPF_WORDALIGN` 多帧头拆解，且 `1 MB` 缓冲超出 macOS 15.3 内核默认上限
1. **对应章节定位**：§4.2.3 BPF 关键配置、§4.2.4 异步并发模型（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L119-L129)）、§9 风险表（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L310)）
2. **问题与实证依据**：
   - 核查本机 `MacOSX.sdk/usr/include/net/bpf.h`、`man 4 bpf` 及 `sysctl debug.bpf_maxbufsize`：
     1. **512 KB 内核硬上限**：本机 macOS 15.3 `debug.bpf_maxbufsize = 524288`（`BPF_MAXBUFSIZE = 0x80000`）。不修改内核 `sysctl` 时，`BIOCSBLEN` 设 `1 MB` 会被内核静默截断回 `524288` 并原地改写传入的 `u_int` 参数。
     2. **调用时序与 `read()` 长度硬约束**：`BIOCSBLEN` **必须在 `BIOCSETIF` 绑定网卡之前调用**（否则直接返回 `EINVAL`）；而 `BIOCPROMISC` 定义为 `_IO('B', 105)`（**无参数**，文档写 `BIOCPROMISC = 1` 不准确）**必须在 `BIOCSETIF` 之后调用**。且每次 `read(bpf_fd, buf, buflen)` 的 `buflen` **必须严格等于 `BIOCSBLEN` 回写的实际缓冲长度（`BIOCGBLEN`）**，传小或传未截断前的 `1048576` 都会导致 `read()` 直接报错 `EINVAL`！
     3. **遗漏 BPF `struct bpf_hdr` 拆包规则**：文档只写了 RNDIS 多包拆解，未说明 `read(bpf_fd, ...)` 返回的是 1～N 个带 `struct bpf_hdr` 头且按 `BPF_WORDALIGN(bh->bh_hdrlen + bh->bh_caplen)`（4 字节边界）对齐拼接的数据块；而 `write(bpf_fd, ...)` 则相反，**每次只能写入单个不含 `bpf_hdr` 的裸以太网帧**。
3. **可直接落地的修正方案**：
   - 固化 BPF 初始化序列：
     1. 遍历打开 `/dev/bpf0`..`/dev/bpf255`（跳过 `EBUSY`）；
     2. `u_int blen = 524288; ioctl(fd, BIOCSBLEN, &blen);`（**必须读回 `blen` 实际值**并按该值 `malloc` 读缓冲）；
     3. 设置 `BIOCIMMEDIATE = 1`、`BIOCSHDRCMPLT = 1`、`BIOCSSEESENT = 0`；
     4. 调用 `BIOCSETIF` 绑定 `feth1`；
     5. 调用 `ioctl(fd, BIOCPROMISC, NULL)`。
   - 在线程 2（BPF 读线程）明确按 `p += BPF_WORDALIGN(bh->bh_hdrlen + bh->bh_caplen)` 循环提取裸帧 `(uint8_t *)bh + bh->bh_hdrlen`（长度 `bh->bh_caplen`）送入 RNDIS TX 封装池。

---

### P0-4：`SCPreferences` 持久化注册漏写 `/Sets/<CurrentSet>/Network/Service/<UUID>`（`__LINK__`），且未覆盖 `feth` 无 IOKit 节点时 `IPConfiguration` 的 DHCP 触发机制
1. **对应章节定位**：§4.3.2 持久化 `SCPreferences` 注册与置顶方案（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L135-L143)）、§6 逆序原子清理（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L226)）
2. **问题与实证依据**：
   - **配置树断链（100% 不生效）**：核查本机 `/Library/Preferences/SystemConfiguration/preferences.plist` 实况及 Apple `configd`（`PreferencesMonitor/prefsmon.c`）源码，`configd` 并非扫描 `/NetworkServices/*` 或 `ServiceOrder` 来发布服务，而是遍历 `/Sets/<CurrentSet>/Network/Service/<UUID>` 下的 `kSCResvLink`（`"__LINK__" = "/NetworkServices/<UUID>"`）生成 `Setup:/Network/Service/<UUID>`。文档 §4.3.2 漏写了该 `SCPreferencesPathSetLink` 链接（以及 `/NetworkServices/<UUID>` 顶层的 `UserDefinedName` 与 `Proxies` 字典），写入后服务在 `SCDynamicStore` 中根本不会实例化；同时 §6 清理步骤也漏删 `/Sets/<CurrentSet>/Network/Service/<UUID>`，会留下悬空死链接。
   - **`feth` 无 IOKit 节点的 DHCP 启动隐患**：`feth` 接口由 BSD `SIOCIFCREATE` 生成，无 IORegistry `IONetworkInterface` 节点（不在 `SCNetworkInterfaceCopyAll()` 与 `NetworkInterfaces.plist` 中，正因如此 `TetherKit` 在 `GUI-SPIKE.md` 记录了高层 `SCNetworkServiceCreate` 失败）。此外在 XNU `if_fake.c` 中，`feth0` 只有在完成 `peer feth1` 绑定且两端均 `IFF_UP` 后链路状态才会变为 `status: active`，在此之前 `IPConfiguration` 不会在无载波接口上发起 DHCP。
3. **可直接落地的修正方案**：
   - 严格保证建链顺序：**先完成 RNDIS 握手 → 创建 `feth` 对、赋 MAC、绑定 `peer`、两端 `IFF_UP`（确认 `IFM_ACTIVE`）和启动 BPF 转发线程 → 最后注册网络服务并拉起 DHCP**。
   - `SCPreferences` 写入必须完整包含三处路径（清理时同样逆序删除这三处）：
     1. `/NetworkServices/<UUID>`（含顶层 `UserDefinedName`、`Interface`、`IPv4`、`IPv6`、`DNS`、`Proxies`）；
     2. `SCPreferencesPathSetLink(prefs, "/Sets/<SetID>/Network/Service/<UUID>", "/NetworkServices/<UUID>")`；
     3. `/Sets/<SetID>/Network/Global/IPv4/ServiceOrder` 插入索引 `0`，随后 `CommitChanges` + `ApplyChanges`。
   - **DHCP 双保险兜底**：提交 `SCPreferences` 后监听 `SCDynamicStore` `State:/Network/Service/<UUID>/IPv4`（或 `State:/Network/Interface/<feth>/IPv4`）；若 `configd` 在 `800ms` 内未自动启动 DHCP 会话，立即由守护进程通过 `posix_spawn("/usr/sbin/ipconfig", ["ipconfig", "set", fethName, "DHCP"])` 显式驱动 `IPConfiguration` 完成租约。

---

### P0-5：`DNS` 留空继承 OPPO DHCP 私网网关 IP（`192.168.x.1`）将 100% 穿透本机 FlClash TUN，导致 Fake-IP 与域名分流全面失效
1. **对应章节定位**：§4.3.2 `SCPreferences` DNS 配置（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L141)）、§4.4.1 与 Mac 端 FlClash 共存机制（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L151-L155)）
2. **问题与实证依据**：
   - 核查**本机当前正在运行的 FlClash TUN（`utun4 = 198.18.0.1`）真实 IPv4 路由表**（`netstat -rn -f inet`）：
     - FlClash TUN 的拆分路由显式排除了全部 RFC 1918 私网地址段（例如 `192.160.0/13 -> utun4` 与 `192.169.0/16 -> utun4` 之间**完全跳过了 `192.168.0.0/16`**，同理跳过了 `10.0.0.0/8` 与 `172.16.0.0/12`）；本机当前 `en0` 之所以能正常走 FlClash Fake-IP，是因为本机 `preferences.plist` 中 `en0` 显式写了公网 DNS `223.5.5.5`！
     - 更进一步，即便某用户未在 TUN 中排除私网，`feth0` 自身的 `/24` 直连子网路由（`192.168.x.0/24 -> link#feth0`）前缀长度也高于 `utun4` 的所有拆分路由。
   - OPPO ColorOS 开启 USB 网络共享时，手机 `dnsmasq` 通过 DHCP Option 6 下发的 DNS 服务器正是**手机自身的 USB 私网网关 IP（如 `192.168.x.1`）**。若按文档第 141 行“`DNS`: 留空以自动继承 DHCP 下发 DNS”，系统 `mDNSResponder` 发往 `192.168.x.1:53` 的查询包会**直接从 `feth0` 二层发给手机运营商 DNS，100% 绕过 FlClash `utun4` 的 `dns-hijack: [any:53]`**！结果：**Fake-IP 完全不触发、Google/Claude/ChatGPT/GitHub 域名直接在手机侧被运营商 DNS 污染、FlClash 基于 `DOMAIN-SUFFIX`/`GEOSITE` 的分流规则全部失效**。
3. **可直接落地的修正方案**：
   - 在 `/NetworkServices/<UUID>/DNS` 中**默认显式写入国内高可用公网 IPv4 DNS**：`ServerAddresses = ["223.5.5.5", "119.29.29.29"]`（在设置页允许用户自定义或切回 DHCP DNS）：
     - **当 Mac 端开启 FlClash TUN 时**：发往 `223.5.5.5:53` 的数据包命中 `208.0.0.0/4` / `196.0.0.0/6` 等公网拆分路由进入 `utun4`，被 `any:53` 100% 劫持并返回 `198.18.x.x` Fake-IP，域名分流零泄漏；
     - **当 Mac 端关闭 FlClash TUN（纯 5G 直连）时**：发往 `223.5.5.5:53` 的数据包直接经默认网关 `feth0` 由 OPPO 5G 访问阿里公共 DNS，直连上网同样丝滑可用。

---

### P0-6：root 守护进程动态链接普通用户可写的 Homebrew `libusb.dylib` 构成提权漏洞（且本机无 `pkg-config`），同时裸 SwiftPM 产物缺 `.app` Bundle 与 macOS 用户组模型不兼容
1. **对应章节定位**：§2 技术栈选型（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L27-L30)）、§4.5.2 系统通知（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L171)）、§5 特权守护进程与 IPC（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L181)）、§7 开机自启（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L248)）、§8 工程结构（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L264-L295)）
2. **问题与实证依据**：
   - **本地 root 提权漏洞（LPE）与 `dyld` 断裂**：核查本机 `/opt/homebrew/lib/libusb-1.0.0.dylib` 属主为普通登录用户 `lzc:admin`（非 `root:wheel`），且本机未安装 `pkg-config`（`which pkg-config` 为空）。若 `Package.swift` 用 `-lusb-1.0` 动态链接，root 权限运行的 `AndroidUSBMacHelper` 会加载普通用户可覆盖的 `/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib`——**任何普通用户态脚本替换该 `.dylib` 即可秒拿 `root` 权限**；同时 `brew upgrade libusb` 或开启 Hardened Runtime Library Validation 会直接导致 Helper 启动崩溃。
   - **macOS 无同名私有用户组 + `xucred` 头文件宏隐藏**：文档 §5 第 181 行写“Unix Domain Socket 权限 `0660`，属组设当前控制台用户”。核查本机 `id`（`uid=501(lzc) gid=20(staff)`），macOS **不存在与用户名同名的 Group**，`chown root:<username>` 必败；且 `MacOSX.sdk/usr/include/sys/ucred.h` 中 `struct xucred`（`LOCAL_PEERCRED` 返回体）被包裹在 `#ifdef __APPLE_API_UNSTABLE` 内，Swift Clang Importer 默认无法直接导入。
   - **裸 SwiftPM 可执行文件调用通知与开机自启必崩**：文档 §8 仅有 `Package.swift`，`swift build` 生成的是裸 Mach-O 二进制而非 `.app` Bundle。在 macOS 15.3 上无 `Contents/Info.plist`（含 `CFBundleIdentifier` 与 `LSUIElement = true`）及签名时，调用 `UNUserNotificationCenter.current()` 会直接抛 `NSInternalInconsistencyException` 崩溃，调用 `SMAppService.mainApp` 会被系统直接拒绝，且 Dock 会出现额外终端/空白图标。
3. **可直接落地的修正方案**：
   - **强制静态链接 `libusb-1.0.a`**：本机已存在 `/opt/homebrew/lib/libusb-1.0.a`，在 `Package.swift` 中无需 `pkgConfig`，直接为 `CRNDISBridge` 指定 `-I/opt/homebrew/include/libusb-1.0`，并为 `HelperDaemon` 指定静态库与 `libusb-1.0.pc` 所需的私有系统框架：
     `linkerSettings: [.unsafeFlags(["/opt/homebrew/lib/libusb-1.0.a"]), .linkedFramework("IOKit"), .linkedFramework("CoreFoundation"), .linkedFramework("Security"), .linkedLibrary("objc")]`，安装至 `root:wheel` `0755` `/Library/PrivilegedHelperTools/com.androidusbmac.helper`。
   - **`launchd` Socket Activation 与 C 层鉴权封装**：将 `/var/run/android-usb-mac.sock` 交由 `com.androidusbmac.helper.plist` 的 `Sockets` 字典创建（`SockPathMode = 0660`，`SockPathGroup = admin` 即 `gid 80`）；在 `CRNDISBridge` 的 C 文件中定义 `#define __APPLE_API_UNSTABLE 1` 封装 `verify_peer_credentials(int fd)`，读取 `LOCAL_PEERCRED` 校验 `cr_uid == ConsoleUserUID`（或 `0`）且属于 `admin` 组。
   - **补齐 `.app` 组装脚本**：在 `Packaging/` 新增 `Info.plist`（设置 `LSUIElement = true`）与 `bundle-app.sh`，将 `swift build -c release` 产物封装为签名的 `AndroidUSBMac.app`。

---

## 二、P1 级问题（高风险 / 关键遗漏，强烈建议修改）

### P1-1：`en0` 残留 IPv6 默认路由仅做“只读告警”，无法满足需求基线“防 IPv6 抢跑、不泄漏、不断网”（已在目标机路由表实证）
1. **对应章节定位**：§4.3.3 `SCDynamicStore` 动态监听与安全告警（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L148)）、§9 风险表（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L309)），对照 [requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md#L54-L55)
2. **问题与实证依据**：
   - 核查**本机实况 `netstat -rn -f inet6`**：本机当前 FlClash `utun4` **未接管 IPv6（`inet6` 表中无任何 `utun4` 路由）**，而 `en0` 存在全局无作用域默认路由 `default -> fe80::...%en0 UGcg en0`。
   - macOS 的 IPv4 `ServiceOrder[0]` **不控制 IPv6 路由表**。当 `feth0` 设为 `IPv6: Off`、而 `en0` 连接了一台开启了 SLAAC/RA 但无外网的攻防实验路由器（OpenWrt/家用路由器拔掉 WAN 口仍默认发 RA）时，所有双栈请求（或未命中 Fake-IP 的 AAAA 解析）会直接按 Happy Eyeballs 经 `en0` 发往实验路由器，造成**向实验目标 AP 泄漏本机流量 + 连接超时卡顿**。仅做 UI 只读告警不满足需求文档硬约束。
3. **可直接落地的修正方案**：
   - **严守“零修改 `en0` 配置”红线，改在系统防火墙锚点层快拒全局 IPv6**：当 USB 接管处于 `Connected` 且 USB 接口无公网 IPv6 时，由 `HelperDaemon` 动态加载独立 `pf` 子锚点 `com.androidusbmac`：
     `block return-icmp6(addr-unreach) out quick inet6 from any to 2000::/3`
     该规则完全不触碰 `en0` 接口设置，100% 放行 `en0` 上的链路本地 `fe80::/10`、组播 `ff00::/8` 与局域网二层抓包/注入，同时让任何企图走公网 IPv6 的双栈 Socket 在 `< 1ms` 内收到 `ICMPv6 Unreachable` 无感瞬切 IPv4（进入 FlClash `utun4` → `feth0`）；拔线或暂停时原子执行 `pfctl -a com.androidusbmac -F all` 清空。

---

### P1-2：原生 `CDC-NCM` 模式直接复用 `NetworkConfigManager` 与 `StateStore` 清理逻辑会导致“同网卡双服务冲突”或“拔线误删系统自带网卡服务”
1. **对应章节定位**：§4.1.1 & §4.1.3 原生 CDC-NCM 识别与放行（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L97-L106)）、§6 状态快照与清理（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L218-L229)）
2. **问题与实证依据**：
   - **枚举时序与类名老化**：在 Apple Silicon macOS 15.3 上应匹配 `kIOUSBHostDeviceClassName`（`"IOUSBHostDevice"`）而非遗留兼容桩 `kIOUSBDeviceClassName`。且 `AppleUSBNCM` 作为 DriverKit 扩展在 USB 挂载后需异步 `300ms–1500ms` 才会生成 `IONetworkInterface` 与 `BSD Name`（如 `en5`），USB 挂载回调内立即反查必为空。
   - **所有权冲突**：macOS `InterfaceNamer` 会自动为原生 `en5` 生成系统自有 `/NetworkServices/<SystemUUID>`（参见本机 `preferences.plist` 中的 `en3`/`en4`）。若 `NetworkConfigManager` 为 `en5` 再建一个新 UUID 服务，会导致单接口双服务冲突；若复用 `<SystemUUID>` 写入 `state.json`，拔线执行 §6 第 3 步“从 `/NetworkServices` 移除 `serviceUUID`”时**会直接把 macOS 系统创建的原生服务删毁**，违反 §4.3.2 边界原则。
3. **可直接落地的修正方案**：
   - `USBDeviceMonitor` 监听 `IOUSBHostDevice`；识别到 NCM/ECM 后监听 `IOServiceMatching("IONetworkInterface")`（带 2s 超时退避）按父节点 `locationID` 获取 `BSD Name`。
   - `StateStore` 区分所有权模式：
     - `ownedVirtualService(uuid)`（RNDIS `feth`）：新建服务，断开时彻底删除服务实体、Set `__LINK__` 与 `feth` 接口；
     - `borrowedNativeService(uuid, previousOrderIndex, previousDNS)`（原生 `CDC-NCM` `enX`）：**不新建、不删除服务实体**，仅备份原 `ServiceOrder` 与 `DNS` 后将其临时置顶并写入公网 DNS，断开时精确还原原顺序与原 DNS。

---

### P1-3：RNDIS USB 复合设备与传输细节遗漏（IAD `extra` 解析、禁止 `set_configuration`、512/1024 整包无 ZLP 卡顿、控制面并发安全）
1. **对应章节定位**：§4.1.2 接口描述符匹配、§4.2.1 控制面握手、§4.2.4 异步并发模型（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L99-L103)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L110-L115)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L126-L129)）
2. **问题与实证依据**：
   - **IAD 解析与复合设备冲突**：`libusb_interface_descriptor` 仅暴露接口级 `bInterfaceClass`，而 IAD（`0x0B`）存于 `libusb_config_descriptor.extra` 原始字节内；且 Linux `rndis_host.c` 还包含 `(0xEF, 0x01, 0x01)` 变体。OPPO 开启共享时多为 `RNDIS + MTP + ADB` 复合设备，`CRNDISBridge` 必须同时 `libusb_claim_interface` **Control 接口与 Data 接口**（若 Data 接口 `altsetting 0` 端点数为 0 需切 `altsetting 1`），且**严禁调用 `libusb_set_configuration` 或 `libusb_reset_device`**（否则会打断同设备的 `adbd` 或被 `ptpcamerad` 拒接报 `kIOReturnExclusiveAccess`）。
   - **USB Bulk 整包长死等（ZLP 缺失）**：当 TX `44 + eth_len` 恰好是 USB `wMaxPacketSize`（USB 2.0 `512` / USB 3.x `1024`）的整数倍（典型如 `1492B` 帧：`44 + 1492 = 1536 = 3 × 512`，或 `468B`、`980B` 帧）时，若未发送 Zero-Length Packet，手机 `dwc3` USB 控制器会等待后续合并分片导致突发数秒卡顿。
   - **控制面非预期状态帧与线程竞争**：每 10s 的 `REMOTE_NDIS_KEEPALIVE_MSG` 若在独立线程做同步 `libusb_control_transfer`，或者在读取 `GET_ENCAPSULATED_RESPONSE` 时遇到手机主动上报的 `REMOTE_NDIS_INDICATE_STATUS_MSG`（无 `RequestId` 字段）未做分流跳过，会导致控制状态机错位误判超时；断开前亦应补发 `REMOTE_NDIS_HALT_MSG`。
3. **可直接落地的修正方案**：
   - 增加 `config->extra` IAD 扫描与 `(0xEF, 0x01, 0x01)` 匹配（同时显式排除 ADB 接口 `(0xFF, 0x42, 0x01)`）；仅对匹配到的 Control + Data 双接口调用 `libusb_claim_interface`（配合 root 下按接口粒度的 auto-detach）。
   - 所有异步 TX `libusb_transfer` 的 `flags` 统一设置 `LIBUSB_TRANSFER_ADD_ZERO_PACKET`。
   - 控制面（初始化、OID、Keepalive、Halt）及 Interrupt IN `RESPONSE_AVAILABLE` 监听全部统一纳入线程 1 的异步 `libusb` 事件循环串行状态机，按 `MessageType` 分发过滤 `REMOTE_NDIS_INDICATE_STATUS_MSG`。

---

### P1-4：ADB 自动触发跨进程 IPC 闭环缺失、手机手动关共享引发 USB 重枚举死循环，以及 ColorOS 15 非 Root `SecurityException` 处理
1. **对应章节定位**：§4.5.2 单次触发与回退（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L165-L172)）、§5 IPC 协议（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L184-L194)）、§6 状态机（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L200-L215)）
2. **问题与实证依据**：
   - **跨进程状态机断链**：主状态机位于 `HelperDaemon`（root），而 `ADBTriggerController` 位于 `AndroidUSBMacApp`（登录用户），但 §5 IPC 消息列表中**既无 Helper 请求 App 执行 ADB 触发的事件，也无 App 向 Helper 回报触发结果的命令**；且当用户未打开菜单栏 App 仅后台跑 Helper 时，进入 `AdbTriggering` 会无执行者挂死。
   - **500ms 抢跑 macOS 配件授权弹窗**：Apple Silicon Mac 首次插入 USB 设备会弹出系统“允许配件连接？”对话框，人工点击耗时远超 `500ms`。
   - **手机端主动关共享导致重枚举循环打扰（极高频踩坑）**：用户在 OPPO 手机通知栏**手动关闭**「USB 网络共享」（数据线保持连接充电）时，Android USB Gadget 会断开 RNDIS PID 并在几百毫秒后重枚举为普通充电/MTP+ADB 设备（`Connected → Disconnecting → Idle → DeviceDetected`）。按当前状态机设计，系统会误判为“新插入未开共享的手机”，**立刻反手用 ADB 把共享重新打开或弹出系统通知催用户开共享**！
   - **ColorOS 15 限制实情**：在未 Root 的 ColorOS 14/15 正式版上，`shell`（UID 2000）执行 `svc usb setFunctions rndis` 通常会被系统拦截抛 `SecurityException: ... MANAGE_USB`（且在部分放行机型上不带 `,adb` 会直接掐断调试会话）。
3. **可直接落地的修正方案**：
   - 在 §5 IPC 协议补齐：`Helper → App: adbTriggerRequested(usbSerial, locationID)` 与 `App → Helper: adbTriggerCompleted(outcome)`；若当前无已连接 IPC 客户端则直接由 `DeviceDetected` 转入 `WaitingUserToggle`。
   - 增加 **`recentDisconnectCooldown`（如按 `SerialNumber` / 物理端口 `locationID` 记录最近一次从 `Connected` 退出的时间戳，15 秒冷却期）**：冷却期内重枚举为非共享模式视为“用户主动在手机关闭共享”，静默停留在 `WaitingUserToggle`，不触发 ADB 也不弹通知。
   - ADB 触发在检测到 `adb devices` 已处于 `device` 状态后再计时；命令优先执行 `svc usb setFunctions rndis,adb`，若返回 `SecurityException`（退出码非 0 或 stderr 命中 `SecurityException`），平滑回退并可选执行 `am start -n com.android.settings/.TetherSettings` 辅助打开手机共享设置页，同时在 Mac 端仅弹一次温和通知。

---

### P1-5：FlClash TUN 在线检测存在 100% 假阳性、切网瞬间存量长连接冻结及合盖休眠（Sleep/Wake）黑洞盲区
1. **对应章节定位**：§4.4.1 & §4.4.2 FlClash 共存与双探针（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L151-L160)）、§6 生命周期与自愈（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L217-L231)）
2. **问题与实证依据**：
   - **`utun*` 检测 100% 误判**：核查本机当前 `ifconfig`，macOS 15.3 系统服务常驻创建 `utun0`～`utun3` 且全部处于 `UP,POINTOPOINT,RUNNING` 状态（本机 FlClash 实际为 `utun4`，配 `inet 198.18.0.1`）。仅按第 158 行“遍历 `getifaddrs()` 观测活跃 `utun*` 接口存在性”，即便完全退出 FlClash 也会永远误报“FlClash TUN 在线”。
   - **Mihomo `auto-detect-interface` 真实机制与存量连接冻结**：核查 `MetaCubeX/mihomo` (`monitor_darwin.go`) 源码，Mihomo 在 macOS 上监听的是 **BSD 路由表无 `RTF_IFSCOPE` 的 `0.0.0.0/0` 默认路由变更（`AF_ROUTE`）** 而非 `SCDynamicStore`。当 `en0` 保持连接无公网实验 AP（接口仍 `UP`）而默认路由切到 `feth0` 时，FlClash 新连接会立即走 `feth0`，但切网前已通过 `IP_BOUND_IF` 绑定在 `en0` 上的机场代理复用长连接不会收到网卡 `DOWN` 事件，会出现 30～60 秒超时假死。
   - **遗漏 MacBook 合盖休眠/唤醒自愈**：合盖休眠时 XHCI 总线挂起、OPPO RNDIS 会话重置，唤醒后若不主动拆链重连，置顶的 `feth0` 会沦为无数据面的死网卡黑洞。
3. **可直接落地的修正方案**：
   - FlClash TUN 在线判定改为：`utun*` 接口处于 `IFF_UP | IFF_RUNNING`、持有 `AF_INET` 地址（典型 `198.18.0.0/15` 或非空 IPv4），且在 `sysctl(NET_RT_DUMP2)` 路由表中持有公网拆分路由（如 `1.0.0.0/8` 或 `0.0.0.0/1`）。
   - 当 `en0` 在线切入 USB 后若双探针发现“`feth0` 直连探针通、系统栈探针首轮超时”，在面板提示“存量代理连接仍在切换，可在 FlClash 点击关闭连接或等待自动重连”。
   - `HelperDaemon` 注册 `IORegisterForSystemPower`：收到 `kIOMessageSystemWillSleep` 时立即执行优雅断链清理（回滚 `SCPreferences` 与 `feth`）再放行 `IOAllowPowerChange`；收到 `kIOMessageSystemHasPoweredOn` 后重新扫描 USB 总线按需建链。

---

## 三、P2 级问题（精简与优化建议）

### P2-1：适配 Android 11+ 随机子网机制，优化网段重叠告警恢复指引
1. **对应章节定位**：§4.3.3 网段重叠告警（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L147)）
2. **问题与实证依据**：AOSP Android 11+ `PrivateAddressCoordinator` 已弃用早期固定的 `192.168.42.0/24`，改为每次开启共享在私网空间随机分配 `/24` 子网（因而偶发与实验 AP `192.168.1.0/24` 撞网段）。
3. **可直接落地的修正方案**：通过 `getifaddrs()` 对 `feth` 与所有活跃物理接口做通用前缀重叠运算 `(ip1 & min(mask1, mask2)) == (ip2 & min(mask1, mask2))`；触发告警时优先提示**“请在手机端关闭并重新打开一次 USB 网络共享（ColorOS 将自动重新随机分配新网段）”**，无需用户大动干戈修改实验路由器配置。

---

### P2-2：精简 MVP 首期 `HelperTransport` 双 IPC 抽象，强化 `net.link.fake` 内核开关自检
1. **对应章节定位**：§5 双后端 IPC 抽象（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L177-L183)）、§6 `originalHwcsum` 还原（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L221-L228)）
2. **问题与实证依据**：
   - 双向事件流 Unix Domain Socket 与请求-响应代理式的 `NSXPCConnection` 并发模型差异明显，在当前明确无付费 Developer ID 签名的 MVP 阶段提前设计双后端抽象层属于过度设计。
   - 实测本机 macOS 15.3 默认值已是 `net.link.fake.hwcsum = 0`、`net.link.fake.bsd_mode = 1`、`net.link.fake.nxattach = 0`；若外部工具曾改过 `bsd_mode = 0` 或 `nxattach = 1`（切入 Skywalk nexus 模式），`feth` 将绕过传统 BSD/BPF 路径导致无包可读。
3. **可直接落地的修正方案**：
   - MVP 阶段砍掉 `NSXPCConnection` 预留抽象，直接把 Unix Domain Socket JSON 帧协议做扎实。
   - 创建 `feth` 前统一校验并确保 `hwcsum == 0`、`bsd_mode == 1`、`nxattach == 0`；断开清理时先用 `if_nameindex()` 检查系统是否还存在其他非本工具的 `feth*` 接口，若存在则不写回原 `sysctl` 值，避免误伤其他虚拟网络工具。

---

### P2-3：明确 Swift 6.1 严格并发（Strict Concurrency）下的 C 回调与系统框架线程隔离契约
1. **对应章节定位**：§2 技术栈选型（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L27-L29)）、§8 工程模块边界（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L264-L284)）
2. **问题与实证依据**：本机 `Swift 6.1.2` 在 `swift-tools-version: 6.1` 下默认开启 Swift 6 严格数据竞争编译检查，而 `IOKit`、`SCDynamicStore` 与 `CRNDISBridge` 均基于裸 C 函数指针与 `UnsafeMutableRawPointer?` 上下文回调，若不在架构阶段约束并发域，编码期会陷入大量 `@Sendable` / `nonisolated` 报错。
3. **可直接落地的修正方案**：在文档中明确 `HelperDaemon` 所有控制面状态机、IOKit `IONotificationPortSetDispatchQueue` 与 `SCDynamicStoreSetDispatchQueue` **统一绑定至单一串行 `DispatchQueue("com.androidusbmac.helper.control")`**；`CRNDISBridge` 数据面绝不在收发包热路径回调 Swift，仅提供幂等启停 C 函数、原子统计快照拉取 `rndis_bridge_read_stats()` 以及单次底层断链错误通知回调。

---

## 四、审核结论与 Phase 1 编码前最小验证实验清单

### 审核结论：**修订后通过（Approved with Mandatory Revisions）**
- **总体评价**：文档宏观技术路线**完全正确**——采用「纯用户态 `libusb` + `feth`/`BPF` 二层标准以太网 + 复用 Mac 端既有 FlClash TUN + 登录用户态与 root `launchd` 权限分离 + 对 `en0` 零修改」精准契合 [requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md) 的全部边界，无方向性重构必要。
- **准入前提**：上述 **6 项 P0 问题**（尤其是 `SIOCSDRVSPEC` 160B 结构体、RNDIS `DataOffset + 8` / `MaxTransferSize` 方向 / `host_mac` 绑定、BPF 调用顺序与 `BPF_WORDALIGN`、`SCPreferences` `__LINK__` 与 DHCP 双保险、公网 `DNS` 防穿透 FlClash `utun4`、以及 `libusb-1.0.a` 静态链接消除 root 提权风险）若不先修正至架构文档，直接进入编码将 100% 遭遇编译/运行报错或分流失效。建议先完成文档修订，再启动代码实现。

### 进入 Phase 1 编码前必须先验证的最小实验清单（预计 30–45 分钟终端实测闭环）
1. **实验 1：本机 macOS 15.3 `feth` 160 字节 `SIOCSDRVSPEC` 绑定与销毁最小验证**
   - 用 30 行 C 小程序在本机验证 `SIOCIFCREATE` 动态创建 `feth10`/`feth11` → 传入 160 字节 `struct if_fake_request` 执行 `SIOCSDRVSPEC` → 确认 `ifconfig feth10` 显示 `peer: feth11` 且双端 `up` 后显示 `status: active` → `SIOCIFDESTROY` 干净回收。
2. **实验 2：OPPO Find X9 Pro（ColorOS 15）真机 USB 描述符与 RNDIS 握手参数快照采集**
   - 插线手动开启「USB 网络共享」，用 `ioreg -p IOUSB -l` 与最小 `libusb` 探针确认真机暴露的 `(VID, PID)`、IAD / Control / Data 三元组、Data 接口 `bAlternateSetting` 端点分布，以及 `INITIALIZE_CMPLT` 实际返回的 `MaxTransferSize`、`MaxPacketsPerTransfer` 与 `OID_802_3_PERMANENT_ADDRESS`；顺带在终端实测一次 `adb shell svc usb setFunctions rndis,adb` 确认 ColorOS 15 是否抛 `SecurityException`，提前钉死 Phase 4 回退行为。
3. **实验 3：`SCPreferences`（含 `__LINK__` + `DNS: 223.5.5.5` + `ServiceOrder[0]`）+ 关 `en0` + FlClash `utun4` 路由/DNS 联调验证**
   - 在 `feth` 拿到 DHCP 地址后写入完整 `SCPreferences` 三元组并关闭 `en0` Wi-Fi，实测：① `configd` 是否自动跑 DHCP 还是需补调一次 `ipconfig set <feth> DHCP`；② `State:/Network/Global/IPv4 -> PrimaryInterface` 是否切为 `<feth>`；③ FlClash `utun4` 是否正常拦截 `223.5.5.5:53` 返回 `198.18.x.x` Fake-IP 并经由 OPPO 5G 正常翻墙分流。