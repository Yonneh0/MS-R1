#!/usr/bin/env python3
"""uefi-acpi-scan.py — find the ACPI tables inside a raw SPI/UEFI image and report whether the
Mali thermal-zone name `tzgt` exists in a given firmware image.

WHY: docs/audit/2026-12-21-operator-corrections.md C2. A vendor-facing defect report
(docs/platform/upstream-cix-mali.md, defect #1) rests on the Q3 DSDT binding the iGPU to a thermal
zone named "tzgt" that the vendor kbase then cannot resolve by name. A byte-search of the raw
images cannot answer that: ACPI tables live inside LZMA-compressed firmware volumes, so `TZGT` is
absent from BOTH the factory backup and Q3 even though a platform string ("MGp1") is plaintext.
Absence there proves nothing about provenance, and provenance is the whole question:
  tzgt in factory image too  -> predates our flashing; "we broke it" is wrong.
  tzgt in Q3 only            -> introduced by the image we chose to flash; the vendor report must
                                say the shipping image is unaffected.

METHOD: EDK2 LZMA GUID-defined sections are plain LZMA1-alone streams: a 13-byte header
(props byte 0x5D = lc3/pb2, 4-byte dict size, 8-byte uncompressed size) followed by the data. So
scan every 0x5D and attempt one bounded decompression. A wrong guess raises immediately, so this is
cheap per candidate; the budget caps total work so the tool cannot hang.

Exit codes: 0 = ran; 1 = usage/IO error. The answer is in the printed verdict, not the exit code.
"""
import argparse
import hashlib
import lzma
import re
import sys
import time

NEEDLES = (b"DSDT", b"SSDT", b"APIC", b"MCFG", b"FACP", b"RSD PTR")
ZONE = re.compile(rb"[Tt][Zz][Gg][Tt]")

# Names worth counting inside the decompressed ACPI blob, chosen against what the platform docs say
# this SoC exposes: CIXH5000 = the Mali GPU (_HID), CIXH502F = the DP-TX controller the video path
# hangs off, plus the thermal/display identifiers the vendor drivers look up by name. Counting
# factory vs Q3 tells us whether a driver defect is a platform property or a property of the image
# we chose to flash — the question that settled defect 1.
WATCH = (
    b"CIXH5000", b"CIXH502F", b"CIXH", b"Mali", b"GPU",
    b"linlon", b"dptx", b"DPTX", b"HDMI", b"hdmi", b"display", b"backlight",
    b"tzgt", b"TZGT", b"thermal-zone", b"gpu-microvolt", b"power-supply",
)


def printable(b):
    """AML is bytecode; this renders only what a human can read out of it for triage."""
    return "".join(chr(c) if 32 <= c < 127 else "." for c in b)


def candidates(d):
    """Offsets where an LZMA1-alone header could start."""
    return [i for i, b in enumerate(d) if b == 0x5D]


def scan(path, budget, verbose, near=None, window=1200):
    d = open(path, "rb").read()
    print(f"{path}  size={len(d)}  md5={hashlib.md5(d).hexdigest()}")
    t0 = time.time()
    tried = ok = 0
    found = {}
    zone_hits = []
    for off in candidates(d):
        if time.time() - t0 > budget:
            print(f"  BUDGET {budget}s reached after {tried} candidates — result is PARTIAL")
            break
        tried += 1
        try:
            # The cap must exceed the largest plausible firmware volume payload or the search silently
            # runs over a TRUNCATED view — 8 MiB did exactly that, returning output whose length equalled
            # the cap. 128 MiB bounds memory while staying well above any real payload; a truncated
            # stream is now reported instead of being quietly counted.
            out = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE).decompress(d[off:], max_length=128 << 20)
        except Exception:
            continue
        if len(out) < 16:
            continue
        ok += 1
        if len(out) >= (128 << 20):
            print(f"  WARNING stream@0x{off:08x} hit the 128 MiB cap — counts are TRUNCATED")
        # ACPI table headers inside the payload: signature + 4-byte little-endian length.
        for sig in (b"DSDT", b"SSDT"):
            for m in re.finditer(re.escape(sig), out):
                i = m.start()
                if i + 8 <= len(out):
                    ln = out[i + 4] | out[i + 5] << 8 | out[i + 6] << 16 | out[i + 7] << 24
                    if 40 < ln < (1 << 22):
                        print(f"  {sig.decode()}@0x{i:06x} declared_length={ln}")
        tags = [n for n in NEEDLES if n in out]
        if near:
            for m in re.finditer(re.escape(near), out):
                lo, hi = max(0, m.start() - window), m.start() + window
                print(f"  near@0x{m.start():06x}: {printable(out[lo:hi])}")
        z = list(ZONE.finditer(out))
        counts = {w.decode(): out.count(w) for w in WATCH if out.count(w)}
        if counts:
            print(f"  identifiers@0x{off:08x}: " + "  ".join(f"{k}={v}" for k, v in sorted(counts.items())))
        if tags or z:
            print(f"  stream@0x{off:08x}  out={len(out)}  tables={[t.decode() for t in tags]}  tzgt_hits={len(z)}")
            for t in tags:
                found.setdefault(t.decode(), []).append(off)
            for m in z:
                zone_hits.append((off, m.start()))
                lo = max(0, m.start() - 32)
                if verbose:
                    print(f"      tzgt@0x{m.start():06x} ctx={out[lo:m.end() + 40]!r}")
    print(f"  candidates_tried={tried} streams={ok} seconds={time.time() - t0:.1f}")
    print(f"  tables_found={sorted(found)}")
    print(f"  TZGT_OCCURRENCES={len(zone_hits)}")
    return len(zone_hits), ok, tried


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+")
    ap.add_argument("--budget", type=float, default=180.0, help="seconds per image")
    ap.add_argument("--quiet", action="store_true", help="suppress per-hit context lines")
    ap.add_argument("--near", default=None, help="dump a readable window around every occurrence of this byte string")
    ap.add_argument("--window", type=int, default=1200, help="window size for --near, bytes each side")
    a = ap.parse_args()
    near = a.near.encode() if a.near else None
    res = {}
    for p in a.images:
        try:
            res[p] = scan(p, a.budget, not a.quiet, near, a.window)
        except OSError as e:
            print(f"{p}: ERROR {e}")
            return 1
    if len(res) >= 2:
        (a1, _, _), (a2, _, _) = list(res.values())[:2]
        first, second = list(res)[:2]
        print()
        if a1 == a2 == 0:
            print(f"VERDICT: no TZGT in either image within budget — INCONCLUSIVE, not exoneration.")
            print("         Increase --budget, or decompress the specific FV holding ACPI.")
        elif a1 and a2:
            print(f"VERDICT: TZGT present in BOTH ({first}={a1}, {second}={a2}).")
            print("         The zone predates our flashing; it is in the shipping image too.")
        else:
            hit = first if a1 else second
            miss = second if a1 else first
            print(f"VERDICT: TZGT present ONLY in {hit} ({hit}: {a1 or a2}, {miss}: 0).")
            print("         Introduced by that image; a vendor defect report must say so.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
