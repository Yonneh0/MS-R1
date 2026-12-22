#!/usr/bin/env python3
"""Byte-compare two PMCF (csu_pm_config) images and report the difference in field terms.

Why this exists: the PM firmware parses the sector with the struct in
reference/.../pm_config/pm_export_config.h, whose size changed between v3.0 (3516)
and v3.1 (3532). A whole-file hash says only "different"; what matters is WHICH
fields differ and whether they fall inside the header, the OPP block, the fan block,
or the padding after `length`. This tool answers that directly.

Usage:
    python tools/pmcf-diff.py A.bin B.bin [--full]

Exit status: 0 if byte-identical, 1 if they differ, 2 on bad input.
"""
import argparse
import hashlib
import os
import struct
import sys

SIG_OFF = 0x0C            # 'PMCF' magic, per FlashUpdate.h PMCFG_MAGIC_OFF
# version is ONE uint32 holding major:16 / minor:16 (bitfields in pm_export_config_crc_t),
# so the header is six u32s = 24 bytes, not seven fields.
HDR_FMT = "<IIIIII"       # version, timestamp, length, signature, crc1, crc2
HDR_SIZE = struct.calcsize(HDR_FMT)
assert HDR_SIZE == 24, HDR_SIZE

# Header field names in byte order, for labelling differing ranges.
HEADER_FIELDS = [
    (0, 4, "version (major:16 minor:16)"),
    (4, 8, "timestamp"),
    (8, 12, "length"),
    (12, 16, "signature"),
    (16, 20, "crc1 (cka)"),
    (20, 24, "crc2 (ckb)"),
]

# Offsets inside the on-flash sector, DERIVED not guessed: printed by
# temp/pmcf/build-local/pmcf_layout.c, which does offsetof() over the vendor header
# reference/.../MGP1WSB/pm_config/pm_export_config.h (compiled with clang, exit 0).
# sizeof(pm_export_config_crc_t)=3532, sizeof(pm_export_config_t)=3506,
# sizeof(pm_config_opp_t)=2757, sizeof(pm_config_fan_t)=138, sizeof(dvfs_opp_t)=16.
# Any v3.1 image must use these; a v3.0 image (3516) shifts everything after the
# 16-byte growth point, which is why hand-built images must never be flashed.
BLOCKS = [
    (24, 118, "pmic_config (scheme + opp_max[13] + edp_cfg[8])"),
    (118, 152, "pvt_config (thermal trip, weights, board sensors)"),
    (152, 153, "opp_config.opp_valid"),
    (153, 2909, "opp_config.opps[0..12] (13 x 212 B)"),
    (2909, 3047, "fan_config[0]"),
    (3047, 3185, "fan_config[1]"),
    (3185, 3323, "fan_config[2]"),
    (3323, 3331, "log_config"),
    (3331, 3339, "vmin_config"),
    (3339, 3359, "noc_idle_config"),
    (3359, 3399, "spt_config"),
    (3399, 3403, "wdt_timeout"),
    (3403, 3407, "opp_100M_enable"),
    (3407, 3419, "gpio_config[3]"),
    (3419, 3530, "reserved[111]"),
    (3530, 3532, "padding"),
]


def read_img(path):
    if not os.path.isfile(path):
        sys.exit(f"not a file: {path}")
    data = open(path, "rb").read()
    if len(data) < 24:
        sys.exit(f"{path}: too small to be a PMCF image ({len(data)} bytes)")
    version, ts, length, sig, crc1, crc2 = struct.unpack_from(HDR_FMT, data, 0)
    major, minor = version & 0xFFFF, (version >> 16) & 0xFFFF
    magic = data[SIG_OFF:SIG_OFF + 4]
    return {
        "path": path, "data": data, "size": len(data),
        "version": f"{major}.{minor}", "timestamp": ts, "length": length,
        "magic": magic.decode("ascii", "replace"),
        "crc1": crc1, "crc2": crc2,
        "sha": hashlib.sha256(data).hexdigest(),
    }


def cka_ckb(data, length):
    """PMCF checksum, exactly as csupm_bin_config.c:54-78 (double_check_sum):

        cka = sum(u32[i])            # uint32 wrap
        ckb = sum(rolling cka)       # uint32 wrap
        crc1 = cka, crc2 = ckb       # g_config.crc1 = ck >> 32; crc2 = (uint32)ck

    Both accumulators are 32-bit and independent; this is NOT a 64-bit sum split in
    half (an earlier revision of this tool did that and reported false mismatches).
    The crc fields themselves must read as zero while summing.
    """
    buf = bytearray(data[:length])
    buf[16:24] = b"\x00" * 8
    cka = ckb = 0
    for i in range(0, length - 3, 4):
        cka = (cka + struct.unpack_from("<I", buf, i)[0]) & 0xFFFFFFFF
        ckb = (ckb + cka) & 0xFFFFFFFF
    return cka, ckb


def label_for(off, length_hdr):
    if off < HDR_SIZE:
        for a, b, name in HEADER_FIELDS:
            if a <= off < b:
                return name
    if off >= length_hdr:
        return "past `length` (padding / untouched tail)"
    for a, b, name in BLOCKS:
        if a <= off < b:
            return name
    return "unmapped (sub-struct boundary; verify against pm_export_config.h)"


def ranges(diffs):
    out = []
    start = prev = diffs[0]
    for d in diffs[1:]:
        if d == prev + 1:
            prev = d
            continue
        out.append((start, prev))
        start = prev = d
    out.append((start, prev))
    return out


def main():
    ap = argparse.ArgumentParser(description="PMCF image differ")
    ap.add_argument("a")
    ap.add_argument("b")
    ap.add_argument("--full", action="store_true", help="print every differing range")
    ns = ap.parse_args()

    A, B = read_img(ns.a), read_img(ns.b)
    print(f"A  {A['path']}")
    print(f"   {A['size']} B  ver {A['version']}  length {A['length']}  magic {A['magic']!r}  "
          f"ts 0x{A['timestamp']:X}  crc {A['crc1']:08X}/{A['crc2']:08X}")
    print(f"   sha256 {A['sha']}")
    print(f"B  {B['path']}")
    print(f"   {B['size']} B  ver {B['version']}  length {B['length']}  magic {B['magic']!r}  "
          f"ts 0x{B['timestamp']:X}  crc {B['crc1']:08X}/{B['crc2']:08X}")
    print(f"   sha256 {B['sha']}")
    print()

    for tag, img in (("A", A), ("B", B)):
        if img["magic"] != "PMCF":
            print(f"!! {tag}: magic is {img['magic']!r}, not 'PMCF' - not a PMCF sector")
        ok_a, ok_b = cka_ckb(img["data"], img["length"])
        state = "OK" if (ok_a == img["crc1"] and ok_b == img["crc2"]) else "MISMATCH"
        print(f"{tag} crc recompute over its own length {img['length']}: {ok_a:08X}/{ok_b:08X}  {state}")
    if A["version"] != B["version"] or A["length"] != B["length"]:
        print(f"!! VERSION/LAYOUT DIFFERS: {A['version']}/{A['length']} vs {B['version']}/{B['length']}"
              f" - sub-struct offsets shift, so field labels below are only valid for the image"
              f" whose version they match")
    print()

    n = min(A["size"], B["size"])
    if A["size"] != B["size"]:
        print(f"sizes differ: comparing first {n} bytes; tail {abs(A['size'] - B['size'])} B unread")
    diffs = [i for i in range(n) if A["data"][i] != B["data"][i]]
    if not diffs:
        print(f"IDENTICAL over {n} bytes")
        return 0

    print(f"{len(diffs)} differing byte(s) in {n} compared:")
    for a, b in (ranges(diffs) if ns.full else ranges(diffs)[:20]):
        print(f"  {hex(a)}-{hex(b)}  {b - a + 1:4d} B   {label_for(a, min(A['length'], B['length']))}")
        print(f"      A: {A['data'][a:b + 1].hex()}")
        print(f"      B: {B['data'][a:b + 1].hex()}")
    rs = ranges(diffs)
    if not ns.full and len(rs) > 20:
        print(f"  ... {len(rs) - 20} more range(s); rerun with --full")
    return 1


if __name__ == "__main__":
    sys.exit(main())
