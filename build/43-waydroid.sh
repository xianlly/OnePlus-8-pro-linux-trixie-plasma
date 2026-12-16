#!/bin/sh
# Stage 43: Waydroid — Android (LineageOS 20) in an LXC container.
#
# Verified on the device 2026-12-16 (trixie r7):
#  - waydroid 1.6.3 from trixie-backports; the kernel already exposes
#    /dev/binder (the pmOS kernel has binder built in).
#  - `waydroid init` downloads the LineageOS 20 system/vendor images (~1 GB,
#    ~8-16 MB/s) into /var/lib/waydroid/images and writes waydroid.cfg.
#  - waydroid-container.service is enabled by the package (multi-user.target).
#  - the user session is started with `waydroid session start` and shown with
#    `waydroid show-full-ui` (or the Waydroid launcher entry).
#  - networking works out of the box: waydroid0 192.168.240.1/24, the Android
#    eth0 192.168.240.112, gateway ping 0.2 ms, 223.5.5.5 22 ms, DNS resolves.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "waydroid (trixie-backports)"
chroot_run "$ROOT" apt-get install -y waydroid 2>&1 | tail -3

say "waydroid images + config (LineageOS 20 system/vendor, ~1 GB download)"
chroot_run "$ROOT" waydroid init 2>&1 | tail -4

say "verify"
[ -f "$ROOT/var/lib/waydroid/waydroid.cfg" ] || die "waydroid.cfg missing"
[ -f "$ROOT/var/lib/waydroid/images/system.img" ] || die "waydroid system.img missing"
[ -f "$ROOT/var/lib/waydroid/images/vendor.img" ] || die "waydroid vendor.img missing"
[ -e "$ROOT/etc/systemd/system/multi-user.target.wants/waydroid-container.service" ] || \
    die "waydroid-container.service is not enabled"
ls -lh "$ROOT/var/lib/waydroid/images" | sed 's/^/  /'

say "done"
