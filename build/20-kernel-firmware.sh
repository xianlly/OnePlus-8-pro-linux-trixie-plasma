#!/bin/sh
# Stage 20: kernel modules + firmware.
#
# The old version hand-picked firmware directories and therefore missed ath11k
# (audit D2 -> a device with no Wi-Fi). This version copies the whole
# /lib/firmware tree and then *proves* closure with modinfo, failing loudly.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT (run 10-bootstrap.sh)"

say "kernel modules"
for d in /lib/modules/*; do
    [ -d "$d" ] || continue
    printf '  %-38s %s\n' "$d" "$(du -sh "$d" | cut -f1)"
    copy_tree "$d" "$ROOT/lib/modules/"
done

say "firmware: whole tree (do not hand-pick directories)"
# /lib/firmware is ~800M on this device; ath11k alone is 65M and lives at the
# top level, not under qcom/.
for src in /lib/firmware /usr/share/qcom; do
    [ -d "$src" ] || continue
    printf '  %-24s %s\n' "$src" "$(du -sh "$src" | cut -f1)"
    copy_tree "$src" "$ROOT$(dirname "$src")/"
done

say "depmod"
for k in $(ls "$ROOT/lib/modules" 2>/dev/null); do
    chroot_run "$ROOT" depmod -a "$k" 2>&1 | tail -1 || warn "depmod $k failed"
done

say "firmware closure: every file a module asks for must exist"
missing=0
for m in $(find "$ROOT/lib/modules" -name '*.ko*' 2>/dev/null); do
    for fw in $(modinfo -F firmware "$m" 2>/dev/null); do
        [ -z "$fw" ] && continue
        if [ ! -e "$ROOT/lib/firmware/$fw" ] && [ ! -e "$ROOT/usr/share/qcom/$fw" ]; then
            echo "  MISSING $fw  (asked by $(basename "$m"))"
            missing=$((missing+1))
        fi
    done
done
echo "  missing firmware files: $missing"
[ "$missing" -eq 0 ] || die "firmware closure is not satisfied — do not ship this rootfs"

say "done"
du -sh "$ROOT/lib/firmware" "$ROOT/usr/share/qcom" 2>/dev/null
