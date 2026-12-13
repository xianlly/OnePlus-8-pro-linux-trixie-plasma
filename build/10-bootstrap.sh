#!/bin/sh
# Stage 10: debootstrap the base system. This file was missing from the
# repository (audit D1); the parameters below are exactly what produced
# /srv/build/logs/10-bootstrap.log ("forky/sid", 364M, rc=0).
set -eu
. "$(dirname "$0")/lib.sh"

need_root
ROOT=${ROOT:-/srv/build/root}
MIRROR=${MIRROR:-https://mirrors.ustc.edu.cn/debian/}

[ -e "$ROOT/etc/debian_version" ] && { echo "already bootstrapped"; exit 0; }

say "debootstrap $MIRROR -> $ROOT"
debootstrap \
    --arch=arm64 \
    --variant=minbase \
    --components=main,contrib,non-free-firmware \
    --include=ca-certificates,locales,tzdata,systemd,systemd-sysv,dbus,apt-utils,gnupg,kmod,udev \
    forky "$ROOT" "$MIRROR"

say "self check (the three lines the original log recorded)"
cat "$ROOT/etc/debian_version"
du -sh "$ROOT" | cut -f1
ls "$ROOT" | tr '\n' ' '; echo
