#!/bin/sh
# Stage 90: switch the device to the freshly built rootfs — and back.
#
# Both trees live on the SAME filesystem, so the boot image (root=UUID=…) keeps
# working unchanged. That is the whole point of building here instead of on a PC.
#
#   ./90-switch.sh          switch to /new-root
#   ./90-switch.sh --back   switch back to /old-root
set -eu

NEW=/new-root
OLD=/old-root
MOUNTS="proc sys dev run"

die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root"

if [ "${1:-}" = "--back" ]; then
    echo "=== switching back from $OLD to / ==="
    [ -d "$OLD/usr" ] || die "$OLD does not look like a rootfs"
    mkdir -p /mnt/restore
    for d in bin boot etc home lib lib64 media mnt opt root sbin srv usr var; do
        [ -e "$OLD/$d" ] || continue
        [ -d "/$d" ] && mv "/$d" "/mnt/restore/$d" 2>/dev/null || true
        mv "$OLD/$d" "/$d"
    done
    echo "done — reboot"
    exit 0
fi

echo "=== pre-flight ==="
[ -d "$NEW/usr" ] || die "$NEW missing — move the built tree there first"
[ -d "$NEW/etc/systemd/system" ] || die "$NEW is not a systemd rootfs"
grep -q 'display-manager' "$(readlink -f "$NEW/etc/systemd/system/display-manager.service" 2>/dev/null || echo /dev/null)" \
    || echo "  note: display-manager alias not set"

echo "=== staging ==="
# The new tree must not sit inside a directory that is about to be moved.
if [ -d /srv/build/root ]; then
    mv /srv/build/root "$NEW"
fi
mkdir -p "$OLD"

echo "=== swapping top-level directories ==="
for d in bin boot etc home lib lib64 media mnt opt root sbin srv usr var; do
    if [ -e "/$d" ]; then
        mv "/$d" "$OLD/$d" 2>/dev/null || echo "  keep /$d (mountpoint or busy)"
    fi
    if [ -e "$NEW/$d" ]; then
        mv "$NEW/$d" "/$d"
    fi
done

for m in $MOUNTS; do
    [ -d "/$m" ] || mkdir -p "/$m"
done

echo "=== done — run 'systemctl reboot' ==="
echo "If it does not come back, the old tree is in $OLD and the pre-Plasma"
echo "snapshot (forky-pre-plasma.tar.zst) is the last resort."
