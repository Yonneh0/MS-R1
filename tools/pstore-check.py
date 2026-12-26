#!/usr/bin/env python3
"""Why does pstore come back empty after a panic? Decide, don't assume.

    python3 tools/pstore-check.py            # read the current boot's state
    python3 tools/pstore-check.py write      # stamp pmsg + kmsg, for the reboot test
    python3 tools/pstore-check.py verdict    # what the previous boot proves

The claim this replaces is "'pstore empty' means the kernel died before ramoops registered". That
claim cannot explain a machine where a panic was visible on the display and `/sys/fs/pstore` was
still empty afterwards. `ramoops` registers at ~0.02 s on this board, so there are exactly two
ways to end up with an empty store after a real panic:

  RETAINED=NO   the write happened and the buffer did not survive the reset (EC power removal,
                memory re-training, or firmware clearing the region). pstore_ram is then useless
                here for anything that resets the SoC, and only a disk-backed sink (pstore_blk on
                USB) or a copier that runs early in the next boot can capture anything.
  NOT-WRITTEN   the region survives (a stamp written below is still there) and the panic path never
                reached the console backend. Then it is a kernel-side recording problem and the
                fix is config/console ordering, not hardware.

`write` stamps three independent places before a reboot: pmsg (userspace->pstore), the kernel log
via a `pr_*` line that will be in the console zone if the console zone works, and a raw magic word
written straight into the ramoops address through /dev/mem if it is readable. The raw word is the
control: it survives exactly as far as the panic text would, with no kernel cooperation at all.
"""
import argparse
import glob
import os
import re
import subprocess
import sys

MAGIC = b"MSR1PSTORE-ALIVE\n"
PMSG = "/dev/pmsg0"


def sh(cmd):
    p = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    return p.stdout.strip() or p.stderr.strip() or "(no output)"


def region():
    """The ramoops region from the live device tree, as the kernel was told about it."""
    base = "/proc/device-tree/reserved-memory"
    for d in glob.glob(base + "/*ramoops*"):
        out = {}
        for f in ("reg", "record-size", "console-size", "pmsg-size", "console-ramoops",
                  "linux,pmsg", "status"):
            p = os.path.join(d, f)
            if os.path.isfile(p):
                raw = open(p, "rb").read()
                out[f] = raw.hex()
        out["name"] = os.path.basename(d)
        return out
    return None


def boot_dmesg(pattern):
    return sh("dmesg | grep -iE '%s' | tail -8" % pattern)


def state():
    print("=== registration (this boot)")
    print(boot_dmesg("ramoops|pstore"))
    r = region()
    print("\n=== device tree node: %s" % (r or "NOT FOUND"))
    if r:
        for k, v in r.items():
            print("  %-16s %s" % (k, v))
    print("\n=== who owns the physical region")
    if r and "reg" in r and len(r["reg"]) >= 16:
        addr = int(r["reg"][16:24] or "0", 16)
        # reg is <base_hi base_lo size_hi size_lo>; base starts at the second cell for 2 address cells
        base_lo = int(r["reg"][8:16], 16)
        print(sh("grep -i %08x /proc/iomem || echo '  not in /proc/iomem'" % base_lo))
    print("\n=== pstore filesystem")
    mounted = sh("mount | grep -w pstore || echo '  pstore NOT mounted'")
    print("  " + mounted)
    if not os.path.ismount("/sys/fs/pstore"):
        print("  mount attempt: " + sh("mount -t pstore pstore /sys/fs/pstore 2>&1; echo rc=$?"))
    files = sorted(glob.glob("/sys/fs/pstore/*"))
    if not files:
        print("  records: NONE")
    for f in files:
        head = open(f, "rb").read(400).decode("utf-8", "replace").splitlines()
        print("  %s (%d B) first line: %s" % (os.path.basename(f), os.path.getsize(f),
                                              head[0][:100] if head else ""))
    print("\n=== console plumbing that has to be right for a panic to reach the store")
    print("  cmdline: " + open("/proc/cmdline").read().strip()[:160])
    print("  " + sh("ls /sys/fs/pstore/console-ramoops* 2>/dev/null || echo '  no console-ramoops yet'"))
    print("  " + sh("cat /sys/module/printk/parameters/always_kmsg_dump 2>/dev/null | sed 's/^/always_kmsg_dump=/' || echo '  no always_kmsg_dump knob'"))


def write_stamp(tag):
    print("stamping tag=%s" % tag)
    print("  pmsg: " + sh("printf 'MSR1 %s pmsg stamp\\n' | %s 2>&1 || echo 'write failed'"
                          % (tag, "dd of=%s bs=1024 count=1 2>&1" % PMSG)))
    print("  kmsg: " + sh("dmesg -n 1; echo 'MSR1 %s kmsg stamp' > /dev/kmsg && echo written" % tag))
    r = region()
    if r and "reg" in r:
        base_lo = int(r["reg"][8:16], 16)
        print("  raw @0x%x: %s" % (base_lo, sh(
            "printf '%s' | dd of=/dev/mem bs=1 count=%d seek=%d 2>&1 || echo '  /dev/mem write refused'"
            % (MAGIC.decode(), len(MAGIC), base_lo))))
    print("now reboot and run: pstore-check.py verdict")


def verdict():
    print("=== did the raw control word survive the reset?")
    r = region()
    ok = False
    if r and "reg" in r:
        base_lo = int(r["reg"][8:16], 16)
        got = sh("dd if=/dev/mem bs=1 count=%d skip=%d 2>/dev/null | tr -d '\\0'"
                 % (len(MAGIC), base_lo))
        print("  read back: %r (expected %r)" % (got, MAGIC.decode().strip()))
        ok = MAGIC.decode().strip() in got
    print("  RETAINED=%s" % ("YES - memory survives this reset type" if ok
                            else "NO - the region is cleared/reset, so pstore_ram cannot be the sink"))
    print("\n=== did anything get recorded?")
    files = sorted(glob.glob("/sys/fs/pstore/*"))
    print("  records: %s" % (", ".join(os.path.basename(f) for f in files) or "NONE"))
    hits = sh("grep -rl 'MSR1' /sys/fs/pstore/ 2>/dev/null || echo '  no MSR1 stamps in pstore'")
    print("  stamps found: " + hits)
    if ok and not files:
        print("\nVERDICT: memory is retained but NOTHING was written -> the panic path never reached")
        print("         the pstore backend. Kernel-side fix (console ordering / PSTORE config),")
        print("         not a hardware limitation.")
    elif not ok and not files:
        print("\nVERDICT: the region does not survive this reset. pstore_ram is structurally useless")
        print("         for faults that reset the SoC: capture with pstore_blk on the USB drive")
        print("         (survives power removal) and mount+copy pstore in the initramfs of the next")
        print("         boot before firmware can clear it.")
    elif files:
        print("\nVERDICT: pstore works now. Read the records; keep capturing.")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cmd", nargs="?", default="state", choices=["state", "write", "verdict"])
    ap.add_argument("--tag", default="pre-reboot")
    a = ap.parse_args()
    if a.cmd == "write":
        write_stamp(a.tag)
    elif a.cmd == "verdict":
        verdict()
    else:
        state()
    return 0


if __name__ == "__main__":
    sys.exit(main())
