# Plasma Mobile 验收状态总表（2026-12-14）

> 目标：在 OnePlus 8 Pro 上构建 Plasma Mobile，成熟度对齐已验收的 Mobian/Phosh 系统。
> 验收清单来自 `docs/HANDOFF-PLASMA.md` §一：启动、GPU、触摸、Wi-Fi、蓝牙、音频、
> 传感器/自动旋转、指纹（含解锁）、移动数据、短信、VoLTE 通话、休眠/唤醒、音量键、锁屏、中文输入。
> 标注：【已验证】= 真机 + 命令/日志/听感证据；【未验证】= 没实际试过；【未通过】= 试过，失败；
> 【上游阻塞】= 依赖上游，非本地配置可解。

## 一、结论（先读这一段）

**Plasma Mobile 6.7.4（forky）不可用，6.3.6（trixie）可用。** 2026-12-13 的对照实验证明，
交接文件 §七 的"上游阻塞"（`raiselockscreenplugin` 吞点击）是 **6.7.4 特有**的：

| 判据 | forky 6.7.4 | **trixie 6.3.6** |
|---|---|---|
| 开机后触控 | 必须锁屏+解锁一次 | **直接可用**（用户确认） |
| `raiselockscreenplugin` | 启动即叠 4 层 overlay，8–11 条日志 | **插件不存在，0 条日志** |
| plasmashell CPU | 40–70%，每几分钟 SIGSEGV | 4%，稳定 16 分钟 |
| 自动旋转 | 不可用 | **可用**（用户确认） |

因此路线已定：**以 trixie（Debian 13，Plasma Mobile 6.3.6）为产品基线**，forky 只作对照。
`build/10-bootstrap.sh`、`build/15-base-config.sh` 的默认 `SUITE` 已改为 `trixie`。

## 二、15 项验收状态（trixie 构建，2026-12-13 实测）

> 2026-12-16 20:30：**最终干净构建 r7** 已通过真机启动验证（`fastboot boot`）：
> 蓝牙恢复（hci0 `02:00:AA:BB:CC:DD` `UP RUNNING`、btmgmt 1 controller、bluetoothctl
> 列出、扫描能发现设备）；0 条 NM keyfile 无效值警告、0 次 CTNET 自动激活、传感器/
> fprintd/overlay 正常。**移动数据为手动连接**：`nmcli conn up CTNET` → `qmapmux0.1`
> （r7 重启后已验证：modem `connected`，`qmapmux0.1 10.19.218.117` + 蜂窝 TCP 成功）。
> 快照 `plasma-trixie-20261216-r7.tar.zst`（sha256 `73726b5b…`）。详见
> `docs/BUILD-TRIXIE-2026-12-14.md`。r1–r6 均已被取代（见各自 README）。
> （r6 没有蓝牙：libqmi 1.38 单独升级让 apt 卸掉 `qcom-phone-utils`/bootmac；已修。）
> （r5 的 `autoconnect=no` 是非法 keyfile 值 → NM 回落 autoconnect yes；已在 r6 修复。）

| # | 验收项 | 状态 | 证据 / 说明 |
|---|---|---|---|
| 1 | 启动 | 【已验证】 | greetd → `plasma-mobile.desktop` → `startplasmamobile`，corona 正常，plasmashell 4% CPU 稳定 16 分钟。**瑕疵**：greetd 开机 abort 4 次（SIGABRT）后才起来 |
| 2 | GPU | 【已验证】 | kwin_wayland 接管 DSI-1，plasmashell 正常渲染（forky 桌面会话与 trixie 均如此） |
| 3 | 触摸 | 【已验证】 | 用户确认"开机就能点"；6.3.6 无锁屏 overlay |
| 4 | Wi-Fi | 【已验证】 | `wlp1s0` 连 <YOUR_TABLET_HOTSPOT> 热点，SSH 可达 |
| 5 | 蓝牙 | 【已验证】（用户，2026-12-14；2026-12-16 在 r7 复验） | 用户实测"蓝牙正常"（trixie 上）。**r6 回归**：libqmi 1.38 单独升级让 apt 卸掉 `qcom-phone-utils`（bootmac/udev）→ hci0 `DOWN RAW 00:00:00:00:5A:AD`、bluetoothctl 无控制器。修：libqmi 三包一次事务安装 + 确保 qcom-phone-utils 在（stage 30/62 断言）。**r7 真机**：hci0 `02:00:AA:BB:CC:DD` `UP RUNNING`、btmgmt 1 controller、bluetoothctl 列出、扫描能发现设备 |
| 6 | 音频 | 【已验证】（2026-12-16，r7 人耳） | 媒体音频：sink「内置音频 Speaker playback」+ source「Stereo Microphones」在；r7 上以 mobian 用户 `pw-play` 440 Hz 测试音 3 s → **用户确认听到、音量正常**。通话音频见第 11 项（用户确认正常） |
| 7 | 传感器/自动旋转 | 【已验证】 | 发现 4 个传感器：proximity(stk2232)、ambient_light(tcs3701)、accel(lsm6dsm)、rotv；`AccelerometerOrientation="normal"`；**用户确认屏幕会跟着旋转**。前提：载入 iio-sensor-proxy 3.9 + libssc（见 §三） |
| 8 | 指纹（含解锁） | 【已验证】（2026-12-14） | 录入 `enroll-completed`、`fprintd-verify` `verify-match`、**锁屏指纹解锁成功**（用户确认）。修复链：D-Bus 策略 + polkit 动作 + 状态目录 → `goodix-fp-overlay` 编译安装 → kscreenlocker 降层 Top → 锁屏 QML 任意成功即解锁 → 去掉 `kde-fingerprint` 里阻塞的 `auth pam_kwallet5`。见 `docs/FINGERPRINT.md` |
| 9 | 移动数据 | 【已验证】（2026-12-14；2026-12-16 在干净构建 r6 复验） | 2026-12-14：Nura/Mobian port 的 ModemManager 1.25.95 补丁版 + libqmi 1.38 之后：`CTNET:qrtr3:activated`、`qmapmux0.1` 拿到 IPv4 `10.22.192.53/30` 与 IPv6，`cn.bing.com:443` TCP 成功。**2026-12-16 r6 干净构建**：Debian 源基线的 **ModemManager 1.24.2-2 (mhi_net) + libqmi 1.38.0-1**，`modem connected`；CTNET 为 `autoconnect=false`（手动连接）——`nmcli conn up CTNET` → `qmapmux0.1 10.9.136.130`，`SO_BINDTODEVICE=qmapmux0.1` 的 TCP 到 `cn.bing.com:443` 成功；开机 0 次 CTNET 自动激活、0 条无效 key 警告 |
| 10 | 短信 | 【已验证】（2026-12-14） | `mmcli -m 0 --messaging-create-sms` → `successfully sent the SMS`，并收到回环 SMS |
| 11 | VoLTE 通话 | 【已验证（信令+音频路径+听感）】 | **信令**：`--voice-create-call` + `--start` → `dialing → ringing-out → active`，`--hangup` 成功。**音频路径**：CS-Voice PCM (hw:0,14) 在通话中 `RUNNING`，owner = `sdx55-callaudio`；`q6voiced` 用错误设备号且会抢 PCM，已禁用。**2026-12-16 r7**：拨 10000 → `state: active`，`pcm14p/14c RUNNING`（`sdx55-callaudio: voice path on`），**用户确认通话音频正常**（能听到对方、麦克风可用） |
| 12 | 休眠/唤醒 | 【已验证】（2026-12-16，r7，2 次循环） | **s2idle 可进出**：`suspend_stats.success` 连续 2 次（fail 0）；唤醒后 modem `connected`，手动 `nmcli conn up CTNET` → `qmapmux0.1` + 蜂窝 TCP 成功，蓝牙控制器在，shell/传感器/fprintd 正常。**限制**：① 充电时内核拒绝 `battery is charging, not suspending`（需用电池）；② r5 上曾见一次 `mhi-pci-generic ... failed to resume device: -5` → modem 丢失，r7 连续两次未复现；③ 按电源键唤醒有 ~5 s 延迟。见 `docs/PLAN-2026-12-14.md` §4 |
| 13 | 音量键 | 【已验证】（用户，2026-12-14） | 用户实测"音量键正常"（trixie） |
| 14 | 锁屏 | 【已验证】（2026-12-14） | 锁屏界面正常，PIN 解锁正常，**指纹解锁正常**（用户确认） |
| 15 | 中文输入 | 【已验证】（用户，2026-12-14） | 删掉 Plasma 会话里的 fcitx5 环境与自启后，KWin 拉起 maliit-keyboard（`startplasma-wayland --inputmethod maliit-keyboard`）。用户实测：**点输入框键盘能弹出，切 `zh-hans` 能打中文** |

小结（2026-12-16 21:20 更新）：**15 项全部已验证**（启动、GPU、触摸、Wi-Fi、蓝牙、音频、音量键、
传感器/自动旋转、移动数据、短信、VoLTE 通话、休眠/唤醒、中文输入、指纹含解锁、锁屏）。
**保留项（不是未验证）**：休眠需用电池（充电时内核拒绝 suspend）；r5 曾见一次 suspend
resume -5（r7 连续 2 次未复现）；modem 偶尔开机起不来（重启可恢复，r7 首次 boot 即如此）；
移动数据是**手动连接** CTNET。
**2026-12-16**：最终干净构建 **r7** 上复验通过——桌面/触控/中文键盘/锁屏指纹（用户确认）、
传感器、fprintd+overlay、蓝牙（bootmac）、**移动数据**（手动连 CTNET + 蜂窝 TCP）、
**媒体音频**（测试音，用户确认）、**VoLTE 通话音频**（拨 10000，用户确认）、
**休眠/唤醒**（连续 2 次，modem 幸存）。
仍未做：**无**。**P4 完成**（2026-12-16 20:50）：boot_a 写入 switchroot 镜像，普通重启
直接进 trixie；boot/dtbo 已备份到 D: `oneplus8pro-snapshots\boot-backup-2026-12-16\`。

## 三、镜像里有什么、现场里有什么（重要）

D: 上的 `Plasma-Trixie-2026-12-13` 快照拍摄于 2026-12-13 21:53（本地时间），
**早于当晚后续所有修复**。现场 `/new-root` 是实验后的状态，不是干净镜像。

| 修复 | 已进仓库构建脚本？ | 在 D: 快照里？ | 在现场 `/new-root` 里？ |
|---|---|---|---|
| trixie 为默认 suite | ✅（`10/15`） | 是 | 是 |
| 无 `raiselockscreenplugin`（6.3.6） | —（版本自带） | 是 | 是 |
| `hexagonrpcd` 路径软链（stage 30） | ✅ | 是 | 是 |
| iio-sensor-proxy 3.9 + libssc（stage 30） | ✅ | **否** | 是 |
| ModemManager 1.24.2 + mhi_net 插件 | ⚠️ 只搬插件（不够，见 §四） | 否 | 是（本地编译 + 手工补丁） |
| `modem-wakeup-off` 仅 `sleep.target` | ✅（files/） | **否** | 是 |
| `CTNET` autoconnect=false | ✅（stage 60） | 是 | 是 |

所以：**要得到"传感器+旋转可用"的干净镜像，必须用当前仓库重新构建**（stage 30 已包含 3.9 搬运）。
但**移动数据仍会缺**，因为 stage 30 现在只搬了插件，而 §四 证明那不够。

现场 `/new-root` 的额外实验痕迹（不要当成品）：apt 装了 `dpkg-dev/build-essential/meson` 等构建工具、
`/etc/apt/sources.list.d/sid-src.list`、`/tmp/mmbuild` 源码树、`/odm` 软链、`zstd` 等。

## 四、移动数据在 trixie 上卡在哪（已定位到具体函数）

> **2026-12-14 已解决**：用 Nura/Mobian port 的 ModemManager 1.25.95 补丁集（0001–0007）
> + libqmi 1.38 之后，移动数据与短信都通了。解决过程与构建步骤见
> `docs/MOBILE-DATA-2026-12-14.md`。本节保留作为诊断历史。

1. 干净启动后调制解调器**正常注册**：`state: registered`、`lte, 5gnr`、信号 100%、
   `packet service state: attached`。SIM 未被锁（`lock: sim-pin2` 是陈旧读数，不阻塞）。
2. 修掉一个真缺陷：`modem-wakeup-off.service` 原来 `WantedBy=multi-user.target`，
   **开机就关掉 SDX55 的 PCIe/MHI 唤醒**，设备掉 `runtime_status=suspended`，之后每次上电
   `QMI error (52) DeviceNotReady`。现已只属于 `sleep.target`。
3. **ModemManager 版本差**：trixie 自带 1.24.0（`qcom-soc` 插件不认识 `mhi_net`）；
   forky 是打过补丁的 1.24.2（认识）。补丁版 deb 声称 `Depends: libc6 (>= 2.42)`，
   trixie 是 2.41 → 装不上；`--force-depends` 强装后守护进程因缺 `GLIBC_2.42` 起不来。
4. 本机从 Debian sid 源码重编 1.24.2（`DEB_BUILD_OPTIONS=nocheck`，测试 `test-plugin-generic`
   需真实 udev 会超时），并手工给 `qcom-soc` 插件补上 `mhi_net` 分支（通用代码
   `mm-broadband-modem-qmi.c` 早已有 `peek_port_qmi_for_data_mhi`）。结果：
   - 插件接受端口：`ports: mhi_hwip0 (net), mhi_swip0 (ignored), qrtr3 (qmi)` ✅
   - **QMI 建链仍失败**：`WDS Start Network: QMI protocol error (70) InvalidOperation`，
     裸 `simple-connect`、带 APN 认证参数、IPv4-only / IPv6-only 全部一样 ❌
5. 结论：port 的补丁不止"插件认驱动"这一处（大概率涉及 QMI 数据端点/WDS 绑定序列）。
   **下一步应直接取 Mobian OnePlus 8 Pro port 的 ModemManager 补丁序列**（其 pin 上游
   `7f0bf17`，1.25.95；含 `0007-build-with-libqmi-1.38.patch`），而不是继续反推。

对照证据（同一硬件、同一 SIM、同一运营商）：**Phosh 上** `CTNET:qrtr3:activated`，
运营商地址 `10.3.216.78/30`。

## 五、资产与位置（2026-12-14）

| 位置 | 内容 | 状态 |
|---|---|---|
| `D:\oneplus8pro-snapshots\repo\oneplus8pro-trixie` | 唯一权威仓库，39 个提交 | 工作树干净，HEAD=`f17d939` 之后（本文档提交后变） |
| `Plasma-Trixie-2026-12-13/trixie-plasma-mobile-20261213.tar.zst` | 2.16 GB，sha256 `261955d5…` | **可用外壳**；缺传感器/MM/wakeup 修复 |
| `Plasma-Desktop-2026-12-13/plasma-desktop-20261213.tar.zst` | 2.18 GB，sha256 `2bd7f817…` | forky + 桌面外壳（触控/音频/音量键已验证） |
| `Plasma-Clean-2026-12-13/plasma-clean-20261213.tar.zst` | 1.75 GB，sha256 `e5c92fcb…` | forky 干净构建（无外壳） |
| `Forky-Working-2026-12-12/` | `forky-pre-plasma.tar.zst` 4.04 GB + 启动镜像 | 最终回滚点 |
| 设备 | 当前跑 **Phosh**（`forky/sid`）；`/new-root` = trixie；`/new-root-forky` = forky 桌面 | 移动数据在 Phosh 正常 |

> 注意：所有快照都含真实 Wi-Fi/APN 凭据，**不能原样发布**。

## 六、已修掉的真缺陷（2026-12-13 全天）

| 缺陷 | 后果 | 修法 | 提交 |
|---|---|---|---|
| `oneplus-instantnoodlep-support` 没装上 | 无音频 UCM、无传感器 drop-in 等 77 个文件缺失 | 用 0.5.0 stub 满足 `Depends` 后安装 | `17afde4` |
| 固件闭包断言不可能通过 | stage 20 必失败 | 改为"宿主有⇒root 必须有"的谓词 | `5f94be9` |
| `oneplus-ota-fetch` 卡死 boot | 多用户/图形目标永远 waiting | 禁用 | 早期提交 |
| `hexagonrpcd` ExecStart 路径不存在 | 112 次重启，无传感器 | 软链 `/usr/libexec/hexagonrpc/hexagonrpcd` | `e98fff1` |
| 镜像无时间同步（1970 年） | 所有 HTTPS 失败 | 加 `systemd-timesyncd` + 源改 http | `cc9fad4` |
| 仓库 CRLF 污染 | 设备上 `Syntax error` | `.gitattributes` 强制 LF + 归一化 | `fe80664` |
| stage 62 要求 `plasma.desktop` 存在 | 新构建必失败（该文件被 stage 40 改名禁用） | 改检查 `plasma-mobile.desktop` | `e98fff1` |
| `modem-wakeup-off` 开机就跑 | SDX55 被挂起，调制解调器 `DeviceNotReady` | 仅 `sleep.target` | `9e67866` |
| trixie 的 iio-sensor-proxy 3.7 无 libssc | 传感器代理重启循环，永不出现 | 搬宿主 3.9 + libssc.so.2；stage 62 断言 libssc | `4465354` |
| ModemManager 装补丁版失败被 `\|\| warn` 吞掉 | 静默产出无 `mhi_net` 的镜像 | stage 30 检测并搬插件（**但仍不足**） | `d4a9019` |

## 七、文档索引（2026-12-14 晚上新增/更新）

- `docs/HANDOFF-PLASMA.md` — 交接文件（顶部已加 2026-12-14 更新；§五/§七 标注被取代）
- `docs/PLASMA-ACCEPTANCE.md` — **本文件**：验收总表
- `docs/PLAN-2026-12-14.md` — 下一步工作计划
- `docs/TRIXIE-CONTROL-2026-12-13.md` — trixie 对照实验：外壳、传感器、自动旋转、移动网络全过程
- `docs/P3-HARDWARE-BOOT-2026-12-13.md` — 首次真机启动记录
- `docs/DESKTOP-SESSION-2026-12-13.md` — forky 桌面外壳验证记录
- `docs/STATUS.md` — Phosh 日常系统的硬件状态（仍然准确）
