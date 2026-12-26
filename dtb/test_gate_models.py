#!/usr/bin/env python3
"""Regression test for dtb/gate.py's cache/reserve/cooling checks. No board, no dtc, no network.

    python3 dtb/test_gate_models.py        # exits 0 iff every case behaves as specified

Why this exists: gate.py is the only thing standing between a hand-authored tree and the ESP TEST
slot, and its cache checks encode geometry measured from the cores (`drivers/msr1-clidr`,
docs/platform/cpu-cache.md sec.1) - a claim that is easy to get wrong by editing a tree. A check that nobody exercises is a check that silently stops
checking - and the failure mode here is a tree that boots and reports the wrong topology.

The cooling cases matter for the same reason and a sharper one: a device tree with a cooling provider
that no thermal zone maps, or a thermal map whose trip belongs to another zone, COMPILES and BOOTS and
does nothing. That is not hypothetical - the vendor tree shipped cooling-maps for a provider that never
registered, measured on the running board as 13 zones with 0 cooling links. Nothing but a check like
these would ever notice.

`dtc` is stubbed by patching subprocess.run: gate.py's single dtc use is `dtc -I dtb -O dts
<artifact>` to re-read the tree, and the fixtures below ARE compiled-style DTS text, so the stub
returns the artifact itself. Every gate check - including the argv path - is real gate.py code.

Cases, and why each one must land where it lands:
  hw   + model hw    PASS   the tree we boot as TEST (msr1-c7-hwcache shape)
  pptt + model pptt   PASS   the tree we boot as PROD (msr1-c5-pptt12 shape), asserted as firmware
  pptt + model hw     FAIL   a PPTT-shaped tree must not pass as a hardware claim
  1 MiB L2 + model hw FAIL   the master's contested figure; reproduces why `make cache`/`full` fail
  no /memreserve/     FAIL   losing the directive is the documented audio-DTB panic-loop cause
  fan wired 4 zones   PASS   the msr1-c10 shape: provider + one map per cpu zone
  fan, no map         FAIL   a provider nobody commands is the vendor defect, not a valid state
  trip from other zone FAIL  a resolvable phandle is not the same as a trip in this zone
  vendor alias present FAIL  two drivers on one MMIO window is what this path exists to remove
  vendor fan shape    PASS   no provider, no demand: c5-c9 keep the userspace fanctl and must not break
"""

import contextlib
import io
import os
import runpy
import subprocess
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
GATE = os.path.join(HERE, "gate.py")
sys.path.insert(0, HERE)          # gate.py does `import dtutil` (sibling module)

L3PH = 0x30
RESERVE = "/memreserve/\t0x0000000080000000 0x0000000006000000;\n"


def cpu(n, little, dom, nxt):
    return ("\t\tcpu{n}@{addr} {{\n"
            "\t\t\ti-cache-size = <{ic}>;\n"
            "\t\t\tcapacity-dmips-mhz = <{cap}>;\n"
            "\t\t\tclocks = <0x0e {dom}>;\n"
            "\t\t\tnext-level-cache = <0x{nxt:x}>;\n"
            "\t\t}};\n").format(n=n, addr=format(0x100 * (n + 1), "x"),
                                ic=32768 if little else 65536,
                                cap=403 if little else 1024, dom=dom, nxt=nxt)


def cache(name, level, size, sets, ph, nxt):
    return ('\t%s {\n\t\tcompatible = "cache";\n\t\tcache-size = <%d>;\n'
            "\t\tcache-sets = <%d>;\n\t\tcache-level = <%d>;\n\t\tphandle = <0x%x>;\n"
            "\t\tnext-level-cache = <0x%x>;\n\t};\n" % (name, size, sets, level, ph, nxt))


FANPH, B0TRIP, B0FAN, M0TRIP, M0FAN = 0x90, 0xA1, 0xA2, 0xB1, 0xB2


def thermal(kind):
    """thermal-zones + PM fan node, in the shapes the cooling checks must tell apart.

    'c10'     provider + trip + map in each of two cpu zones (msr1-c10's shape)
    'nomap'   provider present, no cooling-map names it
    'cross'   m0's map names b0's fan trip - resolvable, and wrong
    'alias'   c10's shape plus a node carrying the vendor cix,pm-fan-mode alias
    'vendor'  the c5-c9 shape: fan node, vendor alias, no #cooling-cells, no fan maps
    'nocells' provider maps but forgot #cooling-cells, so the kernel drops every map
    """
    if kind == "vendor":
        return ('\tcix-pm-fan@6590000 {\n\t\tcompatible = "cix,pm-fan-mode";\n'
                '\t\treg = <0x00 0x6590000 0x00 0x84>;\n\t};\n\n')
    out = ['\tcixpmfan: cix-pm-fan@6590000 {\n\t\tcompatible = "msr1,sky1-fan";\n']
    if kind != "nocells":
        out.append("\t\t#cooling-cells = <2>;\n")
    out.append("\t\treg = <0x00 0x6590000 0x00 0x84>;\n\t\tphandle = <0x%x>;\n\t};\n\n" % FANPH)
    if kind == "alias":
        out.append('\tcix-pm-fan@6591000 {\n\t\tcompatible = "cix,pm-fan-mode";\n'
                   "\t\tphandle = <0x91>;\n\t};\n\n")

    def zone(name, idx, trip_ph, fan_ph, mapped):
        s = "\t\t%s {\n\t\t\ttrips {\n" % name
        s += "\t\t\t\ttrip-point-0 {\n\t\t\t\t\ttemperature = <60000>;\n"
        s += "\t\t\t\t\tphandle = <0x%x>;\n\t\t\t\t};\n" % trip_ph
        if mapped:
            s += ("\t\t\t\tfan_on_%s: trip-fan-on {\n\t\t\t\t\ttemperature = <46000>;\n"
                  "\t\t\t\t\thysteresis = <5000>;\n\t\t\t\t\ttype = \"passive\";\n"
                  "\t\t\t\t\tphandle = <0x%x>;\n\t\t\t\t};\n" % (idx, fan_ph))
        s += "\t\t\t};\n"
        if mapped:
            s += ("\t\t\tcooling-maps {\n\t\t\t\tmap-fan {\n\t\t\t\t\ttrip = <0x%x>;\n"
                  "\t\t\t\t\tcooling-device = <0x%x 0x00 0x01>;\n\t\t\t\t};\n\t\t\t};\n"
                  % (fan_ph, FANPH))
        return s + "\t\t};\n\n"

    out.append("\tthermal-zones {\n")
    if kind == "cross":
        out.append(zone("cpu-b0-thermal", "b0", B0TRIP, B0FAN, True))
        # m0's map names b0's trip: dtc resolves it, the kernel honours it, and the fan answers a
        # trip that cpu-m0-thermal never polls.
        s = zone("cpu-m0-thermal", "m0", M0TRIP, M0FAN, False)
        s = s.replace("\t\t};\n\n",
                      "\t\t\tcooling-maps {\n\t\t\t\tmap-fan {\n\t\t\t\t\ttrip = <0x%x>;\n"
                      "\t\t\t\t\tcooling-device = <0x%x 0x00 0x01>;\n\t\t\t\t};\n\t\t\t};\n"
                      "\t\t};\n\n" % (B0FAN, FANPH))
        out.append(s)
    else:
        mapped = kind != "nomap"
        out.append(zone("cpu-b0-thermal", "b0", B0TRIP, B0FAN, mapped))
        out.append(zone("cpu-m0-thermal", "m0", M0TRIP, M0FAN, mapped))
    out.append("\t};\n\n")
    return "".join(out)


def tree(stamp, l2size, slots, little_to_l3, reserve=True, fan=None):
    """12 cpus (4x A520: 32 KiB L1, SCMI dom2, cap 403; 8x A720: 64 KiB L1, doms 3-6, cap 1024)
    plus the cache graph - the shapes of msr1-c7 (hw) and msr1-c5 (pptt)."""
    out = ["/dts-v1/;\n"]
    if reserve:
        out.append(RESERVE)
    out.append("/ {\n\tmsr1-dtb-id = \"%s\";\n\n\tcpus {\n" % stamp)
    for i in range(12):
        little = i < 4
        dom = 2 if little else 3 + ((i - 4) // 2)
        nxt = L3PH if (little and little_to_l3) else (0x20 + i if not little else 0x40 + i)
        out.append(cpu(i, little, dom, nxt))
    out.append("\t};\n\n")
    for i in range(4, 12):
        out.append(cache("l2-cache-%d" % i, 2, l2size, 1024, 0x20 + i, L3PH))
    if slots:
        for i in range(4):
            out.append(cache("l2-cache-%d" % i, 2, 0, 0, 0x40 + i, L3PH))
    out.append(cache("l3-cache", 3, 12582912, 16384, L3PH, 0))
    if fan:
        out.append(thermal(fan))
    out.append("};\n")
    return "".join(out)


CASES = [
    # label,                              tree args                        expect  must mention
    ("hw-shape   vs --cache-model hw",    (524288, False, True,  True),   0,      "GATE: PASS"),
    ("pptt-shape vs --cache-model pptt",  (524288, True,  False, True),   0,      "GATE: PASS"),
    ("pptt-shape vs --cache-model hw",    (524288, True,  False, True),   1,      "no-zero-size-cache"),
    ("1 MiB L2   vs --cache-model hw",    (1048576, False, True, True),   1,      "l2-nodes"),
    ("reserve map dropped",               (524288, False, True,  False),  1,      "memreserve-parity"),
    ("fan wired, 2 zones mapped",         (524288, False, True,  True, "c10"),    0, "fan-mapped"),
    ("fan provider, no map",              (524288, False, True,  True, "nomap"),  1, "fan-mapped"),
    ("map borrows other zone's trip",     (524288, False, True,  True, "cross"),  1, "fan-trip-scope"),
    ("vendor alias still claims fan",     (524288, False, True,  True, "alias"),  1, "fan-single-writer"),
    ("provider without #cooling-cells",   (524288, False, True,  True, "nocells"), 1, "fan-cooling"),
    ("vendor fan shape (c5-c9)",          (524288, False, True,  True, "vendor"),  0, "fan-cooling"),
]
MODELS = ["hw", "pptt", "hw", "hw", "hw",
          "hw", "hw", "hw", "hw", "hw", "hw"]
assert len(MODELS) == len(CASES), "zip() in main() silently drops cases when these disagree"


def main():
    real_run = subprocess.run

    def fake_run(cmd, *a, **k):
        if isinstance(cmd, (list, tuple)) and cmd and str(cmd[0]).endswith("dtc"):
            return types.SimpleNamespace(stdout=open(cmd[-1], encoding="utf-8").read(),
                                         stderr="", returncode=0)
        return real_run(cmd, *a, **k)

    tmp = tempfile.mkdtemp(prefix="msr1-gate-test-")
    base = os.path.join(tmp, "base.dts")
    open(base, "w", encoding="utf-8", newline="\n").write(
        "/dts-v1/;\n" + RESERVE + "/ {\n};\n")
    for name in ("empty.log",):
        open(os.path.join(tmp, name), "w").write("")
    open(os.path.join(tmp, "factory.log"), "w", encoding="utf-8").write(
        "Warning (reg_format): baseline\nWarning (unit_address_vs_reg): baseline\n")

    subprocess.run = fake_run
    bad = 0
    try:
        for (label, args, want, needle), model in zip(CASES, MODELS):
            stamp = "msr1-test-%s" % abs(hash(label))
            tree_path = os.path.join(tmp, "tree.dts")
            open(tree_path, "w", encoding="utf-8", newline="\n").write(tree(stamp, *args))
            id_path = os.path.join(tmp, "tree.id")
            open(id_path, "w").write(stamp + "\n")
            sys.argv = ["gate.py", "--dtb", tree_path, "--variant", "cache", "--cache-model", model,
                        "--dtc-log", os.path.join(tmp, "empty.log"),
                        "--factory-log", os.path.join(tmp, "factory.log"),
                        "--id-file", id_path,
                        "--base-log", os.path.join(tmp, "empty.log"),
                        "--base-dts", base]
            buf = io.StringIO()
            code = 0
            with contextlib.redirect_stdout(buf):
                try:
                    runpy.run_path(GATE, run_name="__main__")
                except SystemExit as e:
                    code = e.code if isinstance(e.code, int) else 1
            report = buf.getvalue()
            verdicts = [l for l in report.splitlines()
                        if l.startswith(("FAIL", "GATE")) or "memreserve" in l or "fan-" in l]
            ok = (code == want and needle in report)
            print("%-4s %-34s exit=%d want=%d" % ("ok" if ok else "BAD", label, code, want))
            for v in verdicts:
                print("       " + v)
            if not ok:
                bad += 1
    finally:
        subprocess.run = real_run

    print("\n%s  (%d/%d cases behaved as specified)  fixtures: %s"
          % ("ALL OK" if not bad else "FAILURES: %d" % bad, len(CASES) - bad, len(CASES), tmp))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
