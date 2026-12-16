# Building a clean forky rootfs (Phosh or Plasma)

Built natively on the device (arm64, no qemu). Every stage works on `$ROOT`,
never on the running system.

## Stages

| Stage | File | Purpose | State |
|---|---|---|---|
| 10 | `10-bootstrap.sh` | debootstrap forky/sid minbase (forky, `--variant=minbase`, 364M) | working |
| 15 | `15-base-config.sh` | mirror, IPv4 pinning, hostname, fstab, locale skeleton | working |
| 20 | `20-kernel-firmware.sh` | kernel modules, **whole** `/lib/firmware`, `/usr/share/qcom`, `modinfo` closure check | working |
| 30 | `30-hardware.sh` | `files/` overlay, fastrpc, runtime packages (recommends **on**), patched debs, the unowned musl binaries | working |
| 35 | `35-fingerprint.sh` | the fingerprint runtime: trimmed `/usr/local/nura` (21 files, 8.6 MB) from `nura-fprintd.closure` | working |
| 40 | `40-desktop.sh` | Plasma + greetd, `vt=7`, desktop shell first, `~/.config` ownership, Plasma Mobile communication apps | working |
| 42 | `42-flatpak.sh` | flatpak + Discover flatpak backend, Flathub remote on the USTC (China) mirror, AppStream metadata | working |
| 43 | `43-waydroid.sh` | waydroid (trixie-backports) + LineageOS 20 images via `waydroid init` | working |
| 45 | `45-camera.sh` | libcamera 0.8.0 with the 17 Nura patches + 16 softisp tuning YAMLs, plasma-camera | working |
| 50 | `50-ime-locale.sh` | zh_CN locale, Maliit only (fcitx5 purged) | working |
| 60 | `60-policy.sh` | openssh **with host keys**, network profiles, power policy | working |
| 61 | `61-enable-units.sh` | enable units via `chroot_run` (bare chroot silently fails) | working |
| 62 | `62-verify.sh` | final closure: required paths, `display-manager`, every `ExecStart` + `ldd` (follows shell wrappers, honours `Environment=`) | **run last** |
| 90 | `90-switch.sh` | switch `/` to the new tree (see the warning below) | do not use yet |
| — | `lib.sh` | helpers: `chroot_run`, `copy_tree`, `copy_contents` | — |
| — | `assets.manifest` | hashes of everything no package owns | — |
| — | `nura-fprintd.closure` | the 21 files of the fingerprint runtime, with hashes | — |

`21-*` and `31-*` were one-off repair scripts from the first attempt; they are
superseded by the rewritten 20/30 and were removed.

## Rules learned from failures

1. **Firmware**: never hand-pick directories. `ath11k` lives at the top level.
2. **Recommends**: network/desktop/IME stacks need them. `wpasupplicant` is a
   Recommends of `network-manager`; dropping it breaks every WPA network.
3. **Locally built binaries**: they have no dpkg owner (`qsee-*`,
   `goodix-fp-overlay`, `hexagonrpcd`). Check every `ExecStart=` path and run
   `ldd` on it.
4. **SSH keys**: `ssh-keygen -A` is mandatory, otherwise the device has network
   but no way in.
5. **`systemctl enable`** in a bare chroot fails silently; use `chroot_run`
   (mounts /proc) or `systemctl --root=`.
6. **greetd** has only `Alias=display-manager.service`; "enabled" means that
   symlink exists, not a `*.wants` entry.
7. **Plasma Mobile 6.7.4** cannot be the default session: `LockscreenOverlay`
   re-creates a full-screen overlay and swallows taps. Use `plasma.desktop`.
8. **Do not install Debian `fprintd` / `libfprint-2-2`.** They ship
   `net.reactivated.Fprint.service` with `Exec=/usr/libexec/fprintd`, which
   overwrites the Nura one (`Exec=/usr/local/bin/fprintd-daemon`) and silently
   starts a daemon without the `goodixoplus` driver — devices then enumerate as 0.
   `libpam-fprintd` (lock-screen fingerprint, 2026-12-14) pulls both back in:
   stage 35 installs it and then **restores the files/ service file** (and
   asserts `Exec=/usr/local/bin/fprintd-daemon`), while `/etc/systemd/system/fprintd.service`
   from files/ still overrides Debian's unit. Verified in the 2026-12-14 rebuild.
9. **Closure checks must run last** (stage 62). `ldd` on a shell wrapper prints
   `not a dynamic executable`, so a check that only greps for `not found` passes
   even when the binary the wrapper `exec`s is missing entirely — which is exactly
   how the fingerprint stack could be absent while the build reported success.
10. **`oneplus-instantnoodlep-support` must actually be installed**, not just
    imitated by `files/`. Diffing the .deb against the overlay on 2026-12-13 found
    77 files the overlay was missing: the device ALSA UCM (`OnePlus8Pro/*`), the
    wireplumber speaker/camera profiles, the `hexagonrpcd-sdsp` writable-registry
    drop-in + tmpfiles, the stable Wi-Fi MAC, the DNSSEC-off resolver config and
    `pil-squasher`. Without it the rootfs boots with no audio.
    Install it with `--no-install-recommends` (it *Recommends* Debian `fprintd`,
    which is rule 8) **after** the 736-byte `hexagonrpcd` version stub, because it
    `Depends: hexagonrpcd (>= 0.5.0)` and Debian only ships 0.4.0-2. Apply
    `files/` **after** the package so the validated configuration wins.

## Verifying before touching the device

```sh
nohup systemd-nspawn -D "$ROOT" --boot --machine=trial --private-network >/tmp/n.log 2>&1 &
sleep 40
systemctl -M trial is-system-running
systemctl -M trial --failed
```

`--private-network` is required: without it the container's sshd fights the
host's sshd for port 22 and `ssh.service` always fails.

Expected noise inside a container: `greetd` (`unable to lock pages: EPERM`),
`hexagonrpcd-sdsp` (no `/dev/fastrpc-sdsp`), `iio-sensor-proxy`, `81voltd`,
`systemd-remount-fs`.

## Switching

`90-switch.sh` swaps the live root for the new tree. **Do not run it while the
device is only reachable over the network**: a missing file there means no shell
to fix it. Boot the candidate through a `fastboot boot` trial image first.
