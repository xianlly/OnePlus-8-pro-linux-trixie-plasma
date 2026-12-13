# Desktop-shell session: what is verified (2026-12-13, late)

The mobile shell cannot be used on this build (`docs/P3-HARDWARE-BOOT-2026-12-13.md`
§2), so the same rootfs was given the desktop session instead:

```sh
apt-get install -y plasma-desktop          # 170 new packages, 1411 total
# /etc/greetd/config.toml: command = the Exec= of /usr/share/wayland-sessions/plasma.desktop
systemctl restart greetd
```

`plasma.desktop` starts `plasmashell` with the `org.kde.plasma.desktop` corona,
which this time exists — no `invalid corona` error, the shell comes up and the
screen is interactive.

## Verified on the hardware

| item | evidence |
|---|---|
| GPU / compositor | `kwin_wayland` takes DSI-1, `plasmashell` runs, no crash loop |
| **touch** | desktop shell is interactive — tapping and swiping work |
| **audio** | PipeWire sink *内置音频 Speaker playback* at volume 0.60; `pw-play bell.oga` and `complete.oga` were **heard** |
| **volume keys** | pressing them changes the volume — confirmed by ear |
| Wi-Fi | `wlp1s0` connected, DHCP, SSH |
| backlight | `ae94000.dsi.0` 2047/2047 |

## Partially working

| item | state |
|---|---|
| sensors | `net.hadess.SensorProxy` exposes `HasAccelerometer=true`, `HasAmbientLight=true`, `HasProximity=true`, but `AccelerometerOrientation="undefined"` and the log says `'registry' sensor unavailable after 30s, is hexagonrpcd running?` + `Mount matrix provided by firmware is all 0`. The DSP is running (`remoteproc0 slpi state=running`), the registry was copied in by hand (604 files → 1212) and the daemon restarted — still no valid orientation. Likely needs `dsp-firmware` to run before `hexagonrpcd` at boot, which only happens with the full cmdline (see P3 §7). |
| fingerprint | `qsee-supplicant` and `qsee-app-loader@gfp9608` active, `/dev/goodix_fp` present, `uinput-goodix` input device present — but `fprintd` cannot take `net.reactivated.Fprint`: starting the unit while the D-Bus activation also starts it gives `Failed to get name`, and a manual `busctl … GetDevices` is `Access denied`. This is the documented "two instances fight for the bus name" trap plus a polkit policy that has not been written yet. Enrolment/unlock is **not** verified. |
| mobile data / calls | blocked: `Status | lock: sim-pin2   state: disabled   power state: off`. The SIM PIN has to be entered once; until then `CTNET` can never activate (and its retry storm is what amplified the tap bug). |

## Changes that exist only in the running rootfs

These were applied by hand to get a usable screen tonight and are **not** all in
the build scripts yet:

- `apt-get install plasma-desktop` (170 packages);
- `/etc/greetd/config.toml` runs the desktop session (backup:
  `config.toml.mobile-bak`);
- `/usr/libexec/hexagonrpc/hexagonrpcd` → `/usr/bin/hexagonrpcd` symlink;
- sensor registry copied from `/usr/share/qcom/.../sensors/persist/registry`;
- clock set by hand (the image has no time daemon — fixed in the build since);
- apt sources switched to http (the image default is now http too).

## Snapshot of this state

| item | value |
|---|---|
| file | `plasma-desktop-20261213.tar.zst` |
| location | `D:\oneplus8pro-snapshots\Plasma-Desktop-2026-12-13\` |
| size | 2,176,074,282 B (2.0 GiB), source 5.6 GiB, 1411 packages |
| sha256 | `2bd7f817df4180c527ff1643991e371de1e0da9815c3a90c20a39a7174b44871` |
| verification | `sha256sum -c` OK on the PC copy |

It contains the live NetworkManager profiles (Wi-Fi PSK, APN password) — do not
publish it as it stands.

## Still open

1. The mobile shell (upstream `LockscreenOverlay` + plasmashell SIGSEGV).
2. Auto-rotation: needs a valid accelerometer orientation.
3. Fingerprint enrolment and unlock.
4. SIM PIN → mobile data, SMS, VoLTE.
5. Sleep/wake on this session (untested; `modem-wakeup-off` is enabled).
6. trixie control build (`SUITE=trixie`), to see whether Plasma Mobile 6.3.6
   behaves — at the cost of iio-sensor-proxy 3.7 instead of 3.9.
