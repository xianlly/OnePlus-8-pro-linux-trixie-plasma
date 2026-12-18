#!/bin/sh
# Stage 42: Flatpak + a Flathub mirror in China (USTC).
#
# Two things to know about the Chinese Flathub mirrors:
#  - SJTU / USTC are *caches*: an object that is not cached is redirected to
#    dl.flathub.org, which is slow to unreachable from a phone on mobile data.
#  - Flathub's summary carries xa.redirect-url=https://dl.flathub.org/repo/, so
#    flatpak follows it even when the remote's url is the mirror. USTC's
#    summary has no such redirect; --no-follow-redirect is set as well.
#
# Discover needs the AppStream metadata for the remote. It only appears after
# `flatpak update --appstream` (verified 2026-12-16: USTC + --no-static-deltas
# downloaded the 103 MB appstream and Discover listed flathub apps).
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "flatpak + Discover flatpak backend"
chroot_run "$ROOT" apt-get install -y flatpak plasma-discover-backend-flatpak 2>&1 | tail -2

say "Flathub remote -> USTC mirror"
# USTC mirrors the repository but does not serve a .flatpakrepo file. SJTU's
# redirects to dl.flathub.org and stalled for many minutes in the r9 build, so
# the .flatpakrepo from SJTU is repointed at USTC once and kept in the repo
# (build/flathub-ustc.flatpakrepo: Url=https://mirrors.ustc.edu.cn/flathub/).
cp -f "$REPO/build/flathub-ustc.flatpakrepo" "$ROOT/tmp/" \
    || die "missing build/flathub-ustc.flatpakrepo"
chroot_run "$ROOT" flatpak remote-add --system --if-not-exists flathub \
    /tmp/flathub-ustc.flatpakrepo 2>&1 | tail -2
rm -f "$ROOT/tmp/flathub-ustc.flatpakrepo"
chroot_run "$ROOT" flatpak remote-modify --system flathub \
    --url=https://mirrors.ustc.edu.cn/flathub --no-follow-redirect 2>&1 | tail -2

say "AppStream metadata for Discover (expected ~100 MB)"
# The USTC repo's config redirects to dl.flathub.org, which crawls from the
# phone (~13 KB/s, seen 2026-12-18). The image may be pre-seeded from a live
# root (r9: copied from r8) — then there is nothing to fetch.
if [ -e "$ROOT/var/lib/flatpak/appstream/flathub/aarch64/active" ]; then
    echo "  appstream already present — skipping the download"
else
    chroot_run "$ROOT" flatpak update --system --appstream --no-static-deltas 2>&1 | tail -2
fi

if grep -q 'url=https://mirrors.ustc.edu.cn/flathub' "$ROOT/var/lib/flatpak/repo/config" 2>/dev/null; then
    echo "  remote: mirrors.ustc.edu.cn/flathub"
else
    die "the flathub remote is not on the USTC mirror"
fi
if [ -e "$ROOT/var/lib/flatpak/appstream/flathub/aarch64/active" ]; then
    echo "  appstream: $(du -sh "$ROOT/var/lib/flatpak/appstream" | awk '{print $1}')"
else
    die "no appstream metadata for flathub — Discover would not list flatpak apps"
fi

say "done"
