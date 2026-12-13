# Plasma Mobile on the OnePlus 8 Pro (forky)

Status: **installed and boots, but the mobile shell is not usable yet** — after
unlocking, taps do nothing. Root cause identified below; it is a Plasma Mobile
shell bug, not a driver problem.

## What works

| Layer | State | Evidence |
|---|---|---|
| kwin_wayland | ✅ starts, takes DRM, renders | plane allocated by `kwin_wayland`, `DSI-1 enabled`, `crtc-0 active=1` |
| GPU (freedreno) | ✅ | kwin + plasmashell render, no GPU errors |
| Touchscreen | ✅ events are correct | evtest on `s6sy761`: `ABS_MT_TRACKING_ID` / `ABS_MT_POSITION_X/Y` / `SYN_REPORT` all present, libinput reports `Capabilities: touch` |
| Touch in practice | ✅ on the lock screen | PIN unlock works, so events reach the compositor and the shell |
| Install | ✅ 377 packages, **no SDDM** | `display-manager` still points at greetd |
| Session selection | ✅ | greeter lists `Phosh`, `Plasma`, `Plasma Mobile` |

## What is broken

After unlocking, the home screen ignores taps. Two shell bugs, in order of impact:

### 1. `raiselockscreenplugin` retry loop (blocks input)

```
raiselockscreenplugin: Unable to set overlay: unable to get wayland window
raiselockscreenplugin: Initialized overlay successfully     (repeats)
```

`LockscreenOverlay.qml` (in the `org.kde.plasma.mobile.panel` applet) uses the
singleton `RaiseLockscreen` from
`/usr/lib/aarch64-linux-gnu/qt6/qml/org/kde/plasma/private/mobileshell/raiselockscreenplugin/`.
Its `window` property never resolves, the overlay is re-created on every retry,
and the stacked full-screen overlays swallow every tap.

The plugin cannot simply be removed — the panel applet hard-depends on it:

```
error when loading applet "org.kde.plasma.mobile.panel"
  Type LockscreenOverlay unavailable
  module "...raiselockscreenplugin" plugin "raiselockscreenplugin" not found
```

That is why removing `libraiselockscreenplugin.so` makes things worse (the panel
disappears entirely). It was restored.

### 2. `mobiledata` quick setting busy loop (fixed)

```
plasmashell[8787]: .../quicksetting.mobiledata/contents/ui/main.qml:24:
  TypeError: Cannot read property 'needsAPNAdded' of null
```

The applet could not see the modem object (ModemManager *does* expose it to
`mobian` — `mmcli -L` shows `Modem/0`), and each failure round-tripped over
D-Bus. Thread `QDBusConnection` sat at **66.8 % CPU** and plasmashell at **79 %**.

Fixed by dropping it from `~/.config/plasmamobilerc`:

```
[QuickSettings]
enabledQuickSettings=...,org.kde.plasma.quicksetting.wifi,org.kde.plasma.quicksetting.bluetooth,...
```

(backup kept next to the file). CPU dropped to ~55 % and the spam stopped.

## Why the display went black on the first reboot

Not Plasma: the phrog greeter's first atomic commit failed
(`connector DSI-1: Atomic commit failed: Device or resource busy`) and left the
connector `disabled`. `systemctl restart greetd` re-does the modeset and the
greeter comes back. Worth knowing before assuming a broken install.

## Next steps

1. Try the plain **Plasma** session (`plasma.desktop`) instead of
   `plasma-mobile.desktop`: it uses the desktop shell, which has no
   `LockscreenOverlay`, so it should be responsive. It also validates kwin +
   touch + audio + network on this hardware.
2. If the mobile shell is wanted, the fix belongs upstream: `RaiseLockscreen`
   must degrade gracefully when the window is unavailable. A local patch would
   have to replace `LockscreenOverlay.qml` inside the applet's compiled QML
   resource.
3. Phosh remains the working daily driver; the Plasma packages were installed
   without touching the boot path, so a reboot and session choice at the greeter
   is all that is needed to go back.
