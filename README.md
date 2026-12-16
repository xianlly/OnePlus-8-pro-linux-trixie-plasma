# OnePlus 8 Pro — Debian trixie + Plasma Mobile (and the forky + Phosh port)

**English** · [中文](#中文说明)

A reproducible Debian build for the **OnePlus 8 Pro** (`instantnoodlep`, IN2020 / IN2023,
Snapdragon 865 / SM8250), running the mainline postmarketOS kernel.

**Current: Debian 13 (trixie) + Plasma Mobile 6.3.6** — built from scratch by the
`build/10-bootstrap.sh` … `build/62-verify.sh` pipeline (`build/`, `files/`, `patches/`)
and verified on the real device 2026-12-16: **all 15 acceptance items pass**, trixie
is the default boot (`boot_a`). See
[`docs/PLASMA-ACCEPTANCE.md`](docs/PLASMA-ACCEPTANCE.md),
[`docs/BUILD-TRIXIE-2026-12-14.md`](docs/BUILD-TRIXIE-2026-12-14.md) and the plan/timeline
[`docs/PLAN-2026-12-14.md`](docs/PLAN-2026-12-14.md).

**Earlier: Debian forky/sid + Phosh** — the original port. Its sensor, fingerprint,
sleep and telephony fixes are the base the trixie build reuses, and the `apply/`
scripts and the `docs/STATUS.md` table below still describe that system. This
repository is the **configuration and fix layer**, not a from-scratch kernel port
(see [Credits](#credits)).

> The tables below describe the **forky + Phosh** system (verified on a real IN2020,
> December 2026) unless marked otherwise.

---

## Status

| Area | State | Notes |
|---|---|---|
| Boot, display, touch, GPU | ✅ | msm/dpu + freedreno GLES, Phosh via `greetd` |
| Wi-Fi | ✅ | `wlp1s0`, NetworkManager |
| Bluetooth | ✅ | `hci0`, QCA, stable MAC via `bootmac-bluetooth.service` |
| Audio | ✅ | PipeWire + WirePlumber, ALSA UCM from the support package |
| **Accelerometer** | ✅ | `lsm6dso` via SSC |
| **Ambient light** | ✅ | live lux readings |
| **Proximity** | ✅ | `near` toggles |
| **Compass** | ✅ | live heading |
| **Fingerprint** | ✅ | Goodix optical under-display, QSEE TEE (`gfp9608`), `fprintd` |
| **Mobile data (LTE/5G)** | ✅ | SDX55 over PCIe/MHI, `qmapmux0.0`, patched ModemManager |
| **Suspend / resume** | ✅ | `s2idle`, wakes on power key and RTC alarm |
| Volume keys | ✅ | `gpio-keys` |
| **SMS (over IMS)** | ✅ | `mmcli -s 0 --send` → `successfully sent the SMS` |
| **Calls (VoLTE)** | ✅ | `dialing → ringing-out → active → terminated`; needs `81voltd` |
| WWAN on/off in the UI | ⚠️ | no rfkill device for the modem; toggle is unreliable |
| Cameras | ⚠️ | they open, but colours are uncalibrated and autofocus never moves the lens — see [CAMERA](docs/CAMERA.md) |

Hardware detail and the raw measurements: [`docs/STATUS.md`](docs/STATUS.md).

> **Note on "all four sensors".** The upstream Nura port and the Mobian port
> before this work exposed accelerometer + proximity only, because
> `iio-sensor-proxy` 3.7 does not know the `ssc-light` / `ssc-compass` types.
> Using **3.9** plus the full OnePlus OTA sensor tree makes ambient light and
> compass work as well. See [`docs/SENSORS.md`](docs/SENSORS.md).

---

## What's in here

```
apply/        idempotent scripts that turn a Mobian qcom-wip install into this system
files/        the exact config files (units, udev rules, helpers) taken from the working device
packages/     package lists (base + extras)
patches/      package patches that must be applied (ModemManager mhi_net, …)
docs/         BUILD, STATUS, SENSORS, SLEEP, FINGERPRINT, RESTORE, CREDITS
vendor/       what you must supply yourself — no vendor blobs are redistributed
meta/         raw dumps from the verified device (package list, unit list, kernel cmdline)
```

## Two ways to get a working phone

### A. Apply the fixes to an existing Mobian port

If you already run the Mobian `qcom-wip` image for this phone:

```sh
sudo git clone https://github.com/xianlly/OnePlus-8-pro-linux-trixie-plasma /usr/local/src/oneplus8pro-trixie
cd /usr/local/src/oneplus8pro-trixie
sudo ./apply/10-install-files.sh     # units, udev rules, helper scripts
sudo ./apply/20-sensors.sh           # sensor stack (needs the artefacts below)
sudo ./apply/30-fingerprint.sh       # QSEE TEE layers for the Goodix TA
sudo ./apply/40-sleep.sh             # stop the modem from aborting s2idle
sudo ./apply/60-telephony.sh         # SMS + VoLTE calls (needs 81voltd in vendor/)
sudo ./apply/90-verify.sh            # acceptance checks
```

Each script is written to be safe to re-run.

### B. Restore the verified snapshot

The whole rootfs was captured as a tarball. Restore it with the *paired* boot
image, then grow the partition online. Full procedure, including the two traps
(the boot image must match the filesystem UUID; `fastboot flash userdata` of a
10 GB image crashes on Windows) is in [`docs/RESTORE.md`](docs/RESTORE.md).

## What you must supply

Nothing in `vendor/` is redistributable, so the scripts expect you to provide it:

- `oneplus-instantnoodlep-support` — the Mobian/Nura device-support package
  (firmware scripts, ALSA UCM, sensor configuration fetcher, fingerprint TA
  installer). This is the single most important input.
- The **OnePlus OTA sensor configuration tree** (`/usr/share/qcom/sm8250/OnePlus/instantnoodlep`,
  716 files) — installed by `oneplus-ota-fetch.service` from your own phone.
- `slpi.mbn` / `adsp.mbn` firmware and the DSP/modem blobs from your own partitions.
- 81voltd — the IMSD responder that makes SMS and VoLTE calls work; the Mobian\n  port builds it as 81voltd_1.2.0-2np1_arm64.deb (see [docs/IMS.md](docs/IMS.md)).\n- A boot image whose kernel command line matches your rootfs UUID.

See [`vendor/README.md`](vendor/README.md).

---

## The four fixes that mattered

| Fix | Symptom without it | Root cause | Doc |
|---|---|---|---|
| Sensor stack | `iio-sensor-proxy` exits: *No sensors or missing kernel drivers* | no `fastrpc` user/group and no `60-hexagonrpcd.rules`; **no `/usr/share/qcom` tree**; 3.7 does not know light/compass; the DSP builds its sensor table only at SLPI boot | [SENSORS](docs/SENSORS.md) |
| Fingerprint | Settings reports *opening Goodix TA (qsee-app-loader running?)* | the Goodix TA lives in the Qualcomm TEE: `qsee-supplicant` + `qsee-app-loader@gfp9608` were never enabled | [FINGERPRINT](docs/FINGERPRINT.md) |
| Suspend | `s2idle` exits after 2–4 s, `suspend_stats.fail` climbs | (1) the charger driver refuses to suspend while charging; (2) the SDX55 modem bounces M3↔M0 over PCIe and wakes the SoC every ~2 s | [SLEEP](docs/SLEEP.md) |
| SMS + VoLTE calls | `cs-domain-not-available`; no voice at all | nobody answers the modem's **IMS Data (QMI service 770)** requests, so it never registers IMS and a VoLTE-only network has no CS domain to fall back to. postmarketOS ships `81voltd` for exactly this; Debian does not | [IMS](docs/IMS.md) |

Everything else — kernel, GPU, audio, Wi-Fi, Bluetooth, data — comes from the
Mobian/Nura device support and needed only configuration, not fixes.

## Known limitations

- **Telephony needs `81voltd`.** SMS and VoLTE calls work *only* with the IMSD
  responder running (`apply/60-telephony.sh`). Without it the modem never
  registers IMS and SMS fails with `cs-domain-not-available`.
- **Telephony and suspend fight each other.** The sleep fix disables the modem's
  wakeup sources; that is what makes `s2idle` last (92 s in a 90 s test) instead
  of 5 s — but it also means **an incoming call cannot wake the phone**. Pick one:
  `systemctl disable --now modem-wakeup-off.service` to receive calls (worse idle
  power), or keep it enabled to sleep well. Outgoing calls and SMS work either way.
  See [`docs/IMS.md`](docs/IMS.md#the-suspend-conflict--read-this).
- **No suspend while charging.** `qcom-pm8150b-charger` prints
  `battery is charging, not suspending` and returns `EBUSY`. By design.
- **WWAN toggle.** There is no rfkill device for the modem, so
  NetworkManager/Phosh's radio switch does not control it.
- Cameras open but are not usable yet: `imx689.yaml` tuning data does not exist
  (so the soft ISP runs `uncalibrated.yaml` — no CCM, no calibrated AWB) and no
  AF algorithm drives the VCM, so the lens never moves. There is also a short
  audible click at boot from the camera modules being probed. All three are
  recorded with evidence and fix paths in [`docs/CAMERA.md`](docs/CAMERA.md).

## Credits

This port stands entirely on other people's work. With thanks:

- **[Mobian](https://mobian.org)** and the Mobian team — Debian for mobile, and
  [`mobian-recipes`](https://salsa.debian.org/Mobian-team/mobian-recipes) whose
  `qcom-wip` device configuration produces the base image. The device
  configuration, support package and package patches for this phone come from the
  **unofficial Mobian OnePlus 8 Pro port** (`mobian-oneplus8pro`).
- **[darknagel](https://github.com/darknagel)** and the
  **[Nura / postmarketOS OnePlus 8 Pro port](https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial)**
  — the kernel, the device tree, the firmware handling, the `sdx55-*` and
  `qsee-*` helpers, the sensor configuration and the fingerprint TA plumbing all
  originate there. This project would not exist without it.
- **[linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc)** — `hexagonrpcd`,
  the FastRPC daemon that lets the SSC sensor DSP talk to userspace.
- **[iio-sensor-proxy](https://gitlab.freedesktop.org/hadess/iio-sensor-proxy)**
  (Bastien Nocera) and `libssc`, for the sensor D-Bus API and the SSC transport.
- **[postmarketOS](https://postmarketos.org)** / pmaports — the `sm8250` kernel
  and the `qcom` device infrastructure.
- **Debian**, **GNOME** and **Phosh** teams for the userland.

Full, link-by-link attribution: [`docs/CREDITS.md`](docs/CREDITS.md).

## License

- `apply/`, `docs/`, and the configuration in `files/` — MIT (see `LICENSE`).
- Patches in `patches/` keep the license of the project they apply to.
- **No vendor blobs are distributed here.** Firmware, the sensor configuration
  tree, the fingerprint TA and the boot image must be extracted from your own
  device or obtained from the upstream projects above.

---

# 中文说明

**适用于一加 8 Pro（`instantnoodlep`，IN2020 / IN2023，骁龙 865 / SM8250）的
Debian trixie + Plasma Mobile（以及更早的 forky + Phosh 移植）**，使用主线
postmarketOS 内核。

**当前（2026-12-16）：Debian 13（trixie）+ Plasma Mobile 6.3.6** —— 由
`build/10-bootstrap.sh` … `build/62-verify.sh` 全自动构建，真机验证 **15 项验收全部通过**，
trixie 已是默认启动（boot_a）。详见 [`docs/PLASMA-ACCEPTANCE.md`](docs/PLASMA-ACCEPTANCE.md)、
[`docs/BUILD-TRIXIE-2026-12-14.md`](docs/BUILD-TRIXIE-2026-12-14.md) 和
[`docs/PLAN-2026-12-14.md`](docs/PLAN-2026-12-14.md)。

**更早：Debian forky/sid + Phosh** —— 最初的移植；它的传感器、指纹、休眠、语音修复是
trixie 构建复用的基础，`apply/` 脚本与 `docs/STATUS.md` 表格仍然描述这套系统。
本仓库是**配置与修复层**，内核与设备支持不是本仓库的成果（见下方致谢）。

> 下文的表格默认描述 **forky + Phosh** 系统（2026 年 12 月在真机 IN2020 上逐项实测）。

## 硬件状态

| 项目 | 状态 | 备注 |
|---|---|---|
| 启动 / 显示 / 触摸 / GPU | ✅ | msm/dpu + freedreno GLES，Phosh 经 `greetd` 启动 |
| Wi-Fi | ✅ | `wlp1s0`，NetworkManager |
| 蓝牙 | ✅ | `hci0`，QCA，`bootmac-bluetooth.service` 固定 MAC |
| 音频 | ✅ | PipeWire + WirePlumber，UCM 来自设备支持包 |
| **加速度计** | ✅ | `lsm6dso`，经 SSC |
| **环境光** | ✅ | 实时 lux 读数 |
| **距离感应** | ✅ | `near` 正常翻转 |
| **指南针** | ✅ | 实时方位角 |
| **指纹** | ✅ | Goodix 屏下光学，QSEE TEE（`gfp9608`），`fprintd` |
| **移动数据（LTE/5G）** | ✅ | SDX55 走 PCIe/MHI，`qmapmux0.0`，需打过补丁的 ModemManager |
| **休眠 / 唤醒** | ✅ | `s2idle`，电源键与 RTC 闹钟均可唤醒 |
| 音量键 | ✅ | `gpio-keys` |
| **短信（over IMS）** | ✅ | `mmcli -s 0 --send` → `successfully sent the SMS` |
| **通话（VoLTE）** | ✅ | `dialing → ringing-out → active → terminated`，需要 `81voltd` |
| UI 里的 WWAN 开关 | ⚠️ | 调制解调器没有 rfkill 设备，开关不可靠 |
| 摄像头 | ⚠️ | 能打开，但色彩未标定、对焦不动镜片 —— 见 [CAMERA](docs/CAMERA.md) |

> **关于"四个传感器"**：上游 Nura 移植与早期的 Mobian 移植只暴露加速度计和距离感应，
> 因为 `iio-sensor-proxy` **3.7 不认识 `ssc-light` / `ssc-compass` 这两个类型**。
> 换成 **3.9** 并配齐一加 OTA 传感器配置树之后，环境光与指南针才可用。
> 详细过程见 [`docs/SENSORS.md`](docs/SENSORS.md)。

## 两条使用路径

**A. 在现有 Mobian 移植上打补丁**（推荐，适合已经能启动的系统）

```sh
sudo ./apply/10-install-files.sh     # 单元、udev 规则、辅助脚本
sudo ./apply/20-sensors.sh           # 传感器栈（需要 vendor/ 里的素材）
sudo ./apply/30-fingerprint.sh       # 指纹所需的 QSEE TEE 两层
sudo ./apply/40-sleep.sh             # 阻止调制解调器打断 s2idle
sudo ./apply/60-telephony.sh         # 短信 + VoLTE 通话（需要 vendor/ 里的 81voltd）
sudo ./apply/90-verify.sh            # 验收自检
```

所有脚本都可重复执行。

**B. 直接还原已验证的快照**

完整 rootfs 已打成 tar 包，配合**配对**的启动镜像还原即可。完整步骤（含两个坑：
启动镜像必须与文件系统 UUID 匹配；Windows 下 `fastboot flash userdata` 刷 10 GB 镜像
会因 `std::bad_alloc` 崩溃）见 [`docs/RESTORE.md`](docs/RESTORE.md)。

## 你需要自备的素材

`vendor/` 下的东西都不能随仓库分发：

- `oneplus-instantnoodlep-support` —— Mobian/Nura 的设备支持包（固件脚本、ALSA UCM、
  传感器配置抓取、指纹 TA 安装器等）。**这是最关键的一项输入。**
- **一加 OTA 传感器配置树**（`/usr/share/qcom/sm8250/OnePlus/instantnoodlep`，716 个文件），
  由 `oneplus-ota-fetch.service` 从你自己的手机里取。
- `slpi.mbn` / `adsp.mbn` 等固件与 DSP/调制解调器素材，来自你自己的分区。
- 81voltd —— 让短信与 VoLTE 通话可用的 IMSD 应答者；Mobian 移植构建为
  81voltd_1.2.0-2np1_arm64.deb（见 [docs/IMS.md](docs/IMS.md)）。
- 一个内核命令行与本机 rootfs UUID 匹配的启动镜像。

## 四个关键修复

| 修复 | 不做会怎样 | 根因 | 文档 |
|---|---|---|---|
| 传感器栈 | `iio-sensor-proxy` 直接退出：*No sensors or missing kernel drivers* | 缺 `fastrpc` 用户/组与 `60-hexagonrpcd.rules`；**缺 `/usr/share/qcom` 配置树**；3.7 不认 light/compass；DSP 只在 SLPI 启动时建表 | [SENSORS](docs/SENSORS.md) |
| 指纹 | 设置里报 *opening Goodix TA (qsee-app-loader running?)* | Goodix 的 TA 跑在 Qualcomm TEE 里，`qsee-supplicant` 与 `qsee-app-loader@gfp9608` 从未启用 | [FINGERPRINT](docs/FINGERPRINT.md) |
| 休眠 | `s2idle` 2～4 秒就退出，`suspend_stats.fail` 累加 | ①充电时充电器驱动拒绝挂起；②SDX55 在 PCIe 上 M3↔M0 抖动，每约 2 秒把 SoC 吵醒 | [SLEEP](docs/SLEEP.md) |
| 短信 + VoLTE 通话 | 发送报 `cs-domain-not-available`；完全没有语音 | 没人应答 modem 的 **IMS Data 请求（QMI service 770）**，所以 IMS 从未注册，而纯 VoLTE 网络又没有 CS 域可退回。postmarketOS 用 `81voltd` 补这一层，Debian 没有 | [IMS](docs/IMS.md) |

其余部分（内核、GPU、音频、Wi-Fi、蓝牙、数据）来自 Mobian/Nura 的设备支持，
本仓库只做了配置。

## 已知限制

- **电话功能依赖 `81voltd`。** 短信与 VoLTE 通话只有在 IMSD 应答者运行时才可用
  （`apply/60-telephony.sh`）。没有它，modem 不会注册 IMS，发短信会报
  `cs-domain-not-available`。
- **电话与休眠互相冲突。** 休眠修复关闭了 modem 的唤醒源，这才让 `s2idle` 能撑住
  （90 秒目标实测 92 秒，否则只有 5 秒）—— 但代价是**来电无法唤醒手机**。必须二选一：
  `systemctl disable --now modem-wakeup-off.service` 换取来电（待机更费电），
  或保留它以省电。外呼与发短信两种情况都不受影响。
  详见 [`docs/IMS.md`](docs/IMS.md)。
- **充电时无法休眠**：`qcom-pm8150b-charger` 会打印 `battery is charging, not suspending`
  并返回 `EBUSY`，这是驱动设计。
- **WWAN 开关不可靠**：调制解调器没有 rfkill 设备，NetworkManager/Phosh 的
  射频开关控制不到它。
- 摄像头能打开但还不能用：缺 `imx689.yaml` tuning（软 ISP 退回 `uncalibrated.yaml`，
  没有色彩校正矩阵、没有标定白平衡），也没有对焦算法驱动 VCM，镜片始终不动；
  另外开机会有一声对焦模组的物理异响。三项的证据与修复路径都记在
  [`docs/CAMERA.md`](docs/CAMERA.md)。

## 致谢

本项目完全建立在别人的工作之上，特别感谢：

- **[Mobian](https://mobian.org)** 与 Mobian 团队 —— 让 Debian 跑在手机上，
  以及 [`mobian-recipes`](https://salsa.debian.org/Mobian-team/mobian-recipes)
  的 `qcom-wip` 设备配置，它是本移植的基础镜像来源。本机型的设备配置、支持包与
  软件包补丁来自**非官方 Mobian 一加 8 Pro 移植**（`mobian-oneplus8pro`）。
- **[darknagel](https://github.com/darknagel)** 与
  **[Nura / postmarketOS 一加 8 Pro 移植](https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial)**
  —— 内核、设备树、固件处理，以及 `sdx55-*`、`qsee-*` 系列辅助脚本、传感器配置和
  指纹 TA 的整套机制都源自那里。没有它就没有这个项目。
- **[linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc)** —— `hexagonrpcd`，
  让 SSC 传感器 DSP 能跟用户态通信的 FastRPC 守护进程。
- **[iio-sensor-proxy](https://gitlab.freedesktop.org/hadess/iio-sensor-proxy)**
  （Bastien Nocera）与 `libssc` —— 传感器 D-Bus 接口与 SSC 传输。
- **[postmarketOS](https://postmarketos.org)** / pmaports —— `sm8250` 内核与
  `qcom` 设备基础设施。
- **Debian**、**GNOME** 与 **Phosh** 团队提供的用户态。

逐条链接式致谢见 [`docs/CREDITS.md`](docs/CREDITS.md)。

## 许可

- `apply/`、`docs/` 与 `files/` 中的配置 —— MIT（见 `LICENSE`）。
- `patches/` 中的补丁沿用其上游项目的许可证。
- **本仓库不附带任何厂商二进制**。固件、传感器配置树、指纹 TA 与启动镜像都需要
  你从自己的设备提取，或从上述上游项目获取。
