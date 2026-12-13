# Telephony: SMS and VoLTE calls

**Result on a real device (China Telecom, 5G SA):**

```
SMS   mmcli -s 0 --send      → successfully sent the SMS        (state: sent)
CALL  mmcli -m 0 --voice-create-call="number=10086"
      call0: dialing (outgoing-started) → ringing-out → active → terminated
DATA  unchanged: qmapmux0.0 got its /28, HTTP 204
```

Before this fix, sending an SMS failed with `cs-domain-not-available`.

## Why it fails without the fix

There is no CS domain on a VoLTE-only network: the carrier's 2G/3G circuit-switched
fallback is gone, so SMS can only travel over IMS. That requires the modem to be
**IMS-registered**, and that requires somebody in userspace to answer the modem's
IMS Data requests.

The IMS Data service is QMI **service 770** (IMSD), version 1:

- the modem (firmware) sends `IMSD 0x20` asking the application processor to
  bring up a connection with a given APN (e.g. `ims`), IP family and profile;
- the AP must start that connection with WDS Start Network and reply;
- `IMSD 0x21` stops it again.

`ModemManager` does not implement IMSD — it only does WDS (data), WMS (SMS) and
NAS/UIM. So the modem asks and nobody answers:

```
mmcli -s 0 --send
  → error: cs-domain-not-available
```

## Why Nura (postmarketOS) works

Because postmarketOS ships the IMSD responder: `81voltd`. In pmaports it is a hard
dependency of the `soc-qcom-modem` subpackage and is enabled at boot:

```
device/community/soc-qcom/APKBUILD:      soc-qcom-modem: depends="81voltd"
soc-qcom-modem-openrc.post-install:      rc-update add 81voltd default
```

With `81voltd` running, the modem brings up the IMS PDN, registers with the
carrier's IMS (the SIP stack lives in the **modem firmware**, not in userspace),
and from then on both VoLTE calls and SMS-over-IMS work through the modem while
`ModemManager` keeps using its normal WMS interface for the SMS itself.

## What this port does

Install the Debian build of `81voltd` (the Mobian port packages it as
`81voltd 1.2.0-2np1`, with the port's patches):

```sh
sudo apt-get install -y libqmi-proxy libqmi-glib5 libmm-glib0 libqrtr1
sudo dpkg -i 81voltd_1.2.0-2np1_arm64.deb     # see vendor/README.md
sudo systemctl enable --now 81voltd
```

`apply/60-telephony.sh` automates this.

What happens next, automatically:

```
81voltd[63628]: ModemManager QRTR modem removed / Deferring connection ...
[modem0/bearer1] net link qmapmux0.1 created (mux id 2)
[modem0/bearer1] couldn't start IPv4 network: 'CallFailed'  (pdn-ipv4-call-disallowed)
[modem0/bearer1] QMI IPv6 Settings: address 240e:57e:.../64
mmcli -b 1  →  apn: IMS | ip type: ipv6 | connected: yes | profile id: 2
```

The IMS APN is IPv6-only; the IPv4 attempt is refused by the network on purpose.
Data keeps working on `qmapmux0.0` — the IMS bearer lives on `qmapmux0.1`.

## Verifying

```sh
mmcli -b 1 | grep -E 'apn|ip type|connected'     # IMS bearer up
mmcli -m 0 --voice-list-calls                    # voice interface present
mmcli -m 0 --voice-create-call="number=10086"    # free test target
journalctl -u ModemManager | grep call0          # dialing -> ringing-out -> active
mmcli -m 0 --voice-hangup-all
```

`qmicli -d qrtr://3 --imsa-get-ims-registration-status` may still answer
`InvalidOperation` even when calls work — do not trust it, trust a real call.

## The suspend conflict — read this

`docs/SLEEP.md` disables the modem's wakeup sources so that `s2idle` lasts longer
than a few seconds. That has a direct cost once telephony works:

| modem wakeup | s2idle with RTC alarm at 30 s | incoming call while suspended |
|---|---|---|
| `disabled` (the sleep fix) | **92 s** (target 90) | **cannot wake the phone** |
| `enabled` | **5 s** | wakes and rings |

So you must pick one:

```sh
# a phone that receives calls (worse idle power):
sudo systemctl disable --now modem-wakeup-off.service

# a device that sleeps properly (no incoming calls while suspended):
sudo systemctl enable --now modem-wakeup-off.service
```

Outgoing calls and SMS work either way.

## Notes

- The IMS APN is pushed by the modem inside `IMSD 0x20`; you do not create it by
  hand, and NetworkManager does not need an `ims` profile.
- Call audio is a separate path that the device support already provides:
  `q6voiced` + `sdx55-callaudio` (active) and a `CallAudio` PipeWire client.
  `gnome-calls` is the dialer.
- After restarting `ModemManager`, `81voltd` re-establishes the IMS bearer by
  itself; verified.


## Verified after a reboot

Everything above was re-checked after a cold boot, with the power-first policy
below active:

```
81voltd            enabled / active
bearer 0           apn: IMS    ipv6      qmapmux0.0   connected
bearer 1           apn: ctnet  ipv4v6    qmapmux0.1   connected   (data http=204)
voice interface    present, no calls
SMS                successfully sent the SMS  ->  state: sent
sensors            4/4
failed units       0
```

**Bearer indices are not stable across boots.** On one boot the IMS bearer was
`Bearer/1`, on the next it was `Bearer/0` — the modem creates them in whatever
order it likes. Do not hard-code an index; find the IMS bearer by its APN:

```sh
for b in 0 1 2; do mmcli -b $b 2>/dev/null | grep -q 'apn: IMS' && echo "IMS bearer = $b"; done
```
