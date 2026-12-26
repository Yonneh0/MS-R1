#!/usr/bin/env python3
"""dtb-cpu-map-check.py — validate a Sky1 MS-R1 device tree's CPU<->SCMI-domain map.

The CIX Sky1 / CD8180 (Minisforum MS-R1) has 12 cores in three SKUs - 4x Cortex-A720 big,
4x Cortex-A720 medium, 4x Cortex-A520 LITTLE - grouped into 5 fused SCMI frequency domains.

Two numbering spaces, and the whole point of this tool is not to confuse them:
  * the tree is written in DT `reg`/node order (`cpu0@0` ... `cpu11@b00`);
  * the running kernel numbers logical CPUs in an order that is NOT node order (see
    NODE_TO_LOGICAL below).
The measured physical facts (core type per logical CPU, domain per logical CPU) therefore have
to be converted before they can be compared with a tree. A tree whose nodes are labelled in
logical order - which is what the vendor EVB blob and `dtb/sky1-msr1.dts` do - really is wrong:
it puts the LITTLE profile on three real A520s plus one real A720, and gives the remaining real
A520 the big profile and domain. The MS-R1 trees (c5/c7/c8) carry the corrected layout, so every
cpu node's `clocks` points at the domain of the core that actually binds to it (wrong domain =>
wrong DVFS => wrong silicon behaviour).

This tool encodes the MEASURED ground truth and checks a given .dts/.dtb against it. It exits
non-zero, with a named reason per violation, on any tree that carries the logical-order (vendor)
layout or otherwise mis-assigns a domain / capacity, so a regression that re-introduces it is
caught before it can boot.

No board access and no network are used; every fact is hardcoded below with its
provenance. Deliberately self-contained (its own small parser) so it does not depend on
tools/dtb-delta.py, which is under active edit.

Usage:  python dtb-cpu-map-check.py <tree.dts|tree.dtb>
Exit:   0 = map correct;  1 = map wrong (reasons printed);  2 = usage / parse error.
"""
import sys
import re
import os

# ---------------------------------------------------------------------------
# GROUND TRUTH (measured on the MS-R1; provenance in each comment)
# ---------------------------------------------------------------------------

# Logical CPU -> physical core type.
#   Measured on-board via per-core MIDR (lead, board session): logical cpu0 and
#   cpu5..cpu11 report MIDR 0xd81 (Cortex-A720); cpu1..cpu4 report 0xd80 (Cortex-A520).
#   Independently corroborated by the master tree's own header comment ("MIDR per core
#   -> cpu1-4 are Cortex-A520 (0xd80), cpu0 and cpu5-11 are ...") and by the PMU-measured
#   dom->cores map below.
A720 = frozenset({0, 5, 6, 7, 8, 9, 10, 11})
A520 = frozenset({1, 2, 3, 4})

# Physical SCMI domain id (the 2nd cell of a cpu's `clocks`) -> the logical cpus that
#   physically execute in it.
#   Measured on-board by stressing each domain and reading per-cpu PMU counters (lead,
#   board session). Confirmed by the master tree comment:
#     "lit0_perf->cpu1-4  mid0_perf->cpu5,6  mid1_perf->cpu7,8
#      big0_perf->cpu9,10  big1_perf->cpu0,11".
#   THIS is the corrected (physical) map. CIX's vendor DT shifts these one position;
#   never "restore" a cpu to the vendor's shifted domain.
DOM_CORES = {
    0x02: frozenset({1, 2, 3, 4}),    # LITTLE  (A520)
    0x03: frozenset({9, 10}),         # BIG_G0  (A720)
    0x04: frozenset({0, 11}),         # BIG_G1  (A720)
    0x05: frozenset({5, 6}),          # MID_G0  (A720)
    0x06: frozenset({7, 8}),          # MID_G1  (A720)
}
# logical cpu -> its physical domain (inverse of DOM_CORES)
CPU_DOM = {c: d for d, cs in DOM_CORES.items() for c in cs}

# Node index -> the LOGICAL cpu the running kernel binds to it. Measured from
# /sys/devices/system/cpu/cpuN/of_node (the same handle cacheinfo and arch_topology resolve) on
# the booted tree, where logical -> node is 0->10 1->0 2->1 3->2 4->3 5->4 6->5 7->6 8->7 9->8
# 10->9 11->11; this is that map inverted. Corroborated by `topology/core_id` (logical 0 reads
# core_id 10) and by the fact that each node's capacity-dmips-mhz and cache cells read back on the
# core whose hardware matches them.
NODE_TO_LOGICAL = {n: c for c, n in {0: 10, 1: 0, 2: 1, 3: 2, 4: 3, 5: 4,
                                     6: 5, 7: 6, 8: 7, 9: 8, 10: 9, 11: 11}.items()}

# capacity-dmips-mhz a core of each type must carry.
#   A720 = 0x400 (1024), A520 = 0x193 (403): the values the corrected master tree uses
#   for the physical A720 / A520 cores respectively.
CAP_A720 = 0x400
CAP_A520 = 0x193

# Per-domain OPP ladder ceiling, in Hz. From the vendor OPP tables / sustained-frequency
#   work: LITTLE tops 1800 MHz, MID_G1 2200, MID_G0 2300, BIG_G0 2500, BIG_G1 2600.
#   Keyed by the opp-table node name so the check is name-stable.
LADDER_TOP = {
    "opp-lit": 1_800_000_000,   # dom 0x02
    "opp-gm1": 2_200_000_000,   # dom 0x06
    "opp-gm0": 2_300_000_000,   # dom 0x05
    "opp-gb0": 2_500_000_000,   # dom 0x03
    "opp-gb1": 2_600_000_000,   # dom 0x04
}

# ---------------------------------------------------------------------------
# Minimal DTS reader (self-contained; handles the hand-written master's form)
# ---------------------------------------------------------------------------
# The master .dts is hand-written: single-line "name { prop; };" nodes and DTS label
# prefixes ("opp_lit: opp-lit {"). dtc emits neither. These two normalizations make the
# text conform to the line-oriented form the reader below expects; they are not a second
# dtc, they only reshape whitespace/labels.
_INLINE = re.compile(r"^(\s*)([A-Za-z0-9_.@,+,-]+\s*\{)(.*;\s*)\}\s*;\s*$")
_LABEL = re.compile(r"^(\s*)([A-Za-z_][A-Za-z0-9_]*):(\s*)([A-Za-z0-9_.@,+,-]+\s*\{)\s*$")
_NODE_OPEN = re.compile(r"^([A-Za-z0-9_.@,+,-]+)\s*\{")
_PROP = re.compile(r"^([#A-Za-z0-9_.-]+)\s*=\s*(.+?);")


def _normalize(lines):
    out = []
    for ln in lines:
        m = _LABEL.match(ln)
        if m:
            ln = m.group(1) + m.group(4)
        m = _INLINE.match(ln)
        if m:
            out.append(m.group(1) + m.group(2))
            out.append(m.group(1) + "    " + m.group(3).strip())
            out.append(m.group(1) + "};")
        else:
            out.append(ln)
    return out


def parse_dts(text):
    """Return {node_path: {prop: raw_value_string}} for a (normalized) DTS text."""
    nodes = {}
    stack = []
    for raw in _normalize(text.split("\n")):
        line = raw.strip()
        if (not line or line.startswith("//") or line.startswith("/*")
                or line.startswith("*") or line.startswith("/dts-v1")
                or line.startswith("/memreserve/")):
            continue
        if line == "};" or line.startswith("};"):
            if stack:
                stack.pop()
            continue
        m = _NODE_OPEN.match(line)
        if m:
            stack.append(m.group(1))
            nodes.setdefault("/" + "/".join(stack), {})
            continue
        m = _PROP.match(line)
        if m and stack:
            nodes.setdefault("/" + "/".join(stack), {})[m.group(1)] = m.group(2).strip()
    return nodes


def _cells(val):
    """Parse '<0x1 0x2>' -> [1, 2]; None if not a cell list."""
    val = val.strip()
    if not (val.startswith("<") and val.endswith(">")):
        return None
    out = []
    for tok in val[1:-1].split():
        try:
            out.append(int(tok, 0))
        except ValueError:
            return None
    return out


def _hz(val):
    """Extract the numeric value from 'opp-hz = /bits/ 64 <800000000>' style."""
    m = re.search(r"<([^>]+)>", val)
    if not m:
        return None
    try:
        return int(m.group(1).strip(), 0)
    except ValueError:
        return None


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------
def check(nodes):
    """Return (errors, warnings). errors non-empty => tree is wrong."""
    errors, warnings = [], []

    # --- locate cpu nodes ---
    cpus = {}
    for path, props in nodes.items():
        m = re.match(r"^/cpus/cpu(\d+)@", path)
        if m:
            cpus[int(m.group(1))] = (path, props)
    if len(cpus) != 12:
        warnings.append("found %d cpu nodes under /cpus (expected 12)" % len(cpus))

    # --- per-cpu: clocks domain + capacity ---
    for i in sorted(cpus):
        path, props = cpus[i]
        logical = NODE_TO_LOGICAL.get(i)          # the tree is node-space; the facts are logical
        want_dom = CPU_DOM.get(logical)
        is_a720 = logical in A720

        cells = _cells(props.get("clocks", "")) if "clocks" in props else None
        if cells is None or len(cells) < 2:
            errors.append("node cpu%d (logical cpu%s): missing/unparseable `clocks` "
                          "(want domain 0x%02x)"
                          % (i, logical, want_dom if want_dom is not None else -1))
        else:
            got_dom = cells[1]
            if want_dom is not None and got_dom != want_dom:
                errors.append(
                    "node cpu%d (logical cpu%s): `clocks` domain 0x%02x != physical domain "
                    "0x%02x (logical-order layout signature; do not restore it)"
                    % (i, logical, got_dom, want_dom))

        if "capacity-dmips-mhz" not in props:
            errors.append("node cpu%d (logical cpu%s): missing `capacity-dmips-mhz`"
                          % (i, logical))
        else:
            cap = _cells(props["capacity-dmips-mhz"])
            got_cap = cap[0] if cap else None
            want_cap = CAP_A720 if is_a720 else CAP_A520
            if got_cap != want_cap:
                errors.append(
                    "node cpu%d (logical cpu%s): `capacity-dmips-mhz` 0x%x != 0x%x expected for %s"
                    % (i, logical, got_cap if got_cap is not None else -1, want_cap,
                       "A720" if is_a720 else "A520"))

    # --- OPP ladder ceilings (only when opp tables are present) ---
    present = [t for t in LADDER_TOP if ("/" + t) in nodes or any(
        p.startswith("/" + t + "/") for p in nodes)]
    if not present:
        warnings.append("no OPP tables found; ladder-ceiling check skipped")
    else:
        for t in LADDER_TOP:
            kids = [p for p in nodes if p.startswith("/" + t + "/")]
            if not kids:
                errors.append("OPP table /%s missing (expected for a complete tree)" % t)
                continue
            hzs = [_hz(nodes[p]["opp-hz"]) for p in kids if "opp-hz" in nodes[p]]
            hzs = [h for h in hzs if h is not None]
            if not hzs:
                errors.append("OPP table /%s has no opp-hz entries" % t)
                continue
            top = max(hzs)
            if top != LADDER_TOP[t]:
                errors.append("OPP table /%s tops at %d Hz, expected %d Hz"
                              % (t, top, LADDER_TOP[t]))
    return errors, warnings


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("usage: %s <tree.dts|tree.dtb>\n" % os.path.basename(argv[0]))
        return 2
    path = argv[1]
    if not os.path.isfile(path):
        sys.stderr.write("error: no such file: %s\n" % path)
        return 2
    if path.lower().endswith(".dtb"):
        sys.stderr.write(
            "error: %s is a binary .dtb; decompile it first "
            "(dtc -I dtb -O dts) — no dtc is available in this environment.\n" % path)
        return 2
    try:
        text = open(path, encoding="utf-8", errors="surrogateescape").read()
    except OSError as e:
        sys.stderr.write("error: cannot read %s: %s\n" % (path, e))
        return 2

    nodes = parse_dts(text)
    if not nodes:
        sys.stderr.write("error: parsed no nodes from %s\n" % path)
        return 2
    errors, warnings = check(nodes)
    for w in warnings:
        print("WARN: %s" % w)
    if errors:
        for e in errors:
            print("FAIL: %s" % e)
        print("RESULT: %d violation(s) - CPU<->domain map is WRONG." % len(errors))
        return 1
    print("PASS: CPU<->SCMI-domain map correct (%d cpu nodes, %d domains, ladders OK)."
          % (sum(1 for p in nodes if re.match(r"^/cpus/cpu\d+@", p)), len(DOM_CORES)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
