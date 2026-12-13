# Required vendor material — not distributed here

This repository contains no firmware, no OnePlus OTA data, no Qualcomm/Goodix
Trusted Application and no boot image. They are either proprietary or
device-specific. Here is where each one comes from.

## 1. `oneplus-instantnoodlep-support` (the important one)

The Mobian port packages the device files of the Nura release image into a Debian
package. It provides:

- `sdx55-firmware` / `sdx55-sim` / `sdx55-rfsd` / `sdx55-gnss` / `sdx55-callaudio`
  and the other modem helpers
- `qsee-supplicant` and `qsee-app-loader@` (+ the `gfp9608` TA installer)
- ALSA UCM profiles for this phone
- `oneplus-ota-fetch` (sensor configuration + fingerprint TA from your own phone)
- `bootmac-bluetooth`, `ois-gyro`, `pil-squasher`
- udev rules and modprobe configuration

Get it from the Mobian/Nura OnePlus 8 Pro port:

- <https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial>
- the unofficial Mobian OnePlus 8 Pro port (`mobian-oneplus8pro`),
  `scripts/build-support-deb.sh`

Its README states the package contains firmware from the port's release image and
that built packages are **not** published, so you build it yourself from your own
release rootfs.

## 2. The OnePlus OTA sensor configuration tree

Destination: `/usr/share/qcom/sm8250/OnePlus/instantnoodlep/` — **716 files** in
`sensors/` and `dsp/`.

```sh
systemctl start oneplus-ota-fetch
find /usr/share/qcom -type f | wc -l     # expect ~716
```

If the fetcher is unavailable, extract the same tree from a OnePlus OTA image
(`odm`/`vendor` partitions) using the layout the port expects.

**This is the file set that makes the sensors work at all.** With the ~10 files a
bare install has, `iio-sensor-proxy` reports
`No 'accel' sensor available` and exits.

## 3. DSP / modem firmware

`/lib/firmware/postmarketos/{slpi.mbn,adsp.mbn,cdsp.mbn}` — pulled from your own
`dsp`/`modem` partitions by `dsp-firmware.service` / `sdx55-firmware.service`, or
supplied by the support package. `slpi.mbn` is what hosts the sensor DSP; if it
differs from the OnePlus stock one, sensor behaviour can differ.

## 4. Goodix fingerprint TA (`gfp9608.mbn`)

Extracted from your phone's `odm`/`vendor` partitions by
`fingerprint-ta-install`, then loaded into the TEE by
`qsee-app-loader@gfp9608.service`. Without it, Settings reports
`opening Goodix TA (qsee-app-loader running?)`.

## 5. Boot image

You need a boot image whose kernel command line contains
`root=UUID=<your rootfs UUID>` and
`firmware_class.path=/lib/firmware/postmarketos`.

The published snapshot ships two 31,432,704-byte images that differ by exactly 29
bytes (`boot-m1-mobian.img` → UUID `53435945…`, `boot-m1-forky.img` → UUID
`5d27b8c2…`). Build your own with the port's `zz-qcom-bootimg` hook
(`/etc/kernel/postinst.d/zz-qcom-bootimg $(uname -r)`) or
`scripts/build-kernel-deb.sh` from the Mobian port.

## 6. Sensor daemon (`hexagonrpcd`)

The working combination in this port:

- `hexagonrpcd` — the FastRPC daemon from
  [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) 0.5.0, in the
  musl-linked build that the Nura device support installs, together with
  `libhexagonrpc.so.0.5`, `libc.musl-aarch64.so.1` and `ld-musl-aarch64.so.1`
  in `/usr/lib`, and a small musl runtime closure under `/usr/local/lib/musl`;
- `iio-sensor-proxy` **3.9** from Debian (native build) using Debian's
  `libssc2` — do *not* point its `LD_LIBRARY_PATH` at the musl directory.

Keep the DSP side (musl build) and the userspace side (Debian native) separate;
mixing them was one of the dead ends documented in `docs/SENSORS.md`.

## 7. `81voltd` (SMS + VoLTE calls)

The IMSD responder that makes telephony work. Not in Debian; the Mobian port
builds it as `81voltd_1.2.0-2np1_arm64.deb` (three patches on top of 1.2.0).
Put the .deb in this directory; `apply/60-telephony.sh` installs it.

Why it is needed: the modem asks the application processor to bring up the IMS
PDN over QMI **service 770** (IMSD). Without an answer the modem never registers
IMS and SMS fails with `cs-domain-not-available`. postmarketOS ships `81voltd`
in `soc-qcom-modem`; Debian does not. Details: `docs/IMS.md`.

Runtime dependencies: `libqmi-proxy libqmi-glib5 libmm-glib0 libqrtr1`.
