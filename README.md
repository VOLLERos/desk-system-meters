# 系统仪表 · `desk-system-meters`

原生 macOS 菜单栏系统监控应用，用于替代 iStat Menus 的日常读数、详情面板与菜单栏状态排查。本项目独立维护，与 iStat Menus 及 Bjango 无关，不使用其图标、截图或商标。

应用只读本地硬件与系统计数器，不联网、不检查更新、不安装特权助手，也不会修改风扇转速或电源硬件设置。

## 界面预览

| 传感器与风扇 | 电源与电池功率 | 网络速率 | 时间与日出日落 |
| --- | --- | --- | --- |
| ![传感器面板](docs/screenshots/sensors.png) | ![电源面板](docs/screenshots/power.png) | ![网络面板](docs/screenshots/network.png) | ![时间面板](docs/screenshots/clock.png) |

## 可以读取哪些指标

| 模块 | 面板与菜单栏显示内容 |
| --- | --- |
| **CPU 与 GPU** | 整机用户/系统负载、各逻辑核负载、前 5 个高占用进程（整机 0–100% 口径）、GPU 设备/渲染/分块占用、平均负载与开机时间 |
| **内存** | 内存压力、已用/联动/压缩内存、交换区已用与总量、前 5 位占用（支持「按应用」合并或「按进程」逐项查看） |
| **磁盘** | 启动数据卷占用率、当前空闲与含可回收空间的可用容量、各物理磁盘实时读写速率与历史柱图、采样窗口内进程磁盘 I/O |
| **网络** | 自动跟随默认路由或指定网卡，实时上传/下载速率、方向相反的历史柱图、64 位累计收发流量 |
| **传感器与风扇** | CPU 核心最高温、GPU 温度、SSD / Thunderbolt 端口 / 电池温度、系统总功率、各风扇当前 RPM 与相对上限圆环 |
| **电源与电池** | 电量、电池健康度（满充容量 / 设计容量）、充放电状态、预计充满时间、输入功率、电池净功率、系统负载功率、温度与循环次数 |
| **时间与天文** | 本地时间、可选世界时区与夏令时状态、基于 IANA 时区与 NOAA 公式在本地计算的日出日落、一键打开系统「天气」 |
| **自定义与提醒** | 各项开关与左右排序、摄氏/华氏、字节/比特、1/2/5/10 秒采样间隔、近 1/5/15 分钟真实采样曲线、CPU 持续超阈值菜单栏 `▲` 提醒 |

首次打开会弹出设置窗口；之后常驻菜单栏。点击某个读数打开对应详情，再点同一项、点面板外或按 `Esc` 收起，点另一项直接切换；右键菜单栏项或点击面板右下角齿轮进入设置。

## 支持的系统与芯片

- **系统**：macOS 14.0（Sonoma）及更高版本
- **芯片**：优先适配 Apple Silicon（arm64）；Intel Mac 可编译运行，但部分基于 Apple 芯片 SMC 键位的温度与功率传感器可能无法读取

## 不同芯片缺测值、权限与口径说明

- **缺测值与零值**：不同代际芯片（M1–M5 及 Intel）的 SMC 键名与电池寄存器存在差异；无风扇机型（如 MacBook Air）或未匹配的传感器键会显示 `—`，停转风扇显示 `0 RPM`，不会伪造读数。
- **进程读取权限**：本应用以普通用户权限运行，无法读取其他用户或受系统保护进程的 CPU、内存与磁盘 I/O，这些进程不会出现在前五榜单中。
- **与系统工具及第三方工具的口径差异**：
  - 进程 CPU 百分比以**整机总核数**为分母（满载单个逻辑核约 `100% / 逻辑核数`），而不是单核 100% 口径。
  - 内存「已用」按 `vm_stat` 的活跃 + 非活跃 + 推测 + 联动 + 压缩页减去可清除与文件支持页计算；内存、交换区与进程物理占用（`ri_phys_footprint`）按 1024 进位，磁盘容量与网络速率按 1000 进位。
  - 暂不包含逐进程 GPU 占用、实时 CPU/GPU 频率、FPS、内置天气预报、月相潮汐与风扇调速。

## 依赖与构建

### 环境依赖

- Xcode 或 Xcode Command Line Tools（提供 `swiftc`、`clang`、`codesign`、`PlistBuddy`）
- `python3`（用于原子替换产物及可选对照脚本）
- 构建全程离线，仅使用仓内源码与固定上游快照，不下载外部依赖。

### 一条命令构建

```sh
git clone https://github.com/VOLLERos/desk-system-meters.git
cd desk-system-meters
./build.sh
```

构建完成后会在仓库根目录生成 `系统仪表.app`。默认使用 ad-hoc 签名（`SIGN_ID="-"`）和 Bundle ID `dev.desk.system-meters`。

如果需要用自己的 Apple Development 证书签名（避免每次重建后重置系统权限或偏好域名），可复制配置模板后填写：

```sh
cp config.local.sh.example config.local.sh
# 编辑 config.local.sh 设置 SIGN_ID / DEVELOPMENT_TEAM / APP_ID_PREFIX
./build.sh
```

也可以直接通过环境变量临时覆盖：

```sh
SIGN_ID="Apple Development: ..." APP_ID_PREFIX="com.example" ./build.sh
```

## 快速上手

构建后可以通过以下任一方式立刻看到真实输出：

```sh
# 1. 命令行输出 3 次间隔 1 秒的真实 JSON 采样（与界面共用同一采样器）
./系统仪表.app/Contents/MacOS/MenuPulse --sample 3 1

# 2. 运行状态持久化、阈值提醒与日出日落离线自检
./tests/check-state.sh

# 3. 启动菜单栏应用
open './系统仪表.app'
```

如需与系统工具（`top`、`vm_stat`、`netstat`、`iostat`、`df`、`pmset`、`ioreg`）做同窗数值对照，可运行：

```sh
python3 tests/compare.py
```

该脚本会在 `.build/` 内短暂制造 CPU、Metal 与回环流量负载，结束时自动清理子进程和临时文件。

## 所需权限与数据存储

- **所需权限**：**无需**管理员权限、完全磁盘访问、屏幕录制、辅助功能、定位或通知权限。
- **刘海屏显示**：若菜单栏空间紧张导致项目被 macOS 隐藏，可在「系统设置 → 菜单栏」中调整可见性，或通过重新双击应用打开设置精简显示的指标。
- **本地文件**：
  - 偏好设置：由系统 `UserDefaults` 按当前 Bundle ID 存储（默认 `dev.desk.system-meters`）
  - 近期曲线与最近 10 条提醒：`~/Library/Application Support/系统仪表/history.plist`（不持久化进程列表）

## 卸载

1. 在菜单栏右键「系统仪表」退出应用（或在活动监视器退出 `MenuPulse`）。
2. 删除 `系统仪表.app`（如果曾复制到 `/Applications`，一并移到废纸篓）。
3. 可选清理本地历史与偏好：

```sh
rm -rf "$HOME/Library/Application Support/系统仪表"
defaults delete dev.desk.system-meters 2>/dev/null || true
```

## 许可证与第三方说明

- 本仓库自有代码采用 **MIT License**（`Copyright (c) 2026 LD`），全文见 [LICENSE](LICENSE)。
- 内含来自 `exelban/stats` 的只读 SMC 读取器及只读补丁，保留原作者许可证与版权声明；详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [upstream/README.md](upstream/README.md)。构建产物 `系统仪表.app/Contents/Resources/` 内会随包附带 `LICENSE.txt`、`THIRD_PARTY_NOTICES.md` 与 `Stats-LICENSE.txt`。
