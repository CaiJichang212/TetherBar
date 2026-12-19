# `Android-USB-Mac` 同类应用与底层技术架构深度调研报告

> **调研日期**：2026-12-19  
> **目标环境**：Apple Silicon Mac（macOS 14 Sonoma / 15 Sequoia / 26 Tahoe，如 MacBook Air M4） + 未 Root 国行 Android 5G 手机（OPPO / ColorOS，已部署 FlClash 并配置精细化分流订阅）  
> **核心诉求**：通过 USB 稳定共享手机 5G 网络；**保留 Mac 原有 Wi-Fi 与其他网卡另作他用（双网卡隔离共存）**；全局无遗漏接管桌面应用、浏览器与终端 CLI 流量（等效 TUN 虚拟网卡）；延续「AI 服务走美国静态住宅 ISP 节点、GitHub 等常规外网走东京节点、国内直连」的规则分流；实现即插即用的无感体验。

---

## 一、 核心调研结论（Executive Verdict）

1. **市场与开源现状：目前没有任何一款现成软件能开箱即用同时满足上述全部四项需求。**
   现有生态呈现出明显的**功能断层**：
   - **底层 USB 网卡驱动类应用**（如 2026 年新涌现的 `RNDISaurus`、`usb-android-tethering`、`XiaoMiku01/TetherKit`、`aarif2/androidtether`）成功在无需关闭 SIP、无需内核扩展（`.kext`）的前提下解决了 Apple Silicon Mac 识别安卓 RNDIS USB 网络共享的问题，但**它们仅负责建立二层/三层网卡链路，既不包含代理分流接管，也不具备“保留原有 Wi-Fi 跑专用内网、仅将公网默认出口切至 USB 并防泄漏”的双网卡路由编排能力**。
   - **商业跨端共享与隧道类应用**（如 `Tetrd`、`EasyTether`、`PdaNet+`、`PairVPN`、`Speedify`、`ET Phone Home`）普遍存在 **Apple Silicon 驱动失效**（EasyTether / PdaNet+ / PairVPN）、**强制占用安卓 `VpnService` 导致顶掉手机端 FlClash**（ETPH / PairVPN / Speedify），或**macOS 端 `utun` 隧道与本地 FlClash TUN 路由/DNS 互相抢占**的硬伤。
   - **ADB 端口映射/隧道脚本与工具**（如 `Cord`、`shichuangyu/proxy-tool`）验证了免 RNDIS 驱动走 USB 数据线的可行性，但 `proxy-tool` 仅设置系统代理（终端 CLI 会漏流量），而 `Cord` 在手机侧独立拉起裸连 `sing-box` 进程，未对接手机端 FlClash 分流规则，也未做双网卡子网隔离。
2. **必须规避的三个操作系统底层机制陷阱**：
   - **陷阱 1（安卓无 Root 下 USB 共享流量绕过手机 VPN）**：根据 [Android 官方 VPN 开发者文档](https://developer.android.com/develop/connectivity/vpn)、[AOSP `netd` 路由策略源码](https://android.googlesource.com/platform/system/netd.git/+/cc860bb658f685b2be99e7539924ea1293ad5d3e%5E2..cc860bb658f685b2be99e7539924ea1293ad5d3e/) 及 [Mihomo 官方 TUN 文档](https://wiki.metacubex.one/en/config/inbound/tun/)，**未 Root 安卓系统的 `VpnService`（即手机端 FlClash 的 `tun0`）仅捕获手机本机应用流量**。通过 USB 网络共享（`rndis0`）进入手机的客户端数据包在内核 `ip rule` 层会直接转入蜂窝网卡出网，**完全绕过手机端 FlClash**（除非手机 Root 并配合 [VPNHotspot](https://github.com/Mygod/VPNHotspot/issues/62) 修改 `iptables`）。因此，单纯给 Mac 装上 RNDIS 驱动并开启手机 FlClash，Mac 流量依然是直连裸奔状态。
   - **陷阱 2（OPPO / ColorOS 默认采用 RNDIS 而非 macOS 原生支持的 CDC-NCM）**：Google 自 Pixel 6 起在原生 Android 中弃用微软私有的 RNDIS 并全面转向 macOS 原生免驱的 `CDC-NCM`（参见 [Nothing Community 技术讨论](https://nothing.community/d/57757-migrate-usb-tethering-from-rndis-to-cdc-ncm-for-native-macos-windows-support)），但包括 OPPO（USB Vendor ID `0x22d9`）、一加、真我、三星在内的主流厂商为兼容旧版 Windows 仍默认暴露 RNDIS 接口，且未 Root 国行 ColorOS 无法通过常规设置持久化切换为 `CDC-NCM`。
   - **陷阱 3（Mac 原有 Wi-Fi/网卡保持在线时的路由泄漏与内网断连）**：若 Mac 原有 Wi-Fi (`en0`) 保持连接另作他用，必须同时处理：① **服务优先级与出站接口强制绑定**（防止代理客户端 socket 误从 `en0` 发出）；② **专用内网网段静态路由豁免**（防止全局 TUN 吞掉原本要走原 Wi-Fi/有线网卡的局域网或设备通信）；③ **IPv6 旁路阻断**（若原 Wi-Fi 存在 IPv6 地址而 USB 隧道仅启用 IPv4，浏览器会优先走原 Wi-Fi 的 IPv6 造成流量泄漏）。
3. **自研 `Android-USB-Mac` 的明确产品定位与最优技术路线**：
   `Android-USB-Mac` 具有极高的工程开发价值——它填补了「**macOS 免驱/用户态 USB 链路 + 双网卡内网保留与防泄漏编排 + Mihomo 规则级全局 TUN 无感接管**」的空白。建议采用 **“主引擎（用户态 RNDIS `feth` 虚拟以太网 + 内置/联动 Mihomo TUN）” + “免操作备选引擎（ADB 永久授权免解锁隧道 + Mihomo TCP 封装 UDP 联动手机端 FlClash）”** 的双模式架构（详见第四章）。

---

## 二、 现有同类及相关应用全景对比矩阵

为保证横向对比维度对称完整，以下按技术实现路径将调研核实的 **17 款核心商业软件与开源项目** 划分为三大矩阵。

### 2.1 类别一：macOS 原生 DriverKit 与用户态 RNDIS 虚拟以太网工具（网卡驱动层）

此类工具解决「让现代 Apple Silicon Mac 识别安卓原生 USB 网络共享」的问题，手机端无需安装额外 APK。

| 项目名称与官方链接 | 维护状态与版本 (截至 2026.12) | 许可协议与价格 | Apple Silicon / SIP 兼容性 | macOS 接口与 FlClash / 双网卡表现 |
| :--- | :--- | :--- | :--- | :--- |
| **[RNDISaurus](https://github.com/alessionossa/RNDISaurus)** ([Mac App Store](https://apps.apple.com/us/app/rndisaurus-usb-tethering/id6808648740)) | 活跃；2026-12-07 上架 App Store，驱动快照 `v1.1-5` | 驱动扩展 `MPL-2.0` 开源，宿主 App 闭源；售价 **$4.99–$7.99** | macOS 14+ 原生支持 M1–M4；DriverKit 架构，**零 kext、不改 SIP、无需 root** | 原生 `enX` 有线网卡，支持 OPPO/OnePlus/realme；完全兼容 Mac 端 FlClash TUN，但仅支持 Apple 审批白名单 VID 且不可自编译分发 |
| **[usb-android-tethering](https://github.com/frosty-universe/usb-android-tethering)** | 活跃；最新版 `v0.2.1`（2026 年 12 月更新） | `Apache-2.0` / `MIT` 双开源；**免费** | macOS 11+ (Sonoma / Sequoia / Tahoe) 支持 M1–M4；不改 SIP，需 root `launchd` | 用户态 Rust + `feth` 虚拟以太网 + 持久化 `SystemConfiguration` 服务；支持 RNDIS/NCM/ECM（无 VID 限制）；仅启用 IPv4+ARP 防止 VPN 下 IPv6 泄漏 |
| **[XiaoMiku01/TetherKit](https://github.com/XiaoMiku01/TetherKit)** | 活跃；最新版 `v0.1.5`（含 SwiftUI GUI 与 `tetherkit-cli`） | `MIT` 开源；**免费** | GUI 需 macOS 14+，CLI 需 13.3+，实测支持 M4；不改 SIP，带 `tetherkit-helper` 提权 | 用户态 C++23 (`libusb`) + `feth` + BPF，实测 ~326 Mbps 下行；`ipconfig set feth0 DHCP` 为临时服务，原 Wi-Fi 在线时需手动切默认路由 |
| **[aarif2/androidtether](https://github.com/aarif2/androidtether)** | 活跃；最新版 `v0.1.1`（2026 年下半年发布） | `MIT` 开源；**免费** | Apple Silicon 原生支持；不改 SIP，通过 `brew services` 以 root 运行 | 单 C 文件极简守护进程，每 2 秒检测 RNDIS 并自动拉起 `fethN` 与临时 DHCP；原 Wi-Fi 优先级在前时不会自动夺取默认路由 |
| **[AA-EION/TetherKitNext](https://github.com/jwise/HoRNDIS/issues/176)** | 活跃（2025–2026 社区维护） | 开源；**免费** | macOS 14+ 支持 Apple Silicon；提供签名与公证 DMG，不改 SIP | 开箱即用桌面连接器（无需终端命令），同样仅负责建立 RNDIS 网络接口，无代理或双网卡策略路由能力 |
| **[prostec-labs/TetherKit](https://github.com/prostec-labs/TetherKit)** | 趋缓（尚未正式上架 App Store） | `GPLv3` 开源；计划免费 | macOS 13+ DriverKit (`IOUserNetworkEthernet`)；自编译需开启 developer mode | 原生 `enX` 接口，但卡在 Apple `driverkit.family.networking` 专属权限审批，普通用户无法直接安装未授权构建包 |
| **[HoRNDIS](https://github.com/jwise/horndis)** | **已停更淘汰**；末版 `v9.2` (2018-08) | `GPL` 开源；免费 | **官方仅 Intel**；M1–M4 需进恢复模式降安全性、关 SIP 并手动编译 `arm64e` | 传统 `.kext` 内核扩展；在 macOS Sequoia / Tahoe 上被系统拦截且极易引发内核崩溃（Kernel Panic），**严禁作为新方案基础** |

*(注：另有早期 DriverKit 探索仓库 `JellyBrick/ReRNDIS` 被 [RNDISaurus](https://github.com/alessionossa/RNDISaurus) 与 [easytether-bridge](https://github.com/jdheeter/easytether-bridge) 引用，但无稳定公开维护发行版。)*

### 2.2 类别二：商业及跨端应用层隧道共享工具

此类工具通常需要在安卓手机上安装配套客户端 APK，与电脑端宿主程序建立私有隧道。

| 软件名称与官方链接 | 维护状态与价格 | Apple Silicon 兼容性 | 安卓端机制与 `VpnService` 冲突 | 核心瓶颈与不适用原因 |
| :--- | :--- | :--- | :--- | :--- |
| **[Tetrd](https://tetrd.app/server)** ([Google Play](https://play.google.com/store/apps/details?id=com.robskie.tether)) | 活跃（Android `v1.3.2`，2026-05）；3 天试用，买断约 **$9.99** | `tetrd.macos_universal.pkg` 实测支持 Apple Silicon，不改 SIP | USB Accessory 模式（免 ADB）；正向共享关闭 "Local network" 时**不占**安卓 `VpnService` | 闭源付费；正向共享不占手机 VPN 时流量同样绕过手机 FlClash；Mac 端虚拟网卡与本地 FlClash TUN 叠加易产生路由/DNS 冲突，且有偶发 20 分钟断流反馈 |
| **[EasyTether](http://www.mobile-stream.com/easytether/drivers.html)** | 停滞（macOS 官方包停留在 `10.10+ Intel`）；Pro 版 **$9.99** | **官方驱动在 Apple Silicon (Sequoia+) 完全失效**（私有权限被拒） | 需配套 APK + 开启 ADB（抢占标准 `adb`）；[官方 FAQ](http://www.mobile-stream.com/easytether/android_faq.html) 声明与 VPN 不兼容 | 官方驱动在 M4 上无法创建网卡；社区逆向版 [easytether-bridge](https://github.com/jdheeter/easytether-bridge) 虽改用 `utun`，但仍受限于付费 APK、ADB 抢占与 VPN 冲突 |
| **[PdaNet+](https://pdanet.co/help/mac.php)** | macOS 端过时（USB 版 `v5.01` 仅至 10.15）；售价 **$14.94**（促销 **$7.95**） | **macOS USB 模式在 Apple Silicon 已彻底报废**；`v5.24` 仅支持旧版 Wi-Fi Direct | USB 需 ADB，Wi-Fi Direct 在手机起 HTTP 代理服务，与手机 VPN 冲突 | 无法在现代 macOS 使用 USB；Wi-Fi Direct 仅为 HTTP 代理（不支持 UDP/非 HTTP），且官方要求 Mac 不能同时存在其他网络连接 |
| **[PairVPN](https://pairvpn.com/hotspot)** | **已下架停摆**（2026-10 从 App Store 移除，安卓停更于 2023-09） | 新设备已无法安装（无独立 DMG） | 强制占用安卓 `VpnService` 且需手机亮屏运行服务端 | 本身不含 USB 驱动（要求底层 USB 共享或热点已先跑通），且双端同时强占 VPN 通道，与 FlClash 100% 冲突 |
| **[Speedify (`Pair & Share`)](https://support.speedify.com/article/415-tether-android-mac-usb)** | 活跃（2026-10 更新文档）；免费 2GB/月，订阅 **$14.99/月** 或 **$89.99/年** | 原生支持 macOS，但[官方确认](https://support.speedify.com/article/415-tether-android-mac-usb)**不提供 RNDIS USB 驱动** | [Pair & Share](https://support.speedify.com/article/895-what-is-pair-share) 要求双端处于**同一局域网 Wi-Fi**（mDNS），占用安卓 `VpnService` | 不支持免驱纯 USB 线缆共享；本身是全设备多链路聚合 VPN，在安卓与 macOS 双端均与 FlClash 虚拟网卡直接冲突 |

### 2.3 类别三：基于 ADB 转发与用户态 TUN 的开源工具及核心组件

此类项目利用安卓「开发者选项 → USB 调试 (`adb`)」在无 RNDIS 驱动的情况下穿透 USB 数据线。

| 项目名称与官方链接 | 维护状态与协议 | 传输方向与核心架构 | 安卓 `VpnService` 冲突 | 对开发 `Android-USB-Mac` 的借鉴意义与局限 |
| :--- | :--- | :--- | :--- | :--- |
| **[Cord](https://peritissimus.com/work/cord)** | 2026 新兴开源个人项目（Go + SwiftUI + `sing-box`） | **手机 → Mac（正向）**：`adb` 推送 `sing-box` 至手机临时目录以 `shell` 权限运行，`adb forward :1080` + Mac 端 `sing-box` 创建 `utun99` 并注册系统 DNS 服务 | **完全不冲突**（手机零 APK、零 Root、不申请 `VpnService`） | **架构最接近的参考标杆**（含 SwiftUI 菜单栏、热插拔守护进程、Realme/ColorOS 实测通过）；局限是手机侧 `sing-box` 直连蜂窝网未走手机 FlClash 分流，且未做双网卡保留内网隔离 |
| **[ET Phone Home (`ETPH`)](https://github.com/CanuteTheGreat/etphonehome)** | 活跃（2026-12-10 更新）；`MIT` 开源，单机 USB 免费 | **手机 → Mac（正向）**：内置 `IOKit`/`libusb` ADB 宿主（免装 SDK），Mac 15+ 创建 `utunN` + `scutil` DNS + `launchd` | **直接冲突**（安卓端 App 强制申请并占用 `VpnService`） | 内置免 SDK 的 USB/ADB 协议栈与 `scutil` DNS 注册设计值得参考；但因抢占安卓 `VpnService` 会直接顶掉手机 FlClash，不可直接采用 |
| **[shichuangyu/proxy-tool](https://github.com/shichuangyu/proxy-tool)** | 开源脚本工具 | **手机 → Mac（正向）**：`adb forward tcp:7890 tcp:7890` 映射手机端 Clash 端口至 Mac 本地，并调用 `networksetup` 设系统代理 | **完全不冲突**（直接复用手机 Clash/FlClash 本地回环端口，甚至无需开 `allow-lan`） | 验证了 `adb forward` 直连手机 FlClash 7890 端口并复用手机分流规则的最简通路；但**仅设系统代理（无 TUN）**，终端 CLI 与部分桌面应用会漏流量 |
| **[Genymobile/gnirehtet](https://github.com/Genymobile/gnirehtet)** (及菜单栏封装 [ryankwirth/gnirehtet](https://github.com/ryankwirth/gnirehtet)) | `v2.5.1` 维护模式；`Apache-2.0` 开源 | **Mac → 手机（反向共享！）**：通过 `adb reverse` 让手机借用电脑网络上网 | 占用安卓 `VpnService` | **方向完全相反**，无法让 Mac 使用手机 5G 网络；仅 `ryankwirth/gnirehtet` 的 macOS 菜单栏 ADB 设备状态机交互可作 UI 参考 |
| **[hev-socks5-tunnel](https://github.com/heiher/hev-socks5-tunnel)** & **[xjasonlyu/tun2socks](https://github.com/xjasonlyu/tun2socks)** | 均高度活跃（2025–2026 持续迭代）；开源 | **底层 TUN 转 SOCKS5 组件**：在 macOS 创建 `utun*` 并将全局 IP 流量转为 SOCKS5 代理请求（`hev` 支持 `mapdns` 虚拟 DNS 域名还原） | 不涉及安卓端 | 极佳的轻量级 Mac 端虚拟网卡组件；但需注意**标准 SOCKS5 `UDP ASSOCIATE` 无法穿过仅支持 TCP 的 `adb forward`**（详见第三章深度剖析） |

*(注：另有远古 Android 1.x 时代的 [Azilink](https://github.com/hanetzer/azilink) 与仅支持 Win/Linux Wi-Fi Direct 的 [Hotspot-Bypass-VPN](https://github.com/nestchao/Hotspot-Bypass-VPN-Unlimited-Hotspot)，均不适用于现代 macOS USB 场景；macOS 双网卡优先级切换工具 [wmwgz/net-priority](https://github.com/wmwgz/net-priority) 可作 `networksetup` 路由顺序管理参考。)*

---

## 三、 关键底层技术验证与从业者踩坑点剖析

在设计 `Android-USB-Mac` 之前，以下四项经官方文档与源码验证的底层约束直接决定了架构成败：

### 3.1 为什么「未 Root 安卓开启 FlClash + 原生 USB 网络共享」无法直接给 Mac 分流？
- **内核策略路由隔离**：在未 Root 的 ColorOS / Android 系统中，开启 FlClash（VPN 模式）会创建 `tun0`，系统通过 `ConnectivityService` 下发 `ip rule` 将手机本机 UID 的流量导向 `tun0`。但当开启「USB 网络共享」产生 `rndis0` 接口时，系统 `Tethering` 服务会将来自 `rndis0` 的转发流量直接路由至上游蜂窝数据接口（如 `rmnet_data*`），**完全不经过 `tun0`**（参见 [Mihomo 官方 TUN 文档说明](https://wiki.metacubex.one/en/config/inbound/tun/)）。
- **两种破局方式**：
  1. **Mac 端分流（推荐，手机零改动）**：手机只当纯粹的 5G USB 调制解调器（甚至可以关掉手机 FlClash 省电降温），由 Mac 端运行 Mihomo 内核加载同一份订阅配置完成 TUN 接管与规则分流，并强制绑定从 USB 虚拟以太网口（`feth0`）出站。
  2. **显式接入手机端 FlClash 代理端口（复用手机节点与规则）**：手机端 FlClash 默认监听 `mixed-port: 7890`（HTTP + SOCKS5 混合端口，默认 `allow-lan: false` 仅监听 `127.0.0.1`，参见 [FlClash 架构文档](https://github.com/chen08209/FlClash/blob/main/.agents/architecture.md)）。
     - 若走了 **USB 虚拟网卡 (`feth0`)**，可在手机 FlClash 开启「局域网代理 (`allow-lan: true`, `bind-address: "*"`)」，Mac 通过 USB 网段网关 IP（通常为 `192.168.42.129:7890`）直接访问手机 FlClash；
     - 若走了 **`adb forward tcp:7890 tcp:7890`**，则连手机 `allow-lan` 都无需开启，Mac 访问 `127.0.0.1:7890` 即可直达手机端 FlClash 的回环端口！

### 3.2 `adb forward` 纯 TCP 隧道下的 UDP / QUIC 断流与 DNS 污染陷阱
如果为了“免装任何 USB 网卡驱动”而采用 `adb forward` + `tun2socks` / `hev-socks5-tunnel` 对接手机 FlClash 的 `7890` 端口，会遇到两个极易踩坑的协议限制：
1. **标准 SOCKS5 UDP 失效问题**：根据 RFC 1928，SOCKS5 的 `UDP ASSOCIATE` 握手虽在 TCP 上完成，但实际 UDP 数据包必须发往独立的 UDP 端口（`BND.PORT`）。由于 **`adb forward` 仅支持转发 TCP 流、不支持转发 UDP 数据报**（参见 [StackOverflow RFC 1928 解析](https://stackoverflow.com/questions/41967217/why-does-socks5-require-to-relay-udp-over-udp)），原生 UDP 流量（如 DNS UDP 53、HTTP/3 QUIC UDP 443、WebRTC、语音视频）会全部丢包！而且 `hev-socks5-tunnel` 的 `udp: 'tcp'` 与 `sing-box` 的 `udp_over_tcp` 均为各自私有扩展协议，**手机端 FlClash 默认的 `mixed-port: 7890` 标准 SOCKS5 入站并不识别这两种私有 UoT 封装**。
   - **工程解法**：
     - **解法 A（零手机改动的降级解法）**：在 Mac 端启用 Mapped DNS / `fake-ip` 将 DNS 转为代理 TCP 查询，同时在 Mac 防火墙 (`pf`) 或 TUN 层直接 `REJECT`（快速拒绝而非静默丢弃）UDP 443 端口，迫使 Chrome、桌面客户端与 CLI 毫秒级无缝回退至 HTTP/2 over TCP（涵盖 Gemini、ChatGPT、Claude、GitHub 99% 的使用场景）。
     - **解法 B（满血 UDP-over-TCP 解法）**：利用手机与 Mac 均采用 **Mihomo 内核** 的优势！在手机 FlClash 的覆写脚本（Script/Override）中增加一个仅监听本机回环的 `listeners` 入站（例如 [Mihomo `vless` 入站](https://wiki.metacubex.one/en/config/inbound/listeners/vless/) 配合 `xudp`，或原生默认开启 UDP-over-TCP 隧道的 [Mihomo `snell` 入站](https://wiki.metacubex.one/en/config/inbound/listeners/snell/)，端口如 `127.0.0.1:17890`）。Mac 端内置 Mihomo 通过 `adb forward tcp:17890 tcp:17890` 连接该单节点，即可在一条 USB TCP 管道内**无损承载全部 TCP + UDP + Fake-IP 域名分流**！
2. **域名分流失效陷阱（IP 直发导致规则失效）**：若 Mac 端先把域名解析成了真实 IP 再把 IP 包塞进 `tun2socks` 发给手机 FlClash，手机 FlClash 的 `DOMAIN-SUFFIX` / `GEOSITE` 规则（如区分 Gemini 走美国 ISP、GitHub 走东京）会因为看不到原始域名而匹配失准（或触发二次反查延迟）。
   - **工程解法**：Mac 端 TUN 必须开启 `fake-ip`（若用 Mihomo TUN）或 `mapdns`（若用 [hev-socks5-tunnel v2.13.0+](https://hev.cc/posts/2025/tun2socks-mapped-dns/)，推荐映射网段 `10.128.0.0/9`），确保把**原始域名字符串**封装在代理请求头中发往分流引擎。

### 3.3 用户态 RNDIS (`feth`) 在 macOS 上的内核参数与持久化细节
对比开源界最新的两款用户态 RNDIS 实现（`XiaoMiku01/TetherKit` 与 `frosty-universe/usb-android-tethering`），若自研 `Android-USB-Mac` 集成用户态 RNDIS 模块，必须落实以下三个底层细节：
1. **关闭 `feth` 伪硬件校验和卸载**：在创建 `feth0`/`feth1` 对之前，**必须**先以 root 执行 `sysctl -w net.link.fake.hwcsum=0`（参见 [XiaoMiku01/TetherKit README](https://github.com/XiaoMiku01/TetherKit)），否则 macOS 内核会跳过软件校验和计算，导致通过 `libusb` 发往安卓手机的 TCP/UDP 帧因校验和错误被手机内核静默丢弃。
2. **注册持久化 `SystemConfiguration` 服务而非仅跑 `ipconfig set feth0 DHCP`**：单纯调用 `ipconfig set feth0 DHCP` 生成的接口不会注册为 macOS 系统级网络服务（一旦断开原有 Wi-Fi，macOS 会判定当前无活跃网络服务导致系统级 `mDNSResponder` 拒绝解析 DNS，这正是 `frosty-universe/usb-android-tethering` 与 `Cord` 重点修复的 Bug）。必须通过 `SystemConfiguration.framework` 注册标准网络服务与对应 `scutil` DNS。
3. **日常插拔体验痛点（安卓每次拔线自动重置 USB 网络共享开关）**：所有安卓系统（含 ColorOS）在拔掉 USB 线后都会自动关闭「USB 网络共享」开关，下次插线需解锁手机重新进设置开启；而**「USB 调试 (`adb`)」授权是永久记忆的**。`usb-android-tethering` 的思路是在检测到手机插入时可选通过 `adb` 辅助触发，或者在 `Android-USB-Mac` 中同时提供免手点开关的 **ADB 零触控隧道模式**。

### 3.4 「保留 Mac 原有 Wi-Fi 与网卡另作他用」的双网卡隔离路由法则
当 Mac 原有的 Wi-Fi (`en0`) 或有线/雷电网卡（如 `en1`/`bridge0`）需要继续连接局域网设备、内网集群或特定绑定网卡的程序时，不能简单关闭 `en0`，也不能任由 `en0` 抢占默认路由：
1. **精确剥离默认网关与静态内网路由保留**：
   - 将原 Wi-Fi 负责的专用内网子网（如 `192.168.10.0/24`、`10.0.0.0/8` 或特定开发机 IP）显式添加静态路由指向原 Wi-Fi 网关（`route -n add -net <内网CIDR> <原Wi-Fi网关IP>`）。
   - **避坑提示**：切勿盲目依赖部分代理内核的 `route-exclude-address` 自动推断网关（社区已在 [sing-box #2353](https://github.com/SagerNet/sing-box/issues/2353)、[#2326](https://github.com/SagerNet/sing-box/issues/2326) 证实 macOS 多虚拟网卡并存时自动排除路由可能写错出口接口），应由 `Android-USB-Mac` 的守护进程在切换时直接通过 macOS 路由表精确写入并维护快照，拔线时原子级还原。
2. **强制锁定代理出站物理接口**：在 Mac 端 Mihomo 配置中显式写入 `interface-name: feth0` 与 `auto-detect-interface: false`（参见 [Mihomo General 文档](https://wiki.metacubex.one/config/general/)），确保无论是连接海外代理节点（美国静态 ISP 链式节点 / 东京节点）还是国内 `DIRECT` 直连流量，100% 强制从 USB 接口发出，绝不走原 Wi-Fi 网卡。
3. **封堵原 Wi-Fi 的 IPv6 默认路由泄漏**：若原 Wi-Fi 路由器下发了 IPv6 SLAAC/DHCPv6 默认路由，而 USB RNDIS 仅运行 IPv4，macOS Happy Eyeballs 算法会直接把 Google/GitHub 等支持双栈的请求从原 Wi-Fi IPv6 漏出去。应在 TUN 层同时接管 IPv6（或对未分配公网 IPv6 的 USB 链路直接拦截非局域网 `fe80::/10`、`fc00::/7` 以外的 IPv6 出站请求）。

---

## 四、 自研 macOS 应用 `Android-USB-Mac` 推荐架构设计方案

结合您的实际硬件环境（**MacBook Air M4 + 国行 OPPO 5G 手机 + 双端相同 FlClash 订阅及 `dialer-proxy` 美国静态住宅 ISP 链式分流规则**），建议将 `Android-USB-Mac` 设计为一款 **SwiftUI 菜单栏应用（Menu Bar App）+ 特权后台守护进程（`SMAppService` / `launchd` Helper）**，并内置**双模式自适应引擎**。

### 4.1 两种核心引擎对比与选型决策

| 对比维度 | 模式一（推荐默认主引擎）：RNDIS 虚拟网卡 + Mac 内置 Mihomo TUN | 模式二（零触控便捷引擎）：ADB 自动隧道 + 手机端 FlClash 分流 |
| :--- | :--- | :--- |
| **手机端插线操作** | 插线后需在手机下拉控制中心/设置点开一次「USB 网络共享」（手机端无需开 FlClash，更省电低温） | **真正零操作即插即用**：手机常驻开启 USB 调试（Mac 永久授权）+ 手机后台运行 FlClash，插线瞬间自动连通，无需解锁手机点开关 |
| **底层传输链路** | 用户态 `libusb` RNDIS 引擎（参考 MIT 协议的 `XiaoMiku01/TetherKit` 与 `usb-android-tethering`）→ `feth0` 二层以太网 | `adb forward` USB Bulk TCP 管道 → 直连手机端 FlClash 本地监听端口 |
| **分流规则执行位置** | **Mac 端执行**（直接读取/同步您现有的 FlClash/Mihomo YAML 订阅与覆写规则，M4 芯片算力充裕、延迟最低） | **手机端 FlClash 执行**（Mac 端仅做轻量 TUN 全局流量劫持并把域名原样送入手机 FlClash） |
| **TCP / UDP / QUIC 完整性** | **100% 原生三层 IP 支持**（TCP、UDP、QUIC、WebRTC、ICMP `ping` 全通，实测吞吐 300+ Mbps） | 默认连接手机 `7890` 时完美支持 TCP（拦截 UDP 443 自动无感降级 HTTP/2）；若在手机 FlClash 覆写加 5 行 `snell`/`vless` 本地入站则 **100% 支持满血 UDP-over-TCP** |
| **与原有 FlClash 的关系** | `Android-USB-Mac` 内嵌 Mihomo 核心（或通过 FlClash External Controller API 动态热切换 `interface-name: feth0`），插线自动接管，拔线自动切回常规模式 | 插线时自动暂停/接管 Mac 原有 FlClash，拔线时自动恢复 |

> **反转触发条件（Revisit Triggers）**：
> - 若日常使用场景以 **长时间固定工位办公、追求 300Mbps+ 满速下载及原生 QUIC/UDP 低延迟体验** 为主 → **优先使用「模式一（RNDIS `feth0` + Mac 端 Mihomo TUN）」**（甚至如果只想要纯原生系统级驱动且不介意花 $4.99–$7.99 买现成驱动底座，也可在底层直接检测并兼容 `RNDISaurus` 生成的 `enX` 接口，省去自维护 `libusb` RNDIS 状态机的工作量）。
> - 若日常使用场景 **频繁插拔手机、极度厌烦每次插线都要解锁 OPPO 手机重开“USB 网络共享”开关** → **优先使用「模式二（ADB 零触控隧道 + 手机 FlClash）」**。

### 4.2 `Android-USB-Mac` 模块化架构蓝图

1. **设备热插拔监听层 (`USBWatcher`)**：
   - 基于 macOS `IOKit` (`IOUSBHostDevice`) 监听 OPPO (`VID: 0x22d9`) 或通用 Android RNDIS 接口类（`224/1/3`、`2/2/255`、`239/4/1`）及 ADB 接口挂载事件，零轮询功耗。
2. **USB 链路桥接层 (`LinkEngine`)**：
   - **RNDIS 通路**：自动设置 `net.link.fake.hwcsum=0` → 创建 `feth0`/`feth1` 对 → `libusb` 异步批量读写桥接 `/dev/bpf*` → 通过 `SystemConfiguration` 注册 `Android-USB-Mac Ethernet` 服务并完成 DHCP 获取 `192.168.42.x` 地址。
   - **ADB 零触控通路**：内置精简 `adb` 客户端（以普通登录用户运行以复用 `~/.android/adbkey` 信任证书）→ 自动建立 `adb forward` 端口映射并执行应用层心跳探测。
3. **双网卡隔离与防泄漏路由控制器 (`DualNICRouter`)**：
   - 在 UI 中允许用户勾选“**保留原 Wi-Fi / 网卡用于专用内网**”并配置保留网段列表（默认自动识别原 Wi-Fi 当前直连的局域网子网，同时支持自定义添加如 `10.0.0.0/8`、`172.16.0.0/12` 等专用网段）。
   - 连接激活时：① 记录当前路由与 DNS 快照；② 为保留网段写入指向原 Wi-Fi 网关的精确静态路由；③ 将默认出口切入 `Android-USB-Mac` 接管通道并锁定 IPv6 防泄漏策略。
   - 手机拔出或异常断连时：毫秒级幂等回滚全部静态路由、DNS 与服务顺序，原 Wi-Fi 专用连接全程零闪断。
4. **全局 TUN 分流内核层 (`MihomoSupervisor`)**：
   - 直接复用您现有的 Mihomo / FlClash 配置文件（保留美国 ISP `dialer-proxy` 链式节点分流 Gemini / Google / ChatGPT / Claude、东京节点分流 GitHub、国内 `GEOIP,CN` / `GEOSITE,cn` 走 `DIRECT`）。
   - 强制注入关键运行态参数：
     ```yaml
     interface-name: feth0          # 强制所有代理节点与 DIRECT 流量从 USB 网卡出站，严禁走原 Wi-Fi
     auto-detect-interface: false
     dns:
       enable: true
       enhanced-mode: fake-ip
       fake-ip-range: 198.18.0.1/16
     tun:
       enable: true
       device: utun99
       stack: mixed                 # TCP 走高性能 system 栈，UDP 走 gvisor/mixed 栈
       dns-hijack:
         - any:53
       auto-route: true
     ```
   - 如此一来，Mac 上的浏览器、Gemini 桌面端、Claude Code、Codex CLI、`git`、`ssh` 等所有进程无需配置任何环境变量（`HTTP_PROXY`）或端口，底层自动按规则精准分流且 100% 走手机 5G 网络。
5. **SwiftUI 菜单栏交互层 (`MenuBarUI`)**：
   - 状态栏固定宽度实时显示 `USB 5G · ↑/↓ 速率`；
   - 下拉面板展示：当前连接模式（RNDIS 满速模式 / ADB 零触控模式）、原 Wi-Fi 保留内网状态指示灯、核心分流策略健康度（US-ISP / Tokyo / Direct 延迟探针）、一键暂停接管开关。

---

## 五、 可直接复用的高质量开源参考仓库清单

在推进 `Android-USB-Mac` 原型开发时，以下开源项目的代码协议友好（MIT / Apache-2.0），可直接阅读或复用核心模块：

1. **[frosty-universe/usb-android-tethering](https://github.com/frosty-universe/usb-android-tethering)** (`Apache-2.0 / MIT`, Rust)：重点参考其如何通过 `SystemConfiguration` 将 `feth` 注册为受 macOS 原生网络栈与 VPN 认可的有线以太网服务，以及 `launchd` 热插拔状态清理与仅 IPv4 防泄漏设计。
2. **[XiaoMiku01/TetherKit](https://github.com/XiaoMiku01/TetherKit)** (`MIT`, C++23 + SwiftUI)：重点参考其 `libusb` 异步批量传输的高吞吐 RNDIS 状态机实现（326 Mbps 零重传）、`net.link.fake.hwcsum=0` 内核参数处理，以及 SwiftUI 主程序与 `tetherkit-helper` 特权进程的 XPC / `launchd` 拆分架构。
3. **[aarif2/androidtether](https://github.com/aarif2/androidtether)** (`MIT`, 单文件 C)：代码极其精炼（单 C 文件），非常适合快速审阅 macOS `/dev/bpf*` 与 `feth` 帧桥接的最简系统调用逻辑。
4. **[alessionossa/RNDISaurus](https://github.com/alessionossa/RNDISaurus)** (`MPL-2.0` 驱动快照)：若未来计划向 Apple 申请 `com.apple.developer.driverkit.family.networking` 权限做纯原生 `DriverKit` 驱动扩展，其开源的 `RNDISaurusDriver/` 是目前最标准的现代 macOS DriverKit RNDIS 协议栈参考。
5. **[Cord 技术架构说明](https://peritissimus.com/work/cord)** & **[heiher/hev-socks5-tunnel](https://github.com/heiher/hev-socks5-tunnel)** (`MIT`)：重点参考 `Cord` 在关闭或隔离 Wi-Fi 时为 `utun99` 注册独立系统级 DNS 服务的方案，以及 `hev-socks5-tunnel` 的 `mapdns` 域名映射机制。
6. **[MetaCubeX/mihomo 官方文档](https://wiki.metacubex.one/en/config/inbound/tun/)** & **[chen08209/FlClash](https://github.com/chen08209/FlClash)** (`GPLv3`)：核对 macOS `utun` 入站、`interface-name` 出站网卡强制绑定与 `listeners` 本地隧道协议配置规范。
