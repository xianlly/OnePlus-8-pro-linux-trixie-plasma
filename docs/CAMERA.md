# Camera: current state, what is wrong, and how to fix it

**Status: partially working. Parked deliberately — this document records what was
measured so the next person does not have to rediscover it.**

> **2026-12-16: fixed on the trixie/Plasma build.** The kernel already has the Nura
> drivers (imx689 / imx586 / s5k3m5 / imx471 + the VCMs, qcom_camss); the user space
> now comes from the Nura camera stack: **libcamera 0.8.0** with the 17 Nura
> libcamera patches (sensor properties, contrast autofocus, phase-detection AF,
> nearly-grey AWB) and the 16 softisp tuning YAMLs, plus **plasma-camera**
> (`build/45-camera.sh`, patches in `patches/libcamera/`, tuning in
> `patches/libcamera-tuning/`). Verified on the device: `cam -l` lists the 5
> cameras with their tuning files, and plasma-camera streams the main imx689 at
> 4000x3000 with AF running. The notes below record the earlier forky state.

On a real device the camera does open and stream through libcamera (PipeWire
exposes it as "Qualcomm Camera Subsystem"; Megapixels and GNOME Snapshot are
installed). Three problems remain:

| Problem | Root cause | Fixable with config? |
|---|---|---|
| Colours are wrong | no `imx689.yaml` tuning data → libcamera falls back to `uncalibrated.yaml`; libcamera 0.7.2 also has no sensor helper for `imx689` | **no** — needs calibration data / code |
| Focus is wrong | the VCM works and is controllable, but nothing drives it: the `simple` soft-ISP has no autofocus algorithm for this sensor, so the lens stays parked at its default position | partially — a fixed focus can be set |
| Audible click at every boot | something enumerates all five cameras at boot, powering each sensor + VCM + OIS once; with `ramp=N` the lens snaps to the target | likely — see below |

## Evidence

### Colours

```
ipa_proxy.cpp:196  Configuration file 'imx689.yaml' not found for IPA module 'simple',
                   falling back to '/usr/share/libcamera/ipa/simple/uncalibrated.yaml'
soft_simple.cpp:104  IPASoft: Failed to create camera sensor helper for imx689
camera_sensor_properties.cpp:548  No static properties available for 'imx689'
camera_sensor_legacy.cpp:502  'imx689 20-001a': No sensor delays found in static properties
```

`/usr/share/libcamera/ipa/` ships only `mali-c55`, `rkisp1`, `rpi`, `simple`,
`vimc`. There is **no** imx689 tuning file anywhere in the port tree (pmaports,
the device-support package, or the vendor snapshot). Without it there is no CCM,
no per-illuminant AWB, and black level / gain models are guesses — so colours are
wrong by construction, not by a small margin.

### Focus

```
$ v4l2-ctl -d /dev/v4l-subdev25 --list-ctrls        # ak7375 20-000c
  focus_absolute 0x009a090a (int) : min=0 max=4095 step=1 default=0 value=0
```

The motor answers, the range is there, and the value has never moved from 0.
The imx689 subdev exposes exposure / gain / blanking / test pattern but **no
focus control** — autofocus lives in the IPA, and the `simple` IPA has no AF
implementation for this sensor.

### Boot click

Timeline from `dmesg`:

```
[0.21s] vreg_l7c_cam_vcm0_2p85: Setting 2856000-3104000uV     ← VCM rail on
[1.50s] lc898128 20-0024: firmware 011b020b, follows 20-001a  ← OIS initialised
```

Something brings the camera hardware up at boot even though no application uses
it. The candidate is WirePlumber's libcamera monitor: the device-support package
installs
`/etc/wireplumber/wireplumber.conf.d/60-oneplus-instantnoodlep-cameras.conf`,
which names five cameras (main, ultrawide, telephoto, colour-filter, front) — and
the monitor enumerates them, which powers each module once.

Runtime PM does settle afterwards (`power/runtime_status` is `suspended` for
`imx689`, `imx586` and the OIS controller), so this is a one-off actuation at
boot, not continuous drain.

The audible part comes from the VCM:

```
$ cat /sys/module/ak7375/parameters/ramp          → N
$ cat /sys/module/ak7375/parameters/ramp_delay_us → 0
/etc/modprobe.d/ak7375.conf : options ak7375 ramp=0
```

With ramping disabled the coil snaps to each target instead of gliding — audible
at probe time, and coarse during any focus step.

## Already applied

The ramp is enabled and paced (runtime and persistent):

```sh
# /etc/modprobe.d/ak7375.conf
options ak7375 ramp=Y ramp_delay_us=5000
```

`ramp` is a **boolean** despite the numeric-looking `ramp=0` in the old file:
writing `Y`, `1` or `1000` reads back as `Y`; `255` is rejected. Verify with
`cat /sys/module/ak7375/parameters/ramp`.

This should make the boot actuation quieter, but it has **not** been confirmed by
ear yet: it only takes effect at probe time, i.e. after a reboot.

## How to proceed later

### 1. Colours — tuning data (the real work)

libcamera's `simple` pipeline needs a per-sensor YAML with, at minimum:

- black level per colour channel
- colour correction matrices (per illuminant)
- AWB gains per illuminant
- optionally lens-shading tables and a noise model

Sources, in increasing effort:

1. steal/adapt tuning from a comparable Sony sensor that is already calibrated
   (as a starting point only — CCMs are module-specific);
2. extract the vendor tuning from the phone's own `odm`/`vendor` partitions
   (Android camera HAL ships per-module calibration);
3. calibrate manually: shoot a colour chart under known illuminants and fit the
   CCM and AWB gains.

Drop the result at `/usr/share/libcamera/ipa/simple/imx689.yaml`. In addition,
`IPASoft: Failed to create camera sensor helper for imx689` means gain/exposure
are not modelled correctly; that needs a sensor helper in libcamera itself
(a C++ addition), which newer libcamera releases may or may not provide — check
upstream before writing one.

### 2. Focus — two options

- **Cheap**: pick a hyperfocal-ish default and set `focus_absolute` when a stream
  starts (a small helper or a PipeWire/libcamera option). Fixes "everything is
  blurry" without any algorithm work.
- **Proper**: implement/port a contrast-AF algorithm for the `simple` pipeline, or
  use a camera application that runs its own AF against `focus_absolute`
  (Megapixels can do manual focus; check whether it exposes it for this sensor).

### 3. Boot click — three levers, in order of preference

1. keep `ramp=Y` (already applied) and judge by ear after a reboot;
2. stop the enumeration at boot: disable WirePlumber's libcamera monitor, so
   nothing powers the cameras until an application asks. Cost: applications that
   reach the camera through PipeWire lose the device; Megapixels, which talks to
   libcamera directly, should still work — verify before committing to this;
3. lazy-load the camera drivers (`blacklist imx689 imx586 imx471 s5k3m5 gc5035
   ak7375 lc898217xc` plus an on-demand `modprobe` when a camera app starts).
   Most invasive, needs a wrapper or a udev/systemd trigger.

## Reproducing the diagnosis

```sh
# which sensors and drivers are up
lsmod | grep -E 'imx|s5k|gc5|ak7375|lc898|camss'
dmesg | grep -iE 'camss|imx689|ak7375|lc898|vcm' | head -30

# the controls the VCM exposes
for s in /dev/v4l-subdev*; do
  n=$(cat /sys/class/video4linux/$(basename $s)/name 2>/dev/null)
  case "$n" in *ak7375*) echo "$s $n"; v4l2-ctl -d "$s" --list-ctrls;; esac
done

# the libcamera side
journalctl -b | grep -iE 'imx689|IPAProxy|IPASoft|CameraSensor'
fuser -v /dev/video0
```

`v4l-utils` (for `v4l2-ctl`) is **not** installed by default; `apt-get install
v4l-utils` when needed.

## Cameras enumerated

| Camera | i2c device | Node name in PipeWire |
|---|---|---|
| Main | `cci@ac4f000/i2c-bus@0/camera@1a` (`imx689`) | `…camera_1a` |
| Ultrawide | `cci@ac4f000/i2c-bus@1/camera@10` (`imx586`) | `…camera_10` |
| Telephoto | `cci@ac50000/i2c-bus@0/camera@2d` | `…camera_2d` |
| Colour filter | `cci@ac4f000/i2c-bus@1/camera@37` | `…camera_37` |
| Front | `cci@ac50000/i2c-bus@1/camera@10` (`imx471`) | `…camera_10` |

Two AK7375 VCMs are present (`20-000c`, `21-000f`); the OIS controller is
`lc898128` at `20-0024`.
