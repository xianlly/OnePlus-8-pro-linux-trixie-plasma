# Credits and provenance

Every layer of this port belongs to someone else. This file records exactly
where each piece came from.

## The two projects this port exists because of

### Nura / postmarketOS OnePlus 8 Pro port — [darknagel](https://github.com/darknagel)

<https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial>

The device support foundation:

- mainline kernel (`sm8250`) and the device tree for `instantnoodlep`
- firmware handling for ADSP / CDSP / SLPI and the SDX55 modem
- the `sdx55-*` helper family (`sdx55-firmware`, `sdx55-sim`, `sdx55-rfsd`,
  `sdx55-gnss`, `sdx55-callaudio`, `sdx55-efssave`, `sdx55-modemstate`)
- `qsee-supplicant` / `qsee-app-loader@` and the Goodix `gfp9608` TA plumbing
- the OnePlus OTA fetcher that installs the sensor configuration tree and the
  fingerprint TA
- `ois-gyro`, `oneplus-voicecal`, `pil-squasher`, `bootmac-bluetooth`
- the sensor configuration layout under `/usr/share/qcom`

Without this work there is no kernel, no firmware path and no sensors.

### Mobian — <https://mobian.org>

- Debian-for-mobile userland, packaging and policies
- [`mobian-recipes`](https://salsa.debian.org/Mobian-team/mobian-recipes), whose
  `qcom-wip` device configuration produces the base image
- the `oneplus-instantnoodlep-support` packaging and the Debian package patches
  for this device

The device configuration, support package and patched packages used here come
from the **unofficial Mobian OnePlus 8 Pro port** (`mobian-oneplus8pro`), which
itself states it is "unofficial and independent: not affiliated with or supported
by the Mobian project". The same applies to this repository.

## Upstream components

| Component | Project | Used for |
|---|---|---|
| `hexagonrpcd` | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | FastRPC daemon that exposes the SSC sensor DSP to userspace |
| `iio-sensor-proxy` | [hadess/iio-sensor-proxy](https://gitlab.freedesktop.org/hadess/iio-sensor-proxy) | the `net.hadess.SensorProxy` D-Bus API (version **3.9** is required for light + compass) |
| `libssc` | Qualcomm SSC library (Debian `libssc2`) | QMI/SSC transport |
| kernel | [postmarketOS](https://postmarketos.org) `pmaports`, `sm8250` | `7.2.0`, `#114-postmarketos-qcom-sm8250` |
| `ModemManager` | [GNOME / freedesktop](https://gitlab.freedesktop.org/mobile-broadband/ModemManager) | mobile data over QRTR + `mhi_net` (needs the port's backport) |
| `libqmi` / `libqrtr-glib` | [linux-msm](https://github.com/linux-msm/libqrtr-glib) | QMI over QRTR |
| `fprintd` / `libfprint` | [freedesktop](https://gitlab.freedesktop.org/fprint) | fingerprint daemon and the goodixoplus driver |
| Debian | <https://www.debian.org> | `forky/sid` userland, `iio-sensor-proxy 3.9-1`, `libssc2 0.4.4-2.1` |
| GNOME / Phosh | <https://phosh.mobi> | shell, `phoc` compositor, Settings, OSK |
| PipeWire / WirePlumber | <https://pipewire.org> | audio |
| `greetd` | <https://git.sr.ht/~kennylevinsen/greetd> | session startup for Phosh |

## What this repository adds

- the sensor stack combination that makes **all four** sensors work
  (`iio-sensor-proxy` 3.9 + full OTA tree + the "reboot after installing the
  tree" insight) and the diagnosis of why the earlier attempts failed;
- the fingerprint TEE layer fix (`qsee-supplicant` + `qsee-app-loader@gfp9608`
  enablement, the single-instance `fprintd` rule, working `busctl` CLI wrappers);
- the suspend fix (`modem-wakeup-off.service`) and the measurement method that
  identified the SDX55 PCIe/MHI wake storm;
- the acceptance script (`apply/90-verify.sh`), the bilingual documentation and
  the reproducible snapshot.

## Blobs

No firmware, no OnePlus OTA sensor tree, no Goodix TA and no boot image is
distributed in this repository. `vendor/README.md` explains how to obtain each
of them from your own device or from the projects above.
