Analyzing architecture.md
Analyzing requirements.md
Analyzing Android-USB-Mac_调研报告.md
Analyzing result.md
Analyzed SKILL.md:L1-213
Analyzed SKILL.md:L1-122
Analyzed SKILL.md:L1-228
Ran list workspace and target directories · Exited with code 1
Analyzed architecture.md:L1-404
Analyzed requirements.md:L1-87
Analyzed Android-USB-Mac_调研报告.md:L1-173
Ran list files in Android-USB-Mac workspace
Analyzed result.md:L1-414
Analyzed 技术架构核验报告.md:L1-220
Analyzed exp1_feth_test.c:L1-119
Analyzed exp2_rndis_probe.c:L1-271
Analyzed exp3_scprefs_test.swift:L1-186
Analyzed result.md:L1-414
Ran list sosumi MCP tool schemas
Ran check pf.conf, sysctl, and macOS/Swift versions
Ran inspect Homebrew libusb-1.0.a and pkgconfig flags
Ran check com.apple pf anchor, ifconfig, and routing tables
Ran inspect preferences.plist, scutil nwi, and user groups · Exited with code 1
Ran check IOUSBHostDevice constants in macOS 15.3 SDK
Ran check LOCAL_PEERCRED, xucred, and launch_activate_socket in SDK
Analyzed instructions.md:L1
Analyzed searchAppleDocumentation.json:L1
Analyzed fetchAppleDocumentation.json:L1
Ran test pf rule syntax and inspect scutil DNS configuration · Exited with code 1
Ran inspect sockio.h, if.h, and bpf.h in macOS 15.3 SDK · Exited with code 1
Ran inspect IOPMLib.h and IOMessage.h for power management contracts
Ran inspect SystemConfiguration headers in macOS 15.3 SDK
Ran verify valid macOS pfctl ICMPv6 syntax and scutil DNS state
Ran check bpf.h and if.h exact struct and ioctl definitions · Exited with code 1
Ran check pfctl -E/-X and pf.conf return-icmp6 manual pages
Ran inspect Sets and ServiceOrder in preferences.plist
Ran disassemble /sbin/ifconfig setifpeer and ifcreate on macOS 15.3
Ran check pfctl numeric ICMPv6 code and struct ifdrv in SDK · Exited with code 1
Ran inspect peer command in /sbin/ifconfig and struct ifdrv header
Ran check struct ifdrv definition in SDK and syntax-check exp1_feth_test.c
Used MCP tool: macos-dev-mcp_sosumi/searchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/searchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/searchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/searchAppleDocumentation
Analyzed actors.md:L1-701
Analyzed sendable.md:L1-599
Analyzed api.md:L1-68
Used MCP tool: macos-dev-mcp_sosumi/fetchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/fetchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/fetchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/fetchAppleDocumentation
Used MCP tool: macos-dev-mcp_sosumi/fetchAppleDocumentation
Analyzed data.md:L1-52
Analyzed threading.md:L1-541
Ran check man 4 bpf for select/poll/timeout and BIOCSBLEN rules
Ran check SCDynamicStoreCopyConsoleUser and libusb auto-detach docs
Ran search XNU if_fake.c and SIOCIFCREATE specification via byted-web-search · Exited with code 2
Searched "if_clone_create" xnu "bsd/net/if.c" OR "if_clone.c" SIOCIFCREATE unit
Searched "if_fake.c" "if_fake_var.h" "IF_FAKE_S_CMD_SET_PEER" xnu
Searched "PacketAlignmentFactor" "REMOTE_NDIS_PACKET_MSG" "MessageLength" MS-RNDIS padding
Searched "monitor_darwin.go" mihomo "auto-detect-interface" default route
Ran check man 4 bpf select/poll behavior and xucred NGROUPS limit
Ran check libusb-1.0.a Darwin symbols and /sbin/ifconfig feth strings
Ran check current user groups and libusb-1.0.a Darwin implementation details
Ran verify exact SIOCSDRVSPEC size in /sbin/ifconfig binary
Ran disassemble darwin_detach_kernel_driver in libusb-1.0.a
Ran disassemble libusb-1.0.a darwin_detach_kernel_driver and darwin_claim_interface with relocations
Ran verify exact ifd_len in /sbin/ifconfig setifpeer disassembly
Analyzed output.txt:L1-211
Ran inspect rest of darwin_detach_kernel_driver and darwin_capture_claim_interface
Searched "darwin_detach_kernel_driver" "darwin_capture_claim_interface" libusb darwin_usb.c
Ran inspect end of darwin_detach_kernel_driver and darwin_reenumerate_device
Searched "if_clone_create" "bytoff" "unit" xnu "if.c"
Searched "SCDynamicStoreCopyConsoleUser" loginwindow root uid 0 fast user switching macOS
Searched "MenuBarExtra" "window" "SettingsLink" OR "openSettings" LSUIElement macOS 15 Sequoia behind window
Searched "svc usb setFunctions" ColorOS 15 OR Android 15 SecurityException MANAGE_USB adb shell
Searched "usbFunctionsFromString" "UsbManager.java" "FUNCTION_RNDIS" "svc usb setFunctions"
Searched "if_clone_create" "dlil.c" OR "if.c" "apple-oss-distributions/xnu" SIOCIFCREATE
Searched "NAME_TO_CODE.put" OR "Invalid function" "usbFunctionsFromString" UsbManager.java
Searched "ifconfig feth create" OR "ifconfig bridge create" macOS SIOCIFCREATE
Searched "NAME_TO_CODE.put(UsbManager.USB_FUNCTION_RNDIS" "FUNCTION_ADB" UsbManager.java
Ran inspect ifcreate implementation in /sbin/ifconfig
Ran test unprivileged ifconfig feth create vs feth10 create output · Exited with code 1
Searched "SETTABLE_FUNCTIONS" "areSettableFunctions" UsbManager.java FUNCTION_RNDIS FUNCTION_ADB
Searched "svc usb setFunctions" "rndis,adb" IllegalArgumentException areSettableFunctions UsbService.java
Searched "android.settings.TETHER_SETTINGS" OR "com.android.settings/.TetherSettings" ColorOS OR Android 14 15 exported SecurityException
Ran check libusb_interrupt_event_handler and extra_length in libusb.h
Searched "libusb_config_descriptor" "extra" IAD "Interface Association Descriptor" "altsetting" "endpoint" libusb descriptor.c
Ran verify launchd.plist socket keys in launch.h/manpage and libusb IAD API
Searched "rndis_rx_fixup" "rndis_host.c" msg_len data_offset data_len align
Searched "f_rndis.c" OR "rndis.c" "rndis_add_header" "MessageLength" multi-packet Linux gadget
Searching "skb_pull(skb, msg_len)" OR "REMOTE_NDIS_PACKET_MSG" "rndis_rx_fixup" rndis_host.c
Searched rndis_rx_fixup "skb->len" "msg_len" "data_offset" linux kernel
Ran check SO_DEBUG vs LOCAL_PEERCRED, membership.h, and SMAppService.h in SDK
Ran read man 8 ipconfig on macOS 15.3
Searched "frosty-universe/usb-android-tethering" feth SystemConfiguration OR SCDynamicStore OR ipconfig OR DHCP
Searched site:github.com/frosty-universe/usb-android-tethering

> **路径核实说明**：原路径 `project1219` 在当前工作区实际目录名为 `Android-USB-Mac`，以下针对最新 `v2.0` 版 [architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md)（对照 [requirements.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/requirements.md)、[Android-USB-Mac_调研报告.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/Android-USB-Mac_%E8%B0%83%E7%A0%94%E6%8A%A5%E5%91%8A.md)、[result.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/.gemini-task/20261219-154508/result.md) 及一轮修订记录 [技术架构核验报告.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/%E6%8A%80%E6%9C%AF%E6%9E%B6%E6%9E%84%E6%A0%B8%E9%AA%8C%E6%8A%A5%E5%91%8A.md)）进行独立二轮复审。
> 
> **前期已通过实证确认正确的核心项**（本报告不再重复挑刺）：`if_fake_request` 160B (`0xa0`) 结构体与 `+0x20` 偏移（已反汇编本机 `/sbin/ifconfig` `arm64e` `0x10000b138..0x10000b1a4` 确认）、`BPF` 512KB 上限与 `BIOCSBLEN → BIOCSETIF → BIOCPROMISC` 时序、RNDIS `DataOffset + 8` 无符号防溢出拆包与 `LIBUSB_TRANSFER_ADD_ZERO_PACKET`、公网 DNS `223.5.5.5` 防穿透本机 FlClash `utun4`、静态链接 `/opt/homebrew/lib/libusb-1.0.a`（本机 `1.0.29` `arm64` 归档库及 `libusb-1.0.pc` `Libs.private` 四项系统框架已核实）。

---

## 一、P0 级问题（技术错误 / 无法落地，编码前必须修正）

### P0-1：`pf` 子锚点 `com.androidusbmac` 在 macOS 15.3 下存在四重失效机制（规则语法报错、孤儿锚点零命中、`pf` 默认未启用且缺引用计数 Token、NCM 双栈穿透 FlClash）
1. **对应章节定位**：§3 架构图、§4.3.2 `CDC-NCM` 借用模式、§4.3.3 `pf` 独立子锚点、§6 `StateStore` 与逆序清理（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L78)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L194-L202)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L289-L292)）
2. **问题与实证依据**：
   - **① 规则语法直接编译失败**：在本机 macOS 15.3 终端实测文档第 199 行规则：
     `echo 'block return-icmp6(addr-unreach) out quick inet6 from any to 2000::/3' | pfctl -nvf -`
     **直接报错退出（Exit 1）**：`stdin:1: unknown icmp code addr-unreach`。macOS OpenBSD `pf` 的合法 ICMPv6 代码名为 `addr-unr`（数值 `3`），或直接使用 `block return out quick ...`（按 `man 5 pf.conf` 第 807 行，对 TCP 直接回 `TCP RST`、对 UDP 回 `ICMPv6 Unreachable`，双栈回退更快）。
   - **② 顶层锚点 `com.androidusbmac` 未挂载进主规则集（100% 死规则）**：核查本机 `/etc/pf.conf`，系统主规则集**仅挂载了 `anchor "com.apple/*"`**（无 `anchor "com.androidusbmac"`）。向顶层 `-a com.androidusbmac` 灌入规则只会在内核创建游离锚点，**数据包求值路径永远不会进入该锚点**；且 `/etc/pf.conf` 明确警告严禁刷写主规则集。
   - **③ macOS 默认不启用 `pf` 且缺失 `-E` / `-X <token>` 引用计数管理**：本机 `/etc/pf.conf` 头部注释与 `man 8 pfctl`（第 89–95 行）明确指出：macOS 开机仅加载 `/etc/pf.conf` 但 **`pf` 默认处于 `Disabled` 状态**，单纯 `pfctl -a ... -f -` 不会开启 `pf`；断开时仅跑 `pfctl -a ... -F all` 也不会释放启用计数（而用 `pfctl -d` 则会粗暴关停系统防火墙 / AirDrop / 网络共享的 `pf` 实例）。
   - **④ `CDC-NCM` 模式下原生 5G IPv6 直接穿透本机 FlClash TUN**：核查本机 `ifconfig en0`（存在电信 `240e:47f:...` 公网 IPv6）与 `netstat -rn -f inet6`（**本机 FlClash `utun4` 为纯 IPv4 TUN，`inet6` 路由表中无任何 `utun4` 路由**），以及 `preferences.plist` 中 `en3`/`en4` 默认 `"IPv6" => { "ConfigMethod" => "Automatic" }`。国内三大运营商 5G 开启 USB 共享均会通过 SLAAC 下发 `2408::`/`2409::`/`240e::` 公网 IPv6：在 `CDC-NCM` 借用模式下文档第 194 行未关闭 `IPv6`，且第 197 行限定“USB 接口无公网 IPv6 时才加载 `pf`”，将导致 Google/Claude/ChatGPT/GitHub 的双栈流量 **100% 绕过 FlClash `utun4` 从 5G IPv6 裸连撞墙**。
3. **可直接落地的修正方案**：
   - **锚点命名迁入系统预挂载通配空间**：改用 `com.apple/com.androidusbmac`（天然命中 `/etc/pf.conf` 的 `anchor "com.apple/*"`，零修改系统配置文件）。
   - **修正规则语法并覆盖 NAT64 前缀**：
     ```pf
     block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }
     ```
     （已在本机通过 `pfctl -nvf -` 实测校验）。
   - **启用与引用计数回滚闭环**：通过 `pfctl -E -a com.apple/com.androidusbmac -f -` 一步加载并增加启用引用计数，从 `stderr` 解析 `Token : <uint64>`，将 `StateStore` 中的 `pfAnchorLoaded: Bool` 替换为 `pfToken: String?` 持久化至 `state.json`；断开、休眠或崩溃重启自检时依次执行 `pfctl -a com.apple/com.androidusbmac -F all` 与 `pfctl -X <pfToken>`（若跨重启内核 Token 已失效则忽略 `EINVAL`）。
   - **统一双模式 IPv4-only 基线**：`borrowedNativeService`（`CDC-NCM`）在 `state.json` 中额外备份 `previousIPv6`，接管期间同步临时设为 `IPv6 = ["ConfigMethod": "Off"]`，断开时精确还原；同时只要检测到 FlClash TUN 在线且未接管 IPv6 路由，始终保持该 `pf` 锚点生效。

---

### P0-2：`launchd.plist` Socket Activation 键值类型/进制错误必致 `EACCES` 拒连，且缺 `RunAtLoad` 导致崩溃自愈与无 UI 自动建链失效
1. **对应章节定位**：§5 特权守护进程与安全 IPC 设计、§6 启动自检、§8 打包配置（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L243-L245)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L303)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L370)）
2. **问题与实证依据**：
   - 核查本机 `MacOSX.sdk/usr/include/launch.h`（第 148–150 行）与 `man 5 launchd.plist`（第 618–629 行）：
     1. **`SockPathGroup` 仅接受 `<integer>` GID，不接受字符串 `"admin"`**：`man 5 launchd.plist` 明确声明 `SockPathGroup <integer> — specifies the group ID`。文档第 244 行写 `SockPathGroup = admin`（字符串）会导致 `launchd` 类型校验失败或忽略该键，Socket 保持 `root:wheel (0)`，普通用户态 App 连接 `/var/run/android-usb-mac.sock` 必报 `EACCES`。
     2. **`SockPathMode` 写 `0660` 会被 XML Plist 按十进制解析为 `660`（八进制 `01224` = `--w--w-r-T`）**：`man 5 launchd.plist` 第 627 行专门警告：*“Known bug: Property lists don't support octal, so please convert the value to decimal.”* 写 `<integer>0660</integer>` 会直接破坏读写权限导致无法连接。
   - **纯按需 Socket Activation 与后台职责矛盾**：若 `com.androidusbmac.helper.plist` 仅配 `Sockets` 而未配 `RunAtLoad = true`，则 Mac 断电崩溃重启后只要用户未手动打开菜单栏 App（开机自启为可选项），`HelperDaemon` 永远不会启动执行 §6 第 303 行的 `state.json` 孤儿网络配置回滚，导致开机断网；同时未开 UI 时插线也无法自动接管 USB 网络。
3. **可直接落地的修正方案**：
   - 在 `com.androidusbmac.helper.plist` 中明确指定十进制整数与常驻自愈策略，并在 `HelperIPCServer` 启动时调用 `<launch.h>` 的 `launch_activate_socket("ipc", &fds, &cnt)` 接管监听句柄：
     ```xml
     <key>RunAtLoad</key>
     <true/>
     <key>KeepAlive</key>
     <true/>
     <key>Sockets</key>
     <dict>
         <key>ipc</key>
         <dict>
             <key>SockFamily</key>
             <string>Unix</string>
             <key>SockPathName</key>
             <string>/var/run/android-usb-mac.sock</string>
             <key>SockPathOwner</key>
             <integer>0</integer>
             <key>SockPathGroup</key>
             <integer>80</integer> <!-- admin gid=80，严禁写 <string>admin</string> -->
             <key>SockPathMode</key>
             <integer>432</integer> <!-- 八进制 0660 的十进制值，严禁写 0660 -->
         </dict>
     </dict>
     ```

---

### P0-3：`SCPreferences` 提交后 `800ms` 补调 `ipconfig set <fethX> DHCP` 构成自毁式竞态，会反注销 `<UUID>` 服务导致置顶与公网 DNS 双失效
1. **对应章节定位**：§4.3.2 持久化 `SCPreferences` 三元组注册与 DHCP 双保险（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L193)）
2. **问题与实证依据**：
   - 核查本机 `man 8 ipconfig`（第 53–54 行与第 147–176 行）：
     1. **强制 ARP 冲突探测耗时远超 `800ms`**：`IPConfiguration` 文档明确记载 *“In all cases, the IPConfiguration agent performs IP address conflict detection before assigning an IP address to an interface.”* `configd` 收到 `SCPreferencesApplyChanges` 后发起 DHCP 四步握手并执行 ARP DAD 探测通常需 **`1.5s–3.0s`** 才会向 `SCDynamicStore` 发布 `State:/Network/Service/<UUID>/IPv4`。设 `800ms` 超时会导致兜底逻辑在正常流程中**近乎 100% 误触发**。
     2. **`ipconfig set` 会直接销毁已注册的持久化服务**：`man 8 ipconfig` 第 147–151 行明确规定：*“`ipconfig set interface-name DHCP`: Sets the interface to have a new temporary network service... **Any existing services on the interface for the particular protocol (IPv4 or IPv6) are first de-configured before the new service is instantiated.**”* 一旦在 `800ms` 触发该命令，`IPConfiguration` 会立刻把刚注册的 `<UUID>` 服务卸载，换成一个不在 `ServiceOrder[0]` 内、且无公网 DNS 配置的临时服务（直接继承 OPPO `192.168.x.1` 私网 DNS，且下次任何网络变动即被清除），**瞬间击穿 `en0` 优先级压制与 FlClash Fake-IP 防穿透两大核心需求**！
3. **可直接落地的修正方案**：
   - **移除 `800ms` 抢跑 `ipconfig set` 逻辑**：写全 `SCPreferences` 三元组（含 `__LINK__`）且 `fethX` 已处于 `IFM_ACTIVE` 时，`configd` 会原生驱动 `<UUID>` 完成 DHCP；将 `State:/Network/Service/<UUID>/IPv4` 的等待超时放宽至 **`6s–8s`**。
   - 若超时仍未拿到租约，优先通过 `SCPreferencesPathSetValue` 触发一次该服务的 `DHCP` 重协商（或在 Phase 0 `exp3_scprefs_test` 实测确认 `configd` 对 `fethX` 原生生效），**严禁在持久化 `<UUID>` 服务存活期对其混用 `ipconfig set <fethX> DHCP`**。

---

### P0-4：ADB 自动触发命令 `svc usb setFunctions rndis,adb` 违反 Android `UsbManager` 单功能位校验，在所有现代 Android 上 100% 抛 `IllegalArgumentException`
1. **对应章节定位**：§3 架构图、§4.5.2 命令与回退、§8 目录注释、§9 风险表、§10 Phase 0（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L89)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L231)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L363)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L390)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L400)）
2. **问题与实证依据**：
   - 一轮修订混淆了底层属性 `setprop sys.usb.config rndis,adb` 与 Binder 服务命令 `svc usb setFunctions` 的参数语义。
   - 核查 AOSP `frameworks/base/core/java/android/hardware/usb/UsbManager.java` 与 `UsbService.java`：
     - `SETTABLE_FUNCTIONS` 掩码仅包含 `FUNCTION_MTP | FUNCTION_PTP | FUNCTION_RNDIS | FUNCTION_MIDI | FUNCTION_NCM | FUNCTION_UVC`，**不包含 `FUNCTION_ADB`**；
     - `UsbService.setCurrentFunctions()` 强制执行 `Preconditions.checkArgument(UsbManager.areSettableFunctions(functions))`，要求 `(~SETTABLE_FUNCTIONS & functions) == 0 && Long.bitCount(functions) == 1`。
     - 传入 `rndis,adb` 在**任何 Android 9–15 机型（即便已授权甚至 Root 放行 `MANAGE_USB`）上均会 100% 触发 `java.lang.IllegalArgumentException` 崩溃退出**！而在 USB 调试已开启时，传入单一参数 `rndis`，Android `UsbDeviceManager` 会在内部自动拼合保留 `,adb` 功能位，绝不会掐断调试会话。
3. **可直接落地的修正方案**：
   - 将全文所有 `svc usb setFunctions rndis,adb` 统一修正为：
     ```bash
     adb -s <serial> shell svc usb setFunctions rndis
     ```

---

### P0-5：`CRNDISBridge` 停机清理存在 BPF 无限阻塞死锁与 `libusb` 异步 Transfer 未排空引发的 Use-After-Free 崩溃
1. **对应章节定位**：§4.2.3 BPF 初始化、§4.2.4 双线程并发模型、§6 逆序原子清理第 2 步（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L152-L176)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L293)）
2. **问题与实证依据**：
   - **线程 2（BPF 读线程）死锁**：核查本机 `man 4 bpf` 第 126–127 行，`BIOCSRTIMEOUT` 在 `open(2)` 后默认为 `0`（**无限期阻塞等待**）。文档 §4.2.3 未设超时也未设 `O_NONBLOCK` 唤醒管道，§4.2.4 让线程 2 直接阻塞调用 `read(bpf_fd, buf, blen)`，而 §6 第 293 行要求“先停止 `CRNDISBridge` 双线程，再关闭 `/dev/bpf*` 描述符”——若拔线或合盖休眠瞬间无出站包经过 `fethY`，`pthread_join(bpf_thread)` 将**永久死锁**（若反过来跨线程强行 `close(bpf_fd)`，在 XNU 字符设备活跃 `fo_read` 引用下同样存在内核 `closef_locked` 阻塞或 fd 复用竞态）。
   - **线程 1（`libusb` 异步池）悬垂回调崩溃**：线程 1 预提交了 16–32 个异步 RX `libusb_transfer`（及在途 TX transfer）。在 `libusb-1.0` 中，直接停止事件循环并调用 `libusb_free_transfer` / `libusb_release_interface` / `libusb_close` 而不先逐个 `libusb_cancel_transfer` 并在事件循环中排空全部 `LIBUSB_TRANSFER_CANCELLED` 完成回调，会导致 `IOUSBHost` 异步回调写入已释放内存触发 `EXC_BAD_ACCESS`。
3. **可直接落地的修正方案**：
   - 在 `bridge_engine.c` 中固化确定性无锁停机序列：
     1. **BPF 读线程可唤醒设计**：创建一对自唤醒管道 `stop_pipe[2]`，将 `bpf_fd` 设为 `O_NONBLOCK`（配合已有的 `BIOCIMMEDIATE = 1`），线程 2 使用 `poll()` / `kqueue()` 同时监听 `{ bpf_fd, stop_pipe[0] }`；停机时向 `stop_pipe[1]` 写入 1 字节，线程 2 立即退出 `poll` 并安全 `pthread_join`，确保不再提交新 TX transfer；
     2. **`libusb` 异步排空序列**：设置原子停机标志后调用 `libusb_interrupt_event_handler(ctx)`（本机 `/opt/homebrew/include/libusb-1.0/libusb.h:2211` 已确认支持）唤醒线程 1；若非物理拔线（`!= LIBUSB_ERROR_NO_DEVICE`），在线程 1 内提交 `200ms` 短超时 `REMOTE_NDIS_HALT_MSG`，随后对全部在途 RX/TX/Interrupt transfer 调用 `libusb_cancel_transfer()`，**持续驱动 `libusb_handle_events_timeout_completed()` 直至 `in_flight_count == 0`**，最后退出线程 1、释放 transfer 缓冲池、`libusb_release_interface`、`libusb_close` 与 `close(bpf_fd)`。

---

## 二、P1 级问题（高风险 / 关键遗漏，强烈建议编码前补齐）

### P1-1：误判 macOS `libusb` 支持“按接口粒度 auto-detach”（实为整机重枚举抢占会掐断 `adbd`），且 `config->extra` 无法覆盖非首接口后的 IAD
1. **对应章节定位**：§4.1.2 RNDIS 复合设备接口描述符匹配与保护（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L108-L114)）
2. **问题与实证依据**：
   - **反汇编本机 `/opt/homebrew/lib/libusb-1.0.a` 实证**：对 `darwin_usb.o` 执行 `xcrun llvm-objdump -dr` 核查 `_darwin_capture_claim_interface`（`0xb34`）与 `_darwin_detach_kernel_driver`（`0x1128`）：当 `auto_detach` 开启且某接口存在活跃驱动时，`_darwin_capture_claim_interface` 在 `0xb68` 处**直接丢弃接口号传 `w1 = 0`**，进入 `_darwin_detach_kernel_driver` 后在 `root` 权限下（`0x1280: bl _geteuid` → `0x1308: bl _darwin_reenumerate_device`）调用 **`USBDeviceReEnumerate` 整机捕获重枚举**！这与文档第 114 行假设的“root 下按接口粒度的 auto-detach”完全相反——一旦命中（如本机装有 `RNDISaurus` 或 `(0x02, 0x02, 0xFF)` 被 `AppleUSBACM` 匹配），会直接重置整台 OPPO 复合设备，掐断同设备的 `adbd` 与 `MTP` 并引发重枚举风暴。而在无第三方 RNDIS 驱动的标准 macOS 上，RNDIS 接口本身无内核驱动绑定，无需 `auto_detach` 即可直接 `libusb_claim_interface`。
   - **IAD 存储位置盲区**：在 `libusb` 描述符解析器中，`config->extra` 仅存放 **Interface 0 之前**的未知描述符；若复合设备将 `MTP` 放在 Interface 0、而把 RNDIS 的 `IAD (0x0B)` 放在 Interface 0 的最后一个端点之后、Interface 1 之前，该 IAD 实际被存入 `interface[0].altsetting[last].endpoint[last].extra`，仅扫 `config->extra`（如当前 `exp2_rndis_probe.c` 第 90 行）会漏检！核查本机 `/opt/homebrew/include/libusb-1.0/libusb.h` 第 1765 行，`libusb 1.0.29` 已原生提供完整解析全部 IAD 的标准 API。
3. **可直接落地的修正方案**：
   - **默认关闭 `auto_detach`**：显式保持 `libusb_set_auto_detach_kernel_driver(h, 0)`；声明前用 `libusb_kernel_driver_active(h, ctrl_if)` 检查——若已被第三方系统驱动（如 `RNDISaurus`）接管并生成了 `IONetworkInterface` (`enX`)，直接走 `borrowedNativeService` 借用置顶模式而非强抢整机设备。
   - **改用 `libusb 1.0.29` 原生 IAD API**：直接调用 `libusb_get_active_interface_association_descriptors(dev, &iad_array)` 与 `libusb_free_interface_association_descriptors(iad_array)` 精确匹配 `(bFirstInterface, bInterfaceCount)`，替代脆弱的手工 `config->extra` 扫描。

---

### P1-2：`LOCAL_PEERCRED`（`xucred`）客户端鉴权存在 `SOL_LOCAL` 层级陷阱、16 附加组截断误拒与 `loginwindow` `UID 0` 边界漏洞
1. **对应章节定位**：§5 C 层客户端鉴权（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L245)）
2. **问题与实证依据**：
   - **① `SOL_LOCAL` vs `SOL_SOCKET` 鉴权绕过陷阱**：核查本机 `MacOSX.sdk/usr/include/sys/un.h:85-88` 与 `sys/socket.h:122`，`LOCAL_PEERCRED` 值为 `0x001`、所属选项层为 **`SOL_LOCAL (0)`**；而在 `SOL_SOCKET` 层 `0x0001` 恰好是 **`SO_DEBUG`**！若开发者照搬 Linux `SO_PEERCRED` 习惯误传 `SOL_SOCKET`，`getsockopt` 会返回 `0`（成功读取 4 字节 `SO_DEBUG`），导致未初始化/清零的 `cred.cr_uid == 0` 被误判为 `root` 放行！
   - **② `xucred.cr_groups[16]` 截断误拒风险（本机实测已达临界点）**：核查本机 `sys/ucred.h:104` 与 `sys/syslimits.h:96`，`xucred.cr_groups` 上限固定为 `NGROUPS_MAX = 16`；而实测**本机当前用户 `id` 输出恰好已满 16 个组**（`20,12,61,79,80,81,701,33,98,100,204,250,395,398,399,400`）！只要用户后续安装 Wireshark（`access_bpf`）或新增任一排在前面的系统组，`gid 80 (admin)` 就可能被挤出 `cr_groups[0..15]`，手写数组遍历将直接把合法管理员拒之门外。
   - **③ `SCDynamicStoreCopyConsoleUser` 锁屏/切换用户陷阱**：当 Mac 处于开机未登录界面或快速用户切换登录窗时，`SCDynamicStoreCopyConsoleUser` 返回用户名为 `"loginwindow"` 且 `uid == 0`。
3. **可直接落地的修正方案**：
   - `peer_auth.c` 中强制写明：`getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len)`，并严格断言 `rc == 0 && len == sizeof(struct xucred) && cred.cr_version == XUCRED_VERSION`。
   - 每次 `accept()` 动态调用 `SCDynamicStoreCopyConsoleUser(store, &consoleUID, nil)`，显式过滤 `name == nil || name == "loginwindow"`（单独允许真实进程 `cred.cr_uid == 0` 用于 root 维护脚本）；对非 0 `ConsoleUserUID`，调用 `<membership.h>`（本机 SDK `usr/include/membership.h:231` 已核实）的 `mbr_uid_to_uuid(cred.cr_uid, u)` + `mbr_gid_to_uuid(80, g)` + `mbr_check_membership(u, g, &isAdmin)` 校验 `admin` 组资格，彻底消除 16 组截断 Bug。

---

### P1-3：`IORegisterForSystemPower` 遗漏 `kIOMessageCanSystemSleep` 应答，必致 Mac 空闲休眠卡顿 30 秒
1. **对应章节定位**：§6 合盖休眠与唤醒自愈（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L301-L302)）
2. **问题与实证依据**：
   - 经 `macos-dev-mcp_sosumi` 核查 Apple 官方文档 `IORegisterForSystemPower` 及本机 `MacOSX.sdk/.../IOKit.framework/Headers/pwr_mgt/IOPMLib.h:151-163`：
     - 当 Mac 进入空闲自动休眠（Idle Sleep）时，内核首先投递 **`kIOMessageCanSystemSleep`**，**客户端必须调用 `IOAllowPowerChange`（或 `IOCancelPowerChange`）应答**；文档若只写处理 `kIOMessageSystemWillSleep` 与 `kIOMessageSystemHasPoweredOn`，未应答 `kIOMessageCanSystemSleep` 会导致每次系统空闲休眠被内核挂起等待 **30 秒超时**！
     - 反之，对 `kIOMessageSystemWillPowerOn`、`kIOMessageSystemHasPoweredOn`、`kIOMessageSystemWillNotSleep` 三个事件，官方文档明确规定 **Caller must NOT acknowledge**（严禁调用 `IOAllowPowerChange`）。
3. **可直接落地的修正方案**：
   - 在 `USBDeviceMonitor` 电源回调 `switch messageType` 中完整穷举契约：
     - `kIOMessageCanSystemSleep`：立即调用 `IOAllowPowerChange(rootPort, Int(bitPattern: messageArgument))` 放行（不做拆链，防被其他应用否决休眠时白断网）；
     - `kIOMessageSystemWillSleep`：同步触发逆序原子清理（必须在几百毫秒内完成，依赖 P0-5 的非阻塞停机），完成后调用 `IOAllowPowerChange`；
     - `kIOMessageSystemHasPoweredOn`：不调 `IOAllowPowerChange`，延迟 `500ms` 重扫 USB 总线按需建链；其余消息直接 `break`。

---

### P1-4：Swift 6.1 严格并发下仅绑定串行 `DispatchQueue` 无法通过编译器 `@Sendable` 隔离检查
1. **对应章节定位**：§2 Swift 6.1 严格并发隔离契约、§8 `HelperDaemon` 模块（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L29)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L34-L36)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L353-L360)）
2. **问题与实证依据**：
   - 本机工具链为 `Apple Swift version 6.1.2`。在 `Package.swift` 声明 `// swift-tools-version: 6.1` 时默认启用 **Swift 6 Language Mode**（完整编译期数据竞争安全检查）。
   - 对照 `swift-concurrency` 规范：`DispatchQueue` 本身不是编译器可静态证明的 Actor 隔离域。`DispatchQueue.async` 与 `DispatchSourceRead/Timer.setEventHandler` 的闭包签名均强制要求 `@Sendable () -> Void`——若 `HelperDaemon` 各管理器定义为普通 `class`，在队列闭包与 C `refcon` 回调之间读写状态会全线触发编译错误 `Capture of 'self' with non-Sendable type ... in a '@Sendable' closure`；同时使用 `main.swift` 定义顶层实例也会触发 Swift 6 全局可变状态隔离错误。
3. **可直接落地的修正方案**：
   - **采用自定义 `SerialExecutor` 的 `actor` 统一封装控制面**：实现绑定在 `let controlQueue = DispatchQueue(label: "com.androidusbmac.helper.control")` 上的 `final class DispatchQueueExecutor: SerialExecutor`，令核心状态机 `actor HelperCoordinator` 使用该 `unownedExecutor`；`IONotificationPortSetDispatchQueue`、`SCDynamicStoreSetDispatchQueue` 与 `DispatchSource` 统一挂载至同一 `controlQueue`，在 C 回调入口通过 `coordinator.assumeIsolated { ... }` 零开销切入 Actor 隔离域（无需任何 `@unchecked Sendable` 逃生舱）。
   - 将 `HelperDaemon/main.swift` 改为 `@main struct HelperDaemonMain { static func main() { ... dispatchMain() } }`，规避顶层全局变量并发报错；`SharedIPC` 所有跨进程模型显式声明 `public struct ...: Codable, Sendable, Equatable`。

---

### P1-5：双探针存在 Fake-IP / 墙外目标误判陷阱，且写死 `Proxies: {}` 会冲掉本机 FlClash 系统代理配置
1. **对应章节定位**：§4.3.2 `SCPreferences` `Proxies` 字段、§4.4.2 双探针诊断模型（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L190)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L216-L220)）
2. **问题与实证依据**：
   - **双探针假阴性陷阱**：
     1. `USB Direct Probe` 使用 `IP_BOUND_IF` 强绑 `fethX` 时，**严禁传入域名**（否则 `mDNSResponder` 会经过 FlClash `utun4` 返回 `198.18.x.x` Fake-IP，强绑 `fethX` 把 `198.18.x.x` 发给 OPPO 5G 基带必 100% 超时黑洞）；必须直接连纯 IPv4 字面量（如 `223.5.5.5:443` 或 `119.29.29.29:443` TCP `connect` + USB 网关 `192.168.x.1` 探测）。
     2. `System Stack Probe` 若使用 `gstatic.com` / `cloudflare.com` 等境外域名，在用户**关闭 FlClash 纯 5G 直连上网**时会被 GFW 阻断，误触发文档第 220 行的故障告警。
   - **`Proxies: {}` 清空 FlClash 系统代理隐患**：核查本机 `/Library/Preferences/SystemConfiguration/preferences.plist`（第 30–37 行、第 58–65 行、第 84–94 行），本机网络服务中实际配置有 FlClash 的 `127.0.0.1:7890` HTTP/HTTPS/SOCKS 系统代理记录。当用户以「系统代理模式（或 TUN + 系统代理双开）」运行 FlClash 时，新建 `Android-USB-Mac` 服务若硬编码空字典 `Proxies: {}` 并置顶 `ServiceOrder[0]`，会导致 `State:/Network/Global/Proxies` 瞬间被清空，浏览器在非 TUN 模式下直接掉代理。
3. **可直接落地的修正方案**：
   - `USB Direct Probe` 明确限定**仅探测 DHCP 网关 IP 与国内高可用公网 IP 字面量（`223.5.5.5:443` / `119.29.29.29:443` TCP 握手，零 DNS 解析）**；`System Stack Probe` 默认探测国内外双通端点（如 `http://connectivitycheck.platform.hicloud.com/generate_204` 或 `https://www.qualcomm.cn/generate_204`），仅在检测到 FlClash TUN 在线时附加海外连通性参考。
   - 注册 `/NetworkServices/<UUID>` 时先读取当前 `State:/Network/Global/Proxies`：若存在启用且指向本机回环（`127.0.0.1` / `localhost`）的代理配置，自动克隆继承至新服务的 `Proxies` 字典（否则写 `{}`），兼容 FlClash 系统代理与 TUN 双模式。

---

## 三、P2 级问题（架构精简与体验优化建议）

### P2-1：macOS 15 Sequoia 下 `LSUIElement = true` + `MenuBarExtra(.window)` 打开 `Settings` 窗口默认失焦隐身，及 `@Observable` 规范化
1. **对应章节定位**：§7 SwiftUI 菜单栏应用交互架构、§8 `AndroidUSBMacApp`（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L309-L326)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L360-L366)）
2. **问题与实证依据**：经 `macos-dev-mcp_sosumi`（`MenuBarExtra` / `SettingsLink`）及 `swiftui-pro` 核查，在 macOS 15 Sequoia 上设置 `LSUIElement = true`（`.accessory` 激活策略）后，从 `.menuBarExtraStyle(.window)` 弹窗内直接用 `SettingsLink` 打开 `Settings` Scene，设置窗口会创建在当前前台应用（如浏览器/终端）**背后**且不抢焦点，用户点击“设置...”看似无反应；同时 Swift 6.1 + macOS 15 应摒弃旧版 `ObservableObject`。
3. **可直接落地的修正方案**：
   - `MenuBarView` 中使用 `@Environment(\.openSettings) private var openSettings`，在点击“设置...”按钮时依次执行 `NSApp.activate(ignoringOtherApps: true)`（必要时临时切 `.regular` 并在设置窗关闭时切回 `.accessory`）与 `openSettings()`，并收起 Popover。
   - `AppViewModel` 明确标注 `@MainActor @Observable final class AppViewModel`（按 `swiftui-pro` 规范，严禁在 `@Observable` 类内部使用 `@AppStorage`，所有持久化配置统一经 IPC 与 Helper 同步）。

---

### P2-2：明确 `feth` 单元号显式递增分配，补充 `tso_support == 0` 与帧长边界保护
1. **对应章节定位**：§4.2.2 `feth` 动态接口名分配与 `net.link.fake` 开关、§4.2.4 拆装包（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L131-L135)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L168-L176)）
2. **问题与实证依据**：
   - 文档第 135 行并列写了“从 `feth10`/`feth11` 起探测空闲单元**或**向 `SIOCIFCREATE` 传入 `"feth"` 读取回写”——实查本机 `/sbin/ifconfig` 内部对克隆接口走的是 `SIOCIFCREATE2` 分支，保留两条不确定路径徒增编码分支风险，显式循环 `feth10..feth99` 遇 `EEXIST` 递增已在 `experiments/phase0/exp1_feth_test.c` 验证最直观可靠。
   - 核查本机 `sysctl net.link.fake` 输出，除 `hwcsum=0, bsd_mode=1, nxattach=0` 外，还存在 `net.link.fake.tso_support: 0`（`tso_buf_size: 16384`）与 `fcs: 0`、`trailer_length: 0`。若外部工具改过 `tso_support=1`，内核向 `fethX` 下发 `>1514B` 超大帧将超出手机 `INITIALIZE_CMPLT` 返回的 `dev_max_transfer_size`（通常 `1580B`）；同时 XNU `bpfwrite` 对 `< 14B`（以太网头长）或 `> 1518B` 的帧会报 `EMSGSIZE`。
3. **可直接落地的修正方案**：
   - 统一固定采用 `for (unit = 10; unit < 98; unit += 2)` 显式单元号调用 `SIOCIFCREATE` 分配相邻 `(fethX, fethY)`；
   - `net.link.fake` 自检列表补入 `tso_support == 0`、`fcs == 0`、`trailer_length == 0`；RX 写 BPF 前校验 `14 <= data_len && data_len <= 1518`，TX 封装前校验 `44 + bh->bh_caplen <= dev_max_transfer_size`（超限记入 `drops` 而非越界写缓冲）。

---

### P2-3：ColorOS 15 拉起共享设置页改用标准隐式 Intent Action 替代硬编码内部类名
1. **对应章节定位**：§4.5.2 第 2 步设置页回退（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L232)）
2. **问题与实证依据**：在 Android 14/15 与 OPPO ColorOS 15（深度定制 `com.oplus.wirelesssettings`）中，显式指定内部组件 `-n com.android.settings/.TetherSettings` 常因 Activity 未 `exported` 或类名迁移抛 `SecurityException` / `ActivityNotFoundException`。
3. **可直接落地的修正方案**：优先执行公开标准隐式 Action：`adb -s <serial> shell am start -a android.settings.TETHER_SETTINGS`（若返回非 0 再回退 `-a android.settings.WIRELESS_SETTINGS`）。

---

### P2-4：`StateStore` 补齐 `setID` 防切换“网络位置”残留、`ServiceOrder` 防漂移熔断及本地重编签名稳定性
1. **对应章节定位**：§4.3.4 优先级防漂移、§6 `StateStore`、§8 `Packaging/bundle-app.sh`（[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L204)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L284-L297)、[architecture.md](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/docs/architecture.md#L369)）
2. **问题与实证依据**：
   - `state.json` 未记录注册时的 `setID`（如本机 `4270AC2E-A862-4936-8D8A-060FF0FFD6D2`）；若连接期间用户切换了 macOS 网络位置（`CurrentSet`），断开清理只查新 `CurrentSet` 会在原 Set 下残留悬空 `__LINK__`。
   - `ServiceOrder[0]` 1s 自动重置顶若遇企业 VPN 客户端同样抢 `[0]`，会产生 `preferences.plist` 无限互抢写风暴。
   - 无付费 Developer ID 阶段若用纯 `codesign -s -`（ad-hoc）且从构建目录运行，每次重编 CDHash 变化会导致 macOS 15 `tccd` 通知权限与 `SMAppService.mainApp` 登录项失效。
3. **可直接落地的修正方案**：
   - `state.json` 增加 `registeredSetID: String`，回滚时对 `registeredSetID` 与当前 `CurrentSet` 同时清理；
   - `ServiceOrder` 自动重置顶增加滑窗熔断（如 30 秒内连续触发 ≥ 3 次则暂停抢占并在 UI 弹告警）；
   - `bundle-app.sh` 将产物复制至 `/Applications/AndroidUSBMac.app`，优先查找钥匙串本地自签代码签名证书（无证书回退 ad-hoc 时显式加 `-i com.androidusbmac.app -r='designated => identifier "com.androidusbmac.app"'`）。

---

## 四、审核结论与编码前最小阻塞项清单

### 审核结论：**修订后通过（Approved with Mandatory Revisions）**

`architecture.md`（v2.0）整体架构分层清晰、边界克制，「纯用户态静态 `libusb-1.0.a` + `feth`/`BPF` 二层标准以太网 + 公网 DNS 协同本机 FlClash TUN + 对 `en0` 零修改 + 用户态/root 最小权限隔离」的大方向在目标机（MacBook Air M4 / macOS 15.3 / Swift 6.1.2 / FlClash `utun4`）上**完全可行、无需重构**。但二轮实机交叉核验暴露出的 **5 项 P0 问题**（`pf` 语法与锚点死规则、`launchd.plist` 整数/十进制契约、`800ms` `ipconfig set` 自毁持久化服务、`svc usb setFunctions rndis,adb` 非法参数崩溃、`CRNDISBridge` 停机死锁与异步取消排空）若不修正，进入编码后将 100% 触发运行报错或核心隔离需求失效。

### 编码前最小阻塞项清单（Must-Fix Blockers Before Phase 1 Coding）
1. **[文档+实验同步] 修正 `pf` 防泄漏闭环（P0-1）**：将锚点改为 `com.apple/com.androidusbmac`，规则改为 `block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }`，补齐 `pfctl -E` / `state.json -> pfToken` / `pfctl -X <pfToken>` 引用计数生命周期，并在 `CDC-NCM` 借用模式同步备份及临时关闭 `IPv6`。
2. **[文档] 修正 `com.androidusbmac.helper.plist` 规范（P0-2）**：强制指定 `<key>SockPathGroup</key><integer>80</integer>`、`<key>SockPathMode</key><integer>432</integer>`，并补齐 `RunAtLoad = true` + `KeepAlive = true` 与 `launch_activate_socket("ipc", ...)`。
3. **[文档+Phase 0 实验] 移除 `800ms` `ipconfig set <fethX> DHCP` 抢跑逻辑（P0-3）**：在 Phase 0 跑通 `exp1_feth_test` + `exp3_scprefs_test` 实测确认 `configd` 对 `IFM_ACTIVE` 态 `feth10` 原生完成 DHCP 的实际耗时（设 `6s–8s` 超时），杜绝 `ipconfig set` 反注销 `<UUID>` 服务。
4. **[文档] 修正 ADB 触发命令参数（P0-4）**：将全文 `svc usb setFunctions rndis,adb` 改为 `svc usb setFunctions rndis`（设置页回退改用 `-a android.settings.TETHER_SETTINGS`）。
5. **[文档+实验修正] 固化 `CRNDISBridge` 停机排空与 `libusb` 声明策略（P0-5 & P1-1）**：设计 `stop_pipe + poll/kqueue` 唤醒 BPF 读线程与 `libusb_cancel_transfer` 事件排空机制；同步将 `experiments/phase0/exp2_rndis_probe.c` 第 153 行的 `libusb_set_auto_detach_kernel_driver(h, 1)` 改为 `0` 并接入 `libusb_get_active_interface_association_descriptors`，再插 OPPO Find X9 Pro 真机执行 Phase 0 采样。
6. **[文档] 补齐 C 鉴权、电源管理与 Swift 6.1 隔离契约（P1-2 / P1-3 / P1-4 / P1-5）**：明确 `SOL_LOCAL` + `mbr_check_membership` + 过滤 `"loginwindow"`、补齐 `kIOMessageCanSystemSleep` 应答、采用自定义 `SerialExecutor` Actor 封装 `controlQueue`，并限定 `USB Direct Probe` 仅连纯 IP 字面量。