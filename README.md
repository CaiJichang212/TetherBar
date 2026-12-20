<div align="center">
  <img src="./Packaging/AppIcon.png" width="96" height="96" alt="Android-USB-Mac 图标" />
  <h1>Android-USB-Mac</h1>
  <p>
    <strong>一根数据线，把安卓手机流量稳稳共享给 Mac</strong>
  </p>
  <p>
    不用开烫手又掉线的无线热点 · 不用关系统安全保护 · 开着代理 / VPN 也能直接用
  </p>

  <p>
    <strong>简体中文</strong> | <a href="./README_EN.md">English</a>
  </p>

  <p>
    <a href="https://github.com/CaiJichang212/Android-USB-Mac/releases/latest"><img src="https://img.shields.io/badge/下载最新版-v1.0.2-blue?style=flat-square" alt="Download v1.0.2" /></a>
    <img src="https://img.shields.io/badge/支持系统-macOS%2015%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 15+" />
    <a href="./LICENSE"><img src="https://img.shields.io/badge/开源免费-MIT-green?style=flat-square" alt="MIT License" /></a>
    <a href="https://github.com/CaiJichang212/Android-USB-Mac/stargazers"><img src="https://img.shields.io/github/stars/CaiJichang212/Android-USB-Mac?style=flat-square&logo=github" alt="GitHub Stars" /></a>
  </p>

  <p>
    <a href="#why">为什么用它</a> •
    <a href="#screenshots">运行截图</a> •
    <a href="#features">实用功能</a> •
    <a href="#download">下载与使用</a> •
    <a href="#faq">常见问题</a> •
    <a href="#dev-docs">开发者文档</a>
  </p>
</div>

---

Mac 原生不支持安卓手机的 USB 网络共享（插上数据线没反应），而开手机 Wi-Fi 热点又**费电、发烫、容易断流**。

**Android-USB-Mac** 是一款小巧的 macOS 菜单栏工具，帮你在 **不折腾系统、不装危险驱动** 的前提下，通过 USB 数据线稳定使用安卓手机网络——同时还能给手机顺便充电。

> **想看架构原理、源码编译与安全细节？** 请查阅 [开发者 / 专业版 README（README_DEV.md）](./README_DEV.md)（[English](./README_DEV_EN.md)）。

<a id="why"></a>
## ✨ 为什么选择 Android-USB-Mac？

| 你平时遇到的烦恼 | 使用 Android-USB-Mac 之后 |
| :--- | :--- |
| 开手机 Wi-Fi 热点发烫、掉电快、网速不稳 | **插线即用**：有线传输更稳、延迟更低，边用网边给手机充电 |
| 网上老教程要装内核驱动、关 SIP、改启动安全 | **零系统入侵**：不装 `.kext` 驱动、不用关 SIP，Mac 系统保持原生安全 |
| 一连 USB 共享，Wi-Fi 或代理软件就断网打架 | **完美兼容 VPN / 代理**：不改动你的 Wi-Fi 设置，与 Clash / FlClash / Mihomo、Surge、sing-box、WireGuard、Tailscale 和平共处 |
| 不知道网速多快、VPN 有没有生效、是不是漏流量 | **状态一目了然**：菜单栏实时显示上下行网速、累计流量、当前出口与代理状态，一键运行网络诊断 |
| 拔掉手机后网络设置留一堆垃圾 | **干净省心**：拔线自动清理，退出或卸载不留残留配置 |

<a id="screenshots"></a>
## 📸 运行截图

| 菜单栏状态面板 | 偏好设置 |
| :---: | :---: |
| <img src="./asset/运行截图1.png" width="320" alt="Android-USB-Mac 菜单栏状态面板：实时网速、总流量、RNDIS 设备、VPN TUN 状态与 IPv6 防护" /> | <img src="./asset/运行截图2.png" width="320" alt="Android-USB-Mac 设置窗口：通用选项、DNS 策略、IPv6 防泄漏与可选 ADB 自动触发" /> |
| 实时查看连接状态、网速与总流量、USB 网卡及当前生效的 VPN/代理（图中为 FlClash） | 自由配置开机自启、网络优先级、国内/海外 DNS 策略、IPv6 防泄漏与 ADB 自动开启共享 |

<a id="features"></a>
## 🎯 它支持哪些实用功能？

- **原生菜单栏，不占桌面**：常驻顶部状态栏，随点随看，连接状态与网速清晰直观。
- **主流安卓手机通用**：同时支持安卓常用的 RNDIS 与 CDC-NCM 两种 USB 网络共享协议，自动识别你的手机，不会误碰 USB 扩展坞或 Apple 设备。
- **VPN / 代理玩家友好**：自动识别当前正在运行的 TUN 代理或 VPN，内置 **中国公网 / 海外公网 / 手机默认 / 自定义** 四种 DNS 策略，并可开启 **IPv6 防泄漏保护**。
- **一键网络诊断**：连上但打不开网页？点一下「运行诊断」，快速帮你定位是连接、DNS 还是代理出口的问题。
- **贴心自动化**：支持 **开机自动启动**、**保持 USB 为最高网络优先级**；如果你装有 ADB，还可以开启 **自动打开手机 USB 共享**，省去每次掏手机点开关的麻烦。

<a id="download"></a>
## 🚀 下载与快速使用

### 方式一：直接下载安装包（推荐）

前往 **[GitHub Releases 下载 v1.0.2](https://github.com/CaiJichang212/Android-USB-Mac/releases/latest)**，下载适合你 Mac 的 `.dmg` 安装包。

### 3 步开始使用

1. **安装应用**：打开下载好的 `.dmg`，将 `Android-USB-Mac` 拖入「应用程序」文件夹并打开（首次使用需要一次管理员权限安装辅助组件）。
2. **连接手机**：用支持数据传输的 USB 线连接安卓手机和 Mac。
3. **开启共享**：在手机上打开「设置 → 热点与网络共享 → **USB 网络共享**」（如果已配置 ADB 自动触发，这一步会自动尝试完成）。

几秒后，菜单栏图标变绿并显示「**已通过 USB 连接网络**」，就可以开始冲浪了！

> **系统要求**：macOS 15.0（Sequoia）及以上，支持 Apple Silicon（M 系列）与 Intel Mac。

<a id="faq"></a>
## ❓ 常见问题

<details>
<summary><strong>1. 需要关闭 Mac 的 SIP（系统完整性保护）吗？</strong></summary>
<p>不需要。Android-USB-Mac 完全在用户态运行，不安装内核驱动，也无需降低系统安全等级。</p>
</details>

<details>
<summary><strong>2. 使用时需要手动关闭 Mac 的 Wi-Fi 吗？</strong></summary>
<p>不需要。应用绝不会关闭或修改你的 Wi-Fi 和其他物理网卡设置。开启「保持 USB 为最高网络优先级」后，Mac 会自动优先走手机 USB 网络。</p>
</details>

<details>
<summary><strong>3. 为什么国内和海外上网需要选不同的 DNS？</strong></summary>
<p>不同地区的 DNS 解析速度不同，且在开启代理/VPN 时，手机下发的内网 DNS 有时会导致分流异常。国内用户推荐使用默认的「中国公网（223.5.5.5, 119.29.29.29）」，海外用户推荐使用「全球公网（1.1.1.1, 8.8.8.8）」。</p>
</details>

<details>
<summary><strong>4. 以后不想用了怎么彻底卸载？</strong></summary>
<p>使用源码包中的卸载脚本 <code>sudo Packaging/uninstall-helper.sh</code>，再删除 <code>/Applications/AndroidUSBMac.app</code> 即可清理干净，不留残留。</p>
</details>

<a id="dev-docs"></a>
## 🔧 开发者与专业文档

如果你是开发者，想了解本项目的技术架构、静态链接校验、安全模型、打包脚本，或从源码自行编译运行，请阅读：

- **[开发者 / 专业版 README（中文）](./README_DEV.md)** · **[Developer README (English)](./README_DEV_EN.md)**
- [安全模型与漏洞反馈 (SECURITY.md)](./SECURITY.md) · [技术架构文档 (docs/architecture.md)](./docs/architecture.md) · [需求与设计文档 (docs/README.md)](./docs/README.md)

---

## ⭐ 支持项目

如果 **Android-USB-Mac** 帮你的 Mac 摆脱了发烫卡顿的手机热点，欢迎点一颗 **Star ⭐** 支持项目持续更新！

本项目源代码基于 [MIT 协议](./LICENSE) 开源免费。关于静态链接的第三方组件 `libusb`（LGPL-2.1）声明，详见 [专业版 README](./README_DEV.md#license)。
