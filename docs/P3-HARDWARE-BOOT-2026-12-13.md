# First hardware boot of the clean Plasma rootfs (2026-12-13)

How it was booted, what worked, what broke, and which of those were build
defects fixed in this session.

## Method

`fastboot boot trial-plasma-switchroot.img` — the image is **never flashed**, so
a power cycle always returns to the working Phosh system. The image's init mounts
`/dev/sda23` and `switch_root`s into **`/new-root`**, so the built tree was moved
there (`mv /srv/build/root /new-root`, same filesystem).

Kernel inside the trial image is byte-identical to the known-good
`boot-m1-mobian.img` kernel (15,208,655 B, sha256 `2f7d681a…`).

## What worked

| layer | evidence |
|---|---|
| kwin_wayland on DRM | `kwin_wayland_drm` took connector `DSI-1`, `Connected`, dpu hardware revision `0x60000000` |
| touch | the mobile shell's onboarding wizard was fully interactive |
| audio | ALSA card `OnePlus 8 Pro` (sm8250, 1289 controls), WirePlumber sink *Speaker playback* and source *Stereo Microphones* |
| Wi-Fi | ath11k loaded `qca6390 hw2.0`, `wlp1s0` up, DHCP + SSH |
| fingerprint stack up to the daemon | `qsee-supplicant` active, `qsee-app-loader@gfp9608` active, `/dev/goodix_fp` present |
| backlight | `ae94000.dsi.0` at 2047/2047 — the "black screen" below was never the panel |

## What broke, and why

### 1. `plasma.desktop` cannot work in this image (fixed in the build)

```
plasmashell: starting invalid corona "org.kde.plasma.desktop"
plasma-plasmashell.service: Main process exited, code=exited, status=1/FAILURE
```

The corona lives in the **plasma-desktop** package (464 extra packages), which
this image does not install. Stage 40 now removes that session file and boots
**Plasma Mobile** instead (`plasma-mobile` provides `startplasmamobile` and the
`org.kde.plasma.mobileshell` shell package, whose corona name matches).

### 2. The mobile shell swallows every tap (upstream, not fixed)

On the shell's first start:

```
raiselockscreenplugin: Unable to set overlay: unable to get wayland window
raiselockscreenplugin: Unable to raise overlay: window is not initialized for
                       lockscreen overlaying, trying anyway...
raiselockscreenplugin: Attempting to raise overlay: ActionDrawerWindow(...) false
```

The leftover full-screen layer swallows input: the power menu opens, volume keys
beep, nothing on screen can be pressed. A real lock/unlock cycle clears it.
Things that were tried and **do not** clear it: disabling `Autolock`/
`LockOnStartup`, removing the CTNET notification storm, restarting the shell at
25 s or after several minutes. Removing the top status-bar containment does
remove the plugin, at the cost of the whole status bar.

The shell also segfaults on its own every few minutes
(`coredumpctl`: SIGSEGV, `si_code: SI_TKILL` through
`KCrash::defaultCrashHandler`, i.e. a self-triggered abort).

This is the same upstream block recorded in `docs/HANDOFF-PLASMA.md` §七, now
localised to the panel applet's `LockscreenOverlay`. A real fix needs the applet
rebuilt from source with a patched QML, or a newer Plasma Mobile.

### 3. `oneplus-ota-fetch` blocked the whole boot (fixed in the build)

`Type=oneshot`, `TimeoutStartUSec=infinity`, `WantedBy=multi-user.target`: it
downloads ~40 MB from the OnePlus OTA server, so minutes after boot both targets
were still `inactive` and every unit ordered after them was queued forever
(`Job 7 graphical.target start waiting`). Stopping it made `multi-user.target`
and `graphical.target` active immediately. Its outputs are already in the image
(sensor tree = 716 files, `gfp9608.mbn`, `dsp/sdsp`); only the acdb voice
calibration is missing. Stages 30/61 now disable it.

### 4. `hexagonrpcd-sdsp` never started (fixed in the build)

The support package's drop-in `writable-registry.conf` overrides `ExecStart` to
`/usr/libexec/hexagonrpc/hexagonrpcd`, which is where Debian's hexagonrpcd
package puts it — but this image ships the 0.5.0 version **stub** (owns no files)
plus the musl binary at `/usr/bin/hexagonrpcd`. Result: 112 restarts,
`status=203/EXEC`, no sensors. Fixed by providing
`/usr/libexec/hexagonrpc/hexagonrpcd` as a symlink; the daemon then logs
`Starting … (INIT_ATTACH_SNS) on /dev/fastrpc-sdsp` and stays active.

### 5. The clock was 1970, so every TLS connection failed (fixed in the build)

```
timedatectl: System clock synchronized: no   NTP service: n/a
python3 urllib https://… → CERTIFICATE_VERIFY_FAILED: certificate is not yet
                            valid or the system clock is incorrect
python3 urllib http://…  → 200 OK
```

`apt-get install` retried the same downloads hundreds of times. The image had no
time daemon at all. Stage 30 now installs `systemd-timesyncd`, stage 61 enables
it, and the image's apt sources default to **http** (Debian archives are
signature-verified, so integrity does not depend on TLS).

### 6. `modem-wakeup-off.service` had a shell redirect in a unit file (fixed)

`After=mhi_pci_generic 2>/dev/null` — rejected by systemd. Removed; only
`Before=sleep.target` matters.

### 7. Not a defect: the modem is locked by the SIM PIN

```
Status | lock: sim-pin2   state: disabled   power state: off
```

The SIM is PIN-locked, so the modem never powers up and CTNET can never
activate. Mobile data and calls need the PIN entered once. This also explained a
notification storm: CTNET retried every 2 s, each failure raised a notification,
and each notification popup stacked another overlay. Stage 60 sets
`autoconnect=false` on CTNET so the storm cannot happen; mobile data is a
deliberate manual action until the modem power-up is understood.

## Container-vs-hardware note

`grow-rootfs` fails while the root is a **subdirectory** of the filesystem
(`findmnt` reports `/dev/sda23[/new-root]`, resize2fs cannot parse it), and
`dsp-firmware` fails because the trial image's cmdline has no
`androidboot.slot_suffix`. Both are artefacts of the trial boot, not of the
image; a real switch puts the filesystem root at `/` and carries the full
cmdline.
