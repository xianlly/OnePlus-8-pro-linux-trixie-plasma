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

**方案**：做 ModemManager 的 QMAP 多路复用修复（Nura 用 ModemManager 补丁让 IMS +
数据共存；之前排查过 trixie 的 MM 1.24.2 上 QMAP 复用没生效——每条 bearer 拿到不同
mux id 但第二条 Start Network 被拒）。修好之前二选一：
`systemctl start 81voltd`（VoLTE，但抢通道）或停掉（数据可用，无 VoLTE）。

## 3. 开机后锁屏指纹光圈不显示（用 PIN 解锁一次后才出现）

**现象**（用户 2026-12-17 报告）：开机后第一次锁屏界面，指纹解锁看不到光圈
（goodix-fp-overlay）；用 PIN 解锁后再锁屏，光圈就正常了。

**初步线索**（boot 12:59）：
- overlay 于 12:59:30 启动（`app-goodix\x2dfp\x2doverlay@autostart.service` Started）
- `kscreenlocker_greet` 在 ~13:00:06 才出现（PAM 日志）
- 即：overlay 比 greeter 先起。解锁一次后 greeter 重启，光圈就出现 →
  疑似 overlay 与 greeter 的启动顺序 / 重建时的握手问题。
- overlay 现在进程在（pid 1976），autostart 文件 `/etc/xdg/autostart/goodix-fp-overlay.desktop`。

**下一步**：看 `goodix-fp-overlay` 是怎么等 greeter 的（`kde-lockscreen-overlay-v1`），
是否需要在 greeter 起来之后重启/重连；加 drop-in 的 `Restart=always` / 让 overlay
等 DBus 信号再建 surface。做完要重启验证。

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
