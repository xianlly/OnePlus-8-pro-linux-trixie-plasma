#!/usr/bin/env python3
"""Replace the running root filesystem with the staged /newroot tree.

Phase A renames every old top-level entry into /oldroot (instant, reversible).
Phase B renames every /newroot entry up to /. Both are pure rename() calls, so
no binary from the old root is executed while the system is in the half-swapped
state. Verification failure triggers an automatic rollback.
"""
import os, sys, time, ctypes

NEW = "/newroot"
OLD = "/oldroot"
KEEP = {"proc", "sys", "dev", "run", "tmp", "newroot", "oldroot"}

_log = open("/run/swap.log", "a", buffering=1)


def L(*parts):
    msg = "%s %s" % (time.strftime("%H:%M:%S"), " ".join(str(p) for p in parts))
    _log.write(msg + "\n")
    os.write(2, (msg + "\n").encode())


def entries(path):
    return sorted(e for e in os.listdir(path) if e not in (".", ".."))


def main():
    os.chdir("/")

    # ---- preflight -------------------------------------------------------
    rel = open(NEW + "/etc/os-release").read()
    if "forky" not in rel:
        L("ABORT: %s/etc/os-release is not forky" % NEW)
        return 2
    n = sum(len(d) for _, _, d in os.walk(NEW))
    L("staged tree: os-release ok, %d dirs" % n)
    if not os.path.exists(NEW + "/usr/bin/bash"):
        L("ABORT: no /usr/bin/bash in staged tree")
        return 2

    fst = os.statvfs("/")
    free_gb = fst.f_bavail * fst.f_frsize / 1e9
    L("free space: %.2f GB" % free_gb)

    os.makedirs(OLD, exist_ok=True)

    # ---- phase A: old root aside ----------------------------------------
    moved_a = []
    for name in entries("/"):
        if name in KEEP:
            continue
        src, dst = "/" + name, OLD + "/" + name
        try:
            os.rename(src, dst)
            moved_a.append(name)
            L("A moved %-10s -> %s" % (name, dst))
        except OSError as e:
            L("A FAILED %s: %s" % (name, e))
            L("rolling back phase A")
            for m in reversed(moved_a):
                try:
                    os.rename(OLD + "/" + m, "/" + m)
                except OSError as e2:
                    L("  rollback error %s: %s" % (m, e2))
            return 3

    # ---- phase B: new root in place -------------------------------------
    moved_b = []
    for name in entries(NEW):
        src, dst = NEW + "/" + name, "/" + name
        if os.path.lexists(dst):
            L("B SKIP (target exists): %s" % name)
            continue
        try:
            os.rename(src, dst)
            moved_b.append(name)
            L("B moved %-10s -> /%s" % (name, name))
        except OSError as e:
            L("B FAILED %s: %s" % (name, e))
            L("rolling back phase B then A")
            for m in reversed(moved_b):
                try:
                    os.rename("/" + m, NEW + "/" + m)
                except OSError as e2:
                    L("  b-rollback error %s: %s" % (m, e2))
            for m in reversed(moved_a):
                try:
                    os.rename(OLD + "/" + m, "/" + m)
                except OSError as e2:
                    L("  a-rollback error %s: %s" % (m, e2))
            return 4

    # ---- verify ----------------------------------------------------------
    ok = True
    checks = [
        ("/usr/bin/bash", os.path.exists),
        ("/etc/os-release forky", lambda p: "forky" in open(p).read()),
        ("/oldroot/etc/os-release", os.path.exists),
        ("/usr/lib/systemd/systemd", os.path.exists),
    ]
    for label, fn in checks:
        target = label.split(" forky")[0]
        target = "/etc/os-release" if "forky" in label else target
        try:
            good = fn(target)
        except Exception as e:
            good = False
            L("check %s raised %s" % (label, e))
        L("verify %-28s %s" % (label, "OK" if good else "FAIL"))
        ok = ok and good

    if not ok:
        L("VERIFY FAILED - rolling back everything")
        for m in reversed(moved_b):
            try:
                os.rename("/" + m, NEW + "/" + m)
            except OSError as e:
                L("  b-rollback error %s: %s" % (m, e))
        for m in reversed(moved_a):
            try:
                os.rename(OLD + "/" + m, "/" + m)
            except OSError as e:
                L("  a-rollback error %s: %s" % (m, e))
        return 5

    open("/SWAP_OK", "w").write("swapped at %s\n" % time.ctime())
    L("SWAP COMPLETE - syncing and rebooting")

    os.sync()
    time.sleep(1)

    try:
        libc = ctypes.CDLL("/usr/lib/aarch64-linux-gnu/libc.so.6", use_errno=True)
        rc = libc.reboot(0xFEE1DEAD, 672274793, 0x01234567, None)
        L("reboot() returned %s errno=%s" % (rc, ctypes.get_errno()))
    except Exception as e:
        L("reboot via libc failed: %s" % e)

    os.system("/usr/sbin/reboot -f")
    os.system("/sbin/reboot -f")
    return 0


if __name__ == "__main__":
    sys.exit(main())
