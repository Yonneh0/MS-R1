#!/usr/bin/env python3
"""MS-R1 device-tree deploy tool (v2, frozen-NORMAL contract).

  status                        read everything, print it (never writes)
  stage     --variant V         build/V.dtb -> ESP SKY1-MSR1-TEST.DTB (the ONLY writable slot)
  boot-check --variant V        prove from the running kernel that V booted from the TEST slot

The contract (operator rules, 2026-12-24):
  * SKY1-MSR1-TEST.DTB is the only file this tool may ever write. All iteration happens here.
  * NORMAL boots SKY1-MSR1-PROD.DTB and is the frozen known-good: there is NO promote verb and
    no code path that writes PROD, SAFE, the vendor SKY1-MSR1.DTB, GRUB.CFG, /Image or
    /Image.safe. Moving PROD/SAFE to a proven TEST blob is a manual operator action, done by
    hand in an ESP window with md5 verification.
  * TEST is selected for a boot by editing `set default=5` in GRUB.CFG (permanent until changed;
    this tool never edits GRUB.CFG; there is no flag file and no grubenv on this board).
  * Every write is read back and compared; a tool's own success text is not evidence.
  * ESP writes happen only inside a fsck-gated mount window and the ESP is left unmounted.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys

ESP_DEV = "/dev/nvme0n1p1"
ESP = "/mnt/esp"
BUILD = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build")
MASTER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "dtb", "sky1-msr1.dts")
SLOT_TEST = "SKY1-MSR1-TEST.DTB"
SLOT_PROD = "SKY1-MSR1-PROD.DTB"
SLOT_SAFE = "SKY1-MSR1-SAFE.DTB"
VENDOR = "SKY1-MSR1.DTB"
VARIANTS = ("identity", "cache", "opp-capped", "full")
TEST_BAK_KEEP = 3
PROMOTE_ID_FILE = "/proc/device-tree/msr1-dtb-id"


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def run(cmd, check=True):
    p = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True, text=True)
    if check and p.returncode != 0:
        sys.exit("FAIL: %s -> %s" % (cmd, (p.stderr or p.stdout).strip()[:300]))
    return (p.stdout or "").strip()


MD5 = lambda p: hashlib.md5(open(p, "rb").read()).hexdigest()


def marker_path(name, suffix):
    return os.path.join(BUILD, "%s.%s" % (name, suffix))


def read_marker(name, suffix):
    p = marker_path(name, suffix)
    if not os.path.exists(p):
        return None
    try:
        return json.load(open(p))
    except ValueError:
        return {"raw": open(p).read().strip()}


def artifact_id(variant):
    p = os.path.join(BUILD, variant + ".id")
    return open(p).read().strip() if os.path.exists(p) else None


def master_stamp(variant):
    p = os.path.join(BUILD, variant + ".report")
    m = re.search(r"master_md5=([0-9a-f]+)", open(p).read()) if os.path.exists(p) else None
    return m.group(1) if m else None


def refuse_stale(variant):
    cur, was = MD5(MASTER), master_stamp(variant)
    if was and not cur.startswith(was):
        sys.exit("STALE: %s was derived from master %s but the master on disk is %s. Run: make %s"
                 % (variant, was, cur[:len(was)], variant))


def running_id():
    try:
        return open(PROMOTE_ID_FILE, "rb").read().split(b"\0")[0].decode()
    except OSError:
        return None


class Esp:
    """fsck-gated mount window. ro for reads; rw only for the TEST slot, and unmounts on exit."""

    def __init__(self, write=False):
        self.write = write
        self.did = False

    def __enter__(self):
        run("fsck.vfat -n %s >/dev/null 2>&1" % ESP_DEV, check=False)
        p = subprocess.run("fsck.vfat -n %s" % ESP_DEV, shell=True, capture_output=True, text=True)
        if p.returncode != 0:
            sys.exit("BLOCKED: fsck.vfat reports problems on %s: %s" % (ESP_DEV, p.stdout[-200:]))
        run("mkdir -p %s" % ESP)
        if not os.path.ismount(ESP):
            run("mount -o %s %s %s" % ("rw" if self.write else "ro", ESP_DEV, ESP))
            self.did = True
        return self

    def __exit__(self, *exc):
        if self.did:
            run("sync", check=False)
            run("umount %s" % ESP, check=False)


def put_test_slot(src):
    """The only write path in this tool. src -> TEST slot, temp + rename, md5 verified."""
    want = MD5(src)
    tmp = os.path.join(ESP, SLOT_TEST + ".tmp")
    dst = os.path.join(ESP, SLOT_TEST)
    with open(src, "rb") as f:
        data = f.read()
    with open(tmp, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    got = MD5(tmp)
    if got != want:
        os.remove(tmp)
        sys.exit("FAIL: TEST slot temp md5 %s != source %s (aborted before rename)" % (got, want))
    os.rename(tmp, dst)
    got = MD5(dst)
    if got != want:
        sys.exit("FAIL: TEST slot readback %s != %s" % (got, want))
    # Bounded backup history: never let old (possibly bad) blobs pile up next to the live slot.
    baks = sorted(f for f in os.listdir(ESP) if f.startswith(SLOT_TEST + ".bak-"))
    for old in baks[:-TEST_BAK_KEEP]:
        os.remove(os.path.join(ESP, old))
    return want


def cmd_stage(a):
    if not os.path.exists(marker_path(a.variant, "gate")):
        sys.exit("BLOCKED: %s has not passed the gate (no build/%s.gate)" % (a.variant, a.variant))
    dtb = os.path.join(BUILD, a.variant + ".dtb")
    if not os.path.exists(dtb):
        sys.exit("BLOCKED: no artifact at %s" % dtb)
    refuse_stale(a.variant)
    with Esp(write=True):
        md5 = put_test_slot(dtb)
    vid = artifact_id(a.variant)
    json.dump({"id": vid, "artifact_md5": md5, "slot_md5": md5, "ts": now()},
              open(marker_path(a.variant, "staged"), "w"), indent=1)
    print("STAGED  %s -> %s  md5=%s  id=%s" % (dtb, SLOT_TEST, md5, vid))
    print("NEXT    select TEST for one boot: edit `set default=5` in GRUB.CFG (manual edit), reboot,")
    print("        then: %s boot-check --variant %s" % (os.path.basename(sys.argv[0]), a.variant))


def cmd_boot_check(a):
    rid = running_id()
    vid = artifact_id(a.variant)
    if not vid:
        sys.exit("BLOCKED: no build/%s.id, cannot compare identities" % a.variant)
    if rid != vid:
        sys.exit("NO: running dtb-id is %r, variant %s is %r" % (rid, a.variant, vid))
    staged = read_marker(a.variant, "staged") or {}
    want = staged.get("slot_md5")
    with Esp():
        slot = MD5(os.path.join(ESP, SLOT_TEST))
    if want and want != slot:
        sys.exit("NO: TEST slot on disk is %s but the staged marker recorded %s - "
                 "the running kernel did not boot the file still in the slot" % (slot, want))
    json.dump({"id": vid, "ts": now(), "slot_md5": slot},
              open(marker_path(a.variant, "booted"), "w"), indent=1)
    print("BOOT-CHECK  ok: running id=%s == variant id; TEST slot md5=%s" % (vid, slot))
    print("NOTE  promotion to PROD/SAFE is not a tool operation (frozen-NORMAL rule): a proven")
    print("      blob moves by a manual, operator-run copy with md5 verification.")


def cmd_status(_a):
    print("running dtb-id : %s" % running_id())
    print("cmdline        : %s" % open("/proc/cmdline").read().strip()[:120])
    with Esp():
        for slot in (SLOT_PROD, SLOT_SAFE, SLOT_TEST, VENDOR):
            p = os.path.join(ESP, slot)
            print("%-19s: %s" % (slot, MD5(p) if os.path.exists(p) else "ABSENT"))
    for v in VARIANTS:
        row = [v]
        for s in ("gate", "staged", "booted"):
            row.append("Y" if os.path.exists(marker_path(v, s)) else "-")
        row.append(artifact_id(v) or "?")
        print("variant  %-12s gate:%s staged:%s booted:%s  id=%s" % tuple(row))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status").set_defaults(fn=cmd_status)
    p = sub.add_parser("stage"); p.add_argument("--variant", required=True, choices=VARIANTS)
    p.set_defaults(fn=cmd_stage)
    p = sub.add_parser("boot-check"); p.add_argument("--variant", required=True, choices=VARIANTS)
    p.set_defaults(fn=cmd_boot_check)
    a = ap.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
