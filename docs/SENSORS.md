# Sensors: how all four of them are made to work

Goal: accelerometer **and** ambient light **and** proximity **and** compass, from
the SSC (sensor DSP) on a VoLTE-era OnePlus 8 Pro, exposed through
`iio-sensor-proxy` over D-Bus.

Result on a real device:

```
=== Has accelerometer (orientation: normal, tilt: tilted-down)
=== Has ambient light sensor (value: 152.8, unit: lux)
=== Has proximity sensor (near: 0)
=== Has compass (heading: unset)
    Light changed: 160.8 (lux)
    Compass heading changed: 332.90 → 333.13
```

## The four conditions — all of them are required

### 1. `fastrpc` user/group + the udev ownership rule

`hexagonrpcd-sdsp.service` runs as `User=fastrpc`. On a stock Mobian/Debian
install the user may not exist, in which case systemd fails with `217/USER` and
the unit restarts forever (we saw `restart counter is at 197`), while the device
nodes stay `root:root 0600`:

```sh
useradd --system -g fastrpc -d /var/lib/hexagonrpcd -s /usr/sbin/nologin fastrpc
# files/usr/lib/udev/rules.d/60-hexagonrpcd.rules
SUBSYSTEM=="misc", KERNEL=="fastrpc-*", OWNER="fastrpc", GROUP="fastrpc", MODE="660"
```

Result: `/dev/fastrpc-sdsp` becomes `crw-rw---- fastrpc:fastrpc`.

### 2. The OnePlus OTA sensor configuration tree must be present

`hexagonrpcd` is started with the default `-R /usr/share/qcom/` and serves that
tree to the DSP. Without it the DSP has no sensor definitions at all:

| | files under `/usr/share/qcom` |
|---|---|
| before | **10** |
| working (from the OnePlus OTA) | **716** |

Layout: `/usr/share/qcom/sm8250/OnePlus/instantnoodlep/{sensors/persist,sensors/config,sns_reg.conf,dsp/sdsp}`.

`oneplus-ota-fetch.service` installs it from your own phone's OTA data.

### 3. `iio-sensor-proxy` **3.9**, not 3.7

The version determines which SSC sensor types are understood:

| version | `ssc-accel` | `ssc-proximity` | `ssc-light` | `ssc-compass` |
|---|---|---|---|---|
| 3.7 (Debian trixie) | ✓ | ✓ | ✗ | ✗ |
| **3.9 (Debian forky)** | ✓ | ✓ | ✓ | ✓ |

That is the whole reason ambient light and compass were dead in earlier
snapshots. The udev rule must also *declare* the types:

```sh
# files/usr/lib/udev/rules.d/90-iio-sensor-proxy-proximity-sensor-enable.rules
ACTION=="remove", GOTO="iio_sensor_proxy_end"
SUBSYSTEM=="misc", KERNEL=="fastrpc-adsp*", ENV{IIO_SENSOR_PROXY_TYPE}+="ssc-accel ssc-proximity ssc-light ssc-compass"
SUBSYSTEM=="misc", KERNEL=="fastrpc-sdsp*", ENV{IIO_SENSOR_PROXY_TYPE}+="ssc-accel ssc-proximity ssc-light ssc-compass"
LABEL="iio_sensor_proxy_end"
```

### 4. After installing the tree, **reboot once**

This is the trap that cost the most time. The sensor daemon builds its sensor
table **only when the SLPI starts**. Install the tree while the DSP is already
running and it keeps an empty table forever:

```
iio-sensor-proxy: 'registry' sensor available, discovering sensor now
iio-sensor-proxy: Discovering sensor UID for data type 'accel'
iio-sensor-proxy: No 'accel' sensor available
iio-sensor-proxy: No sensors or missing kernel drivers for the sensors. Exiting
```

Proof that the DSP simply was not reading files: `strace` on the `hexagonrpcd`
process during an `iio-sensor-proxy` query shows **zero** syscalls. After a
reboot the DSP immediately wrote 8 registry files and everything appeared.

## Why "obvious" hypotheses were wrong

- **Not a musl/glibc ABI problem.** Running the same musl-linked `hexagonrpcd`
  inside a chroot of the older working system (glibc 2.41 instead of 2.43) still
  produced *no `accel`*. Same binary, same libraries, same failure.
- **Not the `-w` persist directory.** `-w /var/lib/hexagonrpcd/sensors-registry`
  was already correct and the registry directory was populated.
- **The scary log lines are noise.** Every one of these also appears on the
  known-working system:
  ```
  Could not open /odm/etc/sensor/config: No such file or directory
  Could not open /sys/devices/soc0/revision: No such file or directory
  Could not read from directory: Bad file descriptor
  Could not read from directory: Function not implemented
  Could not open /../sns_reg_version (w): Read-only file system
  Could not open testsig-*.so
  ```
  Judge by `monitor-sensor` output only.

## Component inventory

| Component | Where it comes from | Note |
|---|---|---|
| `hexagonrpcd` | Nura/postmarketOS stack | musl-linked; needs `libhexagonrpc.so.0.5`, `libc.musl-aarch64.so.1`, `ld-musl-aarch64.so.1` |
| musl runtime closure | same | ~25 files / 17 MB — do **not** ship the whole 1.3 GB `/usr/local/lib/musl` |
| `libssc.so.2` | **Debian `libssc2`** | the native one; `iio-sensor-proxy` 3.9 is a native build |
| `iio-sensor-proxy` | **Debian `3.9-1`** | matches the dpkg database, no local patching needed |
| sensor configuration tree | OnePlus OTA via `oneplus-ota-fetch` | 716 files |
| registry | written by the DSP | `/var/lib/hexagonrpcd/sensors-registry`, `fastrpc:fastrpc` |

Keep the two worlds separated: the DSP side uses the musl build, the userspace
side uses Debian's native libraries. Do **not** put `/usr/local/lib/musl` on
`LD_LIBRARY_PATH` for `iio-sensor-proxy` 3.9 — that mixes ABIs and breaks it.

## Boot-time ordering

`iio-sensor-proxy` exits **successfully** when the SSC service is not up yet, so
the default `Restart=on-failure` leaves rotation dead until reboot. Also, the
udev `TAG+="systemd"` lives in `80-iio-sensor-proxy.rules`, which runs *before*
`90-…proximity-sensor-enable.rules` adds the type, so it never fires at boot.

Fix (see `files/etc/systemd/system/iio-sensor-proxy.service.d/zz-retry-until-dsp-ready.conf`):

```ini
[Unit]
After=hexagonrpcd-sdsp.service
Wants=hexagonrpcd-sdsp.service
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

`zz-` prefix matters: drop-ins are applied in filename order, and
`/usr/lib/systemd/system/iio-sensor-proxy.service.d/restart.conf` sets
`StartLimitBurst=10`; without `StartLimitIntervalSec=0` applied afterwards the
unit gives up after ten retries.

Then `systemctl enable iio-sensor-proxy hexagonrpcd-sdsp`.

## Verify

```sh
udevadm info -q property /sys/class/misc/fastrpc-sdsp | grep IIO_SENSOR_PROXY_TYPE
systemctl is-active hexagonrpcd-sdsp iio-sensor-proxy
find /var/lib/hexagonrpcd/sensors-registry -type f | wc -l    # ~609, grows after reboot
timeout 18 monitor-sensor
```
