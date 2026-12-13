#!/bin/sh
# Shared helpers for the rootfs build stages.
set -eu

ROOT=${ROOT:-/srv/build/root}
REPO=$(cd "$(dirname "$0")/.." && pwd)
DEBS=${DEBS:-/srv/build/debs}
LOG_DIR=${LOG_DIR:-/srv/build/logs}

say()  { printf '\n=== %s ===\n' "$*"; }
warn() { printf '  WARN: %s\n' "$*" >&2; }
die()  { printf '  ERROR: %s\n' "$*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run as root"; }

# Run a command inside the new root with the usual pseudo filesystems mounted.
chroot_run() {
    _root=$1; shift
    for fs in proc sys dev dev/pts; do
        mkdir -p "$_root/$fs"
        mountpoint -q "$_root/$fs" || mount --bind "/$fs" "$_root/$fs" 2>/dev/null || true
    done
    cp -f /etc/resolv.conf "$_root/etc/resolv.conf" 2>/dev/null || true
    chroot "$_root" /usr/bin/env -i \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        HOME=/root LANG=C TERM=dumb DEBIAN_FRONTEND=noninteractive \
        "$@"
    rc=$?
    for fs in dev/pts dev sys proc; do
        mountpoint -q "$_root/$fs" && umount "$_root/$fs" 2>/dev/null || true
    done
    return $rc
}

# Copy a directory INTO dst, keeping its own name: /a/b -> dst/b
copy_tree() {
    src=$1; dst=$2
    mkdir -p "$dst"
    tar -C "$(dirname "$src")" -cpf - "$(basename "$src")" 2>/dev/null | tar -C "$dst" -xpf - 2>/dev/null
}

# Merge a directory's contents INTO dst: /a/b/* -> dst/*
copy_contents() {
    src=$1; dst=$2
    mkdir -p "$dst"
    tar -C "$src" -cpf - . 2>/dev/null | tar -C "$dst" -xpf - 2>/dev/null
}

apt_install()      { chroot_run "$ROOT" apt-get install -y --no-install-recommends "$@"; }
apt_install_full() { chroot_run "$ROOT" apt-get install -y "$@"; }
enable_unit()      { chroot_run "$ROOT" systemctl enable "$@" 2>&1 | tail -2 || warn "enable $* failed"; }
disable_unit()     { chroot_run "$ROOT" systemctl disable "$@" 2>&1 | tail -2 || true; }
