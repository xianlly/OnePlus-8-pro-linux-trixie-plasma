# Building a clean forky + Plasma Mobile rootfs

The running system grew by layering Plasma on top of an installed Phosh image.
That works for experiments but inherits every conflict we hit (two input method
stacks, phrog's greeter, Phosh packages). This directory builds a **clean**
rootfs from scratch on the device itself (arm64 native, no qemu).

## Why build on the device

- native arm64: `debootstrap` runs at full speed, no emulation
- the hardware is right there: firmware, kernel modules and the vendor trees can
  be copied from the running system
- 192 GB free on `/`

## Layout

```
/srv/build/
  root/            the rootfs being built (chroot target)
  debs/            patched packages (81voltd, ModemManager with mhi-net)
  logs/            one log per stage
```

## Stages

| Stage | Script | What it does | Status |
|---|---|---|---|
| 10 | `10-bootstrap.sh` | `debootstrap --variant=minbase forky`, arm64, TUNA mirror | running |
| 20 | `20-kernel-firmware.sh` | kernel modules, `/usr/share/qcom` vendor tree, firmware path | pending |
| 30 | `30-hardware.sh` | repo `files/` overlay, fastrpc user, udev rules, fingerprint TEE units, `81voltd`, patched ModemManager | pending |
| 40 | `40-desktop.sh` | Plasma Mobile + kwin + PipeWire, greetd session | pending |
| 50 | `50-ime-locale.sh` | zh_CN locale, fcitx5 + Chinese addons (has phrases, unlike uim), fonts | pending |
| 60 | `60-policy.sh` | power-first sleep policy, service enable/disable matrix | pending |
| 90 | `90-package.sh` | `tar.zst` + optional ext4 image with a fixed UUID | pending |

Each stage runs inside the new root with `chroot`, never against the live
system, and each one checks its own result before moving on.

## How it will be booted (and rolled back)

The build stays on the same filesystem as `/`, so the filesystem UUID does not
change and the existing boot image keeps working. Switching is a directory swap
(the same method used for the M1 → forky migration):

1. boot the device into a known-good state
2. move the current top-level directories aside (`/mnt/old-root`)
3. move the new tree into place
4. reboot — `root=UUID=53435945-…` still points at the same filesystem

Rollback is the same operation in reverse, plus the pre-Plasma snapshot
(`forky-pre-plasma.tar.zst`) as the last resort.

## What "our results" means concretely

Everything already validated on this device goes in, not as manual steps but as
files in the repository:

- **sensors**: `hexagonrpcd-sdsp`, `iio-sensor-proxy` 3.9, the 716-file
  `/usr/share/qcom` registry, `fastrpc` user + udev rule
- **fingerprint**: `qsee-supplicant` + `qsee-app-loader@gfp9608` (TA in QSEE),
  `fprintd` left D-Bus activated
- **telephony**: `81voltd` (answers QMI IMSD 770) + ModemManager built with
  mhi-net so QMAP traffic is not lost
- **sleep**: `s2idle` only, `modem-wakeup-off` to stop the SDX55 PCIe wake storm
- **camera**: `ak7375` ramp parameters
- **Chinese input**: fcitx5 + `fcitx5-chinese-addons` — which, unlike uim on
  Phosh, has a phrase dictionary and prediction
- **locale**: zh_CN generated properly (`locale.gen` was shipped empty on the
  old image)
