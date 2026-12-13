# Chinese input on Phosh (phosh-osk-stevia)

**Status: working.** Pinyin input is available on the on-screen keyboard, with a
candidate bar. Phrase input and prediction are **not** available — see
[Why no phrases](#why-no-phrases-and-prediction) below.

```
keyboard space bar:  中国 (py)
candidate bar:       噶a  嘎a  胳a  咖a  轧a  伽a  揸a  中
```

## The working configuration

### 1. uim must be installed with a pinyin engine

`stevia` links `libuim` and drives it directly (its 0.59 release notes:
*"Initial support for Japanese and Chinese via uim"*). Debian's
`phosh-osk-stevia` build has the uim symbols compiled in:

```
uim_create_context  uim_get_candidate  uim_candidate_select
uim_commit          uim_get_current_im_name  uim_get_display_name
```

Required packages (Debian forky): `uim`, `uim-data`, `uim-pinyin`,
`uim-gtk4-immodule`, `uim-gtk3-immodule`. Pinyin tables come from `uim-data`
(`py.scm`, `pyunihan.scm`, `pinyin-big5.scm`).

### 2. The input source entry must be `('ibus', 'uim:cn')`

This is the part that is impossible to guess: the entry is stored as an **ibus**
source whose id is `uim:cn`. stevia parses the id as `engine:language`, so it
loads the uim engine named `uim` for language `cn`.

```
$ gsettings get org.gnome.desktop.input-sources sources
[('xkb', 'us'), ('ibus', 'uim:cn')]
```

Everything else fails silently:

| Attempted id | Result |
|---|---|
| `('uim', 'pyunihan')` | ignored — not in the settings UI's layout registry |
| `('ibus', 'libpinyin')` | `ibus layout 'libpinyin' has no language - ignoring` |
| `('ibus', 'libpinyin:zh')` | `engine 'libpinyin' not usable for 'zh': Completion engine 'libpinyin' not found` |
| **`('ibus', 'uim:cn')`** | ✅ parsed, uim engine loaded, candidates shown |

There is no command-line documentation for this; the value was discovered by
adding the layout through the GUI and reading back the gsettings value.

### 3. Add it from the UI (recommended)

Phosh's own settings app manages the OSK layouts:

**Settings → On Screen Keyboard → 布局 (Layouts) → + 添加布局 → search `中文`
(or `Chinese`) → Chinese (pinyin) → 添加**

That writes the correct `('ibus','uim:cn')` entry. The layout list is *not* the
same as GNOME's Region & Language input sources; it is read and written by
`phosh-mobile-settings` (`/usr/bin/phosh-mobile-settings`, string
`input-sources`).

Command-line equivalent (works, but easy to get wrong):

```sh
gsettings set org.gnome.desktop.input-sources sources "[('xkb','us'),('ibus','uim:cn')]"
gsettings set org.gnome.desktop.input-sources current 1     # switch to pinyin
```

### 4. uim defaults (optional)

`~/.uim.d/customs/custom-global.scm` — written by `uim-custom-cli --save`:

```scheme
(define custom-activate-default-im-name? #t)
(define custom-preserved-default-im-name 'pyunihan)
(define enabled-im-list '(anthy-utf8 py pyunihan pinyin-big5))
```

Switch layouts by tapping the globe key on the OSK, or with
`gsettings set … current <index>`.

## Why no phrases and prediction

uim's pinyin engines are **table IMs**, not dictionary-driven IMEs:
`pyload.scm` registers `py`, `pyunihan` and `pinyin-big5` with
`generic-context-new`, and each rule is a plain *syllable → characters* table:

```scheme
;; pyunihan.scm
(define pyunihan-rule
  '(((("a")) ("吖" "啊" "嗄" "腌" "錒" "锕" "阿")) ...
```

There is no word dictionary and no prediction backend wired in:

- prediction customs (`*-use-prediction?`, `*-prediction-start-char-count`) exist
  **only for anthy** (Japanese) in `/usr/share/uim/anthy-custom.scm`;
- `generic-predict.scm` / `predict-*.scm` ship with uim but the pinyin IMs do not
  use them.

So typing `nihao` gives `你`, `尼`, `泥`, … one character at a time: that is how
uim's pinyin works, not a misconfiguration.

### Alternatives that do have phrases

| Engine | Phrases / prediction | Can stevia use it? |
|---|---|---|
| `ibus-libpinyin` | yes | **no** — stevia's ibus path only accepts keyboard-layout engines; it rejects `libpinyin` (see table above) |
| `fcitx5` + `fcitx5-chinese-addons` | yes | not through stevia. Would need the app-side GTK IM module plus its own candidate window; untested here on Phosh |
| `uim` + `anthy` | prediction (Japanese only) | yes, but Japanese |

Installed but not active on this system: `ibus`, `ibus-libpinyin` (session service
masked), `fcitx5`, `fcitx5-chinese-addons` (no autostart conflict while the
stevia+uim path is used).

## Related: locale (this mattered)

`/etc/locale.gen` shipped with **zero enabled entries** on this image. The
locales existed, but any `locale-gen` run (e.g. triggered by a libc upgrade)
would have deleted `zh_CN.UTF-8` and dropped the UI back to English/garble.
Fixed by adding:

```
zh_CN.UTF-8 UTF-8
en_US.UTF-8 UTF-8
```
