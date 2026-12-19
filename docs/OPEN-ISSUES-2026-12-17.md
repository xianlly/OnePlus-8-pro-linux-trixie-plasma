# 待处理问题 — 2026-12-17 晚

2026-12-17 白天排查出来的未解决问题，晚上处理。已修的见最后一节。

## 1. Suspend/唤醒：长睡后 modem 丢失（-22）—— 需要内核补丁

**现象**：休眠 12–16 分钟后唤醒，`mmcli -L` → `No modems were found`，只能重启恢复。

**证据**（boot -2 08:08 与 boot 0 12:50 两次）：
```
mhi-pci-generic 0002:01:00.0: Unable to change power state from D3hot to D0, device inaccessible
qcom_mhi_qrtr mhi0_IPCR: PM: dpm_run_callback(): ..._pm_resume_early returns -22
qcom_mhi_qrtr mhi0_IPCR: PM: failed to resume early: error -22
mhi mhi0: Resuming from non M3 state (SYS ERROR)
mhi-pci-generic 0002:01:00.0: reset failed
mhi-pci-generic 0002:01:00.0: Recovery failed: -25
pcieport 0002:00:00.0: retraining failed
pcieport 0002:00:00.0: Data Link Layer Link Active not set in 100 msec
```

**规律**：
- 短休眠（9 s / 14 s，modem connected）→ OK；
- 7h11m 但 modem **disabled** → OK；
- 16 min / 12 min，modem connected → ❌ 必现（2/2）。

**软件救不回来**：`mhi_pci_generic` unbind/bind、PCIe `remove`+`rescan` 都试过，
设备不再出现（链路已死），`mhi0` 的通道也没了，只能重启。

**根因/方案**：Nura 用内核补丁修过同一个问题（"modem over system sleep"：
endpoints 决定 L1.2、modem 作为唤醒源、WAKE# 接 GPIO 87 — Nura kernel 0171–0173 +
pmaports 0088）。我们的内核没有这组补丁。要根治需移植内核补丁（工作量大）。
在此之前：modem 连接状态下避免长时间休眠；睡了就得重启。

## 2. 81voltd（IMS）和 CTNET 抢唯一 PDN —— 需要 MM/QMAP 多路复用修复

**现象**：开机注册完成后 81voltd 建 IMS bearer，与 CTNET 反复互踢，16 秒内 10 次
`modem-no-carrier` 抖动（boot 0 的 12:28 段）。

**证据**：
- NM：`device (qrtr3): state change: activated -> failed (reason 'modem-no-carrier')` 连续 10 次
- MM：`[bearer2] couldn't start IPv4 network: QMI protocol error (14): 'CallFailed'`
  `verbose call end reason (2,208): [internal] pdn-ipv4-call-disallowed`，同一条 bearer 只拿到 IPv6
- 81voltd：`Bearer removed remotely` ×6、`Failed to connect: ... operation cancelled, trying again`
- 实测：`systemctl stop 81voltd` 后 `nmcli con up CTNET` → 成功（qmapmux0.1 10.20.17.227/29）

**当前状态**：81voltd 已停 → 移动数据可用，VoLTE/IMS 不可用。

**2026-12-17 晚排查更新（MM 侧没事可做）**：
- 已装的 MM 1.24.2（mhi-net 构建）**已含** Nura 的 0004（mhi_net 默认 QMAP 复用）、
  0005（Simple.Disconnect 只断自己连的 bearer）、0006（不请求 WDS event reports）——
  二进制字符串核对：`mm-simple-connected`、`all bearers of the simple interface`、
  `Multiplexing required but not supported` 都在。
- 复用确实在生效：CTNET bearer `multiplexed: yes`、`interface: qmapmux0.0`（mux id 1）；
  之前也见过 IMS bearer 占 `qmapmux0.1`（mux id 2）。
- IMS 留不住的真正原因是**RAT 切换**：`[bearer39/42] verbose call end reason (3,1014):
  [cm] ue-rat-change`（modem `access tech: lte, 5gnr`），随后 `packet service state
  detached -> attached`、81voltd `Bearer removed remotely` 并重试——不是 MM 把 IMS 断掉。
- `mmcli -m 0 --set-allowed-modes=4g` 被拒（supported Modes 里没有 `4g` 单模），
  但 `--set-allowed-modes='2g|4g' --set-preferred-mode=4g` 接受 → `access tech: lte`，
  `ue-rat-change` 停止（2 分钟不增）、81voltd 不再报 `Bearer removed remotely`。
  qmicli 的 `--nas-set-system-selection-preference=lte,automatic` 也验证过同样效果。
- 信号证据（20:07，LTE-only 前）：`serving system` 只有 lte（NR 未挂上）、NR5G
  RSRP/SNR = n/a；LTE RSRP -86 dBm、RSRQ -15 dB、**SNR -5.4 dB**（干扰重）、
  RSSI -49 dBm。
- **5G 抓拍（20:28，临时放开 5G：allowed 2g,3g,4g,5g preferred 5g）**：modem 进
  `access tech: 5gnr`（纯 NR，SA），24 次采样 RSRP -77~-80 dBm、SNR 21.5 dB、
  `ue-rat-change` **0**（5 分钟）→ **5G 信号本身很好、SA 很稳**。
- **但开机默认（同样 modes，20:38 重启）不稳**：`access tech lte, 5gnr`（NSA），
  serving system 大多数采样是 lte、偶尔 `5gnr`（20:43、20:45）；4 分钟内
  ue-rat-change 2→4；5G RSRP -81~-82 dBm、SNR 5~8 dB，LTE SNR 0.4~8 dB。
  → 不是信号问题，是**开机默认走 NSA**（网络反复加删 NR 辅载波 / NSA↔SA 切换）。
  按用户决定**维持 LTE-only**（服务重新 enable，20:41 生效）。
- **MM 不持久化 mode**：重启后回到 `allowed: 2g,3g,4g,5g; preferred: 5g`（20:18 实测）。
  因此加了 **`modem-lte-only.service`**（脚本 `files/usr/local/bin/modem-lte-only`，
  开机等 modem 进入 enabled 后设置 `2g|4g` preferred `4g`，stage 61 enable）。
  用户决定保持 LTE-only（2026-12-17 晚）。
- 但**即使 LTE-only、重启过 81voltd，IMS bearer 也没建起来**（bearer 只有 ctnet），
  VoLTE 仍不可用 → 5G 抖动不是 IMS 建不起来的唯一原因，还需另查 IMS 建链。
- 另：19:35 / 19:51 两次 logind suspend：MM 在 `about to suspend` 时把 QRTR modem
  移除了，s2idle 却立即 entry+exit（19:51 那次是 `battery is charging, not suspending`
  → suspend 被拒），modem 没再回来（`mhi-pci-generic ... failed to resume device: -5`）
  → `No modems were found`，需重启（与问题 1 相关）。
- **2026-12-17 晚 r8 实测**：LTE-only、CTNET 未连时 **IMS bearer 能建立** ——
  `Bearer/0` multiplexed `qmapmux0.0` apn IMS（connected 662 s）+ `Bearer/1`
  `default-attach` IMS；81voltd 无报错，`ue-rat-change` 0。
  执行 `nmcli con up CTNET` → NM 的 Simple.Connect 把既有 simple IMS bearer 拆掉
  （MM `connected -> disconnecting`、81voltd `Bearer removed remotely`），CTNET 起来
  （`qmapmux0.1` 10.3.143.108/29）；约 16 s 后新的 IMS bearer `Bearer/3`
  （`qmapmux0.0`、profile id 2、IPv6-only）被创建 → MM `connected -> disconnecting`
  → CTNET 失败（`modem-no-carrier`、`pdn-ipv4-call-disallowed`），随后 IMS 拿到 IPv6。
  → **冲突仍在**：NM 的 Simple.Connect 与 81voltd 的 IMS bearer 创建互相打断
  （MM 的 Simple.Connect 会替换/断开 simple bearer），0005 补丁只保护了
  Simple.Disconnect。下一步：确认 81voltd 建 bearer 走的 API（Simple.Connect 还是
  CreateBearer+Bearer.Connect）以及 MM 的 simple-connect 语义；必要时让 81voltd 改用
  CreateBearer+Connect。

## 3. ~~开机后锁屏指纹光圈不显示（用 PIN 解锁一次后才出现）~~ ✅ 2026-12-17 晚已解决

**现象**（用户 2026-12-17 报告）：开机后锁屏界面指纹解锁看不到光圈
（goodix-fp-overlay）；用 PIN 解锁后再锁屏，光圈就正常了。晚些时候复现时更乱：
有时无光圈、解锁后桌面反而看到光圈、锁屏黑屏时只有光圈、偶尔自己解锁（"毫无规律"）。

**根因**：r7 里装的 `kscreenlocker_greet` 是 **Debian 原版**（md5 `1b8a3e2d…`），
greeter 在 layer-shell **Overlay** 层，与 `goodix-fp-overlay` 同层且后建，把光圈盖住。
锁屏 UI 没渲染出来（黑屏）时反而能看到；解锁后没有 greeter 遮挡，桌面能看到。
`fe64893` 的补丁（greeter 降到 **Top**，md5 `e3ba6587…`）在 r7 构建时丢了：
`/srv/build/debs` 里没有那份 deb（现在也没有，只有 apt 缓存里的原版 6.3.5-1）。
overlay 本身一直正常：日志有 `lockscreen overlay: allowed`、`finger-needed=1`、
`finger-present=1`。

**修复**：
- 设备上装 `debs/libkscreenlocker6_6.3.5-1_arm64.deb` 后，锁屏光圈立刻可见（用户确认）；
- 仓库：`debs/libkscreenlocker6_6.3.5-1_arm64.deb`（149 KB）+ `40-desktop.sh` 在
  `$DEBS` 没有时从仓库兜底并校验 md5 + `62-verify.sh` 断言，以后重建不会再丢；
- 临时加了 `~/.config/environment.d/90-goodix-debug.conf`（`GOODIX_FP_OVERLAY_DEBUG=1`）
  用于排障，验证完可删。

## 4. `need-auth → no-secrets`（不是 bug，备忘）

NM 日志：`modem["qrtr3"]: modem-secrets: The connection was modified since activation`
→ `need-auth -> failed (reason 'no-secrets')`。根因是**在激活进行中修改了连接**
（`nmcli con mod CTNET connection.autoconnect …` 同时触发自动激活）。
keyfile 里密码正常（`gsm.password-flags: 0 (none)`，密码在 keyfile 中，不需要 agent）。
避免在激活过程中改连接即可（改完再 `nmcli con up`）。

## 已修（2026-12-17）

- **开机 modem 拿不到固件（QMI DeviceNotReady 随机故障）**：`sdx55-rfsd` 启动时
  `mount /dev/disk/by-partlabel/modem_<slot>` 只试一次，常赶在 udev 建链接之前
  （7 次开机里 4 次失败：`fsconfig() failed: ... Can't lookup blockdev`，固件
  `RRQ ... -> not found` ×19）。改为用 sysfs `PARTNAME` 找分区 + 150×0.2 s 重试，
  `by-partlabel` 兜底。提交 `5e59d35`；重启验证：`mount_fail=0`、RRQ 命中 11、
  `DeviceNotReady=0`、modem connected。
- **CTNET `autoconnect` 改回 `false`**（之前被改成了 `yes`，失败后 NM 连环重试放大抖动）。

## 2026-12-18 待办（继续）

1. **IMS/VoLTE**：根因已找到并**已修复** —— spacebar-daemon 每次 `bearerAdded` 会
   断开/删除所有其它 bearer（6.3.4 的 `modemcontroller.cpp` 循环；master 已删）。
   补丁 `patches/spacebar-6.3.4-remove-deleteBearer.patch` + 重编的 deb 在 `debs/`，
   stage 40 安装、62 校 md5；设备上**重启后**验证：daemon 自启，CTNET+IMS 共存，数据通。
   **VoLTE 通话已实测通过**（2026-12-18 19:25，mmcli 拨 10000：dialing → ringing-out →
  active，RAT 全程保持 LTE，用户确认有声音）。
2. **① suspend/resume 丢 modem（-22）**：移植 Nura 内核补丁（modem over system sleep，
   kernel 0171–0173）；同时看“充电时 suspend 被拒却丢 modem”的问题（MM 在 about to
   suspend 已移除 modem）。
3. **push**：本地 ahead 9+，等 github 网络恢复后推上去。
4. **r8 快照**：是在修时区（Asia/Shanghai）与 spacebar 修复**之前**打的；下次 r9 重建会带上
   （或之后重打一次）。
5. 可选：清理 `/new-root-forky`（7.8G）与 Phosh 树；r7 树已删（sda23 现在 31G 用 / 178G 可用）。

## 2026-12-17 深夜 · IMS/VoLTE 根因：spacebar-daemon 删 bearer

在 r8 上开 ModemManager `--log-level=DEBUG` + `dbus-monitor` 复现：

| 时间 | 事件 |
|---|---|
| NM `Simple.Connect`（CTNET） | `:1.11` = NetworkManager → 建 `Bearer/2` |
| 81voltd `CreateBearer` + `Bearer.Connect` | `:1.9` = 81voltd → 建 `Bearer/3`（IMS，`qmapmux0.0`） |
| **spacebar-daemon `DeleteBearer` ×2** | `:1.103` = `/usr/lib/aarch64-linux-gnu/libexec/spacebar-daemon`（PID 1904）|
| 结果 | MM `connected -> disconnecting`，`Bearer/2` 被删、connection #1 finished；NM `activated -> failed (modem-no-carrier)`；81voltd `Bearer removed remotely` |

- 81voltd 只用 `mm_modem_create_bearer` + `mm_bearer_connect`（**CreateBearer**，不是 Simple），
  它自己没有 DeleteBind。
- 0005 补丁（`all bearers of the simple interface`）工作正常，只断 simple bearer。
- **kill spacebar-daemon 后复测**：`nmcli con up CTNET` → CTNET（`Bearer/4`，`qmapmux0.1`）
  与 IMS（`Bearer/3`，`qmapmux0.0`）**同时 connected**，NM `CTNET:qrtr3:activated`，
  MM connected；spacebar-daemon 未重生（autostart 只在登录时启动）。
- spacebar-daemon 二进制含 `ModemManager::Modem::deleteBearer` / `listBearers` /
  `findBearer` / `isMmsPortImmutable` → 它的 **MMS bearer 管理**在删除 bearer。
  包：`spacebar 1:6.3.4-1`；autostart：`/etc/xdg/autostart/org.kde.spacebar.daemon.desktop`。
- 结论：IMS/VoLTE 的阻碍不是 5G、不是 MM/81voltd 互斥，而是 **spacebar-daemon 的
  MMS bearer 删除**。下一步：查它的 deleteBearer 调用点 / 关 MMS 或打补丁。
- 现场：spacebar-daemon 已被 kill（当前 CTNET + IMS 都在）；MM debug drop-in 已移除。

## 2026-12-18 · 修复与验证

- 源码级确认：spacebar 6.3.4 的 `lib/telephonySupport/modemcontroller.cpp` 在
  `Modem::bearerAdded` 里对**所有其它 bearer** `disconnect()` + `deleteBearer()`；
  upstream master 已把这段循环删掉。补丁即删掉该循环（保留 `listBearers()` 供
  lambda 捕获，与 master 一致）。
- 在 r8 上重新编译：`apt-get build-dep spacebar` → `apt-get source spacebar` →
  patch → `dpkg-buildpackage -b -uc -us` → `spacebar_6.3.4-1_arm64.deb`
  （daemon md5 `19648c6322dc79e19062147bc8b3b551`）。
- 安装 + 重启 daemon → `nmcli con up CTNET` 成功，**CTNET（`qmapmux0.1`）+ IMS
  （`qmapmux0.0`）+ default-attach IMS 同时 connected**，NM `CTNET:qrtr3:activated`，
  cellular 数据通（`SO_BINDTODEVICE=qmapmux0.1` → HTTP 200）。
- **真实重启后**（2026-12-18 12:43）：打补丁的 daemon 随用户登录自启（PID 1788，
  md5 19648c63…），`nmcli con up CTNET` 后 CTNET+IMS 仍共存，数据通。
  → IMS 部分已解决；**VoLTE 通话已验证**（2026-12-18 19:25 拨 10000：dialing → ringing-out
→ active，RAT 保持 LTE，用户确认有声音；`callaudiod` 虽打印 `card has no voice profile and
no usable sink`，实际音频正常）。
- 仓库：`debs/spacebar_6.3.4-1_arm64.deb`、`debs/spacebar-6.3.4-remove-deleteBearer.patch`、
  `patches/README.md` 新增一节、stage 40 安装、stage 62 校验 daemon md5。
- 注意：r8 快照（D:）是在时区修复与 spacebar 修复**之前**打的 → 下次 r9 重建会带上。

## 2026-12-18 晚 · modem 再次丢失 → 拨号失败（① 复现）

用户 19:14 拨 10000 失败。不是 IMS/拨号栈问题：**ModemManager 里没有 modem**。

- 13:26:01 kernel `mhi mhi0: Allowing M3 transition` → M3；
- 13:26:49 MM：`port qrtr3 timed out 2 consecutive times`、`bearer0 reloading stats failed: QMI Transaction timed out`；
- 13:26:51 kernel：`mhi mhi0: Did not enter M0 state, MHI state: M3, PM state: M3->M0`；
  `mhi-pci-generic 0002:01:00.0: failed to resume device: -5`
  → `device recovery started` → PCIe secondary bus reset →
  `pcieport 0002:00:00.0: broken device, retraining non-functional downstream link at 2.5GT/s`
  → `retraining failed` → `mhi-pci-generic: reset failed` / `Recovery failed: -25`；
- 81voltd：`QRTR modem removed`；`mmcli -L` → `No modems were found`；
- 19:14:47 modem-daemon：`Starting a call "10000" via .../Modem/0` →
  `deviceUni not found: "/org/freedesktop/ModemManager1/Modem/0"`（拨号失败的直接原因）。
- 现场处理：`/sys/bus/pci/devices/0002:01:00.0/remove` + `/sys/bus/pci/rescan`、
  根端口 `0002:00:00.0/reset` 都试过 —— 设备没有重新枚举（链路训练失败）→ **需要重启（冷启动）**。
- 日志里没有 suspend/PM 事件（13:30–19:00 仍有 2875 条日志，系统未挂起）→ 是 MHI 自身的
  M3→M0 恢复失败，正是 ①“modem over system sleep / MHI 低功耗”的内核问题（Nura 内核补丁
  0171–0173），与 morning suspend 那几例同源。
- 拨号栈本身没问题（modem-daemon 正常发起了 `Call`）；VoLTE 实测被这个 modem 丢失打断。

## 2026-12-18 19:25 · VoLTE 通话实测通过（信令 + 音频）

重启（19:21:17）后 modem 回来（PCIe 重新枚举），CTNET + IMS 共存再次确认。
用 mmcli 发起 10000 测试呼叫：

- `mmcli -m 0 --voice-status` → `emergency only: no`；
- `mmcli -m 0 --voice-create-call='number=10000'` → `Call/0`；
- MM：`unknown -> dialing -> ringing-out`（19:25:32）→ **`active`（19:25:35）**；
- 通话期间 `access tech` **全程 lte**（无 2G/3G 回落），IMS bearer（`qmapmux0.0`）保持；
  CTNET（`qmapmux0.1`）在挂断后仍在；
- `mmcli --voice-hangup-all` → `operation successful`，`No calls were found`；
- **用户确认通话有声音** —— 音频正常（`callaudiod` 同时打印 `card has no voice profile
  and no usable sink`，但不影响实际音频；该提示待查，不影响 VoLTE）。

→ **VoLTE 通话（信令 + 音频）已验证通过**。IMS/VoLTE 问题闭环。

## 2026-12-18 晚 · 通话音频：听筒/外放切换与开关键

用户反馈：通话只有外放、拨号器外放开关无效、音量键不能调通话音量。

根因：

- `sdx55-callaudiod`（我们写的 `org.mobian_project.CallAudio` 替身，切 Top/Bottom
  Speaker）已装在 `/usr/local/bin`，但**从没被启动**；
- D-Bus 激活文件 `/usr/share/dbus-1/services/org.mobian_project.CallAudio.service`
  指向官方 `/usr/bin/callaudiod`，官方版找不到 UCM voice 配置
  （`Card 'alsa_card.platform-sound' lacks speaker and/or earpiece port`、
  `No suitable card found`）→ 什么都不做；拨号器的外放开关（`EnableSpeaker`）无反应。
- 通话音频走 hostless CS-Voice PCM（`sdx55-callaudio` 持有），不走 PipeWire →
  音量键（调 PipeWire 默认 sink）控制不了它。

修复：

- 激活文件 Exec 改为 `/usr/local/bin/sdx55-callaudiod`；已加入 repo
  `files/usr/share/dbus-1/services/org.mobian_project.CallAudio.service`；
- 停掉官方 callaudiod，`busctl --user call … SelectMode 1` 触发激活 →
  替身（python3 /usr/local/bin/sdx55-callaudiod）拿到名称；
- 验证：`SelectMode(1)` → Bottom Speaker Switch off / Top Speaker Volume 100（听筒）；
  `EnableSpeaker(true)` → Bottom on / Top 182（外放）；`EnableSpeaker(false)` → 回听筒；
  拨打 10000 通话中 mixer 为听筒、`VoiceMixer` on、voice path on/off 正常。
- **音量键仍不控制通话音量**（hostless PCM 不在 PipeWire 里）——待办。

### 2026-12-18 晚（续）· 外放键 + 音量键

- 用户反馈：默认听筒已生效，但**外放键无效**；顺便加**音量键**。
- **外放键**：plasma-dialer 6.3.5 的 `CallPage.qml` 未更新 `toggledOn`
  （`const speakerMode = !toggledOn` 每次发同一个值；trixie 缺上游 commit
  `979e4eda`）。重新编译 patched plasma-dialer：`debs/plasma-dialer_6.3.5-1_arm64.deb`、
  `patches/plasma-dialer-6.3.5-callpage-speaker-mute-toggle.patch`，stage 40 安装、
  stage 62 校 md5（`5d3d691e6b955c0d120187642ba0af49`）。已装到设备并重启拨号器，
  待用户复测。
- **音量键**：通话音频是 hostless CS-Voice PCM，不在 PipeWire。`sdx55-callaudiod` 现在
  在通话时每 0.5 s 跑一次 `wpctl get-volume @DEFAULT_AUDIO_SINK@`，按
  `base × 4 × volume` 写 `Top Speaker Volume`（0.25→100、0.5→200、0.1→40 已验证）。
  音量键改的是默认 sink 音量 → 通话增益跟着变。

### 2026-12-18 20:03 · 外放键的真正原因：daemon 缓存吞掉了点击

- 只改 `CallPage.qml` 的 toggledOn 还不够：`DialerUtils::setSpeakerMode` 只在值
  **变化**时发信号，而 daemon 缓存 `m_speakerMode`。一旦它停在 true（我们的 D-Bus
  测试设过，或上一通电话最后是外放），新 CallPage 的 toggledOn 从 false 开始，
  点“外放”发 true → daemon 认为没变 → 不发 `EnableSpeaker` → 声音留在听筒。
  这就是“外放键无效”的原因。
- 已确认硬件路由本身没问题：把 `SpeakerState` 设为 1 后用户在通话里听到**外放**。
- 修复：
  - `kde-telephony-daemon` 的 `DialerUtils::setSpeakerMode` 改为**总是**发信号
    （`patches/plasma-dialer-6.3.5-daemon-always-emit-speaker.patch`；daemon md5
    `87210c155362b929e164ad33114b9584`，stage 62 校）；
  - `sdx55-callaudiod` 每次 `SelectMode` 重置 SpeakerState/MicState；
  - 复位 daemon（false）与替身状态。
- 待用户复测：拨 10000 → 默认听筒 → 点外放 → 应到外放；再点回听筒。

### 2026-12-18 20:12 · 外放键第二次点击无效：QML 信号没有参数

- dbus-monitor（user bus）抓用户点击：每次点击都发了 `setSpeakerMode`（4 次，值全是
  **true**）→ daemon 每次都发 `EnableSpeaker(true)`。链路正常，但值永远是 true。
- 原因：`CallPage.qml` 的 `Connections` 用
  `function onSpeakerModeChanged(enabled) { speakerButton.toggledOn = enabled }`，
  但 QML 层的 `speakerModeChanged()` / `muteChanged()` 信号**没有参数**
  （`declarative-dialer-utils.h` 的 "moc limitation for NOTIFY"）→ `enabled` 是
  undefined → `toggledOn` 变 undefined → 下次 `!undefined` 又是 true。mute 同理。
- 修复：`Connections` 改为读属性 ——
  `speakerButton.toggledOn = DialerUtils.speakerMode`、
  `muteButton.toggledOn = DialerUtils.mute`；重编 plasma-dialer（新 md5
  `c7555d4c726297f1f7e52b48897a5149`，stage 40/62 已更新）、已安装、待用户复测。

### 2026-12-18 20:20 · 读属性也不行：`DialerUtils.speakerMode` 在 QML 里是 undefined

- 复测日志：`qrc:/call/CallPage.qml:57: Error: Cannot assign [undefined] to bool`
  —— `DialerUtils.speakerMode` / `.mute` 的 Q_PROPERTY READ 在插件里也读不到
  （undefined）；4 次点击仍全发 `setSpeakerMode(true)`。
- 修复：把 `Connections` 的两个处理器改成空操作（不再碰 `toggledOn`），
  `toggledOn` 只由 onClicked 自己翻转（`toggledOn = !toggledOn; const speakerMode =
  toggledOn`）。新 dialer md5 `6bfb661d700702f0598bb970a9b07be7`，stage 40/62 更新、
  已安装；拨号器被重启后待用户复测。

### 2026-12-18 20:26 · 真正的元凶：拨号器的 QML 磁盘缓存

- 三次重编后 QML 修复都没生效：`~/.cache/KDE/dialer/qmlcache`（Dec 17 23:21）里的
  `CallPage.qmlc` 一直有效，拨号器跑的是**原始** CallPage.qml。日志
  `qrc:/call/CallPage.qml:57: Error: Cannot assign [undefined] to bool` 的行号 57
  正对应上一版（读属性版）的 `muteButton.toggledOn = DialerUtils.mute` —— 说明
  加载的是缓存里的旧 qmlc。
- 修复：`rm -rf ~/.cache/KDE/dialer/qmlcache` + 重启拨号器（重建 68 个 qmlc，20:26）。
- 验证（dbus-monitor）：Speaker 点击 `setSpeakerMode(true) → false → true → false`；
  `EnableSpeaker` 同；`setMute` 也 true/false 切换；**UI 上按钮出现高亮切换**
  （toggledOn 真的在变）。用户确认外放↔听筒双向切换、静音键有效。
- 结论：前三次“QML 修复无效”是缓存所致；代码修复本身正确（最终的 Connections
  no-op + onClicked 翻转）。**部署新版拨号器到已有设备后必须清 qmlcache**；
  全新镜像没有缓存。

### 2026-12-18 23:20 · 内核：suspend 完整保持（WoW + modem WAKE#），modem 不再掉线

- 内核源码 tag `sm8250-7.2.0_git20261010` + Nura 232 个 kernel-patches，`make -j12 Image dtbs`
  10m11s、`make -j12 modules`（614 个，strip 后 18M）；新 boot 镜像写 boot_a。
- 运行中的旧内核（#114）没有 0172（新 `mhi_pci_generic` 才带 `device_set_wakeup_enable`），
  重建后 SDX55 `power/wakeup=enabled`、GPIO87 `pcie-wake` 已注册。
- 仍 ~2s 醒：0173 的 WAKE# IRQ handler 无条件 `pm_wakeup_event(dev, 2000)`，而 QCA6390
  链路 down/up 也会拉 WAKE# → 加 `pcie->wake_armed` 守卫
  （`patches/kernel-pcie-qcom-wake-armed.patch`）。
- 仍 ~2s 醒：`ath11k` 的 pm_policy 只从 DMI 白名单（Lenovo 笔记本）选，本机 ARM 无 DMI →
  `of_machine_is_compatible("oneplus,instantnoodlep")` 选 `ATH11K_PM_WOW`
  （`patches/kernel-ath11k-wow-oneplus.patch`）。
- 仍 ~2s 醒：`ath11k_core_suspend_wow()` 末尾仍调 `ath11k_hif_suspend()`（MHI 进 M3），
  Nura 0237 只跳过了 `ath11k_wow_op_suspend` 里的那次 → 同步跳过。
- 结果：suspend 20 秒（RTC alarm 唤醒），wakeup_sources 只有 RTC；WiFi/modem 均不触发
  wake；modem 保持 connected，WiFi 已连、`wake-on-wlan=0x8`。
- 必须删掉旧的 `modem-wakeup-off.service` + `/usr/local/sbin/modem-wakeup-off.sh`：
  它在每次 suspend 前把 SDX55/MHI 的 wakeup 改回 disabled（把 0172 抵消掉），
  导致 modem 在 22:53 那次 suspend 后从 ModemManager 消失（81voltd: QRTR modem removed）。
  仓库的 files/ 与 stage 30/61/62 引用已删除。
- 踩坑：非交互 `nmcli con up OnePlusrt` 会因 `no-secrets: No agents were available` 失败
  → WiFi 断开（21:09 那次）。需要的话用 `nmcli dev reapply wlp1s0` 或确保有 agent。
- 待验：WoW 的来电/通知唤醒（modem WAKE# / WiFi magic packet）、长时间睡眠（10 分钟）、
  手机在电池下自动 suspend 的行为。
### 2026-12-18 23:55 · 移动数据开关没反应 / 关掉 WiFi 后数据起不来

**现象**（用户报告）：关掉 WiFi → 状态栏“移动数据”开关点了没反应；进设置手动打开数据仍不能联网；重启依旧。

**根因**：`CTNET` 连接在 keyfile 里是 `autoconnect=false`（见上面第 4 条与
BUILD-TRIXIE 的 r4/r5 记录，为了避开 modem 未就绪时的无限重试弹窗）。而 Plasma
Mobile 的移动数据开关 / 设置的蜂窝页只做两件事（`libppc-mmqmlplugin.so` 里
`NetworkManager::setWwanEnabled` 与 `Device::setAutoconnect`，日志里的
`op="device-autoconnect"`）：把 WWAN radio / 设备 Autoconnect 打开。profile 自己
不自动连接，所以点开关和“手动打开数据”都不会激活 CTNET，只有
`nmcli con up CTNET` 能起来。`mmcli` 里看到的 connected 是 IMS bearer（apn IMS，
IPv6-only），不是数据。

**修复**：`nmcli con mod CTNET connection.autoconnect true`（保留默认重试，删掉
`autoconnect-retries` 行；不要设 0，避免 r4 的弹窗风暴）。
`build/60-policy.sh` 现在写 `autoconnect=true`，`build/62-verify.sh` 断言它。

**验证**（重启后）：`CTNET` 自动激活（23:53:20），`qmapmux0.1` 拿到 IPv4
`10.5.218.8/28` + IPv6，默认路由 `10.5.218.9`，`SO_BINDTODEVICE=qmapmux0.1` 的
TCP 到 `223.5.5.5:53` 成功；`81voltd`/IMS bearer 同时在线。

**附带观察**：23:50 在 81voltd/IMS bearer 已连接时手动 `nmcli con up CTNET`，第一次
只拿到 IPv6（bearer2 ipv4v6 attempt `operation cancelled`，随后 ipv4/ipv6 bearer，
ipv4 未成功）；23:51 停 81voltd 后重连拿到 IPv4+IPv6；23:53 重启后 81voltd 与
CTNET 同时起来也拿到了 IPv4。说明第 2 条的 IMS/CTNET 竞争**仍偶发**（race），
只是在 autoconnect 开启后重启这次是好的；还需继续观察。
### 2026-12-19 00:02 · 移动数据开关“关→开”后连不上：plasma-mobile 的 no-secrets race

**现象**：`autoconnect=true` 后重启能自动连；但点状态栏“移动数据”关掉、再点开，数据起不来
（`qrtr3: disconnected`，`mmcli` 只有 IMS bearer）。

**根因（已定位到源码）**：plasma-mobile 6.3.x 的
`components/mmplugin/signalindicator.cpp` `SignalIndicator::setMobileDataEnabled(true)`：

```cpp
m_nmModem->setAutoconnect(true);
...
latestCon->settings()->setAutoconnect(true);
latestCon->update(latestCon->settings()->toMap());   // 没有 waitForFinished()
NetworkManager::activateConnection(latestCon->path(), m_nmModem->uni(), "");
```

`update()` 与 `activateConnection()` 并发。NM 激活开始后才收到连接更新，报
`modem["qrtr3"]: modem-secrets: The connection was modified since activation`
→ `need-auth -> failed (reason 'no-secrets')`（即第 4 条的 race，这次是开关触发的）。
NM 日志里对应 `op="connection-update" args="connection.autoconnect,connection.timestamp"`
紧跟 `op="connection-activate"`。

**当前规避（已验证）**：`mobile-data-recover.service` +
`/usr/local/sbin/mobile-data-recover`。每 5 s 检查一次：仅当
`CTNET.autoconnect=yes`、`qrtr3` 设备 Autoconnect=yes、设备处于 disconnected/failed、
modem 在 registered/connected/enabled/searching 时，执行 `nmcli con up CTNET`
（20 s 退避）。开关“关”→ autoconnect=false → 不动作。
- 实测：`nmcli con down CTNET`（autoconnect 仍 yes）→ 6 s 内恢复 connected、`qmapmux0.1
  10.5.218.8/28`；`con mod autoconnect false` 后 12 s 不重连；改回 true 后 8 s 内连上。
- 踩坑：`mmcli` 输出带 ANSI 颜色（`\x1b[32mconnected\x1b[0m`），脚本用子串匹配状态。
- 仓库已加文件、stage 61 enable、stage 62 ExecStart 闭包检查。

**彻底修复（待做）**：给 plasma-mobile 打补丁，让 `update()` 完成后再
`activateConnection()`（或固定 `autoconnect` 为真时跳过 update），重建该包；上游
[DMR 226](https://invent.kde.org/plasma/plasma-mobile/-/merge_requests/226) 起的这段代码
从 2022 年就是这个写法。
### 2026-12-19 08:18 · 休眠唤醒后 WiFi+modem 同时失效：MHI 从 M2 恢复失败（已打补丁，待复现验证）

**日志**（boot -1：00:08:16 → 07:50:20；07:50 用户重启）：三次 s2idle —— 00:15:01→00:15:31（30 s，logind 自动挂起）、
01:15:46→07:17:18（6 h，电源键）、07:23:48→07:41:35（18 min）。**00:15:31 第一次唤醒就已出错**：

- WiFi：`mhi mhi1: Entered with PM state: M2, MHI state: M2` → `Error setting to PM state: M3->M0 from: M2`
  → `ath11k_pci: failed to resume mhi: -5` → `failed to resume core: -5`；之后 `wmi command 16387 timeout`
  / `failed to enable PMF QOS: (-11)` 每 ~3 s 到重启；`wpa_supplicant: Could not set interface wlp1s0 flags (UP):
  Resource temporarily unavailable` → `NetworkManager: Couldn't initialize supplicant interface`.
- modem：`mhi-pci-generic 0002:01:00.0: Unable to change power state from D3cold to D0, device inaccessible`
  → `failed to resume device: -22` → `device recovery started`（之后没恢复，MM 里 modem 消失）;
  `qcom_mhi_qrtr mhi0_IPCR ... -22`; `mhi mhi0: ... Resuming from non M3 state (SYS ERROR)`。
- mac80211 WARNING `Hardware became unavailable upon resume`（ieee80211_reconfig / drv_stop）；
  systemd-journald watchdog ABRT（journal 文件损坏重命名）。

**原因（WiFi）**：WoW suspend 跳过 `ath11k_hif_suspend()` → MHI 不进 M3 → 空闲时 `mhi_pm_m1_transition()`
把它设成 `MHI_PM_M2`；`__mhi_pm_resume()` 只允许 `M3 → M3_EXIT → M0`，从 M2 进不了 M3_EXIT → -EIO。

**检查组**：
- `/usr/lib/systemd/system-sleep/00-wakeup-probe`（临时）在 pre-suspend 记录：modem
  `0002:01:00.0 wakeup=enabled d3cold_allowed=1`、wifi `0000:01:00.0 wakeup=enabled`、
  pcie@1c00000/1c10000 的 L2 transition count = 0 → **wakeup 设置没有被关**，D3cold 不是 wakeup 被禁造成的。
- `lspci`: 两个端点 PME(D0+,D3hot+,D3cold+)；pci_host_common_d3cold_possible 走 pme_capable=1 →
  skip_pwrctrl_off=1（不断电）但 dw_pcie_stop_link+deinit（pci->suspended=true）→ 醒来 `1c00000 link up`
  后端点仍报 D3cold 不可达（modem 侧原因未明，和 WiFi 的 M2 问题是两个独立故障）。

**修复**：`patches/kernel-mhi-resume-m2.patch` —— `__mhi_pm_resume()` 对 `MHI_PM_M2` / `MHI_PM_M0`
改走 `mhi_pm_m0_transition()`（状态机允许 M2→M0）而不是 M3_EXIT。重建 `mhi.ko`（md5
`ce4949150fd7b63cc5b467ae682603ea`），部署 `/lib/modules/7.2.0/kernel/drivers/bus/mhi/host/mhi.ko.zst`，
重启后 WiFi/CTNET 正常（08:15）。

**仍在复现中**：重启后测试的几次系统挂起都只睡了 1–5 s 就醒（08:07:06→08:07:11、08:09:30→08:09:31、
08:15:52→08:15:57），醒来正常（无 mhi 错误），日志里也**没有** `Resuming from ...`（补丁分支没被走到）。
数据连着时 modem 每 10 s M3↔M0 活动、系统很快被唤醒。需要一次 ≥30 s 的睡眠才能验证 M2 路径。
临时文件：`/usr/lib/systemd/system-sleep/00-wakeup-probe`、`/var/log/wakeup-probe.log`（验证后删）。