#!/bin/sh
# Stage 42: Flatpak + the Flathub mirror in China (Shanghai Jiao Tong University).
#
# The SJTU mirror serves the Flathub repo (and its flathub.flatpakrepo, whose Url
# still points at dl.flathub.org, so the remote is re-pointed at the mirror).
# Verified on the device 2026-12-16: flatpak 1.16.6, `flatpak remotes` shows
# flathub -> https://mirror.sjtu.edu.cn/flathub (system), Discover has the
# flatpak backend.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "flatpak + Discover flatpak backend"
chroot_run "$ROOT" apt-get install -y flatpak plasma-discover-backend-flatpak 2>&1 | tail -2

say "Flathub remote -> SJTU mirror"
chroot_run "$ROOT" flatpak remote-add --system --if-not-exists flathub \
    https://mirror.sjtu.edu.cn/flathub/flathub.flatpakrepo 2>&1 | tail -2
chroot_run "$ROOT" flatpak remote-modify --system flathub \
    --url=https://mirror.sjtu.edu.cn/flathub 2>&1 | tail -2

if grep -q 'url=https://mirror.sjtu.edu.cn/flathub' "$ROOT/var/lib/flatpak/repo/config" 2>/dev/null; then
    echo "  remote: mirror.sjtu.edu.cn/flathub"
else
    die "the flathub remote is not on the SJTU mirror"
fi

say "done"
