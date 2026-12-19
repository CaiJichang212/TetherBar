# Phase 0 编码前最小可行性验证记录

本文档记录 `Android-USB-Mac` 编码前的三项内核与 USB 最小验证结论，供排查 macOS XNU `feth` ABI、Android RNDIS 描述符及 `SystemConfiguration` 原生 DHCP 行为时参考。

---

### 一、总体验证结论

| 实验项 | 状态 | 结论 |
| :--- | :---: | :--- |
| **宿主机基线 & TUN 环境** | ✅ 已完成 | macOS 15（XNU 24.x），`net.link.fake` 关键开关就绪，TUN 代理 Fake-IP 基线正常 |
| **实验 1：`feth` 160B `SIOCSDRVSPEC` 绑定与销毁** | ✅ 通过 | 创建、`0xa0` 绑定、`IFM_ACTIVE=1`、`status: active`、销毁归零全部通过 |
| **实验 2：Android 真机 USB 描述符 + RNDIS 握手 + ADB 切换** | ✅ 通过 | 纯 RNDIS 与 `rndis,adb` 复合模式均握手成功；部分 Android 15 设备允许 `adb shell svc usb setFunctions rndis` |
| **实验 3：`SCPreferences` + 关 Wi-Fi + TUN 代理联调** | ✅ 通过 | `feth` 原生 DHCP 获取地址、`PrimaryInterface=fethX`、公网 DNS 命中 TUN 劫持；关闭 Wi-Fi 后外网访问正常 |

---

### 二、已核实的关键技术事实

#### 1. 宿主机与内核（macOS 15）
- **`net.link.fake` 默认值**：`hwcsum=0`、`nxattach=0`、`bsd_mode=1`（无需修改即可走 BSD/BPF 路径）
- **BPF 缓冲区上限**：`debug.bpf_maxbufsize=524288`（512 KB）
- **160B ABI 验证**：`sizeof(struct if_fake_request) == 160 (0xa0)`，`SIOCSDRVSPEC (IF_FAKE_S_CMD_SET_PEER)` 实测可用
- **`libusb` 静态库**：`libusb 1.0.29` 静态库（`libusb-1.0.a`）链接编译通过，不产生第三方动态库依赖

#### 2. Android RNDIS 参考真机参数（以 Android 15 样机为例）
- **两种常见 PID 模式**（示例厂商）：

| 模式 | 接口数 | 接口布局 |
| :--- | :---: | :--- |
| **纯 RNDIS（手动开共享）** | 2 | `IF 0` RNDIS-CTRL + `IF 1` CDC-DATA |
| **RNDIS + ADB（复合模式）** | 3 | `IF 0` RNDIS-CTRL + `IF 1` CDC-DATA + **`IF 2` ADB (`0xff/0x42/0x01`)** |

- **共享的 RNDIS 接口与端点结构**：
  - IAD：`firstIf=0 count=2 class=0xe0 sub=0x01 proto=0x03`
  - Control：`IF 0 alt 0` → `IN INTR`（`maxPacket=8`）
  - Data：`IF 1 alt 0` → `IN BULK` + `OUT BULK`（无需切换 `altsetting 1`）
  - **无损声明验证**：不调用 `set_configuration` / `reset_device`，保持 `auto_detach = 0`，仅 `claim` Control 与 Data 接口在复合模式下握手完全正常。
- **RNDIS `INITIALIZE_CMPLT` 典型值**：
  - `Status = 0x00000000`，`Version = 1.0`，`DeviceFlags = 0x00000001`，`Medium = 0`
  - `MaxPacketsPerTransfer = 10`
  - `MaxTransferSize = 15800`（`10 × 1580`，RX 按 `32768` 分配）
  - `PacketAlignmentFactor = 0`
- **`host_mac` 动态随机特性**：
  - 每次 USB 重枚举都会随机生成新的合法本地管理单播 MAC（例如 `02:xx:xx:xx:xx:xx`）；**必须在每次握手后动态查询 `OID_802_3_PERMANENT_ADDRESS` 并通过 `SIOCSIFLLADDR` 赋给宿主 `fethX`**。
- **ADB 行为注意点**：
  - `adb shell svc usb setFunctions rndis` 在授权设备上触发 USB 重枚举（原 `adb` 进程收到 `SIGKILL` 属重枚举瞬断的正常现象）；不同厂商 ROM 可能抛出 `SecurityException`，正式实现保留回退提示分支。

#### 3. 硬件链路注意点
- **USB 速率降级提醒**：若经由低速 Hub 或普通充电线连接，设备可能协商为 Full-Speed（12 Mbps，`wMaxPacketSize = 64`）。测速与日常高速使用建议直插 Mac USB-C 口并使用高速数据线；代码层面 ZLP 统一使用 `LIBUSB_TRANSFER_ADD_ZERO_PACKET` 处理。

---

### 三、Phase 0 验证产物
- [exp1_feth_test.c](../../experiments/phase0/exp1_feth_test.c)
- [exp2_rndis_probe.c](../../experiments/phase0/exp2_rndis_probe.c)
- [exp3_scprefs_test.swift](../../experiments/phase0/exp3_scprefs_test.swift)

---

### 四、延伸参考
完整的真机排障记录（BPF `kqueue`、`bh_hdrlen=18`、ARC 提前释放、`NET_RT_DUMP2` 压缩掩码等）见 [../retrospective.md](../retrospective.md)。
