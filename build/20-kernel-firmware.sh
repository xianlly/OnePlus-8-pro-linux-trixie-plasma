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

say "firmware closure: what this device has, the new root must have too"
# Two things a naive "-e $ROOT/lib/firmware/$fw" gets wrong (measured on 2026-12-13):
#   * modules ask for paths with wildcards — ath11k/QCA6390/hw2.0/* — so a plain
#     existence test reports a false miss for a directory that has 3 files;
#   * 69 of the 71 distinct firmware names requested by *all* modules belong to
#     hardware this phone does not have (rtl_bt, intel, renesas_usb_fw …). They
#     are absent on the running device too, so a blanket assertion can never pass.
# The rule that actually catches copy bugs: if the host has the file, the new
# root must have it. Firmware the host lacks is not our problem.
fwlist=$(mktemp)
find "$ROOT/lib/modules" -name '*.ko*' 2>/dev/null | while read -r m; do
    modinfo -F firmware "$m" 2>/dev/null
done | sort -u > "$fwlist"

missing=0
nofile=0
while IFS= read -r fw; do
    [ -z "$fw" ] && continue
    case "$fw" in
        *'*'*)
            for f in /lib/firmware/$fw; do
                [ -e "$f" ] || continue
                rel=${f#/lib/firmware/}
                if [ ! -e "$ROOT/lib/firmware/$rel" ]; then
                    echo "  MISSING $rel"
                    missing=$((missing+1))
                fi
            done
            continue
            ;;
    esac
    if [ ! -e "/lib/firmware/$fw" ] && [ ! -e "/usr/share/qcom/$fw" ]; then
        nofile=$((nofile+1))
        continue
    fi
    if [ ! -e "$ROOT/lib/firmware/$fw" ] && [ ! -e "$ROOT/usr/share/qcom/$fw" ]; then
        echo "  MISSING $fw"
        missing=$((missing+1))
    fi
done < "$fwlist"
requested=$(wc -l < "$fwlist")
rm -f "$fwlist"
echo "  requested distinct names:                  $requested"
echo "  absent here too (hardware we do not have): $nofile"
echo "  present on host but MISSING in the root:   $missing"
[ "$missing" -eq 0 ] || die "firmware closure is not satisfied — do not ship this rootfs"

say "done"
du -sh "$ROOT/lib/firmware" "$ROOT/usr/share/qcom" 2>/dev/null
