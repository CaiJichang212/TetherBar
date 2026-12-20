# TetherBar — 品牌与 Logo 使用规范（Brand Guidelines）

> **核心标志：Docked T（精简三段式 USB-C 插接 T 标）**  
> 用顶部 macOS 菜单栏横条与下方精准接入的三段式 USB-C 插头（窄金属插片 → 宽握持外壳 → 细线缆），以均匀负空间构成极具识别度的几何字母 **T**。

---

## 1. 交付文件总览

| 目录 / 文件 | 用途说明 |
| :--- | :--- |
| `Packaging/AppIcon.png` & `Packaging/AppIcon.icns` | **已直接更新**的 macOS 应用图标（1024×1024 PNG + 全尺寸 Retina `.icns`） |
| `design/logo-kit/masters/` | 矢量源文件：主标彩色/深色/黑白、16px 小尺寸优化版、App Icon 源 SVG、横向/堆叠锁图 |
| `design/logo-kit/macos/` | macOS 专用导出：`AppIcon-1024.png`、`AppIcon.icns`、`MenuBarTemplate(@2x/@3x).png` |
| `design/logo-kit/variants/symbol/` | 符号多色/单色/反白 SVG、16–512px PNG、完整 Web 图标集（`favicon.ico` / `apple-touch-icon.png` / `site.webmanifest`） |
| `design/logo-kit/variants/horizontal/` | 横向锁图黑白/反白/品牌单色 SVG 与 1200px PNG |
| `design/logo-kit/presentation/` | 品牌落地展示板（`presentation.html`）与可分享的 PNG 幻灯片（`slides/`） |

---

## 2. 色彩系统（Colour Palette）

| 角色 | 名称 | HEX | RGB | 使用场景 |
| :--- | :--- | :--- | :--- | :--- |
| **品牌主色（浅底）** | Signal Teal | `#0FA98F` | `15, 169, 143` | 浅色背景下的 USB-C 插头、品牌单色版、`Bar` 强调色 |
| **品牌主色（深底）** | Signal Mint | `#14C9A8` | `20, 201, 168` | 深色背景与 macOS App Icon 内的 USB-C 插头 |
| **深色基底 / 墨色** | Obsidian Slate | `#0F172A` | `15, 23, 42` | 顶部菜单栏横条、主字标 `Tether`、App Icon 底色 |
| **深色图标渐变** | Deep Obsidian | `#17243A` → `#0B1220` | — | 仅用于 macOS App Icon 圆角底板，营造原生微立体感 |
| **纯白 / 反白** | Crisp White | `#F8FAFC` / `#FFFFFF` | `248, 250, 252` | 深色背景下的菜单栏横条与反白版本 |

- **单色与反白规则**：在 macOS 菜单栏状态栏（Template Image）、黑白文档、极简贴纸场景，始终使用纯黑（`#111111`）或纯白（`#FFFFFF`）单色版，不依赖双色区分结构。

---

## 3. 安全留白与最小尺寸

- **安全留白（Clear Space）**：标志四周最小留白不小于顶部横条单侧厚度（画布基准 `256` 中为 `24` 单位，约等于标志宽度的 `12%`）。任何文字、边框或其他图形不得侵入留白区。
- **最小尺寸（Minimum Size）**：
  - 完整符号（`tetherbar-symbol-color.svg`）：屏幕显示 ≥ `24 × 24 px`。
  - **16–22 px 极小尺寸**（macOS 菜单栏 / 浏览器 Favicon）：请使用专门加粗线缆与接口缝隙的 `tetherbar-symbol-small.svg` 或 `macos/MenuBarTemplate@2x.png`。
  - 横向锁图（`tetherbar-horizontal-*.svg`）：屏幕宽度 ≥ `120 px`。

---

## 4. 字体与锁图说明

- **锁图字体**：横向与堆叠锁图采用 `SF Pro Display` / `Inter` Bold（`font-weight: 700`，微收字距 `-3`），呼应 macOS 原生系统排版。
- **印前 / 矢量转曲提示**：当前锁图 SVG（`tetherbar-horizontal-*.svg`、`tetherbar-stacked-*.svg`）中的 `TetherBar` 文字保留为可编辑 `<text>` 节点；符号主文件（`tetherbar-symbol-*.svg`）与 `tetherbar-appicon.svg` 为 **100% 纯路径闭合几何**（无 `<text>`、无滤镜、无位图）。如需将含字标的锁图用于印刷或周边制作，请在矢量软件（Illustrator / Figma / Inkscape）中执行 **文字转曲（Outline Text）**。

---

## 5. 禁用规范（Don'ts）

1. **禁止拉伸或变形**：不得单独拉长/压扁顶部横条或 USB-C 插头，破坏三段式比例（`34 : 58 : 26`）。
2. **禁止填死负空间**：顶部菜单栏凹槽与 USB-C 金属插头之间的负空间缝隙是核心识别特征，不得合并或填充杂色。
3. **禁止叠加厚重阴影/发光滤镜**：保持扁平、精准的苹果工业几何气质。
4. **禁止随意更换对比度不足的底色**：彩色主标仅用于纯白/浅灰底面；深色底面请使用 `*-on-dark.svg` 或纯白反白版。

---

## 6. 商标与合规提示

- 本标志为全新原创几何图形，彻底移除了原图标中的 Android 机器人头像、Wi-Fi 符号与 USB-A 三叉戟。如计划注册商业商标，仍建议在正式注册前进行专业商标检索与以图搜图核查。
