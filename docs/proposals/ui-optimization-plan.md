# AndroidUSBMacApp UI 优化调整方案

- **状态**：已实施（Implemented）
- **日期**：2026-12-20
- **适用范围**：`Sources/AndroidUSBMacApp/`（纯展示层重构，不改动 `HelperDaemonCore`、`CRNDISBridge` 与 `SharedIPC` 协议）

---

## 1. 优化目标与原则

围绕以下四项原则，对 `AndroidUSBMacApp` 的**菜单栏弹窗**与**设置窗口**进行信息架构与文案重构：

1. **面向普通用户**：新手插入手机即可看懂下一步该做什么，快速上手、简单易用。
2. **最少且必要信息**：菜单栏弹窗仅保留状态开关、实时网速（连接时）和 1–2 行通俗状态摘要，避免无用干扰、减少认知负担。
3. **克制使用专业术语**：将 `RNDIS`、`feth10`、`utun4`、`pf`、`锚点`、`系统栈`、`DHCP` 等底层术语替换为高频日常词汇。
4. **专业信息下沉**：将全部底层网络参数、双探针结果与排障配置完整保留并收纳到设置窗口的 **`连接详情`**（及 **`高级`**）标签页，方便进阶用户查阅与复制。

---

## 2. 已确认设计决策

> [!NOTE]
> 以下 5 项设计与交互决策已全部确认，作为本次实施的验收基准：
> 1. **核心操作术语保持完整一致**：`USB 网络共享` 与 `USB 调试` 必须与手机及 macOS 系统设置保持原词一致，**不得简写为「共享」**。
> 2. **弹窗「代理 / VPN」行固定展示**：连接成功后，弹窗始终展示 `代理 / VPN` 行——检测到代理/VPN 运行时显示绿色圆点 + 应用名（如 `● FlClash`，隐藏 `TUN` 与 `(utun4)`）；未检测到代理/VPN 时显示 `直连`。
> 3. **设置窗口三标签结构**：拆分为 **`通用`**（高频基础设置）、**`连接详情`**（全部底层网络参数 + 双探针结果 + 一键复制）、**`高级`**（可选 ADB 自动开启 USB 网络共享 + 诊断日志导出与重置网络）。
> 4. **弹窗一键直达详情页**：在已连接状态的弹窗卡片底部（`查看连接详情 ›`）及网络检测结果条右侧（`详情 ›`）提供轻量入口，点击后直接打开设置窗口并自动切换到 **`连接详情`** 标签页。
> 5. **键盘快捷键体系**：为弹窗与设置窗口补齐克制、符合 macOS 习惯的快捷键（详见第 6 节「快捷键清单」），不劫持原生 `⌘C`、`Esc`、`⌘W`。

---

## 3. 菜单栏弹窗优化方案

### 3.1 Before / After 对比

| 场景 | 现状问题 | 优化后展示 |
| :--- | :--- | :--- |
| **未连接 / 等待手机开启** | 仍显示 7 行满是 `—` 的底层网卡卡片，新手不知道下一步怎么操作 | 显示**两步快速连接引导卡片**：① 用数据线连接 Android 手机（检测到手机后自动打勾并显示设备名，如 `已连接手机：PLG110`）② 在手机通知栏或设置中开启「USB 网络共享」，底部提示「连接后自动上网，不影响原有 Wi-Fi」 |
| **连接中（协商 / 配置 / 自动触发）** | 出现「正在协商 USB 链路」「正在配置网络与 DNS」「正在尝试 ADB 开启」 | 统一柔和进度提示（`ProgressView` + 白话文案）：「正在连接手机…」「正在接入网络…」「正在自动开启 USB 网络共享…」 |
| **已连接状态** | 展示 `RNDIS`、`feth10`、`IPv4`、`DNS`、`系统主出口 feth10`、`VPN / 代理 TUN FlClash (utun4)`、`IPv6 防护 (pf)` 共 7 行技术字段 | 仅保留：① 顶栏状态与总开关（`已连接 USB 网络` / `PLG110`）② 实时网速卡片（下载/上传 + 已用流量）③ 极简状态卡片（`上网方式：手机 USB 优先`；固定展示 `代理 / VPN`：有代理时显示 `● FlClash`，无代理时显示 `直连`；IPv6 防护异常时额外显示橙色提示；底部提供 `查看连接详情 ›`） |
| **网络检测结果** | `直连正常 28 ms` / `系统栈正常` / `系统栈超时`，按钮叫 `运行诊断` | 按钮改为 `网络检测`；结果改为单句白话总结（如 `网络连接正常 · 28 ms` / `手机网络正常，部分应用访问异常` / `无法访问互联网，请检查手机网络`），右侧提供 `详情 ›` 跳转查看双探针结果 |
| **已暂停 / 后台未就绪** | 「已暂停接管」「等待守护进程连接」 | 改为「已暂停（打开右上角开关即可恢复）」「后台服务未启动（请确认已安装辅助服务或重启应用）」 |

### 3.2 弹窗布局线框图

```text
┌─────────────────────────────────────┐   ┌─────────────────────────────────────┐
│ ● 未连接手机                  [开关] │   │ ● 已连接 USB 网络              [开关] │
│   用数据线连接 Android 手机          │   │   PLG110                            │
│                                     │   │                                     │
│ ┌─────────────────────────────────┐ │   │ ┌─────────────────────────────────┐ │
│ │ 快速连接                        │ │   │ │ ↓ 1.2 KB/s     │ ↑ 2.2 KB/s     │ │
│ │ ① 用数据线将手机连接到 Mac       │ │   │ │   已下载 287.8M │   已上传 99 MB  │ │
│ │ ② 在手机中开启「USB 网络共享」   │ │   │ └─────────────────────────────────┘ │
│ │                                 │ │   │                                     │
│ │ 连接后自动上网，不影响原有 Wi-Fi │ │   │ ┌─────────────────────────────────┐ │
│ └─────────────────────────────────┘ │   │ │ 上网方式        ● 手机 USB 优先 │ │
│                                     │   │ │ 代理 / VPN      ● FlClash       │ │
│ ─────────────────────────────────── │   │ │ ─────────────────────────────── │ │
│ [网络检测]          [设置...] [退出] │   │ │ 查看连接详情                  › │ │
└─────────────────────────────────────┘   │ └─────────────────────────────────┘ │
              未连接状态                  │ ─────────────────────────────────── │
  （手机已插入时步骤①自动变为绿色完成态）  │ [网络检测]          [设置...] [退出] │
                                          └─────────────────────────────────────┘
                                                        已连接状态
                                          （未检测到代理时显示：代理 / VPN   直连）
```

---

## 4. 设置窗口三标签页重构方案

采用 macOS 15+ 原生 `TabView` 顶部标签栏，统一舒适窗口尺寸（宽约 `500`，高约 `460`–`500`），避免内容被裁切或切换标签时剧烈跳动。

| 标签页 | SF Symbol | 面向人群 | 分组与控件 |
| :--- | :--- | :--- | :--- |
| **通用** | `gearshape` | 普通用户 | **基础**：<br>• `开机自动启动`<br>• `优先使用手机 USB 上网`（附白话说明：不影响原有 Wi-Fi）<br>• `在菜单栏显示实时网速`<br>**网络设置**：<br>• `DNS 服务器` 下拉菜单（`国内推荐` / `国际推荐` / `跟随手机默认` / `自定义`；选中「自定义」时展开输入框）<br>• `防止 IPv6 流量绕行` 开关 + 说明：「避免部分请求绕过手机网络或代理，不会修改原有 Wi-Fi 设置。」<br>底部柔和展示操作反馈 `statusMessage`（如有）。 |
| **连接详情** | `info.circle` | 进阶用户 / 排障 | 完整承接从弹窗移出的全部专业信息（均支持文本选中与一键复制）：<br>• **设备与网络**：连接状态、后台服务状态、设备名称、传输协议（`RNDIS` / `CDC-NCM` / `CDC-ECM` 徽章）、USB 虚拟网卡（如 `feth10`）、IPv4 地址、网关地址、当前 DNS。<br>• **路由与防护**：系统主出口网卡（如 `feth10`）、活跃 VPN / 代理 TUN 列表（应用名 + `utunX` 接口名 + 隧道 IP，无代理时显示 `无（直连）`）、IPv6 防护状态（`pf` 锚点名称 `com.apple/com.androidusbmac` 及当前状态）。<br>• **流量统计**（有数据时展示）：实时上下行速率、累计收发流量、收发包数与丢包数。<br>• **双探针诊断**：最近一次 `USB 直连探针` 与 `系统默认栈探针` 详细结果（状态、延迟、目标地址），提供 `运行网络检测` 与 `复制连接详情` 按钮。 |
| **高级** | `wrench.and.screwdriver` | 进阶用户 | **自动开启 USB 网络共享（可选）**：<br>• `插线时自动尝试开启 USB 网络共享` 开关 + 适用前提说明（需手机开启 USB 调试；未开启也不影响手动使用）。<br>• 折叠面板 `ADB 工具配置`（开启自动触发时自动展开，默认折叠减少干扰）：<br>　– `工具状态`：绿色 `已就绪` / 灰色 `未找到`，完整可选中路径单独一行展示，避免拥挤截断；<br>　– `自定义路径`：合理排布标签与输入框，**占位符改为 `留空自动查找`**（彻底修复原截图占位符被截断的问题），下方附自动探测顺序与 15 秒手动关闭冷却期说明。<br>**维护与故障恢复**：<br>• `导出诊断日志`（保留完整脱敏日志输出）<br>• `一键重置网络状态`（二次确认弹窗文案同步去术语化：「清理本应用创建的 USB 虚拟网络配置与防绕行规则，不影响原有 Wi-Fi 或有线网络设置」）。 |

---

## 5. 专业术语替换对照表

| 原文案 | 优化后文案 | 说明 |
| :--- | :--- | :--- |
| 已通过 USB 连接网络 | 已连接 USB 网络 | 更精炼自然 |
| 已暂停接管 | 已暂停 | 去掉「接管」技术感 |
| 等待守护进程连接 | 后台服务未启动 | 普通用户更易理解 |
| 正在尝试 ADB 开启 | 正在自动开启 USB 网络共享 | 隐藏 ADB 术语，保留完整 `USB 网络共享` |
| 正在协商 USB 链路 | 正在连接手机 | 去掉「协商」「链路」 |
| 正在配置网络与 DNS | 正在接入网络 | 合并简化 |
| 运行诊断 | 网络检测 | 高频日常词汇 |
| 直连正常 / 系统栈正常 | 网络连接正常 | 详细双探针结果放入 `连接详情` |
| 保持 USB 为最高网络优先级 | 优先使用手机 USB 上网 | 直观表达效果 |
| 在菜单栏显示实时速率 | 在菜单栏显示实时网速 | 「网速」比「速率」更常用 |
| DNS 配置策略 | DNS 服务器 | 常见说法 |
| 中国公网 / 全球公网 / 跟随手机 DHCP | 国内推荐 / 国际推荐 / 跟随手机默认 | 降低选择门槛，括号内仍保留 IP 供参考 |
| 启用 pf 公网 IPv6 防泄漏锚点 | 防止 IPv6 流量绕行 | 隐藏 `pf` 与「锚点」 |
| 仅通过 `com.apple/com.androidusbmac` 子锚点快拒公网 IPv6，对原有 Wi-Fi / 以太网配置零修改。 | 避免部分请求绕过手机网络或代理，不会修改原有 Wi-Fi 设置。 | 白话说明作用与安全性，锚点名称移至 `连接详情` |
| 尝试通过 ADB 自动开启 USB 网络共享 | 插线时自动尝试开启 USB 网络共享 | 移入 `高级` 页，保留完整 `USB 网络共享` 与「需开启 USB 调试」提示 |

---

## 6. 快捷键清单

| 快捷键 | 功能 | 生效范围 | 备注 |
| :--- | :--- | :--- | :--- |
| `⌘,` | 打开设置窗口 | 全局（应用内） | macOS 标准设置快捷键 |
| `⌘Q` | 退出应用 | 全局（应用内） | macOS 标准退出快捷键 |
| `⌘R` | 运行网络检测 | 菜单栏弹窗 / `连接详情` 页 | 触发双探针网络检测 |
| `⌘I` | 查看连接详情 | 菜单栏弹窗 | 打开设置窗口并跳转至 `连接详情` 标签页 |
| `⌘1` / `⌘2` / `⌘3` | 切换 `通用` / `连接详情` / `高级` 标签页 | 设置窗口 | 快速在三个标签页之间切换 |
| `⌘⇧C` | 复制连接详情 | `连接详情` 页 | 不劫持系统原生文本复制 `⌘C` |
| `⌘⇧E` | 导出诊断日志 | `高级` 页 | 导出脱敏诊断日志 |
| `Esc` / `⌘W` | 关闭弹窗 / 设置窗口 | 弹窗 / 设置窗口 | 保持 macOS 系统原生行为 |

---

## 7. 源码文件级改动清单

所有改动限定在 `Sources/AndroidUSBMacApp/` 目录，遵循 `swiftui-pro` 规范（每文件单一视图/类型、不使用返回 `some View` 的辅助方法拆分布局）。

### 7.1 状态与导航层

- **`[NEW]` `Sources/AndroidUSBMacApp/SettingsTab.swift`**
  - 定义 `enum SettingsTab: Hashable, Sendable { case general, details, advanced }`。
- **`[MODIFY]` [AppViewModel.swift](../../Sources/AndroidUSBMacApp/AppViewModel.swift)**
  - 新增 `var selectedSettingsTab: SettingsTab = .general`，支持从弹窗一键跳转至 `连接详情` 或 `通用`。
  - 将 `phaseTitle` / `phaseSubtitle` 与 `statusMessage` 中的「守护进程」统一改为面向普通用户的通俗文案。
  - 新增弹窗专用简洁属性：`isUSBPrimaryRoute`、`friendlyPrimaryRouteText`、`friendlyProxySummary`（不含 `utun` 编号）、`friendlyPFStatusDetail`（供 `连接详情` 页展示，含 `IPCConstants.pfAnchorName`）。
  - 新增 `copyConnectionDetailsToPasteboard()`，复用现有脱敏摘要逻辑并提示「已复制连接详情」。
  - 保留 `buildDiagnosticLogText()` 完整技术输出不变，确保导出排障日志信息不减。
- **`[MODIFY]` [DNSPolicyChoice.swift](../../Sources/AndroidUSBMacApp/DNSPolicyChoice.swift)**
  - 更新展示标题为 `国内推荐 (...)` / `国际推荐 (...)` / `跟随手机默认` / `自定义`。
- **`[MODIFY]` [ADBStatus.swift](../../Sources/AndroidUSBMacApp/ADBStatus.swift)**
  - 保留 `displayText` 供诊断日志使用，新增 `shortStatusText`（`已就绪` / `未找到`）供 `高级` 页清晰显示状态标签。
- **`[MODIFY]` [SettingsWindowHelper.swift](../../Sources/AndroidUSBMacApp/SettingsWindowHelper.swift)**
  - **重要兼容修复**：macOS `Settings` 场景改用 `TabView` 后，窗口标题会随当前标签页动态变为 `"通用"` / `"连接详情"` / `"高级"`。在 `isSettingsWindow(_:)` 中补充对这三个标题的匹配（连同原有的 `identifier` 包含 `"settings"` 判断），确保窗口置前聚焦与关闭后恢复 `.accessory` 策略始终稳定。

### 7.2 菜单栏弹窗层

- **`[MODIFY]` [MenuBarView.swift](../../Sources/AndroidUSBMacApp/MenuBarView.swift)**
  - 已连接时渲染 `MenuBarSpeedRowView` + `MenuBarStatusSummaryView`；其余状态渲染 `MenuBarGuideCardView`。
  - 将原内联 `diagnosticsSummary(_:)` 抽取为独立视图 `MenuBarDiagnosticsBannerView`。
  - 底部 `运行诊断` 改为 `网络检测`，点击 `设置...` 打开 `SettingsTab.general`。
- **`[MODIFY]` [MenuBarHeaderView.swift](../../Sources/AndroidUSBMacApp/MenuBarHeaderView.swift)**
  - 更新无障碍标签为 `启用或暂停 USB 网络共享`，确保暂停态标题直观显示 `已暂停`。
- **`[MODIFY]` [MenuBarSpeedRowView.swift](../../Sources/AndroidUSBMacApp/MenuBarSpeedRowView.swift)**
  - 副文案调整为 `已下载 ...` / `已上传 ...`，字号提升至 `.caption`（保留 `monospacedDigit()`）。
- **`[NEW]` `Sources/AndroidUSBMacApp/MenuBarStatusSummaryView.swift`**
  - 已连接态极简状态摘要卡片（`上网方式`、固定展示 `代理 / VPN`：有代理时显示 `● 应用名`，无代理时显示 `直连`；异常时展示 `IPv6 防护：异常`、底部 `查看连接详情 ›` 按钮）。
- **`[NEW]` `Sources/AndroidUSBMacApp/MenuBarGuideCardView.swift`**
  - 非连接态引导与状态卡片（已暂停 / 后台未启动 / 连接中进度 / 未连接或等待开启的两步引导）。
- **`[NEW]` `Sources/AndroidUSBMacApp/MenuBarDiagnosticsBannerView.swift`**
  - 独立网络检测结果条：单句通俗总结 + 延迟（若可达）+ `详情 ›` 跳转按钮。
- **`[DELETE]` [MenuBarDetailsCardView.swift](../../Sources/AndroidUSBMacApp/MenuBarDetailsCardView.swift)**
  - 原弹窗底层详情卡片职责拆分为 `MenuBarStatusSummaryView` 与 `SettingsDetailsTabView`，删除旧文件避免死代码残留。

### 7.3 设置窗口层

- **`[MODIFY]` [SettingsView.swift](../../Sources/AndroidUSBMacApp/SettingsView.swift)**
  - 重构为 macOS 15 原生 `TabView(selection: $viewModel.selectedSettingsTab)` 三标签结构（`通用` / `连接详情` / `高级`）。
- **`[NEW]` `Sources/AndroidUSBMacApp/SettingsGeneralTabView.swift`**
  - 承载 `基础` 与 `网络设置` 两个分组。
- **`[NEW]` `Sources/AndroidUSBMacApp/SettingsDetailsTabView.swift`**
  - 承载 `设备与网络`、`路由与防护`、`流量统计`、`双探针诊断` 与 `复制连接详情` 功能。
- **`[NEW]` `Sources/AndroidUSBMacApp/SettingsAdvancedTabView.swift`**
  - 承载可选 ADB 自动开启 USB 网络共享（含默认折叠的 `ADB 工具配置` 与修复截断后的路径输入框）及 `维护与故障恢复`。

---

## 8. 验证计划

### 8.1 自动化构建与测试

```bash
swift build
swift test
```

确保 Swift 6.1 严格并发编译零告警、既有单元测试全部通过。

### 8.2 预览模式与真机人工验收清单

使用应用内置 `ANDROID_USB_MAC_PREVIEW_MODE` 环境变量逐一核对 UI 状态（并结合真实 Android 手机回归验证）：

1. **未连接态（`ANDROID_USB_MAC_PREVIEW_MODE=idle`）**：
   - 弹窗不出现 `feth` / `IPv4` / `DNS` / `TUN` / `pf` 等技术字段，清晰显示「快速连接」两步引导。
2. **已连接态（`ANDROID_USB_MAC_PREVIEW_MODE=connected`）**：
   - 弹窗仅显示顶栏开关、实时网速、极简状态卡片（`手机 USB 优先` + 固定展示的 `代理 / VPN`：有代理显示 `● 应用名`，无代理显示 `直连`；无 `RNDIS` / `feth10` / `utun4` / `pf`）。
   - 点击 `网络检测`，结果以白话展示；点击 `详情 ›` 或 `查看连接详情 ›` 可直接打开设置窗口并停留在 **`连接详情`** 标签页。
3. **告警态（`ANDROID_USB_MAC_PREVIEW_MODE=warning`）**：
   - 告警横幅排版紧凑无遮挡，与新卡片间距自然。
4. **设置窗口三标签页**：
   - 切换 `通用` / `连接详情` / `高级`，确认文案无术语堆砌、无文字截断（重点核对 `自定义路径` 输入框）；
   - 验证 `连接详情` 信息完整且 `复制连接详情` 可用；
   - 关闭设置窗口后确认 Dock 图标正常隐藏（`SettingsWindowHelper` 关闭监听生效）。
