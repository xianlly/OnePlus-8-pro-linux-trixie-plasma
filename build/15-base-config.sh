#!/bin/sh
# Stage 15: base configuration of the new root — mirror, apt tuning, hostname,
# locale skeleton. Keeps the image usable with `chroot` for the next stages.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

MIRROR_HOST=${MIRROR_HOST:-mirrors.ustc.edu.cn}
# http, not https, on purpose: this image can boot before its clock is valid
# (measured 1970-01-03 on the first hardware boot, with no NTP service), and
# every TLS connection then fails with "certificate is not yet valid or the
# system clock is incorrect" — apt cannot install anything at all. Debian
# archives are signature-verified, so http costs nothing in integrity.
MIRROR=${MIRROR:-http://${MIRROR_HOST}/debian/}
# trixie is the product baseline; see the note in 10-bootstrap.sh.
SUITE=${SUITE:-trixie}

say "apt sources: $MIRROR ($SUITE)"
cat > "$ROOT/etc/apt/sources.list" <<EOF
deb ${MIRROR} ${SUITE} main contrib non-free-firmware
deb ${MIRROR} ${SUITE}-updates main contrib non-free-firmware
deb ${MIRROR} ${SUITE}-backports main contrib non-free-firmware
EOF
# Stable suites have their own security archive; testing is covered by the main
# suite until it becomes stable. The Debian mirror (USTC here) also mirrors
# debian-security, which is much faster from the phone than security.debian.org
# (measured 2026-12-17: ~0.57 MB/s vs ~0.09 MB/s, and the r8 build spent 30+ min
# on security updates at the slow one). deb.debian.org has no /debian-security.
case "$SUITE" in
    trixie|bookworm|bullseye)
        if [ "$MIRROR_HOST" = "deb.debian.org" ]; then
            echo "deb http://security.debian.org/debian-security ${SUITE}-security main contrib non-free-firmware" \
                >> "$ROOT/etc/apt/sources.list"
        else
            echo "deb http://${MIRROR_HOST}/debian-security ${SUITE}-security main contrib non-free-firmware" \
                >> "$ROOT/etc/apt/sources.list"
        fi ;;
    *)
        echo "# security: testing is covered by the main suite until ${SUITE} gets its own" \
            >> "$ROOT/etc/apt/sources.list" ;;
esac
cat "$ROOT/etc/apt/sources.list"

say "apt tuning (IPv4 only, parallel-ish fetching, no translation downloads)"
mkdir -p "$ROOT/etc/apt/apt.conf.d"
cat > "$ROOT/etc/apt/apt.conf.d/99-build-tuning" <<'EOF'
// The mobile network's IPv6 path stalls; force IPv4 for reliability.
Acquire::ForceIPv4 "true";
Acquire::http::Pipeline-Depth "10";
Acquire::http::No-Cache "true";
Acquire::Languages "none";
Acquire::Retries "5";
APT::Install-Recommends "true";
APT::Install-Suggests "false";
EOF
cat "$ROOT/etc/apt/apt.conf.d/99-build-tuning"

say "hostname / locale skeleton"
echo oneplus8pro > "$ROOT/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\toneplus8pro\n' > "$ROOT/etc/hosts"
cat > "$ROOT/etc/locale.gen" <<'EOF'
en_US.UTF-8 UTF-8
zh_CN.UTF-8 UTF-8
EOF
cat > "$ROOT/etc/locale.conf" <<'EOF'
LANG=zh_CN.UTF-8
LANGUAGE=zh_CN:zh
EOF
cat "$ROOT/etc/locale.gen" "$ROOT/etc/locale.conf"

say "timezone: Asia/Shanghai (CST)"
# r8 was built without this and came up in Etc/UTC (the r7 tree had CST set by
# hand). The phone is in China; set it in the image.
ln -sf /usr/share/zoneinfo/Asia/Shanghai "$ROOT/etc/localtime"
echo Asia/Shanghai > "$ROOT/etc/timezone"
ls -l "$ROOT/etc/localtime"

say "fstab uses the filesystem UUID that the boot image already points at"
# The new tree is swapped in on the SAME filesystem, so the UUID does not change.
UUID=$(findmnt -no UUID / 2>/dev/null || true)
[ -n "$UUID" ] || UUID=53435945-dd1f-442b-aa82-a0991c92c96f
cat > "$ROOT/etc/fstab" <<EOF
UUID=${UUID}  /  ext4  errors=remount-ro  0 1
EOF
cat "$ROOT/etc/fstab"

say "verify: apt update inside the chroot"
chroot_run "$ROOT" apt-get update 2>&1 | tail -6

say "done"
