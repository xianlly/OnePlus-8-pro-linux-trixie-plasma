# Suspend / resume

Target: `s2idle` (the only state this kernel offers — `/sys/power/mem_sleep = [s2idle]`).

Final result on a real device:

```
asleep_seconds=92   (RTC alarm was 90 s)
suspend_stats.success: 3 -> 4
after resume: sensors 4/4, Wi-Fi, qmapmux0.0, Bluetooth, TEE — all still active,
              systemctl --failed is empty
```

Power-key wake also verified by hand.

## Trap 1 — you cannot test suspend while charging

With USB attached the charger driver refuses to suspend:

```
PM: suspend entry (s2idle)
qcom-pm8150b-charger c440000.spmi:pmic@2:charger@1000: battery is charging, not suspending
PM: suspend exit
```

`/sys/power/suspend_stats/last_failed_errno` = `-16` (`EBUSY`) and the whole
attempt lasts ~50 ms. This is the driver's deliberate policy, not a bug.

**Always test on battery:**

```sh
cat /sys/class/power_supply/bq27411-0/status    # must be "Discharging"
```

## Trap 2 — the modem wakes the SoC every ~2 seconds

With the battery test in place the system entered `s2idle` and came back after
**2–4 seconds** with `suspend_stats.success` incremented. The RTC alarm was
untouched, so something else woke it.

Measuring the wakeup-source counters before/after a suspend identifies it:

```sh
for w in /sys/class/wakeup/wakeup*; do
  printf '%s %s\n' "$(cat $w/name)" "$(cat $w/active_count)"
done | sort > /tmp/before
echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +60 > /sys/class/rtc/rtc0/wakealarm
sleep 2; echo mem > /sys/power/state
# ...same snapshot into /tmp/after, then diff
```

Result:

```
1c00000.pcie      3 -> 4
1c10000.pcie      2 -> 3
```

combined with dmesg showing the MHI bouncing in and out of its low-power state:

```
mhi mhi0: Entered with PM state: M3, MHI state: M3
mhi mhi0: State change event to state: M0
mhi mhi0: Allowing M3 transition
mhi mhi0: Waiting for M3 completion
```

The SDX55 modem sits behind PCIe/MHI and its M3↔M0 churn fires interrupts that
end every idle window.

## Fix

Disable the modem's ability to wake the SoC, before every suspend and at boot:

```sh
# /usr/local/sbin/modem-wakeup-off.sh  (see files/usr/local/sbin/)
for d in /sys/bus/mhi/devices/mhi0/power/wakeup \
         /sys/bus/mhi/devices/mhi1/power/wakeup \
         /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] || continue
    [ "$(cat "$d")" = enabled ] && echo disabled > "$d"
done
```

```ini
# /etc/systemd/system/modem-wakeup-off.service
[Unit]
Description=Keep SDX55 PCIe/MHI from aborting s2idle
Before=sleep.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/modem-wakeup-off.sh

[Install]
WantedBy=multi-user.target sleep.target
```

With that in place a 90 s RTC-alarm test slept 92 s and resumed cleanly.

### The tradeoff

The modem can no longer wake the phone, so an **incoming call or SMS will not
resume the device on its own**. Calls need an IMS/VoLTE client anyway (see
`STATUS.md`), and mobile data reconnects after the user wakes the phone.
If you would rather be woken by the modem, drop `modem-wakeup-off.service` and
accept the 2-second wake loop.

## Test recipe

```sh
# on battery only
echo 0 > /sys/class/rtc/rtc0/wakealarm
echo "+90" > /sys/class/rtc/rtc0/wakealarm
S=$(date +%s)
echo mem > /sys/power/state
echo "slept $(( $(date +%s) - S ))s"
cat /sys/power/suspend_stats/success
```

Notes:

- `rtcwake -m mem -s 30` misbehaves here because the RTC and the wall clock
  disagree (the RTC reports 1970 until NTP has run); writing
  `+N` to `/sys/class/rtc/rtc0/wakealarm` directly works.
- `phosh`'s `sleep-inactive-battery-timeout` is 900 s, so a healthy system will
  suspend by itself after 15 minutes idle — which is exactly why this had to be
  fixed before calling the port usable.
- After resume, `hexagonrpcd-sdsp` and `iio-sensor-proxy` are both
  `Restart=always`, so they come back by themselves.
