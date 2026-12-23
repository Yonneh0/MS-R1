#!/usr/bin/env python3
"""Extract / verify / patch a CIX Sky1 CSU_PM config sector (PMCF) for `-pm` flashing.

Why this tool exists
--------------------
On MS-R1 the PM config sector in SPI flash carries NO OPP tables at all:
`opp_valid = 0xFF` and every ladder entry is erased flash, because the vendor
built the MGP1WSB config with `PM_OPP_TABLE_CONFIG = 0`. That is the root cause
of "no cpufreq": the SCMI PERF firmware has 12 domains but zero levels for the
CPU ones, so `scmi_cpufreq_init()` gets 0 OPPs for every CPU, and
`cpufreq_register_driver()` unwinds with -ENODEV ("No CPU initialized").
Writing real ladders here - not a script in Linux - is what turns CPU DVFS on.

The sector is the one `FlashUpdate.efi -pm <file>` writes (FU_TYPE_PM_CONFIG = 4,
one 4 KiB sector) and `-r 4 <file>` reads back, i.e. the same path the 6400 MT/s
memory config took (`-mem` / `-r 3`). See firmware/APPLY-ONE-SHOT-UEFI-SHELL.md.

Layout + checksum are taken from
  reference/q3-research/edk2-cix-sky1/edk2-project/Platform/CIX/Sky1/MGP1WSB/pm_config/
      pm_export_config.h        (packed struct, v3.1 header)
      csupm_bin_config.c        (double_check_sum(), memset 0xFF defaults, 4 KiB output)
      opp_config.h              (domain index enum = the SCMI perf domain ids)
      opp_config_custom.h       (the vendor Sky1 V1.1 ladder)
The live sector on this machine is version 3.0 with length 3516, so this tool
patches the *live* bytes in place and never grows or re-lays-out the table.

Sub-commands
------------
  extract  --spi DUMP [--out SECTOR.BIN]     pull the 4 KiB PMCF sector out of a full SPI dump
  verify   [--sector B] [--spi D] [--offset N]   recompute the checksum, compare to crc1/crc2
  patch    [--sector B] --opp PRESET --out NEW.BIN   enable OPP ladders, fix up, re-checksum

Presets (--opp): the values are verbatim from opp_config_custom.h; "down" truncates each
CPU ladder at 1800 MHz (the vendor's own sustained point) so that enabling DVFS can
never ask the silicon for more than it already runs at today (measured 1.900 GHz pinned).
"""
import argparse
import os
import struct
import sys

SIG = b"PMCF"
SIG_OFF = 0x0C                     # FlashUpdate.h PMCFG_MAGIC_OFF
SECTOR = 4096                      # PM_CONFIG_BIN_SIZE: one 4 KiB sector

# config_data_t: bit0 = 0 means VALID, 1 means INVALID (erased flash is INVALID)
INVALID = 0xFFFFFFFF
PM_VALID = 0x00000000

# --- struct offsets, from packed pm_export_config_crc_t (config starts at 24) ---
OFF_LEN = 0x08
OFF_CRC1 = 0x10
OFF_CRC2 = 0x14
OFF_CONFIG = 0x18
PMIC_SIZE = 94                     # pmic_scheme(4) + opp_max[13]*2 + edp_cfg[8]*8
PVT_SIZE = 34
OPP_VALID_AT = OFF_CONFIG + PMIC_SIZE + PVT_SIZE      # 0x98
OPPS_AT = OPP_VALID_AT + 1                             # domain_opp_config_t[13], 212 B each
OPP_STRIDE = 212
OPP_TABLE_AT = 4                                       # within one domain_opp_config_t
OPP_ENTRY = 16                                         # level, voltage(mV), frequency(kHz), power(mW)

# domain_opp_config_t index == SCMI PERF domain id == enum dvfs_element_idx
DOMAINS = [
    "gpu_core", "gpu_top",
    "lit",      # LITTLE cluster (A520)
    "gb0", "gb1",
    "gm0", "gm1",
    "dsu",      # coherent mesh
    "npu", "vpu", "ci700", "mmhub",
    "spare",
]
IDX = {name: i for i, name in enumerate(DOMAINS)}


def checksum(data):
    """csupm_bin_config.c double_check_sum(): cka = sum(words), ckb = sum(cka running)."""
    assert len(data) % 4 == 0, "PM config size must be 4-byte aligned"
    cka = ckb = 0
    for (w,) in struct.iter_unpack("<I", data):
        cka = (cka + w) & 0xFFFFFFFF
        ckb = (ckb + cka) & 0xFFFFFFFF
    return cka, ckb


def find_sector(data, offset=None):
    if offset is not None:
        return offset
    i = data.find(SIG)
    if i < 0:
        sys.exit("no PMCF signature in this image")
    return i - SIG_OFF


def load_sector(a):
    if a.sector:
        raw = bytearray(open(a.sector, "rb").read())
    elif a.spi:
        raw = bytearray(open(a.spi, "rb").read())
        base = find_sector(raw, a.offset and int(a.offset, 0))
        raw = raw[base:base + SECTOR]
    else:
        sys.exit("give --sector or --spi")
    if len(raw) < SECTOR:
        raw += bytearray(b"\xff" * (SECTOR - len(raw)))
    return raw


def header(raw):
    ver = struct.unpack_from("<I", raw, 0)[0]
    length = struct.unpack_from("<I", raw, OFF_LEN)[0]
    body = bytearray(raw[:length])
    struct.pack_into("<II", body, OFF_CRC1, 0, 0)   # generator checksums with crc fields zeroed
    cka, ckb = checksum(body)
    ok = (cka == struct.unpack_from("<I", raw, OFF_CRC1)[0]
          and ckb == struct.unpack_from("<I", raw, OFF_CRC2)[0])
    return {
        "version": f"{ver & 0xFFFF}.{(ver >> 16) & 0xFFFF}",
        "timestamp": struct.unpack_from("<I", raw, 4)[0],
        "length": length,
        "signature": bytes(raw[SIG_OFF:SIG_OFF + 4]).decode("ascii", "replace"),
        "crc1": struct.unpack_from("<I", raw, OFF_CRC1)[0],
        "crc2": struct.unpack_from("<I", raw, OFF_CRC2)[0],
        "recomputed": (cka, ckb),
        "crc_ok": ok,
        "opp_valid": raw[OPP_VALID_AT],
    }


def dump_opp(raw, limit=None):
    for i in range(13):
        d = OPPS_AT + OPP_STRIDE * i
        size, sust = struct.unpack_from("<HH", raw, d)
        if size in (0, 0xFFFF) and not limit:
            continue
        if limit and i not in limit:
            continue
        print(f"  domain {i:2d} {DOMAINS[i]:9s} size={size} sustained_idx={sust}")
        for j in range(min(size, 13)):
            lv, mv, khz, mw = struct.unpack_from("<IIII", raw, d + OPP_TABLE_AT + OPP_ENTRY * j)
            star = "*" if j == sust else " "
            print(f"   {star}{j:2d} level={lv:<6} {mv:>5} mV  "
                  f"{(str(khz) + ' kHz') if khz else '     (from level)':>15}  {mw:>6} mW")


def set_domain(raw, idx, entries, sustained_idx):
    """Write one domain_opp_config_t; `entries` = [(level_MHz, mV, mW), ...]."""
    d = OPPS_AT + OPP_STRIDE * idx
    if len(entries) > 13:
        sys.exit(f"domain {idx}: more than DOMAIN_MAX_OPP_ENTRIES ({len(entries)})")
    if sustained_idx >= len(entries):
        sys.exit(f"domain {idx}: sustained_idx {sustained_idx} >= size {len(entries)}")
    struct.pack_into("<HH", raw, d, len(entries), sustained_idx)
    for k in range(13):
        if k < len(entries):
            lv, mv, mw = entries[k]
            struct.pack_into("<IIII", raw, d + OPP_TABLE_AT + OPP_ENTRY * k, lv, mv, 0, mw)
        else:
            struct.pack_into("<IIII", raw, d + OPP_TABLE_AT + OPP_ENTRY * k, 0, 0, 0, 0)


def zero_domain(raw, idx):
    """Match csupm_bin_config.c: a domain with no table is memset 0x00, size 0."""
    d = OPPS_AT + OPP_STRIDE * idx
    raw[d:d + OPP_STRIDE] = bytes(OPP_STRIDE)


# Ladders, verbatim from opp_config_custom.h (V1.1). level = MHz, voltage = mV, power = mW.
LIT_FULL = [(800, 790, 138), (1800, 790, 790)]
GB0_FULL = [(800, 750, 156), (1200, 750, 372), (1500, 750, 614), (1800, 790, 841),
            (2200, 790, 1360), (2400, 850, 1663), (2500, 920, 2292)]
GB1_FULL = [(800, 750, 156), (1200, 750, 372), (1500, 750, 614), (1800, 790, 841),
            (2200, 790, 1360), (2500, 850, 1663), (2600, 920, 2292)]
GM0_FULL = [(800, 750, 149), (1200, 750, 355), (1500, 750, 584), (1800, 790, 799),
            (2100, 790, 1114), (2200, 850, 1292), (2300, 890, 1396)]
GM1_FULL = [(800, 750, 149), (1200, 750, 355), (1500, 750, 584), (1800, 790, 799),
            (2100, 850, 1114), (2200, 890, 1292)]

# "down": only the steps at or below the vendor sustained point (1800 MHz). Nothing here
# exceeds what the box already runs at, so enabling DVFS cannot raise frequency or voltage.
def trunc(table, cap):
    return [e for e in table if e[0] <= cap]


PRESETS = {
    "cpu-down1800": {
        "lit": (trunc(LIT_FULL, 1800), 1),
        "gb0": (trunc(GB0_FULL, 1800), 3),
        "gb1": (trunc(GB1_FULL, 1800), 3),
        "gm0": (trunc(GM0_FULL, 1800), 3),
        "gm1": (trunc(GM1_FULL, 1800), 3),
    },
    "cpu-full": {
        "lit": (LIT_FULL, 1),
        "gb0": (GB0_FULL, 4),
        "gb1": (GB1_FULL, 6),
        "gm0": (GM0_FULL, 6),
        "gm1": (GM1_FULL, 5),
    },
    "dsu-down1300": {
        "dsu": ([(500, 790, 0), (1300, 790, 0)], 1),
    },
    # Single-entry DSU table: gives the PM a *valid* DSU ladder so its DVFS code never reads
    # an erased sustained entry while applying a CPU level (csupm_bin_config.c's own
    # check_opp_table() treats DSU+CPU as a pair), without letting it DVFS the mesh at all.
    "dsu-fixed1300": {
        "dsu": ([(1300, 790, 0)], 0),
    },
    # Stage-1b: same truncated frequencies, but every voltage pinned to 790 mV - the rail
    # level the cores already sit at while pinned at 1.9 GHz today. Rationale: if the PM
    # applies a table voltage at init before/independently of lowering the clock, a 750 mV
    # entry (the vendor value for the 800-1500 MHz points) would UNDERTOLT a core still
    # running at 1900 MHz. With a flat 790 mV ladder the PM can never command a voltage
    # below the silicon's proven operating point, so the worst case is "stays up".
    "cpu-down1800-flat790": {
        "lit": ([(800, 790, 138), (1800, 790, 790)], 1),
        "gb0": ([(800, 790, 156), (1200, 790, 372), (1500, 790, 614), (1800, 790, 841)], 3),
        "gb1": ([(800, 790, 156), (1200, 790, 372), (1500, 790, 614), (1800, 790, 841)], 3),
        "gm0": ([(800, 790, 149), (1200, 790, 355), (1500, 790, 584), (1800, 790, 799)], 3),
        "gm1": ([(800, 790, 149), (1200, 790, 355), (1500, 790, 584), (1800, 790, 799)], 3),
    },
}


def emit_c(raw, src, out):
    """Render the OPP ladders *as they are in this PMCF sector* into a C header, so the
    kernel driver and the PM firmware are provably built from the same bytes."""
    import hashlib
    sha = hashlib.sha256(open(src, "rb").read()).hexdigest()
    lines = [
        "/* SPDX-License-Identifier: GPL-2.0 */",
        "/*",
        f" * Generated by tools/pm-config-patch.py emitc from {os.path.basename(src)}",
        f" * sha256 {sha}",
        " *",
        " * Do not edit by hand. The only provenance recorded here is the input image above and",
        " * its sha256. Whether that image is what the PM firmware actually holds in flash is a",
        " * board question, answered by reading the sector back and comparing, never by this",
        " * header - a generator must not assert provenance it cannot observe.",
        " *",
        " * freq_khz falls back to level*1000 because the generator writes .frequency = 0 and",
        " * the PM derives frequency = level * mult_factor, with mult_factor =",
        " * sustained_kHz*1000 / sustained_level = 1000 for every ladder we author (MHz).",
        " */",
        "",
        "struct msr1_opp {",
        "\tu32 level;\t/* SCMI performance level value, == MHz for our ladders */",
        "\tu32 uv;\t\t/* microvolts */",
        "\tu32 freq_khz;\t/* kHz, what cpufreq core speaks */",
        "\tu32 power_uw;\t/* microwatts */",
        "};",
        "",
        "struct msr1_domain {",
        "\tu32 id;\t\t/* SCMI PERF domain id == enum dvfs_element_idx */",
        "\tconst char *name;",
        "\tconst struct msr1_opp *opps;",
        "\tu16 count;",
        "\tu16 sustained_idx;",
        "};",
        "",
    ]
    tables, doms = [], []
    for i in range(12):
        d = OPPS_AT + OPP_STRIDE * i
        size, sust = struct.unpack_from("<HH", raw, d)
        if size == 0 or size == 0xFFFF:
            continue
        sym = f"msr1_opps_{DOMAINS[i]}"
        rows = []
        for j in range(min(size, 13)):
            lv, mv, khz, mw = struct.unpack_from("<IIII", raw, d + OPP_TABLE_AT + OPP_ENTRY * j)
            fkhz = khz if khz else lv * 1000
            rows.append(f"\t{{ {lv}, {mv * 1000}, {fkhz}, {mw * 1000} }},")
        tables.append(f"static const struct msr1_opp {sym}[] = {{\n" + "\n".join(rows) + "\n};\n")
        doms.append(f"\t{{ {i}, \"{DOMAINS[i]}\", {sym}, {min(size, 13)}, {sust} }},")
    if not doms:
        sys.exit("no populated OPP domain in this sector - nothing to emit")
    lines += tables
    lines.append("static const struct msr1_domain msr1_domains[] = {")
    lines += doms
    lines += ["};", "", "#define MSR1_NDOMAINS\tARRAY_SIZE(msr1_domains)", ""]
    open(out, "w", newline="\n").write("\n".join(lines))
    print(f"wrote {out}: {len(doms)} domains (source sha256 {sha[:16]}…)")
    for line in doms:
        print("  " + line.strip().rstrip(","))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["extract", "verify", "patch", "emitc"])
    ap.add_argument("--spi", help="full SPI/flash dump to read the sector from")
    ap.add_argument("--sector", help="a 4 KiB PMCF sector (e.g. read back with `FUQ.efi -r 4`)")
    ap.add_argument("--offset", help="override the sector base address (hex ok)")
    ap.add_argument("--out", help="output file")
    ap.add_argument("--emit-c", dest="emit_c", help="with patch: also render the result into this C header")
    ap.add_argument("--opp", help="comma-separated presets: " + ",".join(PRESETS))
    a = ap.parse_args()

    if a.cmd == "extract":
        if not a.spi or not a.out:
            sys.exit("extract needs --spi and --out")
        data = open(a.spi, "rb").read()
        base = find_sector(data, a.offset and int(a.offset, 0))
        sec = data[base:base + SECTOR]
        open(a.out, "wb").write(sec)
        print(f"wrote {a.out}: {len(sec)} bytes from 0x{base:X}")
        for k, v in header(bytearray(sec)).items():
            print(f"  {k:11s}= {v}")
        dump_opp(bytearray(sec))
        return

    raw = load_sector(a)
    h = header(raw)
    for k, v in h.items():
        print(f"  {k:11s}= {v}")
    dump_opp(raw)
    if a.cmd == "emitc":
        if not a.out:
            sys.exit("emitc needs --out")
        emit_c(raw, a.sector or a.spi, a.out)
        return
    if a.cmd == "verify":
        print("CHECKSUM " + ("OK" if h["crc_ok"] else "*** MISMATCH ***"))
        sys.exit(0 if h["crc_ok"] else 1)

    if not a.opp or not a.out:
        sys.exit("patch needs --opp and --out")
    changed = []
    for preset in a.opp.split(","):
        if preset not in PRESETS:
            sys.exit(f"unknown preset {preset!r}")
        for name, (entries, sust) in PRESETS[preset].items():
            set_domain(raw, IDX[name], entries, sust)
            changed.append(f"{name}(id {IDX[name]}, {len(entries)} opps, sustained {entries[sust][0]} MHz)")
    raw[OPP_VALID_AT] = PM_VALID
    for i in range(13):
        if OPPS_AT + OPP_STRIDE * i >= len(raw):
            break
    # zero the domains we did not touch but that were left erased, so the PM never reads 0xFF sizes
    touched = {IDX[n] for p in a.opp.split(",") for n in PRESETS[p]}
    for i in range(12):
        d = OPPS_AT + OPP_STRIDE * i
        if i not in touched and raw[d:d + 2] == b"\xff\xff":
            zero_domain(raw, i)
            changed.append(f"domain {i} {DOMAINS[i]}: erased -> zeroed (size 0)")

    length = struct.unpack_from("<I", raw, OFF_LEN)[0]
    struct.pack_into("<II", raw, OFF_CRC1, 0, 0)
    cka, ckb = checksum(raw[:length])
    struct.pack_into("<II", raw, OFF_CRC1, cka, ckb)
    print("\npatched:")
    for c in changed:
        print("  " + c)
    print(f"opp_valid -> VALID (0x00); crc1/crc2 = 0x{cka:08X} / 0x{ckb:08X}")
    open(a.out, "wb").write(bytes(raw[:SECTOR]))
    print(f"wrote {a.out}: {SECTOR} bytes")
    chk = header(bytearray(open(a.out, "rb").read()))
    print(f"self-check on written file: crc_ok={chk['crc_ok']} opp_valid={chk['opp_valid']}")
    if a.emit_c:
        emit_c(bytearray(open(a.out, "rb").read()), a.out, a.emit_c)


if __name__ == "__main__":
    main()
