# Mobile data on trixie — solved (2026-12-14)

> 前置：`docs/TRIXIE-CONTROL-2026-12-13.md` §"Mobile network" 记录了 trixie 上
> 移动数据卡在 `QMI InvalidOperation` 的全过程；本文是它的解决记录。

## 结果（trixie，真机实测）

| 项 | 证据 |
|---|---|
| ModemManager | **1.25.95**（Nura/Mobian port 补丁版），libqmi **1.38.0** |
| 调制解调器 | `state: connected`、`access tech: 5gnr`、`packet service: attached` |
| 端口 | `ports: mhi_hwip0 (net), qrtr3 (qmi)`；`qmapmux0.1` 出现 |
| 连接 | `CTNET:qrtr3:activated`（NM） |
| 地址 | IPv4 `10.22.192.53/30`；IPv6 `240e:47e:34f8:b732:64f0:2377:68f0:7d7f/64` |
| 实际连通 | `cn.bing.com:443` TCP 连接成功（0.05 s）；默认路由同时有 IPv4/IPv6 |
| **短信** | `mmcli -m 0 --messaging-create-sms="text='trixie test',number=<own>"` → `successfully sent the SMS`，对方（本机回环）收到 `SMS/1 (received)` |

**关键**：这正是 Nura/Mobian port 的补丁集生效的结果，不是本地再反推的改动。

## 用了什么

补丁来源（两份参考仓库，内容一致）：

- Nura：`C:\Users\xiany\Desktop\oneplus-instantnoodlep-nura-unofficial-main\...`
  - `pmaports-patches/0019-…`（内含 0001–0003）、`0086-…`（0004）、`0090-…`（0005–0006）、`0105-…`（0007）
- Mobian port：`C:\Users\xiany\Desktop\oneplus8pro-debian\mobian-oneplus8pro-main\...\debpatches\modemmanager\`
  - 同一个 0001–0006 补丁，**外加 `0007-build-with-libqmi-1.38.patch`**（删掉三个新枚举的 case 标签）

ModemManager 上游：port 的 pin **`7f0bf17`**（1.25.95，`https://gitlab.freedesktop.org/mobile-broadband/ModemManager/-/archive/<sha>/ModemManager-<sha>.tar.gz`）。

七个补丁的作用（摘自补丁原文）：

| # | 作用 |
|---|---|
| 0001 | XMM7360 大端 ASN 修复（无关但随包） |
| 0002 | SIM 解锁后位置设置不再让 MM abort |
| 0003 | **qcom-soc 插件支持 mhi_net 数据口**；QRTR 下即使不复用也要 `WDS Bind Mux Data Port`；endpoint 用 PCIe/interface 4 |
| 0004 | **mhi_net + QRTR 默认开 QMAP 复用**（与 81voltd 的 IMS 共用唯一数据通道的关键） |
| 0005 | Simple 接口断开只断自己的 bearer |
| 0006 | 不再请求 WDS 事件报告（省电/唤醒相关） |
| 0007 | 重置只动真正的 net 口（避免挂起恢复后 MM abort） |

`0007-build-with-libqmi-1.38.patch` 是构建适配：`QMI_VOICE_CALL_STATE_PRE_ALERTING`、
`QMI_WDS_PDP_TYPE_NON_IP`、`QMI_DATA_ENDPOINT_TYPE_ETHERNET` 只在更新的 libqmi 里有。
**本次实际用手工等价物**（三个 `#ifndef/#define`）而不是该补丁；效果相同，已在系统上验证能编译。

## 构建步骤（trixie 上，实测可行）

```sh
# 1. libqmi 1.38（trixie 只有 1.36；MM 1.25.95 要求 >= 1.37.95）
echo 'deb-src http://mirrors.ustc.edu.cn/debian sid main' > /etc/apt/sources.list.d/sid-src.list
apt-get update
cd /tmp && apt-get source libqmi            # 1.38.0-1
cd libqmi-1.38.0 && apt-get build-dep -y . && DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -b -uc -us -j4
dpkg -i ../libqmi-glib5_1.38.0-1_arm64.deb ../libqmi-proxy_*.deb ../libqmi-utils_*.deb ../libqmi-glib-dev_*.deb

# 2. ModemManager 1.25.95 + 7 个补丁
curl -fLo /tmp/MM.tar.gz \
  https://gitlab.freedesktop.org/mobile-broadband/ModemManager/-/archive/7f0bf17ab518cd78925cf7e53cc0d5c42f88b41a/ModemManager-7f0bf17ab518cd78925cf7e53cc0d5c42f88b41a.tar.gz
tar -xzf /tmp/MM.tar.gz -C /tmp && cd /tmp/ModemManager-7f0bf17*
for p in /tmp/nura-mm/000[1-7]-*.patch; do patch -p1 -l -i "$p"; done
# libqmi 1.38 兼容（等价于 Mobian 的 0007-build-with-libqmi-1.38.patch）：
#   删掉 mm-broadband-modem-qmi.c 里两处 QMI_VOICE_CALL_STATE_PRE_ALERTING
#   删掉 mm-modem-helpers-qmi.c 里 QMI_WDS_PDP_TYPE_NON_IP
#   删掉 mm-port-qmi.c 里 QMI_DATA_ENDPOINT_TYPE_ETHERNET
meson setup build --buildtype=release --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
  --libdir=lib/aarch64-linux-gnu \
  -Dtests=false -Dman=false -Dgtk_doc=false -Dintrospection=false -Dvapi=false \
  -Dpolkit=permissive -Dudev=true -Dsystemd_suspend_resume=true -Dmbim=true -Dqmi=true -Dqrtr=true
ninja -C build -j4 && ninja -C build install
```

注意：
- `polkit` 的选项是 `permissive`/`no`，不是布尔。
- 补丁从 pmaports 的 `diff` 里抽出来时带 CRLF，`git apply` 会拒绝；用 `patch -p1 -l` 或先去 CR。
- MM 1.25.95 会报 `libmm-plugin-mtk.so` / `-rolling.so` / `-mtk-legacy.so` 加载失败（缺符号）——Nura 也遇到过（其 0041 是去掉这些插件），不影响 qcom-soc。
- 测试套件里 `test-plugin-generic` 需要真实 udev，会超时；`DEB_BUILD_OPTIONS=nocheck` 或直接 meson 跳过。

## 还发现的坑：PowerDevil 每 5 分钟自动挂起会弄丢 modem

`build/60-policy.sh` 原来写的是：

```ini
[AC][SuspendSession]
suspendType=8
idleTime=300000
```

= 空闲 5 分钟就请求挂起。充电时内核拒绝（`battery is charging, not suspending`），
`systemd-suspend.service` 失败；**失败后 modem 就没了**（`mmcli: No modems were found`，
`mhi0` 失去通道、`mhi1` 反复 M0/M1），而且当时正在用的 CTNET 也一起掉线。

已改为 `suspendType=0`（并在设备上同步），dim/DPMS 保留。

**尚未解决**：真正的 s2idle 挂起（电池供电时）是否也会丢 modem —— 需要在电池状态下实测；
Phosh 系统上是可用的（见 `docs/STATUS.md`）。

## 至此 trixie 的移动网络状态（2026-12-14 夜更新）

| 能力 | 状态 |
|---|---|
| 移动数据（IPv4+IPv6） | ✅ 已验证（含真实 TCP 连通） |
| 短信（发+收） | ✅ 已验证 |
| VoLTE 通话（信令） | ✅ 已验证：`dialing → ringing-out → active`，`hangup` 成功 |
| 通话音频 | ⚠️ 未验证（`sdx55-callaudio` 报 `voice path on`，但 `q6voiced` 打开 `hw:0,4` 报 `Failed to open tx: Invalid argument`） |

### 拨号的关键：`CreateCall` 之后还要 `Start`

之前一直停在 `outgoing (unknown)`，原因是 **MM 的 `CreateCall` 只创建 Call 对象，不拨号**；
必须再调 `Call.Start`：

```sh
mmcli -m 0 --voice-create-call="number=10086"     # 返回 /Call/N
mmcli -o /org/freedesktop/ModemManager1/Call/N --start
```

之后状态机就是 `dialing (outgoing-started) → ringing-out → active`，`--hangup` 成功。
这与 IMS、profile id、mux 都无关——之前那串 `call-already-present` 只是 IMS bearer
与 CTNET 抢 mux 的时序问题，重试即可恢复（见下）。

### IMS 与 CTNET 可以并存（QMAP 复用生效）

观察到的稳定形态：

```
Bearer/0  apn ctnet  connected  qmapmux0.0  IPv4+IPv6
Bearer/1  apn IMS    connected  qmapmux0.1  IPv6  profile id 2  multiplexed: yes
```

即 Port 的 0004（mhi_net+QRTR 默认 QMAP 复用）是真的生效了。之前 `call-already-present`
出现在 IMS bearer 与 CTNET 同时重建时（两者都去拿同一个 mux 槽位），
`81voltd` 自身有重试补丁（2 s 一次），等一轮就会建起来。轮询时**别连续 restart**
ModemManager，否则 mux 槽位来不及释放。

`81voltd 1.2.0-2np1` 已装；`q6voiced`（`qcom-phone-utils` 包，Phosh 上已启用）在 trixie 上
本次才装上（`apt-get install qcom-phone-utils`，注意该包带 `qcom-modem-setup.service`，
已 `mask` 掉避免和 port 的 modem 流程冲突），随后 `q6voiced` 进入 active。

### 备选构建：Debian 1.24.2 + 补丁 0003–0007

`apt-get source modemmanager` 会得到 1.24.2-2。补丁里 **0001（XMM7360）和 0002**
（shared-qmi 解锁保护）在 1.24.2 上不打，其余 5 个（0003–0007）都能打上：

```sh
cd /tmp/mm124/modemmanager-1.24.2
for p in /tmp/nura-mm/000[1-7]-*.patch; do
  case "$p" in *0001*|*0002*) continue ;; esac
  patch -p1 -l -i "$p"
done
meson setup build --prefix=/usr --libdir=lib/aarch64-linux-gnu --buildtype=release \
  -Dtests=false -Dman=false -Dgtk_doc=false -Dintrospection=false -Dvapi=false \
  -Dpolkit=permissive -Dudev=true -Dsystemd_suspend_resume=true \
  -Dmbim=true -Dqmi=true -Dqrtr=true
ninja -C build -j4 && ninja -C build install
```

这个组合下数据、短信、VoLTE 信令都验证过（`libqmi 1.38.0`）。**两条路选一条即可**，
重建镜像时统一即可（当前代码是 1.24.2）。

### 装 qcom-phone-utils 时的两个坑

- 包里的 `qcom-modem-setup.service` 会和 port 的 `sdx55-sim` 抢 modem 初始化 →
  `systemctl mask qcom-modem-setup.service`。
- 如果之前因编 MM 装过 `libqmi-glib-dev` 且留下 unconfigured 状态，apt 会报
  `rfkill ... not going to be installed`；先 `apt-get -f install -y` 再装。
  非交互安装用了 conffile 提示，要带 `-o Dpkg::Options::=--force-confnew`。

### 通话音频：由 `sdx55-callaudio` 负责（`q6voiced` 要禁用）

这台手机的语音 PCM 是 **card 0 device 14「CS-Voice」**（不是常见的 device 4）。
`sdx55-callaudio` 自己打开 `hw:0,14` 的 tx+rx 并设置 mixer 路由，通话时：

```
/proc/asound/card0/pcm14p/sub0/status -> state: RUNNING, owner_pid 864 (sdx55-callaudio)
/proc/asound/card0/pcm14c/sub0/status -> state: RUNNING
sdx55-callaudio: voice path on
```

`q6voiced`（`qcom-phone-utils`）的 wrapper 按默认打开 `hw:0,4`→ `Failed to open tx:
Invalid argument`；手动改成 `hw:0,14` 后又变成 `Device or resource busy`（PCM 已被
`sdx55-callaudio` 占用）。**结论：禁用 q6voiced，保留 sdx55-callaudio。** 已做：
`systemctl disable --now q6voiced`（仓库 stage 30 里 mask 掉）。

**尚未人耳确认**：通话两端的实际听感（音量/回声/麦克风）需要在真机上听一次。

### 版本备注

- 当前 trixie 上是 **ModemManager 1.24.2**（Debian 源码 + 补丁 0003–0007；0001/0002 在
  1.24.2 上不适用），**libqmi 1.38.0**。数据、短信、拨号在这个组合下已验证。
- 1.25.95（pin `7f0bf17`）+ 七个补丁也验证过数据与短信；拨号未在 1.25.95 上复测
  （当时还没发现要 `--start`）。二者选一即可，建议按 port 的 pin 定版，并在重建镜像时统一。

### 已知的不稳定：modem 起不来

本次多次遇到 MM `enabling / power off` + `DeviceNotReady`，重启（`fastboot boot`）可恢复；
连续用 `mmcli --reset`、PCI remove/rescan 反而会把 `mhi0` 弄没。**不要在 modem 处于
DeviceNotReady 时反复 reset**，先重启整机。这与 `sdx55-sim` 的时序有关
（本次日志里有时 3 分钟后才 `load mhi_net`）。

## 附：早期失败记录（保留）

> 以下是 12-14 傍晚的排查过程，结论已被上面的 `Call.Start` 发现取代。

VoLTE 卡点：

1. `81voltd`（1.2.0-2np1，已装）建 IMS bearer 失败：
   ```
   [modem0/bearer3] couldn't start IPv4 network: pdn-ipv4-call-disallowed   ← IPv6-only 卡，正常
   [modem0/bearer3] couldn't start IPv6 network: call-already-present        ← 真正失败点
   81voltd: Failed to connect: ... Ipv6OnlyAllowed
   ```
2. **手工验证**：`mmcli -m 0 --create-bearer="apn=IMS,ip-type=ipv6"` + `mmcli -b <path> --connect`
   - **CTNET 在用时**：`call-already-present`（换 mux id 3 也一样）
   - **CTNET 停掉后**：**成功**（`connected: yes`，`qmapmux0.1`，IPv6 `240e:47e:3459:1923:...`）
   → IMS APN 本身没问题；**当前 modem 一次只接受一条 PDN**，QMAP 复用没有真正让
   两条并存（每条 bearer 都拿到不同的 mux id 2/3，但第二条 Start Network 被拒）。
3. Phosh 上两条能并存（data + VoLTE），所以差异在别处：可能是 MM 版本
   （forky 1.24.2-2 vs 这里 1.25.95）、profile id（Phosh 日志里 IMS 是 `profile id: 2`），
   或 `81voltd` 创建 bearer 时的参数。
4. `q6voiced`（通话音频）在 trixie 上未安装。
5. 反复失败的连接尝试会把 modem 再次弄丢（`no modems found`，mhi0 通道消失），只能重启恢复。

下一步：
- 对比 Phosh 上 MM 1.24.2 的 IMS bearer 建链（`profile id: 2`、IPv6-only）；
- 看 `81voltd` 的 bearer 参数，必要时打小补丁（明确 `ip-type=ipv6` / profile id 2）；
- 查为什么 QMAP 复用没生效（MM 1.25.95 的 multiplex 逻辑 / patch 0004 是否在 1.25.95 上生效）；
- 装 `q6voiced`，验证 `sdx55-callaudio` 链路。

---

## 2026-12-17 — 开机时 modem 起不来的随机故障（已修）

分析最近 7 次开机日志（2026-12-16 21:29 → 12-17 08:13）：4 次 modem 卡在
\DeviceNotReady\，3 次正常。

**规律**：成败完全由 \modem_a\ 分区有没有挂载成功决定：

- 成功（3 次）：\RRQ ... -> /run/sdx55-modem_a/image/...\ 命中 11 次，modem 走完
  \disabled -> enabling -> searching -> registered -> connected\;
- 失败（4 次）：\mount: /run/sdx55-modem_a: fsconfig() failed:
  /dev/disk/by-partlabel/modem_a: Can't lookup blockdev\，rfsd 只有
  \RRQ ... -> not found\（19 次），ModemManager 每次 enable 都报
  \QMI protocol error (52): DeviceNotReady\（3–19 次），整次开机 modem 一直 disabled。

**根因**：\/usr/local/bin/sdx55-rfsd\（oneplus-instantnoodlep-support）启动时执行
\mount /dev/disk/by-partlabel/modem_<slot> /run/sdx55-modem_<slot>\，只试一次。
该服务在 sysinit/basic 阶段就启动，而 \/dev/disk/by-partlabel/modem_a\ 由 udev 后建，
约一半概率此时还不存在（日志里 udev-trigger 09:59 完成、rfsd 10:00 就挂载失败）。

**修法**（\iles/usr/local/bin/sdx55-rfsd\，2026-12-17）：改用 sysfs \PARTNAME\
（\/sys/class/block/*/uevent\）直接找 \modem_<slot>\ → \/dev/sde4\，不依赖 udev
符号链接（\sdx55-firmware\ 早就这么做）；并加 150×0.2 s 重试，\y-partlabel\ 仅作兜底。
已在设备上验证新查找能拿到 \/dev/sde4\ 并 ro 挂载成功。真机重启验证见后续记录。
