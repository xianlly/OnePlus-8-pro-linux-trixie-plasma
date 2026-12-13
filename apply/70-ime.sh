#!/bin/sh
# Chinese (pinyin) on the Phosh on-screen keyboard.
#
# phosh-osk-stevia drives uim directly, so the "input source" is an ibus entry
# whose id is `uim:cn` — stevia parses it as engine:language. Any other spelling
# is silently ignored. See docs/IME.md.
. "$(dirname "$0")/lib.sh"

need_root

USER_NAME=${IMO_USER:-mobian}
USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
[ -n "$USER_HOME" ] || die "user $USER_NAME not found"

say "1/4 packages"
apt-get install -y uim uim-data uim-pinyin uim-gtk3-immodule uim-gtk4-immodule 2>&1 | tail -3
for p in uim uim-data uim-pinyin; do
    printf '   %-14s %s\n' "$p" "$(dpkg-query -W -f='${Version}' "$p" 2>/dev/null || echo MISSING)"
done

say "2/4 uim defaults for $USER_NAME"
su - "$USER_NAME" -c "uim-custom-cli --save custom-activate-default-im-name? '#t'" >/dev/null 2>&1 || true
su - "$USER_NAME" -c "uim-custom-cli --save custom-preserved-default-im-name 'pyunihan'" >/dev/null 2>&1 || true
grep -E 'default-im|enabled-im' "$USER_HOME/.uim.d/customs/custom-global.scm" 2>/dev/null | head -4

say "3/4 input sources: us keyboard + pinyin"
# These are per-user dconf settings, so run them in the user's session.
su - "$USER_NAME" -c 'export XDG_RUNTIME_DIR=/run/user/$(id -u)
gsettings set org.gnome.desktop.input-sources sources "[('"'"'xkb'"'"','"'"'us'"'"'),('"'"'ibus'"'"','"'"'uim:cn'"'"')]"
gsettings get org.gnome.desktop.input-sources sources' 2>/dev/null || \
    warn "could not set input sources now — do it from Settings → On Screen Keyboard → 布局"

say "4/4 restart the OSK"
su - "$USER_NAME" -c 'export XDG_RUNTIME_DIR=/run/user/$(id -u); systemctl --user restart mobi.phosh.OSK.service' 2>/dev/null || true
sleep 2

cat <<'EOF'

Check by hand:
  1. open Text Editor and tap the text area
  2. the space bar should read "中国 (py)"; if it says English (US), tap the globe key
  3. type nihao -> the candidate bar shows 你, 尼, 泥, ...

The UI route is the reliable one:
  Settings -> On Screen Keyboard -> 布局 -> + 添加布局 -> search 中文 -> Chinese (pinyin)

Note: uim's pinyin engines are table-based, so candidates are single characters.
There is no phrase dictionary and no prediction for Chinese in uim (see docs/IME.md).
EOF
