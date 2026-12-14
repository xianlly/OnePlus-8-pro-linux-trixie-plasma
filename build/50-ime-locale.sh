#!/bin/sh
# Stage 50: Chinese input + zh_CN locale.
#
# Plasma Mobile's on-screen keyboard is maliit, started by KWin's virtual
# keyboard (the shell toggles Keyboards.KWinVirtualKeyboard). fcitx5 stays
# installed (useful for a desktop session with a real keyboard) but must NOT be
# exported in the Plasma Mobile session: QT_IM_MODULE=fcitx keeps Qt apps off the
# Wayland text-input protocol and the on-screen keyboard never appears.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "locales"
chroot_run "$ROOT" locale-gen 2>&1 | tail -4
chroot_run "$ROOT" locale -a 2>/dev/null | grep -iE '^(zh_CN|en_US)' | sed 's/^/  /'

say "fcitx5 + Chinese addons (phrase dictionary and prediction, unlike uim)"
chroot_run "$ROOT" apt-get install -y \
    fcitx5 fcitx5-chinese-addons fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
    fcitx5-config-qt fcitx5-modules 2>&1 | tail -5
chroot_run "$ROOT" dpkg-query -W -f='  ${Package} ${Version}\n' fcitx5 fcitx5-chinese-addons 2>/dev/null

say "fcitx5 profile: pinyin as the default engine"
mkdir -p "$ROOT/home/mobian/.config/fcitx5"
cat > "$ROOT/home/mobian/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us

[Groups/0/Items/1]
Name=pinyin

[GroupOrder]
0=Default
EOF
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.config/fcitx5

say "input method for Plasma Mobile: maliit through KWin's virtual keyboard"
# Plasma Mobile 6.3 brings its keyboard through KWin's virtual keyboard: the shell
# toggles Keyboards.KWinVirtualKeyboard and KWin starts the input-method client
# maliit-keyboard (its .desktop has X-KDE-Wayland-VirtualKeyboard=true).
# If QT_IM_MODULE=fcitx is exported, Qt apps talk to fcitx over D-Bus instead of
# the Wayland text-input protocol, so KWin never sees a request and no on-screen
# keyboard comes up (measured on the device 2026-12-14: the keyboard could not be
# summoned). Keep fcitx5 installed for desktop sessions, but do not export it in
# the Plasma Mobile session and do not autostart it there.
rm -f "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh"
rm -f "$ROOT/etc/xdg/autostart/org.fcitx.Fcitx5.desktop"
chroot_run "$ROOT" apt-get install -y maliit-keyboard 2>&1 | tail -3

say "fonts + Chinese Firefox UI"
chroot_run "$ROOT" apt-get install -y fonts-noto-cjk firefox-esr-l10n-zh-cn 2>&1 | tail -3 || warn "firefox pack skipped"

say "verify"
grep -E '^(LANG|LANGUAGE)' "$ROOT/etc/locale.conf" | sed 's/^/  /'
ls "$ROOT/usr/share/fcitx5/inputmethod/" 2>/dev/null | grep -i pinyin | sed 's/^/  engine: /'
# maliit ships the Chinese layouts (zh-hans / zh-hant); this is what the
# on-screen keyboard offers when the user switches its language.
ls "$ROOT/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/" 2>/dev/null | \
    grep -E '^zh' | sed 's/^/  maliit layout: /'
[ ! -e "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh" ] || \
    die "fcitx5.sh still in the Plasma session env — it kills the maliit keyboard"

say "done"
