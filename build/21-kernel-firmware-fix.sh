#!/bin/sh
# Stage 20 (repair): kernel modules + vendor firmware trees, copied correctly.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

say "clean the flattened leftovers from the first attempt"
rm -rf "$ROOT/lib/modules"
mkdir -p "$ROOT/lib/modules"
rm -rf "$ROOT/usr/share/qcom" "$ROOT/lib/firmware"

say "kernel modules (one directory per kernel flavour)"
for d in /lib/modules/7.2.0 /lib/modules/7.2.0-instantnoodlep; do
    [ -d "$d" ] || continue
    printf '  %-40s %s\n' "$d" "$(du -sh "$d" | cut -f1)"
    copy_tree "$d" "$ROOT/lib/modules/"
done
ls "$ROOT/lib/modules"

say "vendor firmware"
for src in /usr/share/qcom /lib/firmware/qcom /lib/firmware/postmarketos; do
    [ -d "$src" ] || continue
    printf '  %-32s %s\n' "$src" "$(du -sh "$src" | cut -f1)"
    copy_tree "$src" "$ROOT$(dirname "$src")/"
done
echo "--- 结果 ---"
du -sh "$ROOT/usr/share/qcom" "$ROOT/lib/firmware/qcom" "$ROOT/lib/firmware/postmarketos" 2>/dev/null

say "depmod for every kernel present"
for k in $(ls "$ROOT/lib/modules"); do
    chroot_run "$ROOT" depmod -a "$k" 2>&1 | tail -2 || warn "depmod $k failed"
    printf '  %-28s modules.dep: %s 行\n' "$k" "$(wc -l < "$ROOT/lib/modules/$k/modules.dep" 2>/dev/null || echo 0)"
done

say "sanity: the modules the device needs at boot"
for m in msm qcom_q6v5_pas fastrpc rpmsg_qcom_glink_smem; do
    hit=$(find "$ROOT/lib/modules" -name "${m}.ko*" 2>/dev/null | head -1)
    printf '  %-24s %s\n' "$m" "${hit:-NOT FOUND}"
done

say "done"
du -sh "$ROOT"
