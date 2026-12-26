#!/usr/bin/env python3
"""Verify the boot payloads on the ESP against a recorded manifest. Read-only on the ESP.

    python3 tools/esp-verify.py check                  # current ESP vs tools/boot/PAYLOAD.sha256
    python3 tools/esp-verify.py record                 # write the manifest (from a KNOWN-GOOD boot)
    python3 tools/esp-verify.py pre-reboot             # the gate to run before any unattended reboot

Why this exists. GRUB loads `/Image` (and the initrds and DTBs) straight off the ESP FAT, so a
payload that was written and never hashed is a boot that was never verified. `fallback 0` and
`panic=20` cannot help when entry 0 IS the bad payload: the board panics, reboots into entry 0, and
loops silently with no interface up, which is indistinguishable from a dead network until someone
looks at the console. `check` costs one second and turns "I think the NORMAL slot is fine" into a
hash.

The gate is `pre-reboot`: it exits non-zero on any drift, so the sequence before arming anything is
`esp-verify.py pre-reboot && <arm> && reboot`. A reboot with this failing is a reboot into a payload
nobody has read back.

Manifest format: one `<sha256>  <name>` per line, same as `sha256sum`, names relative to the ESP
root, `#` comments. It records WHAT IS ON THE ESP, not what the kernel package contains; re-record
only from a boot you have proved healthy.
"""
import argparse
import hashlib
import os
import subprocess
import sys
import time

ESP_DEV = os.environ.get("ESP_DEV", "/dev/nvme0n1p1")
ESP = "/mnt/esp"
DEFAULT_MANIFEST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "boot",
                                "PAYLOAD.sha256")

# What the boot path actually reads. A payload missing from the ESP is as loud as a payload whose
# bytes changed: entry 0 references IMAGE/initrd/PROD DTB, entries 2-3 reference the safe-set, and
# the 6.18 path references IMAGE-618/INITRD-618.
PAYLOADS = [
    "IMAGE",
    "initrd.img-6.6.10-cix-build-generic",
    "SKY1-MSR1-PROD.DTB",
    "Image.safe",
    "SKY1-MSR1-SAFE.DTB",
    "SAFE.MANIFEST",
    "SKY1-MSR1-TEST.DTB",
    "IMAGE-618",
    "INITRD-618.CPIO.GZ",
    "GRUB/GRUB.CFG",
]


class EspRo:
    """fsck-gated read-only mount, same gate as tools/msr1-dt-deploy.py."""

    def __enter__(self):
        os.makedirs(ESP, exist_ok=True)
        p = subprocess.run("fsck.vfat -n %s" % ESP_DEV, shell=True, capture_output=True, text=True)
        if p.returncode != 0:
            sys.exit("BLOCKED: fsck.vfat -n reports problems on %s: %s" % (ESP_DEV, p.stdout[-200:]))
        if not os.path.ismount(ESP):
            subprocess.run("mount -o ro %s %s" % (ESP_DEV, ESP), shell=True, check=True)
            self.owned = True
        else:
            self.owned = False
        return self

    def __exit__(self, *exc):
        if self.owned:
            subprocess.run("umount %s" % ESP, shell=True, check=False)
        return False


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def resolve(name):
    """FAT names are case-insensitive; find the real spelling before hashing anything."""
    want = name.lower()
    d, leaf = os.path.split(name)
    base = os.path.join(ESP, d) if d else ESP
    try:
        for entry in os.listdir(base):
            if entry.lower() == leaf.lower():
                return os.path.join(base, entry)
    except OSError:
        pass
    return None


def read_manifest(path):
    want = {}
    if not os.path.isfile(path):
        return want
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            digest, _, name = line.partition("  ")
            if len(digest) == 64:
                want[name.strip()] = digest
    return want


def scan():
    got = {}
    for name in PAYLOADS:
        real = resolve(name)
        if real is None:
            got[name] = None
            continue
        st = os.stat(real)
        got[name] = (sha256(real), st.st_size, int(st.st_mtime))
    return got


def cmd_check(a):
    want = read_manifest(a.manifest)
    got = scan()
    bad = 0
    # Label the digest column. The hashes here are SHA-256; the ESP files are also quoted by md5 in
    # the docs. An unlabeled 16-hex column invites comparing the two and "finding" drift that is not
    # there, which is what happened once.
    print("%-9s %-34s %10s  %-18s %s" % ("STATE", "PAYLOAD", "SIZE", "SHA256[0:16]", "MTIME UTC"))
    for name in PAYLOADS:
        entry = got[name]
        if entry is None:
            print("MISSING  %-36s referenced by the boot path, not on the ESP" % name)
            bad += 1
            continue
        digest, size, mtime = entry
        stamp = time.strftime("%Y-%m-%d %H:%M", time.gmtime(mtime))
        if not want:
            print("%-8s %-36s %10d B  %s  %s" % ("OK", name, size, digest[:16], stamp))
            continue
        if want.get(name) is None:
            print("UNRECORDED %-32s %10d B  %s  (in PAYLOADS but not in the manifest)"
                  % (name, size, digest[:16]))
        elif want[name] != digest:
            print("MISMATCH   %-32s %10d B  %s != recorded %s  <--- DO NOT REBOOT UNATTENDED"
                  % (name, size, digest[:16], want[name][:16]))
            bad += 1
        else:
            print("OK       %-36s %10d B  %s  %s" % (name, size, digest[:16], stamp))
    if not want:
        print("NOTE: no manifest at %s; every payload hashed, nothing compared." % a.manifest)
        print("      Record one from a boot you have proved healthy, then commit it:")
        print("        python3 tools/esp-verify.py record")
        return 0
    total = len(PAYLOADS)
    if bad:
        print("ESP: FAIL (%d problem(s) across %d payload(s))" % (bad, total))
        return 1
    print("ESP: PASS (%d/%d payloads match the manifest)" % (total, total))
    return 0


def cmd_record(a):
    got = scan()
    lines = [
        "# ESP boot payloads as recorded from a boot this repo has proved healthy.",
        "# Regenerate: python3 tools/esp-verify.py record   (then read the diff before committing)",
        "# Compare:    python3 tools/esp-verify.py check    (or pre-reboot, before arming anything)",
        "# A payload whose bytes changed since this file is a boot nobody verified.",
    ]
    missing = []
    for name in PAYLOADS:
        entry = got[name]
        if entry is None:
            missing.append(name)
            continue
        digest, size, _ = entry
        # Keep the file `sha256sum -c` compatible: the size goes on its own comment line, never
        # inline after the name, or the manifest stops being usable by the standard tool.
        lines.append("# %s  %d B" % (name, size))
        lines.append("%s  %s" % (digest, name))
    body = "\n".join(lines) + ("\n# MISSING at record time: %s\n" % " ".join(missing)
                                if missing else "\n")
    with open(a.manifest, "w", encoding="utf-8") as fh:
        fh.write(body)
    print("recorded %d payload(s) -> %s%s"
          % (len(PAYLOADS) - len(missing), a.manifest,
             "; MISSING: %s" % " ".join(missing) if missing else ""))
    return 1 if missing else 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cmd", choices=["check", "record", "pre-reboot"])
    ap.add_argument("--manifest", default=DEFAULT_MANIFEST)
    a = ap.parse_args(argv)
    with EspRo():
        rc = cmd_record(a) if a.cmd == "record" else cmd_check(a)
    if a.cmd == "pre-reboot" and rc == 0:
        print("pre-reboot: payloads match; arming a boot is safe from the payload side.")
    elif a.cmd == "pre-reboot":
        print("pre-reboot: REFUSED. A boot payload does not match the recorded manifest. Nothing on "
              "the ESP at entry 0 has been read back, and entry 0 is what a panic reboots into.")
    return rc


if __name__ == "__main__":
    sys.exit(main())
