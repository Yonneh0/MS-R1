#!/usr/bin/env python3
# STATUS 2026-12-26 (lead): SUPERSEDED - see install-bootguard.sh for the evidence (no unit
# installed; authoritative copy archived at /usr/src/msr1-archive/bootguard/). Kept as source, not
# for use; its paths still name the pre-2026-12-25 /root/msr1 layout.
"""Idempotently install the msr1 bootguard block into R1's GRUB config on the ESP.

Run on R1 (python3, as root, ESP mounted rw at /mnt/esp):

    python3 install-bootguard.py --snippet grub-recovery.snippet \
        --cfg /mnt/esp/GRUB/GRUB.CFG [--check]

What it does, in order:
  1. refuses to run unless the ESP really looks like the MS-R1 ESP (GRUB.CFG + IMAGE),
  2. writes a timestamped backup of GRUB.CFG (and keeps only the newest 10 bootguard
     backups, so the FAT directory cannot fill up - that would be its own brick),
  3. replaces any existing '### >>> msr1 bootguard' .. '### <<< msr1 bootguard' block
     with the snippet (so re-running is an update, never a duplicate),
  4. appends it at the END of the file. This matters: GRUB numbers menu entries in file
     order, so inserting the block above the vendor entries would silently renumber them
     and make every `set default=N` in the file point somewhere else (measured: with the
     block on top, `default=2` selected the guard's own Factory-initramfs entry). At the
     end, entries 0/1/2 keep their meaning and the guard's entries become 3/4/5; `set
     default=` is still honoured because GRUB reads `default` after executing the whole
     config, when it draws the menu.
  5. creates GRUB/grubenv (so next_entry can work) and the GUARD/ directory,
  6. verifies: marker present exactly once, every snippet entry present, no stray CRs,
     the original entries still come first in their original order, and the guard's
     entries are the last ones - i.e. the indices the snippet's `default=3` assumes.

It never reboots and never touches anything outside GRUB.CFG, GRUB/grubenv and GUARD/.
A --check run prints what it would do and writes nothing.
"""
import argparse
import glob
import os
import re
import subprocess
import sys
import time

BEGIN = "### >>> msr1 bootguard"
END = "### <<< msr1 bootguard"
MAX_BACKUPS = 10


def die(msg):
    raise SystemExit(f"install-bootguard: {msg}")


def restore(cfg_path, bak_path, why):
    """Roll GRUB.CFG back to the pre-install copy and PROVE the rollback took effect.

    An earlier version of this tool only printed "... restoring <bak>" and then exited,
    which is the worst possible behaviour for a bootloader tool: it reported a rollback
    that never happened. Writing the file back and re-reading it is mandatory here.
    """
    print(f"install-bootguard: ROLLING BACK because: {why}", file=sys.stderr)
    try:
        keep = open(bak_path, newline="").read()
        with open(cfg_path, "w", newline="") as fh:
            fh.write(keep)
            fh.flush()
            os.fsync(fh.fileno())
        ok = open(cfg_path, newline="").read() == keep
    except OSError as exc:
        ok = False
        print(f"install-bootguard: rollback FAILED ({exc}) - GRUB.CFG may be wrong; "
              f"recover from /root/msr1/esp-backup/*.tar.gz", file=sys.stderr)
    print(f"install-bootguard: rollback {'verified' if ok else 'NOT VERIFIED'}", file=sys.stderr)
    if not ok:
        print("install-bootguard: DO NOT REBOOT until the ESP is restored by hand.", file=sys.stderr)
    raise SystemExit(1)


def sh(cmd):
    p = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    return p.returncode, (p.stdout or "").strip(), (p.stderr or "").strip()


def preflight(cfg_path):
    esp = os.path.dirname(os.path.dirname(os.path.abspath(cfg_path)))
    if not os.path.exists(cfg_path):
        die(f"{cfg_path} not found - mount the ESP first")
    if not (os.path.exists(os.path.join(esp, "IMAGE")) or os.path.exists(os.path.join(esp, "image"))):
        die(f"{esp} has no IMAGE - this is not the MS-R1 ESP; refusing")
    opts = sh("findmnt -no OPTIONS " + esp)[1]
    if "rw" not in opts:
        die(f"{esp} is mounted read-only ({opts!r}); remount rw first")
    return esp


def split_block(text):
    """Return (head, block_or_None, tail) for the guarded region."""
    i = text.find(BEGIN)
    if i < 0:
        return text, None, ""
    j = text.find(END, i)
    if j < 0:
        die("found the block's BEGIN marker but no END marker - refusing to guess; "
            "restore GRUB.CFG from /root/msr1/esp-backup/*.tar.gz and re-run")
    j += len(END)
    while j < len(text) and text[j] == "\n":
        j += 1
    return text[:i], text[i:j], text[j:]


def insert_pos(whole):
    """End of file - the guard block must come after the vendor entries.

    GRUB assigns menu indices in file order. Keeping the vendor entries first preserves
    every `set default=N` already in the file; appending makes the guard's entries 3/4/5,
    which is what the snippet's conditional default and `r1-bootguard entry N` assume.
    """
    return len(whole), "end of file (after the vendor entries, so their indices are unchanged)"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--snippet", required=True)
    ap.add_argument("--cfg", required=True)
    ap.add_argument("--check", action="store_true", help="dry run: report only")
    a = ap.parse_args()

    snippet = open(a.snippet, newline="").read().replace("\r\n", "\n")
    if BEGIN not in snippet or END not in snippet:
        die(f"{a.snippet} is missing its BEGIN/END markers")
    want_entries = re.findall(r"^menuentry\s+'([^']+)'", snippet, re.M)
    if not want_entries:
        die("snippet declares no menuentry - wrong file?")

    esp = preflight(a.cfg)
    old = open(a.cfg, newline="").read().replace("\r\n", "\n")
    head, block, tail = split_block(old)
    rest = (head + tail) if block else old
    # strip every copy of the block, then re-append exactly one (idempotent update)
    rest = re.sub(f"[ \t]*(?:{re.escape(BEGIN)}.*?{re.escape(END)}\n?)+", "", rest, flags=re.S)
    rest = rest.rstrip("\n") + "\n"
    pos, where = insert_pos(rest)
    new = rest + snippet + "\n"

    n_old = old.count("menuentry ")
    n_new = new.count("menuentry ")
    # The invariant concerns the NON-guard entries: their indices must not move. Guard
    # entries may be renamed or reworded freely - comparing them against the previous
    # file's list made a legitimate relabel look like index corruption (measured).
    vendor_before = re.findall(r"^menuentry\s+'([^']+)'", rest, re.M)
    order_after = re.findall(r"^menuentry\s+'([^']+)'", new, re.M)
    print(f"menu order     : {' | '.join(e.split(' ')[0] for e in order_after)}")
    print(f"non-guard      : {len(vendor_before)} entries keep indices 0..{len(vendor_before) - 1}")
    print(f"ESP            : {esp}")
    print(f"existing block : {'yes, replacing' if block else 'none'}")
    print(f"insert point   : {where}")
    print(f"menuentries    : {n_old} -> {n_new}")
    print(f"entries added  : {', '.join(want_entries)}")
    if a.check:
        print("--check: nothing written")
        return

    ts = time.strftime("%Y%m%d-%H%M%S")
    bak = f"{a.cfg}.bak-bootguard-{ts}"
    with open(bak, "w", newline="") as fh:
        fh.write(old)
    print(f"backup         : {bak}")

    tmp = a.cfg + ".new"
    with open(tmp, "w", newline="") as fh:
        fh.write(new)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, a.cfg)
    dirfd = os.open(os.path.dirname(a.cfg), os.O_RDONLY)
    os.fsync(dirfd)
    os.close(dirfd)

    # verify the file as it now sits on the ESP
    back = open(a.cfg, newline="").read()
    problems = []
    if back.count(BEGIN) != 1 or back.count(END) != 1:
        problems.append(f"markers appear {back.count(BEGIN)}/{back.count(END)} times, want 1/1")
    order_final = re.findall(r"^menuentry\s+'([^']+)'", back, re.M)
    if order_final[: len(vendor_before)] != vendor_before:
        problems.append(f"non-guard entry order changed: {vendor_before} -> {order_final[:len(vendor_before)]}")
    if order_final[len(vendor_before):] != want_entries:
        problems.append(f"guard entries are {order_final[len(vendor_before):]}, expected {want_entries}")
    if "\r" in back:
        problems.append("file contains CR bytes after write")
    # Structure checks, not a literal tail check: the file legitimately ends with the
    # block's END comment, so testing rstrip().endswith('}') was a false positive that
    # rolled back a perfectly good config (measured 2026-12-22 09:50).
    if back.count("{") != back.count("}"):
        problems.append(f"unbalanced braces: {back.count('{')} open vs {back.count('}')} close")
    if back.count("'") % 2:
        problems.append("odd number of single quotes - a menuentry title is unterminated")
    if problems:
        restore(a.cfg, bak, "; ".join(problems))
    n_guard = len(vendor_before)
    print(f"verify         : OK - {len(order_final)} entries; non-guard 0..{n_guard - 1} unchanged, "
          f"guard {n_guard}..{len(order_final) - 1} = {', '.join(e.split(' ')[0] for e in want_entries)}")

    # prune old bootguard backups
    baks = sorted(glob.glob(f"{a.cfg}.bak-bootguard-*"))
    for stale in baks[:-MAX_BACKUPS]:
        os.unlink(stale)
        print(f"pruned backup  : {stale}")

    env = os.path.join(esp, "GRUB", "grubenv")
    if not os.path.exists(env):
        rc, out, err = sh(f"python3 /usr/local/sbin/grub-env.py --path {env} create")
        print(f"grubenv        : {out or err or 'created'}")
    else:
        print(f"grubenv        : already present ({env})")

    guard = os.path.join(esp, "GUARD")
    os.makedirs(guard, exist_ok=True)
    print(f"GUARD dir      : {guard} ({'SAFE present -> next boot = Recovery' if os.path.exists(guard + '/SAFE') else 'no SAFE marker'})")
    print("install-bootguard: done. Re-run 'r1-bootguard status' on the box; nothing rebooted.")


if __name__ == "__main__":
    main()
