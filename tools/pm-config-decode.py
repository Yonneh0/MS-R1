#!/usr/bin/env python3
"""Decode a CIX Sky1 PM config (signature 'PMCF') out of a raw SPI/flash dump.

The PM config is the table the UEFI build writes into SPI flash and the PM
micro-controller consumes at boot: per-domain OPP ceilings, the full OPP
(DVFS) ladder for 13 domains, three per-mode fan RPM/trip tables, thermal
sensor weights, skin-power setpoints, watchdog and GPIO functions. It is the
single source of truth for "what the firmware thinks this board's clocks and
fan are", i.e. the thing that decides whether CPU DVFS exists at all.

Layout is taken verbatim from
  reference/q3-research/edk2-cix-sky1/edk2-project/Platform/CIX/Sky1/MGP1WSB/pm_config/pm_export_config.h
  (+ cfg_dpm_pwrrail.h), which is packed (pragma pack 1), little-endian.
FlashUpdate.h puts the signature at offset 0x0C of the table, so the table
base = signature_offset - 0x0C (0x3FC000 on the MS-R1 SPI dump).

PMCF layout is version-dependent: PM_CONFIG_VERSION v3.0 -> struct length
3516 B, v3.1 -> 3532 B (csupm_bin_config.c sets length =
sizeof(pm_export_config_crc_t)). The flashed sector must match the struct
version the PM firmware parses.

Usage:
  python tools/pm-config-decode.py FILE [--offset 0x3FC000] [--all]

`--all` prints every domain/fan slot including the empty ones.
"""
import argparse
import struct
import sys

SIG = b"PMCF"
SIG_OFF = 0x0C          # FlashUpdate.h: PMCFG_MAGIC_OFF

# --- domain table: index == SCMI PERF domain id == enum dvfs_element_idx (opp_config.h)
DOMAINS = [
    "gpu_core (G720 core)",
    "gpu_top  (G720 top)",
    "lit      (LITTLE cluster)",
    "gb0      (big group 0)",
    "gb1      (big group 1)",
    "gm0      (mid group 0)",
    "gm1      (mid group 1)",
    "dsu      (coherent mesh)",
    "npu      (aipu)",
    "vpu",
    "ci700    (ISP)",
    "mmhub    (multimedia)",
    "spare    (unused; SOC is not a perf domain)",
]

PVT_WEIGHTS = [
    "vpu", "gpu_bottom", "gpu_top", "soc_brc", "ddr_bottom", "ddr_top",
    "ci700", "npu", "cpu_m1", "cpu_b1", "cpu_m0", "cpu_b0", "soc_trc",
]

FAN_MODES = ["NORMAL", "PERFORMANCE", "QUIET"]


def rd(b, off, fmt):
    v = struct.unpack_from(fmt, b, off)
    return v[0] if len(v) == 1 else v


def cfg(b, off):
    """config_data_t: bit0 = valid (0 = VALID, 1 = INVALID), bits31..1 = raw."""
    d = rd(b, off, "<I")
    return (d & 1) == 0, d >> 1


def dump(b, base, show_empty=False):
    ver = rd(b, base, "<I")
    major, minor = ver & 0xFFFF, (ver >> 16) & 0xFFFF
    ts, length, sig = rd(b, base + 4, "<III")
    crc1, crc2 = rd(b, base + 16, "<II")
    print(f"table base        : 0x{base:X}")
    print(f"version           : {major}.{minor}")
    print(f"timestamp         : 0x{ts:X} ({ts})")
    print(f"length            : {length}")
    print(f"signature         : {b[base + SIG_OFF:base + SIG_OFF + 4].decode('ascii', 'replace')}")
    print(f"crc1 / crc2       : 0x{crc1:08X} / 0x{crc2:08X}")
    if sig != int.from_bytes(SIG, "little"):
        print("!! signature mismatch - wrong base?", file=sys.stderr)

    # config_data_t pmic_scheme
    ok, raw = cfg(b, base + 24)
    print(f"\npmic_scheme       : {'valid' if ok else 'INVALID'} raw={raw}")

    # uint16 opp_max[13]
    print("pmic opp_max[13]  (per-domain ceiling; OPP_NO_LIMIT=4000 == no limit)")
    for i in range(13):
        v = rd(b, base + 28 + 2 * i, "<H")
        name = DOMAINS[i] if i < len(DOMAINS) else f"domain{i}"
        tag = " (no limit)" if v == 4000 else ""
        if v or show_empty:
            print(f"  {i:2d} {name:24s} {v}{tag}")

    # DPM_PWR_RAIL_CFG edp_cfg[8] : 2 x u32 bitfields
    print("\npower rails (edp_cfg[8]): vr_type/pwr_cap mW/i2c port:addr:buck -> vboot mV, delta mV")
    for i in range(8):
        a, bb = rd(b, base + 54 + 8 * i, "<II")
        vr, cap = a & 7, (a >> 3) & 0xFFFF
        port, addr, buck = (a >> 19) & 7, (a >> 22) & 0x7F, (a >> 29) & 7
        vboot, delta = bb & 0xFFF, (bb >> 12) & 0x3FF
        if delta & 0x200:
            delta -= 0x400
        if cap or vboot or show_empty:
            print(f"  {i} vr={vr} cap={cap:>6} mW i2c {port}:{addr:02X}.{buck} "
                  f"vboot={vboot} mV delta={delta} mV")

    # pm_config_pvt_t at +94
    p = base + 24 + 94
    ok, raw = cfg(b, p)
    print(f"\nthermal_trip_soc    : {'valid' if ok else 'INVALID'} = {raw} C")
    wv = rd(b, p + 4, "<B")
    print(f"weight_valid        : {wv} ({'weights follow' if wv == 0 else 'invalid'})")
    w = list(b[p + 5:p + 18])
    print("  " + "  ".join(f"{n}={v}" for n, v in zip(PVT_WEIGHTS, w)))
    for k in (1, 2):
        q = p + 18 + 8 * (k - 1)
        ok, raw = cfg(b, q)
        rid = rd(b, q + 4, "<I")
        print(f"board_sensor{k}       : {'valid' if ok else 'INVALID'} raw={raw} "
              f"reg_id=0x{rid:08X} (ctrl={rid & 0xFF} addr=0x{(rid >> 8) & 0xFF:02X} "
              f"type={(rid >> 16) & 0xFF} reg=0x{(rid >> 24) & 0xFF:02X})")

    # pm_config_opp_t at +128
    o = base + 24 + 128
    opp_valid = rd(b, o, "<B")
    print(f"\nopp_valid           : {opp_valid}  "
          f"({'OPP TABLES ENABLED' if opp_valid == 0 else 'OPP TABLES INVALID -> no DVFS'})")
    for i in range(13):
        d = o + 1 + 212 * i
        size, sustained = rd(b, d, "<H"), rd(b, d + 2, "<H")
        name = DOMAINS[i] if i < len(DOMAINS) else f"domain{i}"
        if not size and not show_empty:
            continue
        print(f"  domain {i:2d} {name:24s} size={size} sustained_idx={sustained}")
        for j in range(min(size, 13) or (13 if show_empty else 0)):
            lv, mv, hz, mw = rd(b, d + 4 + 16 * j, "<IIII")
            print(f"      [{j:2d}] level={lv:<6} {mv:>5} mV  {hz:>10} kHz  {mw:>10} pwrCost")

    # pm_config_fan_t fan_config[3] at +128+2757
    f0 = o + 2757
    print()
    for k in range(3):
        f = f0 + 138 * k
        ok, raw = cfg(b, f)
        tv = list(b[f + 4:f + 7])
        items = list(b[f + 7:f + 10])
        print(f"fan{k}                : fan_valid={'valid' if ok else 'INVALID'} raw={raw}")
        for m, mode in enumerate(FAN_MODES):
            valid = "valid" if tv[m] == 0 else "invalid"
            n = items[m]
            print(f"    {mode:12s} table={valid} entries={n}")
            for e in range(min(n, 9)):
                rpm, up, down = rd(b, f + 10 + 4 * (m * 9 + e), "<HBB")
                if down > 127:
                    down -= 256
                print(f"        rpm={rpm:<5} up={up:>3} C  down={down:>3} C")
        for label, off in (("fan_id", 118), ("sensor_id", 122), ("fan_polarity", 126),
                           ("scaleup_margin", 130), ("pwm_freq", 134)):
            ok, raw = cfg(b, f + off)
            print(f"      {label:15s}= {'valid' if ok else 'INVALID'} {raw}")

    # tail sections
    t = f0 + 138 * 3
    ok, raw = cfg(b, t); print(f"\nlog_enable        : {'valid' if ok else 'INVALID'} {raw}")
    ok, raw = cfg(b, t + 4); print(f"uart_baudrate     : {'valid' if ok else 'INVALID'} {raw}")
    ok, raw = cfg(b, t + 8); print(f"vmin_disable      : {'valid' if ok else 'INVALID'} {raw}")
    ok, raw = cfg(b, t + 12); print(f"vmin_profile      : {'valid' if ok else 'INVALID'} {raw}")
    for label, off in (("noc_idle_enable", 16), ("noc_idle_amu1_thro0", 20),
                       ("noc_idle_amu1_thro1", 24), ("noc_idle_ddr_dym_pwr_thro", 28),
                       ("noc_idle_hysteresis", 32)):
        ok, raw = cfg(b, t + off)
        print(f"{label:18s}: {'valid' if ok else 'INVALID'} {raw}")
    s = t + 36
    ok, mask = cfg(b, s)
    print(f"\nspt_enable_mask   : {'valid' if ok else 'INVALID'} 0x{mask:X}")
    for m, mode in enumerate(["FAST", "SLOW", "CHASSIS_T", "DIE_T"]):
        ok, raw = cfg(b, s + 4 + 4 * m)
        print(f"  spt_setpoints[{mode:10s}] = {'valid' if ok else 'INVALID'} {raw}")
    for label, off in (("skin_margin", 20), ("skin_coeff_kh", 24), ("skin_coeff_ka", 28),
                       ("skin_coeff_c", 32), ("skin_coeff_alpha", 36)):
        ok, raw = cfg(b, s + off)
        print(f"  {label:15s} = {'valid' if ok else 'INVALID'} {raw}")
    g = s + 40
    ok, raw = cfg(b, g); print(f"\nwdt_timeout       : {'valid' if ok else 'INVALID'} {raw}")
    ok, raw = cfg(b, g + 4); print(f"opp_100M_enable   : {'valid' if ok else 'INVALID'} {raw}")
    names = ["NULL", "EC", "HEARTBEAT", "INPUT"]
    for i in range(3):
        ok, raw = cfg(b, g + 8 + 4 * i)
        print(f"gpio[{i}]           : {'valid' if ok else 'INVALID'} {raw} ({names[raw] if raw < 4 else '?'})")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file")
    ap.add_argument("--offset", default=None, help="table base (default: auto, signature at +0x0C)")
    ap.add_argument("--all", action="store_true", help="show empty domains/fans too")
    a = ap.parse_args()
    data = open(a.file, "rb").read()
    if a.offset:
        base = int(a.offset, 0)
    else:
        i = data.find(SIG)
        if i < 0:
            sys.exit(f"no {SIG!r} signature in {a.file}")
        base = i - SIG_OFF
    print(f"# {a.file}: {len(data)} bytes")
    dump(data, base, a.all)


if __name__ == "__main__":
    main()
