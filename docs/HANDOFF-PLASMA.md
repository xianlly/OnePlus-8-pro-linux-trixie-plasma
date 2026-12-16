# 交接文件：在 Mobian Phosh 成果上构建 Plasma Mobile（成熟度对齐 Phosh）

> 生成时间：2026-12-13
> 状态标注：【已验证】= 有命令/日志证据；【未验证】= 未实际跑过；【上游阻塞】= 依赖上游修复，非本地配置可解。
> 本文件刻意避免"应该可以""大概率"这类表述；凡不确定处均标注。

---

## 〇、2026-12-14 更新（先读这一段；下面正文是 12-13 上午的原始状态）

> §五、§七 的结论已被 2026-12-13 晚的对照实验**取代**。
> 现行验收总表见 **`docs/PLASMA-ACCEPTANCE.md`**，工作计划见 **`docs/PLAN-2026-12-14.md`**。

1. **"上游阻塞"已被绕过，不是等上游修**：forky 的 Plasma Mobile **6.7.4** 确实因
   `raiselockscreenplugin` 不可用（§七 的判断对 6.7.4 成立）；但 **trixie 的
   Plasma Mobile 6.3.6 根本没有这个插件**（0 条相关日志、插件目录不存在），
   开机后触控直接可用、自动旋转可用、plasmashell 4% CPU 稳定运行。
   **产品基线因此改为 trixie**（`build/10-bootstrap.sh`、`15-base-config.sh` 的
   默认 `SUITE` 已改成 `trixie`，forky 保留为 `SUITE=forky` 对照）。
2. **trixie 上已验证**：启动、GPU、触摸、Wi-Fi、传感器 + 自动旋转。
   部分验证：音频（sink/source 在、`pw-play` 成功，trixie 上未人耳确认）。
   未通过：**指纹**（fprintd 抢不到 `net.reactivated.Fprint`、缺 polkit 策略）、
   **移动数据**（QMI `InvalidOperation`，详见 ACCEPTANCE §四）。
   未验证：蓝牙、短信、VoLTE、休眠/唤醒、音量键、锁屏、中文输入。
3. **移动数据的真正缺口**：trixie 自带 ModemManager **1.24.0** 的 qcom-soc 插件不认识
   `mhi_net`；forky 的补丁版 **1.24.2** 依赖 `libc6 (>= 2.42)` 而 trixie 是 2.41，装不上。
   本机重编 1.24.2 并给插件补 `mhi_net` 分支后，端口被接受但
   `WDS Start Network: QMI error (70) InvalidOperation` —— 仍需 port 的完整补丁序列。
   （同一硬件/SIM 在 Phosh 上正常：`CTNET:qrtr3:activated`，`10.3.216.78/30`。）
4. **trixie 的 `iio-sensor-proxy` 3.7 没有 libssc**（trixie 里也没有 `libssc2` 包）→ 传感器
   永不出现。已改为搬运宿主的 **3.9 + libssc.so.2**，并在 `62-verify.sh` 断言 libssc。
5. **现场**：设备当前跑 **Phosh**（日常系统，移动数据正常）；`/new-root` = trixie；
   `/new-root-forky` = forky + 桌面外壳。启动方式仍是 `fastboot boot`（未写启动分区）。
6. 其余修掉的缺陷（support 包、固件闭包、ota-fetch、hexagonrpcd 路径、时间同步、
   CRLF、stage 62 断言、modem-wakeup 单元）见 `PLASMA-ACCEPTANCE.md` §六。

---

## 一、任务定义

**目标**：在现有 Mobian(forky) + Phosh 已验收的设备上，构建一套 **Plasma Mobile** 环境，功能成熟度对齐 Phosh。

**"对齐 Phosh"的验收含义**（逐项，缺一不可）：启动、GPU、触摸、Wi-Fi、蓝牙、音频、传感器/自动旋转、指纹（含解锁）、移动数据、短信、VoLTE 通话、休眠/唤醒、音量键、锁屏、中文输入。

**必须先接受的现实（避免误导）**：
Plasma Mobile 6.7.4（Debian forky 版本）存在 **【上游阻塞】** —— 其移动外壳 `org.kde.plasma.mobile.panel` 的 `LockscreenOverlay.qml` 依赖 `raiselockscreenplugin`，该插件在 kwin 下反复失败（`Unable to set overlay: unable to get wayland window`）并不断重建全屏透明覆盖层，**导致解锁后所有点击被吞掉**。

- 【已验证】现象：设备能进 Plasma Mobile、PIN 可输入并解锁，但主页点击无响应；`plasmashell` CPU 79%，`QDBusConnection` 线程 66.8%。
- 【已验证】不能简单删除插件：面板 applet 硬依赖它，删除后面板加载失败。
- 因此：**"成熟度与 Phosh 一致"在 Plasma Mobile 外壳层面目前无法仅靠打包达成**。可行路径见 §七。

---

## 二、设备当前状态【已验证】

| 项 | 值 |
|---|---|
| SSH | `ssh forkyroot` → `root@<device-lan-ip>`（WSL 内密钥登录，免密） |
| 系统 | Debian forky/sid + Mobian 源（`PRETTY_NAME` 见 `os-release`） |
| 内核 | `7.2.0`（另有 `7.2.0-instantnoodlep` 模块树） |
| 根分区 | `/dev/sda23`，ext4，UUID `53435945-dd1f-442b-aa82-a0991c92c96f`，217G（12G 已用 / 196G 空闲） |
| 桌面 | **纯 Phosh**：`phoc` 运行，会话文件仅 `phosh.desktop` |
| Plasma 残留 | 1 个 plasma 包 + 16 个 libkf6（被其他软件依赖），不影响使用 |
| 输入法 | stevia + uim 单栈，输入源 `[('xkb','us'),('ibus','uim:cn')]`，拼音可用（仅单字） |
| 硬件服务 | `hexagonrpcd-sdsp` / `iio-sensor-proxy` / `81voltd` / `qsee-supplicant` 均 active |
| 网络 | Wi-Fi `wlp1s0 <device-lan-ip>/24`；移动数据 `qmapmux0.1`（IMS APN 为 IPv6-only） |
| 用户 | `mobian` uid 1000；root 密码与旧系统一致 |

**注意**：手机默认路由曾出现"移动数据优先于 Wi-Fi"（metric 1050 vs 20600）导致构建流量走 5G、且 IPv6 路径会卡死下载。已通过 `nmcli connection modify CTNET ipv4.route-metric 30000` + `/etc/hosts` 固定镜像 IPv4 解决。新会话若重新构建，需先确认 `ip route show default` 里 Wi-Fi 优先。

---

## 三、资产清单（先读这里，不要重新探索）

### 3.1 仓库（唯一权威版本，有 git 历史）

```
D:\oneplus8pro-snapshots\repo\oneplus8pro-trixie     119 文件，HEAD=95a0ed1
  docs/      STATUS SENSORS FINGERPRINT SLEEP IMS CAMERA IME I18N PLASMA BUILD RESTORE PUBLISH CREDITS
  build/     README.md lib.sh 10-bootstrap 15-base-config 20/21-kernel-firmware 30/31-hardware 40-desktop 50-ime-locale 60-policy 61-enable-units 90-switch
  apply/     60-telephony.sh 等 9 个幂等脚本（面向已装系统）
  files/     71 个实测配置覆盖（udev / modprobe.d / systemd units / NetworkManager）
  tools/     snapshot-split.sh join.sh   meta/ 原始转储   packages/apply.list
```

设备上另有一份只读副本 `/srv/build/repo`（build/ + files/，无 .git），用于构建；**改动必须先在电脑仓库提交再 scp**。

### 3.2 归档

| 路径 | 内容 | 用途 |
|---|---|---|
| `D:\...\Forky-Working-2026-12-12\forky-pre-plasma.tar.zst` | 4.04 GB，sha256 `1a216d8f23a3…` | 事故前完整快照，**最终回滚** |
| 同目录 `boot-m1-mobian.img` | cmdline `root=UUID=53435945-…` | **对应当前根 fs 的启动镜像** |
| 同目录 `boot-m1-forky.img` | cmdline `root=UUID=5d27b8c2-…` | 旧 mobian，**勿用** |
| 同目录 `rescue3.img` | busybox + 换根脚本 | 【已验证】救回手机一次 |
| 同目录 `trial-plasma.img` | switch_root 进 /new-root | 【未验证】 |
| `D:\...\Plasma-Rootfs-2026-12-13\plasma-rootfs-20261213.tar.zst` | 1.8 GB，sha256 `a04cbd9e…` | 干净 Plasma 构建，**已过期**（缺 ath11k/wpasupplicant/ssh key/qsee 二进制修） |

### 3.3 Nura 参考仓库（Plasma 适配的现成资料）

```
C:\Users\xiany\Desktop\oneplus-instantnoodlep-nura-unofficial-main\oneplus-instantnoodlep-nura-unofficial-main
```

有价值的部分（**这是本项目"Plasma 成熟度"的关键参考**）：

| 文件 | 作用 |
|---|---|
| `pmaports-patches/0097-goodix-fp-overlay-sensor-light-and-lock-screen-for-P.patch` | Plasma 锁屏/指纹 overlay |
| `pmaports-patches/0099-…-Breeze-look-rotation-full-brightness…` | 上述 overlay 的完善 |
| `pmaports-patches/0100-…-wait-for-a-finger-as-long-as-the-p.patch` | 指纹等待逻辑 |
| `pmaports-patches/0035-temp-iio-sensor-proxy-fork-for-automatic-rotation-wi.patch` | 让 KWin 与 Phosh 都能拿到加速度计 |
| `pmaports-patches/0006-…-enable-sensors.patch` | 传感器启用 |
| `pmaports-patches/0048-…-drive-both-OnePlus-8-…` | 手电筒（Plasma Mobile 与 Phosh 的快捷开关都查） |
| `fingerprint/overlay/` | `goodix-fp-overlay` 的 CMake 与源码 |
| `fingerprint/pam/fingerprint-auth` | Plasma 锁屏 PAM 集成说明 |

**注意**：Nura 是 postmarketOS(Alpine/apk)，补丁不能直接套用到 Debian；只能作为**实现思路与参数来源**，需要移植。

---

## 四、已验证的硬件层（与桌面环境无关，可直接继承）

| # | 功能 | 关键实现 | 状态 |
|---|---|---|---|
| 1 | 传感器（加速度/光/距离/指南针） | `hexagonrpcd-sdsp` + `iio-sensor-proxy 3.9` + `/usr/share/qcom` 716 文件树 + `fastrpc` 用户 + udev 规则 | 【已验证】**装树后必须重启**（DSP 只在 SLPI 启动时建表） |
| 2 | 指纹 | Goodix TA `gfp9608` 在 QSEE；`qsee-supplicant.service` + `qsee-app-loader@gfp9608.service`；`fprintd` 保持 D-Bus 激活（**不可 enable**，会双实例） | 【已验证】 |
| 3 | 短信 / VoLTE | `81voltd` 应答 QMI IMSD(770)；ModemManager 需 **mhi-net 补丁版**（`1.24.2-2`） | 【已验证】 |
| 4 | 移动数据 | `qmapmux0.x`；IMS APN 为 IPv6-only（IPv4 会 `pdn-ipv4-call-disallowed`） | 【已验证】 |
| 5 | 休眠 | 仅 `s2idle`；`modem-wakeup-off.service` 关闭 SDX55 PCIe 唤醒；充电时拒绝挂起（正常） | 【已验证】RTC/电源键可唤醒 |
| 6 | 音频 | PipeWire/WirePlumber + `alsa-ucm-conf`；`sdx55-callaudio.service` | 【已验证，用户听感确认】 |
| 7 | 音量键 | udev/输入映射 | 【已验证，用户确认】 |
| 8 | Wi-Fi / 蓝牙 | ath11k（`/lib/firmware/ath11k/QCA6390`）+ BlueZ | 【已验证】 |
| 9 | 摄像头 | libcamera `simple` 管线；色彩偏差（缺 `imx689.yaml`）、无 AF（无 `imx689` sensor helper）、AK7375 `ramp=Y ramp_delay_us=5000` | 【已知限制】 |

---

## 五、Plasma 侧的差距清单（"与 Phosh 一致"要逐项关闭）

> **2026-12-14 注**：本表记录的是 12-13 上午的 forky/6.7.4 现状，**已被取代**。
> trixie/6.3.6 的逐项状态见 `docs/PLASMA-ACCEPTANCE.md` §二：
> 触摸、自动旋转已可用；指纹与移动数据仍未通过。

| # | 功能 | Phosh 现状 | Plasma 现状 | 需要做什么 | 预估风险 |
|---|---|---|---|---|---|
| 1 | 启动 / 登录 | greetd + phrog 登录器 → phosh | 可进 Plasma（Desktop 会话稳定；Mobile 外壳点击失效） | 见 §七 | 中 |
| 2 | 触摸 | 正常 | **正常**（evtest 已验证事件完整，PIN 可输入） | 无 | — |
| 3 | 自动旋转 | iio + Phosh | KWin 需自行处理；Nura 用 iio fork 让 KWin 拿到加速度计 | 参考 Nura 0035/0006 思路，验证 `iio-sensor-proxy` 在 KWin 下是否被读取 | 中 |
| 4 | 指纹解锁/录入 | fprintd + Phosh 锁屏 | Plasma 锁屏需 `goodix-fp-overlay`（compositor/KMS 层） | 移植 Nura `fingerprint/overlay`（Qt6 + PlasmaWaylandProtocols）+ PAM `fingerprint-auth` | **高** |
| 5 | 短信应用 | Phosh 用 `gnome-calls`/chatty | Plasma Mobile 用 **spacebar**（Alpine 包） | 确认 Debian 是否可用；否则找替代或移植 | 中 |
| 6 | 中文输入 | stevia + uim（**仅单字**） | fcitx5 + chinese-addons（**有词组/预测**） | 需验证 fcitx5 候选窗在 KWin 下正常显示 | 中 |
| 7 | 音量键 / 电源键 | 已验证 | powerdevil + kwin 需确认键值处理 | 实测 | 低 |
| 8 | 休眠策略 | `modem-wakeup-off` | powerdevil 会接管挂起；**必须先禁用其自动休眠**，否则与策略冲突 | 写 `powerdevilrc`，验证 | 中 |
| 9 | 亮度/自动亮度 | iio 光感 | KWin 需 light sensor 支持 | 实测 | 中 |
| 10 | 锁屏 | Phosh 正常 | **【上游阻塞】** LockscreenOverlay 吞点击 | 见 §七 | **高** |
| 11 | 手电筒快捷开关 | — | 需 torch 设备（Nura 0048） | 移植 | 低 |

---

## 六、推荐路线（阶段化，每阶段有验收）

### P0 基线确认（只读，10 分钟）
1. `ssh forkyroot` 确认可达；`systemctl --failed` 应为 0。
2. `ls /usr/share/wayland-sessions/` 应只有 `phosh.desktop`。
3. 记录 `dpkg -l | grep -c '^ii'` 与磁盘，作为对比基线。
4. 确认 `D:` 上 `forky-pre-plasma.tar.zst` 与 `rescue3.img` 存在且 sha256 正确。

### P1 干净 Plasma rootfs（在设备上原生 debootstrap，**不碰当前根**）
沿用仓库 `build/` 脚本（10→61），但必须做以下**修正**（本轮踩过的坑）：
- 固件不要手挑目录：用 `for m in $(find /lib/modules -name '*.ko*'); do modinfo -F firmware $m; done | sort -u` 生成清单并逐个校验存在性。**至少**要包含 `/lib/firmware/ath11k`（本轮遗漏导致无 Wi-Fi）。
- 网络/桌面/输入法栈用 `--install-recommends`；`wpasupplicant` 是 `network-manager` 的 Recommends（本轮遗漏导致 WPA 连不上）。
- unit 里 `ExecStart` 引用的**所有本机构建二进制**必须校验：`qsee-supplicant`、`qsee-app-loader`（本轮均遗漏，指纹必挂）。
- `chroot /new-root ssh-keygen -A` + 确认 `/run/sshd` 由 tmpfiles 创建（本轮遗漏导致有网也进不去）。
- `systemctl enable` 在裸 chroot 里会静默失败：用 `systemctl --root=` 或先挂 `/proc`。
- `greetd` 只声明 `Alias=display-manager.service`，没有 `*.wants` —— 判断"是否启用"要看别名。
- greetd `vt` 用 7，避免与 `getty@tty1` 冲突。
- `initial_session` 先用 **`plasma.desktop`**（桌面外壳），不要一上来就用 Mobile 外壳。
- `/home/mobian/.config` 属主必须是 mobian:mobian（否则 Plasma 无法写配置）。

### P2 零风险冒烟（systemd-nspawn）
```sh
nohup systemd-nspawn -D /new-root --boot --machine=trial --private-network >/tmp/n.log 2>&1 &
sleep 40
systemctl -M trial is-system-running
systemctl -M trial --failed
```
- **必须加 `--private-network`**：否则容器 sshd 与宿主 sshd 抢 22 端口，`ssh.service` 必失败（这不是 rootfs 缺陷，本轮已定位）。
- 可接受的失败项：`greetd`（容器丢 `CAP_IPC_LOCK`，`unable to lock pages: EPERM`）、`hexagonrpcd-sdsp`（无 `/dev/fastrpc-sdsp`）、`iio-sensor-proxy`（无 DSP）、`systemd-remount-fs`、`81voltd`（无 modem）。
- 必须 active：`ssh`、`NetworkManager`、`wpa_supplicant`。
- 通过标准：失败项只剩上述环境噪声。

### P3 真机试启动（可回滚，boot 分区不变）
- 用 `fastboot boot` 载入 trial 镜像（`root=/dev/sda23` → switch_root 或 chroot 进 `/new-root`），**不要 flash**。
- 进 fastboot：优先 `ssh forkyroot 'reboot bootloader'`；不认则手动 Vol- + Power。
- 失败：长按电源 10 秒强制重启 → 回 Phosh。
- **取证要求**：trial init 必须把 console 重定向到 `/new-root/var/log/trial-boot.log`（journald 默认 volatile，失败后日志会丢）。
- 观察通道：SSH（注意 DHCP 可能换 IP）、屏幕照片、上述日志。

### P4 功能对齐（按 §五 表格逐项关闭，每项单独记录证据）
优先级建议：触摸/显示 → 网络 → 音频 → 自动旋转 → 音量键 → 休眠 → 中文输入 → 指纹 → 短信/通话 → 锁屏。

### P5 正式切换与文档
- 只有 P4 全部通过（或明确接受缺口）才做正式替换。
- 切换方式：**不要**在无控制台时直接目录互换。推荐保留 `trial boot` 作为日常启动方式，或做"双根 + 启动选择"。
- 更新 `docs/PLASMA.md`、`docs/STATUS.md`，打新快照。

---

## 七、关于 Plasma Mobile 外壳的【上游阻塞】

> **2026-12-14 注**：本节的 A/B/C/D 方案针对 **forky 的 6.7.4**，判断准确但已不必执行——
> **trixie 的 6.3.6 没有 `raiselockscreenplugin`**，外壳开箱可用。
> 详见 `docs/TRIXIE-CONTROL-2026-12-13.md`。保留本节作为 6.7.4 的取证记录。

现状：`raiselockscreenplugin` 反复重建全屏覆盖层，吞掉所有点击。可选应对：

| 方案 | 说明 | 评估 |
|---|---|---|
| A. 短期用 Plasma 桌面会话 | `plasma.desktop` 无该 overlay，功能可用但交互不是手机形态 | 可接受，先跑通硬件 |
| B. 本地替换 `LockscreenOverlay.qml` | 该 QML 编译在 `org.kde.plasma.mobile.panel` 的 qrc 资源里，需重新打包 applet | 工作量大，易碎 |
| C. 等上游修复 | 向 KDE 报 issue，附本次证据（日志/CPU/覆盖层行为） | 【推荐】成本最低 |
| D. 改用其他移动外壳 | 例如 `plasma-nano` 的其它组合 / 第三方 shell | 需调研 |

**不要在交接时把 Plasma Mobile 说成"可用"** —— 当前事实是：**能启动、能解锁、触摸正常，但主页不可交互**。

> **2026-12-14**：以上仅对 **forky 的 6.7.4** 成立。trixie 的 **6.3.6** 已实测可用
> （开机触控直接可用、自动旋转可用），见 `docs/PLASMA-ACCEPTANCE.md` 与
> `docs/TRIXIE-CONTROL-2026-12-13.md`。

---

## 八、红线（必须遵守）

1. **禁止**在没有物理输入或网络的情况下直接替换 `/`（本轮因此失联一次，靠 `rescue3.img` 救回）。
2. **禁止**跳过 nspawn 冒烟直接真机试启动。
3. **禁止**把补丁包/本机二进制遗漏当作"小事"——本轮 4 次事故全源于此。
4. 每次改动前确认：`forky-pre-plasma.tar.zst` 与 `rescue3.img` 可用。
5. 破坏性操作前先说明风险与回滚方式，得到确认再执行。
6. 构建/下载前确认默认路由是 Wi-Fi（否则走移动数据且 IPv6 会卡死）。

---

## 九、踩坑清单（照抄可避免重复浪费时间）

| 坑 | 现象 | 正确做法 |
|---|---|---|
| 固件漏 `ath11k` | 新系统无 Wi-Fi | `modinfo -F firmware` 生成清单校验 |
| `--no-install-recommends` | 无 `wpasupplicant`，WPA 连不上 | 网络栈用 recommends |
| 本机二进制漏拷 | `qsee-supplicant`/`qsee-app-loader` 203/EXEC | unit 的 ExecStart 全量校验 |
| 无 SSH host key | 有网也连不上 | `ssh-keygen -A` |
| 容器 sshd 与宿主抢 22 | `Address already in use` | `nspawn --private-network` |
| 裸 chroot `systemctl enable` | 静默失败 | `--root=` 或挂 `/proc` |
| greetd 无 `*.wants` | 误判"未启用" | 看 `display-manager.service` 别名 |
| `getty@tty1` 与 greetd vt1 冲突 | 抢终端 | `vt = 7` |
| phrog 登录器首次 modeset 失败 | 黑屏 | `systemctl restart greetd` |
| 启动镜像的 ramdisk 只有内核模块 | 自塞 `/init` 无法执行 | 救援 initramfs 必须自带 busybox |
| busybox applet 靠 argv[0] | `/bb mv` → applet not found | 软链名必须是 `busybox` |
| cpio newc 头 110 字节 | 手工解析错位 | 偏移 110（不是 94） |
| PowerShell 嵌套引号 | 命令被拆碎 | 一律写 `.sh` 再 `ssh host 'bash -s' < file` |
| `apt-cache policy` 中文输出 | 误判包不存在 | `export LC_ALL=C` |
| 移动数据 metric 优先 | 构建走流量、IPv6 卡死 | 调 metric + `/etc/hosts` 固定 IPv4 |

---

## 十、交接纪律（协作方式）

- 每步动手前用 1–2 行说明"做什么、为什么、预期结果"；不要静默连续调工具。
- 输出：结论先行 → 表格 → 证据原文；信息标注【已验证】/【未验证】/【上游阻塞】。
- 决策点给 2–3 个选项 + 推荐 + 代价，等确认再动手。
- 破坏性操作前说明风险、回滚方式、以及打算先做哪个安全验证。
- 长任务每 2–3 步给进度表。
- 不接受"应该可以"；要么给证据，要么标【未验证】。

---

## 十一、新会话开场提示词（可直接粘贴）

```text
【任务】在现有 Mobian(forky)+Phosh 设备上构建 Plasma Mobile，成熟度对齐 Phosh。

【协作要求】
1. 每步动手前 1–2 行说明做什么/为什么/预期；不要静默连续调工具。
2. 输出：结论先行 → 表格 → 证据原文；标注【已验证】/【未验证】/【上游阻塞】。
3. 决策点给选项+推荐+代价，等我确认。
4. 破坏性操作前说明风险与回滚。
5. 长任务定期给进度表。

【现状（已验证，勿重复探索）】
- ssh forkyroot → <device-lan-ip>；内核 7.2.0；根分区 /dev/sda23，UUID 53435945-dd1f-442b-aa82-a0991c92c96f；12G/196G。
- 当前是纯 Phosh（唯一会话 phosh.desktop），硬件全部正常，中文拼音可用（uim，仅单字）。
- 仓库：D:\oneplus8pro-snapshots\repo\oneplus8pro-trixie（119 文件，HEAD 95a0ed1）。
- 备份：forky-pre-plasma.tar.zst（4.04G，sha256 1a216d8f…）、rescue3.img（已验证可救机）。
- Plasma Mobile 6.7.4 存在上游阻塞：LockscreenOverlay/raiselockscreenplugin 循环重建覆盖层，
  解锁后点击被吞（已验证）。因此"与 Phosh 一致的移动外壳体验"当前不可达。

【下一步】
P0 基线确认 → P1 用 build/ 脚本重建干净 Plasma rootfs（修正固件清单/Recommends/
本机二进制/ssh key）→ P2 nspawn --private-network 冒烟 → P3 fastboot boot 试启动 →
P4 按差距清单逐项对齐 → P5 正式切换前先给方案。

交接文件在仓库 docs/HANDOFF-PLASMA.md，先读它。
```
