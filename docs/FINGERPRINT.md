# Fingerprint (Goodix optical under-display, `oplus:gfp9608`)

Symptom when it is not working: GNOME Settings shows the fingerprint panel but
any attempt to use it fails with

```
Claiming device Goodix optical under-display sensor (Oplus QSEE TA) failed:
GDBus.Error:net.reactivated.Fprint.Error.Internal:
Open failed with error: opening Goodix TA (qsee-app-loader running?):
No such file or directory
```

## Why

The Goodix driver does not talk to the sensor directly. The matching algorithm
runs as a **Trusted Application inside the Qualcomm TEE**, and the TEE must be
brought up in two layers first:

| Layer | Unit | Job |
|---|---|---|
| 1 | `qsee-supplicant.service` | QSEECOM client that gives userspace a TEE channel |
| 2 | `qsee-app-loader@gfp9608.service` | loads and *keeps loaded* the `gfp9608` TA |

Both were **disabled** on this system, so after a reboot the fingerprint reader
was dead even though the daemon and the enrolled prints were intact. Bringing
them up immediately fixes it:

```
qsee-app-loader[24875]: event=application_loaded app=gfp9608 session=1
```

`fprintd`'s drop-in (`files/etc/systemd/system/fprintd.service.d/10-pull-qsee.conf`)
now declares them as dependencies, and both units are `enable`d so the TA is
loaded at boot:

```ini
[Unit]
Wants=qsee-supplicant.service qsee-app-loader@gfp9608.service
After=qsee-supplicant.service qsee-app-loader@gfp9608.service
```

## The `fprintd` instance trap

`fprintd.service` is `Type=dbus` with `BusName=net.reactivated.Fprint`, and
`net.reactivated.Fprint` is *also* D-Bus activatable. If you both `enable` the
unit and let D-Bus activate it, you end up with two daemons fighting for the
name:

```
fprintd[25232]: Failed to get name: net.reactivated.Fprint
systemd[1]: fprintd.service: Scheduled restart job, restart counter is at 3.
```

**Do not `systemctl enable fprintd`.** Leave it to D-Bus activation, or keep a
single instance. If you already have the loop:

```sh
systemctl stop fprintd
pkill -f /usr/local/nura/bin/fprintd
systemctl reset-failed fprintd
systemctl start fprintd     # or just let the next D-Bus call start it
```

## Checking it without a finger

```sh
busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
  net.reactivated.Fprint.Manager GetDevices
# ao 1 "/net/reactivated/Fprint/Device/0"

busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
  net.reactivated.Fprint.Device Claim s mobian
# no output = success (this is exactly what Settings does)

busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
  net.reactivated.Fprint.Device ListEnrolledFingers s mobian
# as 1 "right-index-finger"
```

A real authentication needs a finger on the sensor, so do that from
Settings → Fingerprint.

## Command-line tools

The Nura fprintd build ships **only the daemon** — there is no `fprintd-list`,
`fprintd-enroll` or `fprintd-verify`. On this system those names had been
replaced by wrappers pointing at `/home/mobian/nura-fprintd/usr/bin/...`, which
does not exist, so every CLI call failed misleadingly.

`files/usr/local/bin/fprintd-list` and `fprintd-delete` are small `busctl`
based replacements that work. Enrollment is best done through Settings.

On trixie `fprintd-enroll` / `fprintd-verify` were missing entirely. They are
the distro's clients (same D-Bus API) and are taken from Debian's `fprintd`
package without installing its daemon or unit:

```sh
cd /tmp && apt-get download fprintd && dpkg-deb -x fprintd_*.deb /tmp/fpclient
install -m 755 /tmp/fpclient/usr/bin/fprintd-enroll /usr/local/bin/
install -m 755 /tmp/fpclient/usr/bin/fprintd-verify /usr/local/bin/
```

## What trixie was missing (found 2026-12-14)

Three things the forky/Phosh root had but the clean trixie image did not:

| Missing | Symptom | Fix |
|---|---|---|
| `/usr/share/dbus-1/system.d/net.reactivated.Fprint.conf` | daemon dies with `Failed to get name: net.reactivated.Fprint` | the policy file is in `files/` now |
| `/usr/share/polkit-1/actions/net.reactivated.fprint.device.policy` | `fprintd-list`: `Action net.reactivated.fprint.device.verify is not registered` | same |
| `/var/lib/fprint/<user>/goodixoplus`, `/var/lib/goodix-oplus` | `Failed to discover prints` even with a print enrolled; the Gatekeeper credential is written there | stage 35 creates the directories (root, 0700) |

With those in place: `GetDevices` returns `/net/reactivated/Fprint/Device/0`,
`fprintd-enroll -f right-thumb mobian` completes (`enroll-completed`), and
`ListEnrolledFingers` lists `"right-thumb"`.

`/etc/fprintd.conf` is absent on the Phosh root too; the "Could not open" line is
harmless. The daemon (Type=dbus, Restart=always) exits after about 30 idle
seconds and systemd restarts it — seen in the journal as a restart every ~30 s.

**Verified 2026-12-14 (after re-enroll)**: the first enrollment completed but
`fprintd-verify -f right-thumb mobian` returned `verify-no-match` twice (15–20 s).
Deleting and re-enrolling (8 clean `enroll-stage-passed`, no retries) then gave
`Verify result: verify-match (done)` with rc 0. So enrollment and verification
both work; the first template was simply not good enough.

## Lock-screen unlock (2026-12-14): works

Building blocks in place on trixie:

- `libpam-fprintd` installed; `/etc/pam.d/kde`, `kde-fingerprint`, `kde-smartcard`
  are in `files/` (they come from kscreenlocker's `/usr/lib/pam.d/`, where PAM
  resolves modules against `/usr/lib/security` — a path Debian arm64 does not
  have).
- `goodix-fp-overlay` built from the Nura source (`fingerprint/overlay`): needed
  `layer-shell-qt` headers (built 6.3.4-1 from the trixie source package),
  `plasma-wayland-protocols` + the `kde-lockscreen-overlay-v1.xml` from 1.23.0.
  Installed to `/usr/bin` with its `.desktop` autostart entry and the systemd
  user drop-in `restart.conf`.

Three problems had to be fixed after that, each one hiding the next:

1. **The ring was hidden behind the lock screen.** kscreenlocker 6.3.5's greeter
   sets its layer surface to the Overlay layer; our overlay is also Overlay and
   was created earlier, so the greeter covered it. Upstream kscreenlocker!283
   lowers the greeter to Top. Patched and rebuilt
   (`patches/kscreenlocker-6.3.5-greeter-layershell-top.patch`, install
   `libkscreenlocker6_*.deb`, unlock + lock to start a new greeter).
2. **PAM succeeded but the lock screen never unlocked.** The Plasma Mobile 6.3.6
   `LockScreenState.qml` only acts on `onSucceeded` when
   `authenticator.hadPrompt` is true. A fingerprint (or smartcard) success is a
   non-interactive authentication — no prompt is shown — so `hadPrompt` stays
   false and the successful result is ignored. The patched QML in `files/`
   unlocks on any success.
3. **`pam_authenticate()` never returned.** `kde-fingerprint`'s stock
   `auth optional pam_kwallet5.so` prompts for a password after the fingerprint
   matched; the greeter's PAM worker waits in a nested event loop for a response
   that never comes. The `files/` copy drops that one line.

With those three in place: lock → `finger-needed` → ring → finger → `verify-match`
→ `pam_fprintd` returns success → `onSucceeded` → unlock. Confirmed on the device
by the user (fingerprint unlock works; PIN still works).

### 2026-12-17 relapse: r7 shipped the stock greeter

The r7 image had the **stock** `kscreenlocker_greet` (md5 `1b8a3e2d…`, greeter on
the Overlay layer) — the patched build (`e3ba6587…`, Top) from `fe64893` was lost
in the rebuild because `/srv/build/debs` did not contain the .deb. Symptoms looked
unpredictable: the ring was hidden whenever the lock screen UI rendered, but
visible on a black (unrendered) lock screen and on the desktop after unlock.
`goodix-fp-overlay` itself was fine (`lockscreen overlay: allowed`,
`finger-needed=1`, `finger-present=1` in its debug log).

Fix: the patched .deb now lives in the repo at
`debs/libkscreenlocker6_6.3.5-1_arm64.deb`; stage 40 falls back to it when
`$DEBS` has none and checks the greeter md5, stage 62 asserts it again.
Installing it on the running r7 restored the ring immediately (user confirmed).

Troubleshooting notes (what the journal showed along the way):

- `fprintd` debug env (`G_MESSAGES_DEBUG=all` in a drop-in) prints
  `verify_cb: result verify-match` / `verify-no-match` and the identify result.
- `kscreenlocker_greet.debug=true` (via `/etc/xdg/QtProject/qtlogging.ini`) prints
  `[PAM worker kde-fingerprint] Authenticate: Authentication done, result code: …`.
- A first enrollment can be too poor to match (verify-no-match): delete
  (`DeleteEnrolledFingers`) and re-enroll with 8 clean stages.

## Files involved

```
files/etc/systemd/system/fprintd.service                        # Nura daemon wrapper
files/etc/systemd/system/fprintd.service.d/goodix-oplus.conf     # device/permission grants
files/etc/systemd/system/fprintd.service.d/10-pull-qsee.conf     # pulls the TEE layers
files/etc/systemd/system/qsee-supplicant.service(.d/nura.conf)
files/etc/systemd/system/qsee-app-loader@.service(.d/nura.conf, .d/ta-present.conf)
files/usr/local/bin/fprintd-daemon                              # exec wrapper for the Nura build
files/usr/local/bin/fprintd-list, fprintd-delete                # busctl replacements
files/etc/pam.d/kde, kde-fingerprint, kde-smartcard             # PAM services (fingerprint: no pam_kwallet5 auth)
files/usr/share/plasma/shells/org.kde.plasma.mobileshell/contents/lockscreen/LockScreenState.qml
                                                                # unlocks on non-interactive (fingerprint) success
files/usr/share/dbus-1/system.d/net.reactivated.Fprint.conf      # who may own the name
files/usr/share/polkit-1/actions/net.reactivated.fprint.device.policy  # polkit actions
patches/kscreenlocker-6.3.5-greeter-layershell-top.patch        # ring above the lock screen
```

Enrolled prints live in `/var/lib/goodix-oplus/<user>/goodixoplus/oplus:gfp9608/…`
(seen in the fprintd debug log) and survive reboots; they are bound to the TEE's
gatekeeper credential, so re-flashing the TEE data can invalidate them —
re-enroll if `Claim` works but authentication always fails.
