#!/bin/sh
# Stage 50: Chinese input + zh_CN locale.
#
# Plasma Mobile's on-screen keyboard is maliit, started by KWin's virtual
# keyboard (the shell toggles Keyboards.KWinVirtualKeyboard). **Only maliit is
# kept**: fcitx5 is not installed. It used to be (for its phrase dictionary),
# but it showed up as two extra entries in Settings → Keyboard → Virtual Keyboard
# ("Fcitx 5" and "Fcitx 5 Wayland Launcher") and, whenever QT_IM_MODULE=fcitx
# was exported, it kept Qt apps off the Wayland text-input protocol so the
# on-screen keyboard never appeared.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "locales"
chroot_run "$ROOT" locale-gen 2>&1 | tail -4
chroot_run "$ROOT" locale -a 2>/dev/null | grep -iE '^(zh_CN|en_US)' | sed 's/^/  /'

say "only maliit: remove any fcitx5 left by an earlier image/base"
if chroot_run "$ROOT" dpkg-query -W -f='${Status}\n' fcitx5 >/dev/null 2>&1; then
    chroot_run "$ROOT" apt-get purge -y 'fcitx5*' 'libfcitx5*' 2>&1 | tail -2
    chroot_run "$ROOT" apt-get autoremove --purge -y 2>&1 | tail -2
fi
rm -rf "$ROOT/home/mobian/.config/fcitx5"
rm -f "$ROOT/etc/xdg/autostart/org.fcitx.Fcitx5.desktop"
rm -f "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh"

say "input method for Plasma Mobile: maliit through KWin's virtual keyboard"
# Plasma Mobile 6.3 brings its keyboard through KWin's virtual keyboard: the shell
# toggles Keyboards.KWinVirtualKeyboard and KWin starts the input-method client
# maliit-keyboard (its .desktop has X-KDE-Wayland-VirtualKeyboard=true).
chroot_run "$ROOT" apt-get install -y maliit-keyboard 2>&1 | tail -3

say "fonts + Chinese Firefox UI"
chroot_run "$ROOT" apt-get install -y fonts-noto-cjk firefox-esr-l10n-zh-cn 2>&1 | tail -3 || warn "firefox pack skipped"

say "verify"
grep -E '^(LANG|LANGUAGE)' "$ROOT/etc/locale.conf" | sed 's/^/  /'
# maliit ships the Chinese layouts (zh-hans / zh-hant); this is what the
# on-screen keyboard offers when the user switches its language.
ls "$ROOT/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/" 2>/dev/null | \
    grep -E '^zh' | sed 's/^/  maliit layout: /'
[ ! -e "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh" ] || \
    die "fcitx5.sh still in the Plasma session env — it kills the maliit keyboard"
# fcitx5 must be gone: it adds the two Fcitx entries to the Virtual Keyboard list
if chroot_run "$ROOT" dpkg-query -W -f='${Status}\n' 'fcitx5*' 2>/dev/null | grep -q 'install ok installed'; then
    die "fcitx5 is still installed — only maliit should be there"
fi
echo "  fcitx5: not installed (maliit only)"

say "done"
