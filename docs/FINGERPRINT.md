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

## Files involved

```
files/etc/systemd/system/fprintd.service                        # Nura daemon wrapper
files/etc/systemd/system/fprintd.service.d/goodix-oplus.conf     # device/permission grants
files/etc/systemd/system/fprintd.service.d/10-pull-qsee.conf     # pulls the TEE layers
files/etc/systemd/system/qsee-supplicant.service(.d/nura.conf)
files/etc/systemd/system/qsee-app-loader@.service(.d/nura.conf, .d/ta-present.conf)
files/usr/local/bin/fprintd-daemon                              # exec wrapper for the Nura build
files/usr/local/bin/fprintd-list, fprintd-delete                # busctl replacements
```

Enrolled prints live in `/var/lib/fprint/<user>/goodixoplus/oplus:gfp9608/…`
and survive reboots; they are bound to the TEE's gatekeeper credential, so
re-flashing the TEE data can invalidate them — re-enroll if `Claim` works but
authentication always fails.
