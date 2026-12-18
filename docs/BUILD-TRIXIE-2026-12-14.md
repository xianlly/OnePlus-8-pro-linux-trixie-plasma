# Clean Plasma rootfs rebuild (2026-12-14)

Second clean rebuild, this time on **trixie 13.8** (the product baseline) with
every fix from the 2026-12-14 session folded into `build/`. Built natively on the
device with `debootstrap` (arm64), stages 10→62, no `90-switch.sh`.

## Result

| metric | value |
|---|---|
| date | 2026-12-14 23:09 → 23:25 CST (build), snapshot 23:42 |
| rootfs | 5.6 GiB, **1558 packages**, 141,732 entries |
| stages | 10, 15, 20, 30, 35, 40, 50, 60, 61, 62 — **all rc=0** |
| `62-verify.sh` | **`problems: 0`**, closure clean |
| container smoke | `systemd-nspawn --private-network`: ssh, NetworkManager, wpa_supplicant, dbus, logind active; only container-only failures (below) |
| snapshot | `plasma-trixie-20261214.tar.zst` — **1,886,863,017 B** |
| sha256 | `d2a699e9d67a4973d9c7a429375587a4841909f4162dbf6064cf28782540ab18` |
| uncompressed | 5,741,793,280 B (5.35 GiB), 141,732 entries, `zstd -t` OK |
| repo state | 3288eaa (stage 35/40 build fixes included) |

Stage timings (`/srv/build/logs/<stage>-20261214-150948.log`):

| stage | time |
|---|---|
| 10 bootstrap | 174 s |
| 15 base-config | 2 s |
| 20 kernel + firmware | 8 s |
| 30 hardware | 69 s |
| 35 fingerprint | 10 s |
| 40 desktop (Plasma) | 578 s |
| 50 ime + locale | 73 s |
| 60 policy | 5 s |
| 61 enable units | 2 s |
| 62 verify | 1 s |

## Local packages used (all in `$DEBS`, hashes in `build/assets.manifest`)

| file | origin |
|---|---|
| `hexagonrpcd_0.5.0_arm64.deb` | rebuilt stub (744 B, owns no files) |
| `81voltd_1.2.0-2np1_arm64.deb` | Mobian/Nura port |
| `modemmanager_1.24.2-2_arm64_mhi-net.deb` | mhi-net backport |
| `oneplus-instantnoodlep-support_2026.11.22-7_arm64.deb` | Mobian/Nura support package |
| `alsa-ucm-conf_1.2.16.1-1mobian2_all.deb` | Mobian forky repo (sha256 `3c863638…`) |
| `libkscreenlocker6_6.3.5-1_arm64.deb` | **new**: rebuilt with `patches/kscreenlocker-6.3.5-greeter-layershell-top.patch` |

## Build-ordering fixes found while rebuilding

1. `files/usr/share/plasma/…/LockScreenState.qml` (stage 30 overlay) is overwritten
   by `plasma-mobile` in stage 40. **Stage 40 now restores it** after the install
   and asserts it (grep `Unlock on any success`).
2. The patched kscreenlocker is not in any Debian package. **Stage 40 `dpkg -i`s**
   `$DEBS/libkscreenlocker6_6.3.5-1_arm64.deb` after Plasma.
3. `libpam-fprintd` (stage 35) Depends: `fprintd`, which installs Debian's daemon
   and overwrites `net.reactivated.Fprint.service` with `Exec=/usr/libexec/fprintd`.
   **Stage 35 puts the files/ service file back** (`Exec=/usr/local/bin/fprintd-daemon`,
   asserted) so D-Bus activation also lands on the Nura wrapper.

## What this image contains, beyond the 2026-12-13 trixie snapshot

All of the 2026-12-14 fixes are in `files/` / `build/` and therefore in the rootfs:

- maliit keyboard (no fcitx5 session env + autostart) — Chinese on-screen keyboard works;
- lock-screen fingerprint unlock: D-Bus policy, polkit actions, state dirs,
  goodix-fp-overlay, patched kscreenlocker (LayerTop), patched LockScreenState.qml,
  `kde-fingerprint` PAM without blocking `pam_kwallet5`;
- `libpam-fprintd`, `qcom-phone-utils` (q6voiced masked, qcom-modem-setup masked);
- powerdevil `[Battery][SuspendSession] suspendType=0` (AC and Battery);
- sensors: iio-sensor-proxy 3.9 + libssc copied from the host in stage 30.

## Container smoke: failed units (all container-only)

`greetd` (SIGABRT, no DRM/seat), `systemd-remount-fs` (no fstab in container),
`81voltd` / `sdx55-rfsd` (no modem/QRTR), `dsp-firmware` (no partitions),
`grow-rootfs`, `qbootctl` (`get_number_slots: Failed to open bootdev dir`),
`mobile-shell-restart` (no user systemd session), `qsee-supplicant` hangs
(no TEE device → systemd state stays `starting`), `iio-sensor-proxy` activating.
These match the documented container noise plus two new ones from newer packages.
On the real device they are active or one-shots that already succeeded.

## Booted on the hardware (2026-12-15 00:20 CST)

The new rootfs is in use: the old trixie tree was moved to `/new-root-old`, the
new one to `/new-root`, and `fastboot boot trial-plasma-switchroot.img` started
it. First boot:

| check | result |
|---|---|
| identity | hostname oneplus8pro, Debian 13.8, **1558 packages**, `root=UUID=53435945-…` |
| session | Plasma Mobile running, `startplasma-wayland --inputmethod maliit-keyboard`, plasmashell + Firefox welcome |
| services | greetd, NetworkManager, wpa_supplicant, dbus, logind, ModemManager, iio-sensor-proxy, hexagonrpcd-sdsp, 81voltd, sdx55-sim — **active** |
| network | `<YOUR_TABLET_HOTSPOT>` activated, IP `192.168.7.83` |
| failed units | dsp-firmware, grow-rootfs, qbootctl, smartmontools — **the same ones fail in the old trixie tree** (checked in its stored journal), not regressions |
| debug | `/new-root` is `/dev/sda23[/new-root]`, so grow-rootfs' resize of the root path fails only under the trial boot; formal boot (P4) has `/` |

### Found on the first boot: `fprintd.service` was not enabled

The PAM fingerprint path calls fprintd over the system bus; with the unit
disabled, D-Bus tried to activate the service file directly and the activation
failed with `Permission denied`, so pam_fprintd reported
`GetDevices failed: Failed to execute program net.reactivated.Fprint`.
(`systemctl start fprintd` works; D-Bus activation does not.) The old tree only
worked because fprintd had been started by hand during the debugging session.

Fixed in `build/61-enable-units.sh` (now enables and verifies `fprintd.service`);
enabled on the live new rootfs as well.

### Found later the same boot: `goodix-fp-overlay` was not in the repo

The fingerprint enrolled fine (`enroll-completed`), but pressing the sensor
produced no ring: the overlay binary and its autostart entry were only ever
built/installed on the old trixie tree, never put in `files/`. The clean rootfs
had no `/usr/bin/goodix-fp-overlay`.

Copied the four files from the old tree into `files/` (binary, the XDG autostart
entry, the applications entry with `X-KDE-Wayland-Interfaces`, the systemd user
drop-in `restart.conf`); stage 35 now asserts all four exist. On the live new
rootfs they were copied and the overlay started; lock-screen fingerprint then
worked (ring + unlock, user-confirmed).

**Regenerated 2026-12-15**: `plasma-trixie-20261214.tar.zst` (d2a699e9…) was built
before these two fixes. It was rebuilt from the fixed repo (commit `10614d1` +
`d4a2b26`): 10 stages all rc=0, `62-verify.sh` problems 0, 1558 packages, 141,726
entries; `fprintd.service` enabled and the four overlay files are in the new rootfs.
New snapshot: `plasma-trixie-20261215.tar.zst` (847c95f0…, see below). The 12-14
snapshot is marked superseded in its README.

## Third finding (2026-12-15 evening): root directory owned by mobian → no sensors

Booting the 2026-12-15 build: fingerprint (enrolled via Settings + lock-screen
unlock) worked, but `iio-sensor-proxy` looped with
`No sensors or missing kernel drivers for the sensors. Exiting`.
`/usr/libexec/iio-sensor-proxy -v` showed the SSC reached, the registry sensor
present, but `No 'rotv' sensor available`.

`journalctl` showed the cause:

```
systemd-tmpfiles[477]: Detected unsafe path transition / (owned by mobian) → /var ...
```

The new tree's `/` (and `/etc`, `/usr`) were `mobian:mobian 0777` instead of
`root:root 0755`; `systemd-tmpfiles` then refused to create
`/var/lib/hexagonrpcd/sensors-registry`, the DSP had no registry at boot, and
sensors never appeared. **Both clean rebuilds (2026-12-14 and 2026-12-15) had the
same problem**; the older 1833-package tree (built when the repo was root-owned on
the device) did not.

Cause: the repo had been pushed with `tar -p` from /mnt/d, which carried the
Windows uid 1000 and 0777 modes; stage 30's overlay `tar -xp` then copied those
onto `$ROOT`, `/etc`, `/usr`.

Fix:

- stage 30 extracts the overlay with `--no-same-owner` and forces `/`, `/etc`,
  `/usr`, `/var`, `/home` to root:root 0755;
- stage 62 asserts `/` is root:root 755 and `/etc`, `/usr`, `/var` root:root;
- push the repo with `git archive` (uid 0, modes from the index) instead of
  `tar -p` from the Windows mount.

Verified live on the booted tree: after `chown root:root / /etc /usr` +
`systemd-tmpfiles --create` + reboot, `iio-sensor-proxy` came up and
`HasAccelerometer/HasAmbientLight/HasProximity` are `true`.

**Regenerated again (r2)**: rebuilt from the fixed pipeline (stage 30
`--no-same-owner` + root:root 0755, stage 62 ownership assertion, `git archive`
push; the overlay systemd drop-in stored as
`files/usr/lib/systemd/user/goodix-fp-overlay.restart.conf` because git through
Windows mangled the backslash directory name). 10 stages rc=0, `62-verify.sh`
problems: 0, 1558 packages, `/ root:root 755`, `/etc /usr /var root:root`,
`systemd-tmpfiles --create` in the chroot creates `sensors-registry` with no
unsafe-path warnings, container smoke 0 warnings.
New snapshot: `plasma-trixie-20261215-r2.tar.zst` (496d7b08…, see below).

## r2 build booted on the hardware (2026-12-15 21:35)

`/new-root` was swapped to the r2 build and booted with `fastboot boot`:

| check | result |
|---|---|
| root ownership | `/ root:root 755`, `/etc /usr /var root:root` |
| systemd-tmpfiles warnings | **0** (was 214 in the 847c95f0 build) |
| sensors | iio-sensor-proxy **active**; HasAccelerometer / HasAmbientLight / HasProximity **true**; sensors-registry 611 entries (pre-created in the image) |
| fprintd | enabled + active; `goodix-fp-overlay` running; no print enrolled yet |
| session | Plasma Mobile + maliit keyboard |
| services | greetd/NM/wpa/dbus/logind/ModemManager/hexagonrpcd/81voltd/sdx55-sim all active |
| failed units | grow-rootfs, smartmontools only |
| network | <YOUR_HOTSPOT> hotspot |

## Fourth + fifth findings (2026-12-15 late): mobile data was broken in every clean build

The r2 build had sensors; the r3 build fixed that. But both still had **no mobile
data**, and at boot they asked for a password:

1. **libqmi 1.36 instead of 1.38.** The verified 12-14 tree had local libqmi
   1.38.0-1; the clean builds only got trixie's 1.36.0-1, and with it the patched
   ModemManager 1.24.2 fails every bearer with
   `QMI protocol error (70): 'InvalidOperation'`. Repackaged 1.38.0-1
   (`libqmi-glib5`, `libqmi-proxy`, `libqmi-utils`) from the old tree into
   `$DEBS`; stage 30 installs them before the ModemManager deb; stage 62 asserts
   `libqmi 1.38`.
2. **`China Telecom - CTLTE` password prompt.** NM 1.52 **falls back to the next
   connection on the same device** after an activation fails, even when that
   profile has `autoconnect=no`. At boot CTNET auto-connects while the modem is
   still `enabling` → 4 × `InvalidOperation` → NM tries CTLTE (`apn=ctlte`,
   `password-flags=1`) → password prompt, and the failed activation took the modem
   into MHI recovery (`reset failed / Recovery failed: -25`, then
   `No modems were found`). Stage 60 now **removes every gsm profile except
   CTNET**, requires CTNET's real password (the repo copy is `REDACTED`; set it on
   the build host with `nmcli con mod CTNET gsm.password …`), and sets
   `autoconnect=yes` + `autoconnect-retries=0` (retry forever through the
   boot-time modem race). stage 62 asserts all of that.

Rebuilt as r4: 10 stages rc=0, `62-verify` problems 0, 1558 packages, libqmi
1.38.0-1, only CTNET (password present, autoconnect=yes, retries=0), root:root
0755, 0 tmpfiles warnings in the container. Snapshot: see below.

## Sixth finding (2026-12-15 23:45): CTNET auto-connect + infinite retries breaks the shell

The r4 boot (libqmi 1.38, only CTNET, `autoconnect=yes`, `autoconnect-retries=0`)
had no password prompt, sensors and fingerprint worked — but the modem sat in
`enabling` / `DeviceNotReady` (the known instability, docs/MOBILE-DATA-2026-12-14.md),
so NM fired a failed activation every ~2 s. Each failure raises a notification; the
Plasma Mobile notification popups keep re-creating the mobile-shell
**LockscreenOverlay**, and the result is a desktop that shows only the wallpaper and
swallows every touch (the 12-13 failure mode, back). Confirmed live: setting
`connection.autoconnect no`, removing `autoconnect-retries`, and restarting
`plasma-plasmashell.service` restored the desktop.

**Consequence**: `plasma-trixie-20261215-r4.tar.zst` (2461f425…) is superseded too.
Stage 60 keeps CTNET `autoconnect=no` (no retries line) and stage 62 asserts that;
mobile data is brought up by hand once the modem is ready.

## Seventh finding (2026-12-16 00:10): the local ModemManager deb never installed

Every clean build shipped **Debian's ModemManager 1.24.0-1+deb13u1** instead of the
patched **1.24.2-2 (mhi_net)**. Stage 30 printed

```
installing modemmanager_1.24.2-2_arm64_mhi-net.deb
    but none of the choices are installable:
    [no choices]
```

because that deb (built on forky) `Depends: libc6 (>= 2.42)` and trixie has glibc
2.41. `install_deb` piped apt through `tail -2`, so the pipeline returned 0 and
the stage reported rc=0. The modem then stays `enabling`/`DeviceNotReady`
forever — the "modem will not come up" instability of the 12-14 notes was partly
this.

The old 12-14 tree had a **trixie-built 1.24.2-2** (`Depends: libc6 (>= 2.38)`).
Repackaged it from that tree (`modemmanager_1.24.2-2_arm64_mhi-net.deb`, 1.05 MB,
in `$DEBS`) and verified live on the current rootfs: after installing it and one
reboot the modem was `connected / power on / 49 % / attached` within 2 minutes,
and `nmcli conn up CTNET` brought up `qmapmux0.1 10.7.188.35/29` with the default
route on the cellular interface (no notification storm — CTNET is `autoconnect=no`).

Pipeline fixes: `install_deb` now captures the apt output and **dies** if apt
fails; stage 62 asserts `modemmanager 1.24.2*` and `mhi_net` in the qcom-soc plugin
in addition to `libqmi 1.38`, a single gsm profile and the CTNET settings.

## r5 build booted on the hardware (2026-12-16 12:50)

`/new-root` was swapped to the r5 build (1558 packages, root:root 755, ModemManager
1.24.2-2, libqmi 1.38.0-1) and booted with `fastboot boot`:

| check | result |
|---|---|
| desktop / touch / Chinese keyboard / lock-screen fingerprint | **user-confirmed all normal** |
| modem | `connected`, power on, signal 44 %, packet service attached (within 2 min) |
| CTNET | connected; `qmapmux0.1 10.5.124.149/30`, default route via 10.5.124.150 |
| cellular data | TCP to `cn.bing.com:443` with `SO_BINDTODEVICE=qmapmux0.1` succeeded |
| password prompt / storm | none; NM auto-activated CTNET once (2 log lines), no retries line |
| sensors / fprintd | iio-sensor-proxy active, fprintd active, overlay running, 0 tmpfiles warnings |
| failed units | grow-rootfs, smartmontools, + 2 (same as the other trixie boots) |

## Eighth finding (2026-12-16 13:10): `autoconnect=no` is not a valid NM keyfile value

Booting r5 again (modem stuck in `enabling`/`DeviceNotReady`), every ~2 s the shell
showed **“连接 CTNET 已禁用”** and the NM log had `policy: auto-activating connection
'CTNET'` despite the keyfile saying `autoconnect=no`. The reason was in the journal:

```
keyfile: connection.autoconnect: 无效设置：键文件包含键“autoconnect”，其值无法解析。
```

NetworkManager keyfile booleans are `true`/`false`; `yes`/`no` is rejected and the
setting falls back to its default (autoconnect **yes**). Stage 60 had written
`autoconnect=no` — so the “disable autoconnect” fix never took effect. On the first
r5 boot the modem happened to be ready, so CTNET auto-connected and it looked fine;
with the modem in `enabling` the same invalid value produced the notification storm
again.

Fix: stage 60 writes `autoconnect=false`; stage 62 asserts that and also rejects
`autoconnect*=yes|no|on|off|1|0` in any keyfile. Verified live: `nmcli con mod
CTNET connection.autoconnect no` rewrites the keyfile to `autoconnect=false`, the
auto-activation loop stops (0 in 10 s) and the popups stop.

**Consequence**: `plasma-trixie-20261215-r5.tar.zst` (a9f71c81…) carries the invalid
value and is superseded; rebuild as r6.

## r6 build booted on the hardware (2026-12-16 19:20)

`/new-root` was swapped to the r6 build (1558 packages, root:root 755, ModemManager
1.24.2-2, libqmi 1.38.0-1, CTNET `autoconnect=false`) and booted with `fastboot boot`:

| check | result |
|---|---|
| keyfile | `autoconnect=false`; **0** invalid-key warnings |
| NM | 1 auto-activation (Wi-Fi only); **0 CTNET lines**; qrtr3 disconnected (manual by design) |
| modem | `connected`, power on, 0 DeviceNotReady |
| manual CTNET | `nmcli conn up CTNET` → `qrtr3:connected:CTNET`, `qmapmux0.1 10.9.136.130`; cellular-bound TCP to `cn.bing.com:443` OK |
| sensors / fprintd | iio-sensor-proxy active, overlay running, fprintd active (shortly `activating` right after boot), 0 tmpfiles warnings |
| failed units | 2 (same as the other trixie boots) |

## Ninth finding (2026-12-16 19:50): the libqmi upgrade silently removed qcom-phone-utils → no Bluetooth

r6 booted with everything the user checked except Bluetooth: `bluetoothctl list`
→ `No default controller available`; `hciconfig hci0` → `DOWN RAW`,
`BD Address 00:00:00:00:5A:AD`, `hciconfig hci0 up` → `Operation not supported`.

`dpkg` showed `qcom-phone-utils 0.4.2` in **`deinstall ok config-files`** with the
files gone. The apt history explains it (stage 30, 10:47:04):

```
Commandline: apt-get install -y ... /tmp/debs/libqmi-glib5_1.38.0-1_arm64.deb
Remove: libqmi-proxy:1.36, modemmanager:1.24.0, qcom-phone-utils:0.4.2, libqmi-utils:1.36
```

Installing `libqmi-glib5` 1.38 **on its own** made apt remove the reverse
dependencies that still wanted the 1.36 set — including `qcom-phone-utils`, which
ships `/usr/bin/bootmac`, `90-bootmac-bluetooth.rules` and
`bootmac-bluetooth.service`. Without it hci0 never gets a MAC and BlueZ rejects it.
The other removed packages were later reinstalled (libqmi 1.38 proxy/utils,
ModemManager 1.24.2), qcom-phone-utils was not.

Verified live: `apt-get install -y qcom-phone-utils` + `bootmac --bluetooth` →
hci0 `02:00:AA:BB:CC:DD` `UP RUNNING`, `btmgmt info` 1 controller, `bluetoothctl`
lists it and a scan finds devices.

Fix: stage 30 installs the three libqmi debs in **one apt transaction** (no
reverse-dependency removal) and re-installs qcom-phone-utils if it is still missing;
stage 62 asserts qcom-phone-utils + `/usr/bin/bootmac` +
`bluetooth.target.wants/bootmac-bluetooth.service`.

## r7 build booted on the hardware (2026-12-16 20:30)

`/new-root` swapped to r7 (1558 packages, qcom-phone-utils installed) and booted
with `fastboot boot`:

| check | result |
|---|---|
| Bluetooth | bootmac-bluetooth.service active; hci0 `02:00:AA:BB:CC:DD` `UP RUNNING`; `btmgmt info` 1 controller; `bluetoothctl list` shows it |
| NM | CTNET `autoconnect=false`; 0 invalid-key warnings; 0 CTNET lines; 1 auto-activation (Wi-Fi) |
| modem | **this boot: `disabled` / power off** (known intermittent bring-up; no data test possible this boot) |
| sensors / fprintd | iio-sensor-proxy active, fprintd active, overlay running, 0 tmpfiles warnings |
| root | `/ root:root 755`, ModemManager 1.24.2-2, libqmi 1.38.0-1 |

After one `reboot bootloader` + `fastboot boot` (2026-12-16 20:40): modem
`connected / power on / attached` (0 DeviceNotReady); manual `nmcli conn up CTNET`
→ `qrtr3:connected:CTNET`, `qmapmux0.1 10.19.218.117`, cellular-bound TCP to
`cn.bing.com:443` OK; 0 invalid-key warnings, 1 auto-activation (Wi-Fi);
Bluetooth controller registered (02:00:AA:BB:CC:DD, btmgmt 1 item; the controller
is powered off until `bluetoothctl power on`).

## Snapshot (final: 2026-12-16 r7)

| item | value |
|---|---|
| file | `plasma-trixie-20261216-r7.tar.zst` |
| location | `D:\oneplus8pro-snapshots\Plasma-Trixie-2026-12-16-r7\` and `/new-root-prev7/srv/build/` on the device |
| size | 1,887,124,449 B (1.76 GiB) |
| sha256 | `73726b5bc6be5b56f70c8bc7fc8531f90187c5f64f9a1e450dc2e90777938551` |
| integrity | `zstd -t` OK; sha256 identical on the device and on D:, `sha256sum -c` OK |
| unc. | 5,743,226,880 B, 142,311 entries |

Superseded: r1 (847c95f0), r2 (496d7b08), r3 (ef90db95), r4 (2461f425),
r5 (a9f71c81), r6 (60cde568), `plasma-trixie-20261214.tar.zst` (d2a699e9).

Excluded (contents only, directories kept): `/proc`, `/sys`, `/run`, `/tmp`,
`/var/log/journal`, `/var/cache/apt/archives`. All rebuild on boot.

Restore: `zstd -dc plasma-trixie-20261216-r7.tar.zst | tar -C /mnt -xpf -` from a
rescue environment, never over a root you are currently running from.

**Credentials**: the snapshot contains the real Wi-Fi and APN credentials. Do not
publish it as-is.

## Not done here

- `90-switch.sh` (P4, default boot switch).
- two audio by-ear confirmations; suspend/resume on trixie.

The r5 build has been booted on the hardware (see above); the P3/P4 items above
are the only acceptance work left.

## r8 build (2026-12-17)

Full pipeline (stages 10 … 62, including 42 flatpak, 43 waydroid, 45 camera) ran
on the device into `/srv/build/root`. Outcome: `62-verify.sh` problems: 0,
**1818 packages**. Snapshot on D:
`Plasma-Trixie-2026-12-17-r8\plasma-trixie-20261217-r8.tar.zst`
(3,161,355,397 B, sha256 `d4119644797bfd2e6dceb6e7b945b106337c62ac93ed1a940fb669ac8e301136`).
**r8 was swapped into `/new-root` and booted 2026-12-17 23:10** (1818 packages,
kscreenlocker md5 `e3ba6587…`, greeter Top, flatpak USTC + 103 M appstream,
waydroid container active, geoclue 2.7.2, modem connected with `2g,4g`/preferred
4g). The old r7 tree at `/new-root-r7` was deleted 2026-12-17 23:30 (r7 snapshot on D: is the rollback); sda23 now 31G used / 178G free.

Issues fixed during this build:

- **security.debian.org** was 4–14 KB/s from the phone (USTC 3.5 MB/s). Stage 15 now
  uses the mirror's `debian-security` (USTC; 0.57 MB/s) and only falls back to
  security.debian.org for `deb.debian.org`.
- **flatpak AppStream** fetch stalled (staging 3.4 M, 0 KB/s). The live system's
  `/var/lib/flatpak/appstream` (103 M) was copied into the build root; stage 42 then
  passed.
- **waydroid**: images came from the local zips (`/var/tmp` → system/vendor 20260927)
  in `/var/lib/waydroid/images`. `waydroid init` raced the preinstalled-images
  symlink (`/usr/share/waydroid-extra/images`) and started an OTA download; it was
  killed and the stage's image/cfg check passed.
- **world-writable directories from the Windows tar**: `/usr/local` was 775 and 22
  dirs (usr/bin, usr/lib, usr/share, etc/pam.d, etc/systemd, …) were 777. `/usr/bin`
  and `/usr/local` are PATH entries → `adduser` failed with
  `Insecure directory in $ENV{PATH}` → flatpak, greetd and
  plasma-discover-backend-flatpak stayed half-configured → stage 62 failed on
  flatpak. Fix: stage 30 chmods every world-writable dir under usr/ and etc/ (and
  var/, except var/tmp) to 755; stage 61 runs `dpkg --configure -a` before enabling
  units. After the chmod on the existing build root, all three packages configured
  and stage 62 passed.

## r9 build (2026-12-18)

Second full pipeline build on the device (stages 10 … 62, 62-verify problems: 0,
1818 packages). Snapshot:
`Plasma-Trixie-2026-12-18-r9\plasma-trixie-20261218-r9.tar.zst`
(3,161,821,882 B, sha256 `15fe331b…`). Swapped into `/new-root` and booted
21:31:39; the r8 tree is kept at `/new-root-r8`.

r9 = r8 + the 2026-12-18 fixes: spacebar 6.3.4 (bearer loop), plasma-dialer
6.3.5 (Speaker/Mute toggle), sdx55-callaudiod CallAudio activation (+ volume keys
via the PipeWire sink), modem-lte-only `-m any`, timezone Asia/Shanghai,
etc/pam.d + etc/fstab permissions, USTC `.flatpakrepo`.

Build fixes found in r9:

- **modemmanager deb**: the D: `Forky-Working-2026-12-12\patched-debs`
  `modemmanager_1.24.2-2_arm64_mhi-net.deb` needs `libc6 (>= 2.42)` but trixie
  has 2.41 → stage 30 failed. Repacked the installed trixie build
  (`dpkg-repack` on the live r8, `Depends libc6 (>= 2.38)`) into
  `/srv/build/debs/modemmanager_1.24.2-2_arm64_mhi-net.deb`.
- **flatpakrepo**: USTC mirrors the flatpak repo but serves no `.flatpakrepo`;
  SJTU's redirects to dl.flathub.org and the remote-add stalled ~5 min. Saved
  SJTU's file with `Url=https://mirrors.ustc.edu.cn/flathub/` in
  `build/flathub-ustc.flatpakrepo` (GPGKey kept) and stage 42 adds from it.
- **appstream**: `flatpak update --appstream` wiped the pre-seeded 103 M tree and
  crawled at ~13 KB/s (USTC's config still redirects to dl.flathub.org). Stage 42
  now skips the download when `appstream/flathub/aarch64/active` exists.
- **CallAudio activation clobbered**: callaudiod (pulled by plasma-mobile-phone
  in stage 40) installs its own `/usr/share/dbus-1/services/…service` pointing
  at `/usr/bin/callaudiod`, overwriting the stage-30 overlay. Stage 40 now
  re-installs the repo file after the package. Stage 62 caught this in r9.
- **world-writable /etc**: etc/pam.d/kde, kde-smartcard, kde-fingerprint and
  etc/fstab came from the Windows tar as 0777. Stage 30 normalizes etc/pam.d and
  chmods etc/fstab 0644; stage 62 now fails on any world-writable file under /etc.
- **BOM**: `40-desktop.sh` / `62-verify.sh` had a UTF-8 BOM from PowerShell
  `Set-Content` → stage 40 logged `#!/bin/sh: not found`; stripped.
- pre-seeded from the live r8: apt cache (485 → 608 debs), flatpak appstream
  (103 M), waydroid images (1.9 G + 403 M) with the preinstalled symlink →
  `waydroid init` took 30 s instead of a download; stage 45 camera build-deps
  were fast (USTC debian-security).

## Kernel rebuild & suspend (2026-12-18)

Base: `https://gitlab.nura.eco/soc/qualcomm-sm8250/linux` tag `sm8250-7.2.0_git20261010`
(253.7 MB tar.gz) + the Nura `kernel-patches/` (232, applied with `patch -p1`, 0 failed)
+ two patches added here:

- `patches/kernel-pcie-qcom-wake-armed.patch` — the 0173 WAKE# handler only reports
  `pm_wakeup_event()` when the controller armed that IRQ (`pcie->wake_armed`).
- `patches/kernel-ath11k-wow-oneplus.patch` — select `ATH11K_PM_WOW` for
  `oneplus,instantnoodlep` (no DMI on this ARM phone) and skip `ath11k_hif_suspend()`
  in `ath11k_core_suspend_wow()` (MHI out of M3, as Nura 0237 does in
  `ath11k_wow_op_suspend()`).

Build: `make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j12 Image dtbs` (10m11s,
Image 47.3 MB / Image.gz 15.1 MB), `make -j12 modules` (614, `INSTALL_MOD_STRIP=1`,
18 MB). Content of the running kernel config was taken from `/proc/config.gz`
(`CONFIG_LOCALVERSION=""`, release `7.2.0` so the module vermagic matches).

Boot image: v2 header, page 4096; kernel Image.gz replaced, switchroot ramdisk and the
dtb (md5 unchanged) kept; `fastboot flash boot_a trial-plasma-0172.img`.

What was wrong and fixed:

1. the running #114 kernel had no 0172 (`mhi_pci_generic` lacked
   `device_set_wakeup_enable`), so the modem was not a wakeup device; the rebuilt
   module sets `0002:01:00.0/power/wakeup = enabled`.
2. the 0173 WAKE# handler called `pm_wakeup_event(dev, 2000)` on every edge, and the
   WLAN link down/up pulls WAKE# → ~2 s wake. Guarded with `wake_armed`.
3. ath11k's WoW pm policy came only from the DMI quirk list (Lenovo laptops); no DMI
   on the phone → default power-down path → MHI reset + firmware reload every suspend.
   Added the `oneplus,instantnoodlep` compatible check.
4. `ath11k_core_suspend_wow()` still called `ath11k_hif_suspend()` (MHI M3) — Nura 0237
   only patched `ath11k_wow_op_suspend()`. Removed it as well.
5. `modem-wakeup-off.service` (old workaround, stage 30/61 and files/) disabled the
   SDX55/MHI wakeup before every suspend, undoing 0172 → modem disappeared from
   ModemManager after the 2026-12-18 22:53 suspend. Unit + script removed from files/
   and stage 30 / 61 / 62.

Verified: with `nmcli con modify OnePlusrt 802-11-wireless.wake-on-wlan magic`, WiFi and
modem PCI wakeup enabled, the modem-wakeup-off unit gone: `PM: suspend entry (s2idle)`
→ 20 s → RTC alarm wakes; wakeup_sources shows only the RTC; `mhi mhi0` M3→M0,
`mmcli` still connected; no MHI recovery/resume errors.

Note: non-interactive `nmcli con up OnePlusrt` fails with
`no-secrets: No agents were available` (disconnects WiFi); the wake-on-wlan setting is
persisted in the connection profile (0x8 = magic).