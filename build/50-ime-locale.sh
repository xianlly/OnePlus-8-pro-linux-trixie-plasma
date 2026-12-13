#!/bin/sh
# Stage 50: Chinese input (fcitx5, with phrases) + zh_CN locale.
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

say "session environment for fcitx5 (Plasma only, sourced by plasma-workspace)"
mkdir -p "$ROOT/home/mobian/.config/plasma-workspace/env"
cat > "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh" <<'EOF'
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
EOF
chmod 755 "$ROOT/home/mobian/.config/plasma-workspace/env/fcitx5.sh"
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.config/plasma-workspace

say "fcitx5 autostart, Plasma sessions only"
mkdir -p "$ROOT/etc/xdg/autostart"
cat > "$ROOT/etc/xdg/autostart/org.fcitx.Fcitx5.desktop" <<'EOF'
[Desktop Entry]
Name=Fcitx 5
Comment=Start Input Method
Exec=fcitx5 -d --replace
Icon=fcitx
Type=Application
OnlyShowIn=KDE;
X-GNOME-Autostart-Phase=Applications
EOF

say "fonts + Chinese Firefox UI"
chroot_run "$ROOT" apt-get install -y fonts-noto-cjk firefox-esr-l10n-zh-cn 2>&1 | tail -3 || warn "firefox pack skipped"

say "verify"
grep -E '^(LANG|LANGUAGE)' "$ROOT/etc/locale.conf" | sed 's/^/  /'
ls "$ROOT/usr/share/fcitx5/inputmethod/" 2>/dev/null | grep -i pinyin | sed 's/^/  engine: /'

say "done"
