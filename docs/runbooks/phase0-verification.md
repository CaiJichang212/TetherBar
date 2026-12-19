以下是 **Phase 0 编码前最小验证** 的全部实测结论与当前进度汇总：

---

### 一、总体进度一览

| 实验项 | 状态 | 结论 |
| :--- | :---: | :--- |
| **宿主机基线 & FlClash 环境** | ✅ 已完成 | macOS 15.3 (`xnu-11215.81.4~4`)，`net.link.fake` 关键开关就绪，`utun4` Fake-IP 基线正常 |
| **实验 1：`feth` 160B `SIOCSDRVSPEC` 绑定与销毁** | ✅ 通过 | 创建、`0xa0` 绑定、`IFM_ACTIVE=1`、`status: active`、销毁归零全部通过 |
| **实验 2：OPPO 真机 USB 描述符 + RNDIS 握手 + ADB 切换** | ✅ 通过 | 纯 RNDIS 与 `rndis,adb` 复合模式均握手成功；**ColorOS 15 允许 `adb shell svc usb setFunctions rndis,adb`** |
| **实验 3：`SCPreferences` + 关 `en0` + FlClash `utun4` 联调** | ✅ 通过 | 已在 Step 4.2 闭环验证：`feth10` 原生拿到 `10.57.62.189`、`PrimaryInterface=feth10`、DNS `223.5.5.5 / 119.29.29.29`、`dig @223.5.5.5 google.com +short` → `198.18.0.243`；**关闭 Wi-Fi 后** `curl https://www.google.com` 返回 `HTTP/2 200`，东京 FlClash 出口正常 |

---

### 二、已核实的关键技术事实

#### 1. 宿主机与内核（MacBook Air M4）
- **系统 / 内核**：`macOS 15.3 (24D2059)` / `Darwin 24.3.0 / xnu-11215.81.4~4/RELEASE_ARM64_T8132`
- **`net.link.fake` 默认值**：`hwcsum=0`、`nxattach=0`、`bsd_mode=1`（无需修改即可走 BSD/BPF 路径）
- **BPF 缓冲区上限**：`debug.bpf_maxbufsize=524288`（512 KB）
- **160B ABI 验证**：`sizeof(struct if_fake_request) == 160 (0xa0)`，`SIOCSDRVSPEC (IF_FAKE_S_CMD_SET_PEER)` 实测可用
- **`libusb` 静态库**：`/opt/homebrew/include/libusb-1.0` + `/opt/homebrew/lib/libusb-1.0.a`（`1.0.29`），静态链接编译通过
- **FlClash 基线**：`utun4` 在线（`198.18.0.1`），`State:/Network/Global/DNS` 为 `223.5.5.5`，实测 `dig @223.5.5.5 google.com +short` → `198.18.0.243`；`en0` 当前同时持有 IPv4（`10.209.153.194`）和公网 IPv6（`240e:47f:819:43f:...`）

#### 2. OPPO Find X9 Pro（`PLG110` / ColorOS 15）真机参数
- **基础身份**：`VID = 0x22d9`，序列号 `3B162B00DUQ00000`
- **两种已验证的 PID 模式**：

| 模式 | PID | 接口数 | 接口布局 |
| :--- | :---: | :---: | :--- |
| **纯 RNDIS（手动开共享）** | `0x276a` | 2 | `IF 0` RNDIS-CTRL + `IF 1` CDC-DATA |
| **RNDIS + ADB（`adb` 切换后）** | `0x2766` | 3 | `IF 0` RNDIS-CTRL + `IF 1` CDC-DATA + **`IF 2` ADB (`0xff/0x42/0x01`)** |

- **共享的 RNDIS 接口与端点结构**：
  - IAD：`firstIf=0 count=2 class=0xe0 sub=0x01 proto=0x03`
  - Control：`IF 0 alt 0` → `EP 0x82`（IN INTR, `maxPacket=8`, `interval=32`）
  - Data：`IF 1 alt 0` → `EP 0x81`（IN BULK）+ `EP 0x01`（OUT BULK）（**无需切 `altsetting 1`**）
  - ADB（仅 `0x2766`）：`IF 2 alt 0` → `EP 0x02`（OUT BULK）+ `EP 0x83`（IN BULK）
  - **无损声明验证**：不调用 `set_configuration` / `reset_device`，仅 `claim` `IF 0` 与 `IF 1` 在复合模式下握手完全正常。
- **RNDIS `INITIALIZE_CMPLT` 实测值（两种模式一致）**：
  - `Status = 0x00000000`，`Version = 1.0`，`DeviceFlags = 0x00000001`，`Medium = 0`
  - `MaxPacketsPerTransfer = 10`
  - `MaxTransferSize = 15800`（`10 × 1580`，RX 仍按 `32768` 分配，TX 单帧/多包均远在上限内）
  - `PacketAlignmentFactor = 0`
- **`host_mac` 动态随机特性**：
  - `0x276a` 模式下返回 `e6:80:3f:d7:0b:ef`
  - `0x2766` 模式下返回 `12:3e:41:0a:d1:f5`
  - 每次重枚举会变化，且均为合法单播本地管理地址；**必须在每次握手后动态查询并 `SIOCSIFLLADDR` 赋给 `fethX`**。
- **ColorOS 15 ADB 行为确认**：
  - `adb shell svc usb setFunctions rndis,adb` **无 `SecurityException`**，返回 `setCurrentFunctions opId:1` 并成功触发重枚举切换至 `0x2766`（RNDIS+ADB）。（原 `adb` 进程收 `SIGKILL` 属重枚举瞬断的正常现象；Phase 4 实现仍保留 `SecurityException` 回退分支以兼容其他机型/系统版本。）

#### 3. 已知环境注意点
- **USB 速率降级提醒**：两次探针均检测到 `0x05e3:0x0608` Hub 与 `maxPacket = 64`（`Device Speed = 1`，Full-Speed 12 Mbps）。**Phase 1 测速前建议直插 MacBook USB-C 口或换用高速数据线**；代码层面 ZLP 应按实际 `wMaxPacketSize` 或统一 `LIBUSB_TRANSFER_ADD_ZERO_PACKET` 处理。

---

### 三、已沉淀的 Phase 0 验证产物
- [exp1_feth_test.c](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/experiments/phase0/exp1_feth_test.c) / `exp1_feth_test`
- [exp2_rndis_probe.c](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/experiments/phase0/exp2_rndis_probe.c) / `exp2_rndis_probe`
- [exp3_scprefs_test.swift](file:///Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/experiments/phase0/exp3_scprefs_test.swift) / `exp3_scprefs_test`

---

### 四、下一步与复盘参考
Phase 0 全部三项验证均已实机通过，且 Phase 1–3 核心开发与端到端联调已跑通；完整执行进度、排障细节（BPF `kqueue`、`bh_hdrlen=18`、ARC 提前释放、`NET_RT_DUMP2` 压缩掩码等）与复盘沉淀见 [../retrospective.md](../retrospective.md)。