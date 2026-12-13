# Build: where the image comes from and what this repo adds

This port does **not** rebuild the kernel or the Debian image from scratch. It
takes the working Mobian OnePlus 8 Pro image and adds the configuration and
fixes in `apply/`.

## 1. Base image (upstream work)

Follow the **unofficial Mobian OnePlus 8 Pro port** (`mobian-oneplus8pro`):

- kernel: pmOS `sm8250-7.2.0_git20261010` + the port's kernel patches, packaged
  with `make bindeb-pkg` (`EFI_ZBOOT` off — the Android bootloader cannot start
  an EFI zboot image);
- device config: `device/wip.toml` for `mobian-recipes` `qcom-wip`, including
  `firmware_class.path=/lib/firmware/postmarketos` and the dtb offset;
- `oneplus-instantnoodlep-support` package: device files from the port's release
  image (firmware handling, ALSA UCM, `sdx55-*` helpers, the OnePlus OTA
  fetcher, udev/modprobe configuration) plus the Mobian-specific bits
  (`hexagonrpcd-sdsp.service`, the initramfs hook that keeps remoteproc/MHI out
  of the initramfs, `pil-squasher`, a stable Wi-Fi MAC);
- build the image with `mobian-recipes`: `./build.sh -t qcom-wip -e phosh -s`.

The device support and firmware handling originate in
**[darknagel's Nura / postmarketOS port](https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial)**.

## 2. Packages this repo expects

```sh
# already in forky, but listed so the versions are explicit
iio-sensor-proxy   3.9-1        # NOT 3.7 — 3.7 has no ssc-light / ssc-compass
libssc2            0.4.4-2.1
hexagonrpcd        0.5.0        # the daemon; in this setup a musl-linked build
modemmanager       1.24.2-2     # with the mhi_net backport (see packages/)
fprintd / libfprint            # Nura build + goodixoplus driver
```

## 3. Apply the fixes

```sh
sudo ./apply/10-install-files.sh
sudo ./apply/20-sensors.sh
sudo ./apply/30-fingerprint.sh
sudo ./apply/40-sleep.sh
sudo ./apply/50-modem.sh
sudo ./apply/90-verify.sh
sudo reboot          # required: the sensor DSP builds its table at SLPI boot
```

The reboot is not optional — see `SENSORS.md`, condition 4.

## 4. Boot image and flashing

```sh
fastboot flash boot  boot-m1-mobian.img    # your boot image
fastboot flash dtbo  dtbo.img
fastboot flash super super.img             # or restore the rootfs tarball
```

Two rules learned the hard way:

1. **The kernel command line's `root=UUID=` must equal the rootfs filesystem
   UUID.** `boot-m1-mobian.img` and `boot-m1-forky.img` in the published
   snapshot differ by exactly 29 bytes — the UUID string — and nothing else.
   Flashing the wrong one gives an unbootable phone.
2. **Do not build a raw ext4 image of the rootfs and `fastboot flash userdata`
   it.** Windows fastboot aborts with `std::bad_alloc` on a 10 GB image, and
   `-S 512M` chunking does not help. Use the streaming restore in
   `RESTORE.md`, or flash `super`.

## 5. First boot after apply

```sh
systemctl --failed --no-legend          # should be empty
./apply/90-verify.sh
```

`x-systemd.growfs` in `/etc/fstab` grows the rootfs to the full partition on
first boot (16 GiB → 217 GiB in our case).

## Snapshot of the verified state

The exact rootfs this repository was validated against is published as
`forky-sleep-fp.tar.zst` (3,478,611,310 B, sha256
`2a94d13fc65cd54bf59440434a4936e3ed499caf6eb982d38221410994e3e184`).
Restore instructions: `RESTORE.md`.
