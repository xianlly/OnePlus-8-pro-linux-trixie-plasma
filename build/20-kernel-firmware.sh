#!/bin/sh
# Stage 20: kernel modules + vendor firmware trees.
#
# The kernel itself lives in the boot image (Android boot format); the rootfs
# only needs the modules and the firmware the kernel asks for at boot
# (cmdline: firmware_class.path=/lib/firmware/postmarketos).
set -eu
. "$(dirname "$0")/lib.sh"

ROOT=${ROOT:-/srv/build/root}
need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT — run 10-bootstrap.sh first"

say "kernel modules"
for d in /lib/modules/*; do
    [ -d "$d" ] || continue
    case "$(basename "$d")" in
        7.2.0*) copy_tree "$d" "$ROOT/lib/modules/" ;;
    esac
done
ls "$ROOT/lib/modules" 2>/dev/null

say "vendor firmware trees"
for src in /usr/share/qcom /lib/firmware/qcom /lib/firmware/postmarketos; do
    [ -e "$src" ] || continue
    echo "  $src ($(du -sh "$src" | cut -f1))"
    mkdir -p "$ROOT$(dirname "$src")"
    copy_tree "$src" "$ROOT$(dirname "$src")/"
done

say "firmware symlink expected by the kernel cmdline"
mkdir -p "$ROOT/lib/firmware"
if [ -d "$ROOT/lib/firmware/postmarketos" ] && [ ! -e "$ROOT/lib/firmware/postmarketos" ]; then
    echo "  (postmarketos tree already in place)"
fi
[ -d "$ROOT/lib/firmware/postmarketos" ] && echo "  /lib/firmware/postmarketos ok"

say "depmod"
chroot_run "$ROOT" depmod -a 2>&1 | tail -3 || warn "depmod failed (modules may still work)"

say "done"
du -sh "$ROOT/lib/modules" "$ROOT/usr/share/qcom" 2>/dev/null
