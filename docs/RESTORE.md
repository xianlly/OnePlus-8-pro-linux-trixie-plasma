# Restore the verified rootfs snapshot

Snapshot: `forky-sleep-fp.tar.zst` — 3,478,611,310 B
sha256 `2a94d13fc65cd54bf59440434a4936e3ed499caf6eb982d38221410994e3e184`

It contains the whole root filesystem (forky/sid + Phosh + all the fixes),
excluding `/oldroot`, `/var/tmp` and the tmpfs mounts.

## Rule zero: the boot image must match the filesystem UUID

```
rootfs UUID       = 53435945-dd1f-442b-aa82-a0991c92c96f
/etc/fstab  /     = UUID=53435945-dd1f-442b-aa82-a0991c92c96f
kernel cmdline    = root=UUID=53435945-dd1f-442b-aa82-a0991c92c96f
```

The paired boot image is **`boot-m1-mobian.img`**
(31,432,704 B, sha256 `391c9f15314d3dca5d4322335ae9047765142d87ddaba16fa02c3c86d53ec92d`).

`boot-m1-forky.img` (sha256 `1e7740dc…`) has `root=UUID=5d27b8c2-…` and belongs
to an older install. The two images are byte-identical apart from those 29 bytes.

## Why you cannot just flash the tarball

Turning the tarball into a raw ext4 image and running
`fastboot flash userdata image.img` fails: Windows fastboot aborts with
`libc++abi: terminating due to uncaught exception of type std::bad_alloc` after
a few seconds, and `-S 512M` chunking does not change that. Verified twice.

## Restore procedure (in-place swap)

### 1. Get a bootable system

Flash the paired boot image and, if needed, restore any bootable rootfs first:

```sh
fastboot flash boot boot-m1-mobian.img
fastboot reboot
```

### 2. Stream the snapshot onto the device, into a staging directory

Do **not** copy the tarball to the device first: unpacking next to it needs
~8.5 GiB free and the partition may not have it.

```sh
zstdcat forky-sleep-fp.tar.zst | ssh root@<device> \
  'mkdir -p /newroot && tar -xpf - -C /newroot --numeric-owner --xattrs --xattrs-include="*" --acls'
```

Check it: `find /newroot | wc -l` should be ~143,656 and
`/newroot/etc/os-release` must say `forky`.

### 3. Swap the roots with renames only

`apply/swap-to-forky.py` moves every old top-level entry into `/oldroot`, then
moves `/newroot/*` up, then verifies. It uses `rename()` exclusively, so no
binary from the old root is executed while the system is half-swapped, and every
step rolls back on failure.

```sh
scp apply/swap-to-forky.py root@<device>:/root/swap.py
ssh root@<device> "setsid nohup python3 /root/swap.py >/run/swap.out 2>&1 </dev/null &"
```

The device reboots when the swap succeeds. If it does not come back, the old
tree is intact under `/oldroot` and `/newroot` still holds the new one — reverse
the two renames.

### 4. First boot

`x-systemd.growfs` grows the filesystem to the partition size (16 GiB →
217 GiB). Then:

```sh
systemctl --failed --no-legend
./apply/90-verify.sh
monitor-sensor          # four sensors
```

### 5. Clean up

Once you are happy, `rm -rf /oldroot` frees ~4.4 GiB.

## Networking after restore

- Wi-Fi profile `<YOUR_HOTSPOT>` gives the device a DHCP address.
- Mobile data: `mmcli -m 0` should show `state: connected` and
  `qmapmux0.0` gets a `10.x.x.x/30` address. If it does not come up by itself,
  restart `sdx55-firmware.service`, `sdx55-sim.service` and `ModemManager`.
- The USB gadget profile (`USB.nmconnection`) is `10.66.0.1/24` with
  `method=shared`; Windows has no CDC ECM driver for it, so use Wi-Fi for SSH.

## Known first-boot oddities

- The device clock may be behind until NTP syncs; `tar` then warns about
  "timestamps in the future" — harmless.
- `fprintd` stays inactive until something talks to
  `net.reactivated.Fprint`; that is correct (D-Bus activation).
