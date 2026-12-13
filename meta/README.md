# Raw dumps from the verified device

These files are the evidence behind `docs/STATUS.md`. They were captured on the
working system, not written by hand.

| File | Content |
|---|---|
| `system.txt` | kernel version, full kernel command line, `/etc/os-release`, enabled unit list, failed units, loaded modules, `/lib/modules`, firmware directory listing, `/usr/share/qcom` tree shape, key package versions, md5 of the sensor-stack binaries, sizes of `/usr/local/lib/musl` and the registry |
| `packages.tsv` | every installed package with version and dpkg status |
| `selections.txt` | `dpkg --get-selections` output |

## Sanitised before publishing

- `androidboot.serialno=` in the kernel command line → `XXXXXXXX`
- the Wi-Fi PSK in `files/etc/NetworkManager/system-connections/` → placeholder
- LAN address and Bluetooth MAC in the docs → documentation ranges / `DE:AD:BE:EF`

Nothing else was altered.
