#!/usr/bin/env python3
"""Quality gate for a built MS-R1 device tree. A variant may not be staged to the ESP
until this passes, and `make` enforces that through the build/<v>.gate marker.

Every check is a read of the compiled artifact or of the dtc log, not of what the build
intended. Exit non-zero if any check fails; each check prints its own verdict line.

usage: gate.py --dtb build/V.dtb --variant V --dtc-log build/V.dtc.log \
               --factory-log dtb/factory/dtc.log --id-file build/V.id [--touch build/V.gate]
"""

import argparse
import os
import re
import subprocess
import sys
import collections

import dtutil  # sibling in this directory: brace-depth node extraction. Run as `python3 dtb/gate.py`.

FAILS = []


def verdict(ok, name, detail="", hard=True):
    tag = "PASS" if ok else ("FAIL" if hard else "INFO")
    print("%-4s  %-24s %s" % (tag, name, detail))
    if not ok and hard:
        FAILS.append(name)
    return ok


def warn_kinds(path):
    if not os.path.exists(path):
        return collections.Counter()
    txt = open(path, encoding="utf-8", errors="replace").read()
    return collections.Counter(re.findall(r"Warning \(([^)]+)\)", txt))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--variant", required=True)
    ap.add_argument("--dtc-log", required=True)
    ap.add_argument("--factory-log", required=True)
    ap.add_argument("--id-file", required=True)
    ap.add_argument("--touch")
    a = ap.parse_args()

    if not os.path.exists(a.dtb):
        sys.exit("FAIL: no artifact at %s" % a.dtb)
    expect_id = open(a.id_file).read().strip() if os.path.exists(a.id_file) else ""
    if not expect_id:
        verdict(False, "id", "no %s - artifact was not derived by dtb/derive.py" % a.id_file)

    src = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", a.dtb],
                         capture_output=True, text=True).stdout
    if not src.strip():
        sys.exit("FAIL: dtc cannot decompile %s" % a.dtb)

    # 1. dtc diagnostics. The factory tree already emits hundreds of style warnings, so we
    #    gate on (a) the classes our work targets and (b) not introducing a warning CLASS the
    #    factory tree never produced. dtc skips a check whose prerequisite failed, so a fixed
    #    warning can reveal one that was previously hidden - report those as INFO, not PASS.
    log = open(a.dtc_log, encoding="utf-8", errors="replace").read() if os.path.exists(a.dtc_log) else ""
    verdict("ERROR" not in log, "dtc-no-error", "%d error line(s)" % log.count("ERROR"))
    ours = warn_kinds(a.dtc_log)
    verdict(ours.get("reg_format", 0) == 0, "reg-format",
            "%d reg_format warnings (was the original defect)" % ours.get("reg_format", 0))
    # The class comparison needs the factory baseline to exist. Treating a missing file as "zero
    # factory warnings" would fail every build, and treating it as "no new classes" would pass
    # blindly, so it is a hard failure with the command that creates it.
    if not os.path.exists(a.factory_log):
        verdict(False, "warning-classes", "no baseline at %s - run: make factory-gate-log"
                % a.factory_log)
    else:
        fact = warn_kinds(a.factory_log)
        new = sorted(set(ours) - set(fact))
        verdict(not new, "warning-classes",
                "ours=%d kinds factory=%d kinds%s" % (len(ours), len(fact),
                                                      "; NEW: %s" % new if new else ""))
        hidden = sorted(k for k in ours if k in fact and ours[k] > fact[k])
        verdict(True, "regression-hints",
                "; ".join("%s %d->%d" % (k, fact[k], ours[k]) for k in hidden) or "none", hard=False)

    # 2. The stamp that proves which blob the running kernel booted.
    got = re.search(r'msr1-dtb-id = "([^"]+)"', src)
    verdict(bool(got), "stamp-present", got.group(1) if got else "no msr1-dtb-id in root node")
    if got and expect_id:
        verdict(got.group(1) == expect_id, "stamp-matches-id-file",
                "%s vs %s" % (got.group(1), expect_id))

    # 3. Corrections the whole exercise is about, verified on the compiled artifact.
    # Bodies come from brace-depth scanning, never from a `.*?^\s*};` span: once dtc re-prints a
    # tree, every nested child closes with `};` at line start, so such a span reads an eight-entry
    # operating-point table as an empty one and a correct tree fails the gate.
    def cpu_body(n):
        return dtutil.node_body(src, r"^\s*cpu%d@[0-9a-fA-F]+\s*\{" % int(n))

    cpus = re.findall(r"(?m)^\s*cpu([0-9]+)@", src)
    verdict(len(cpus) == 12 and len(set(cpus)) == 12, "cpu-nodes", "%d nodes" % len(set(cpus)))
    # `clocks = <0x0e N>`: cell 0 is the phandle of the SCMI node (protocol@13, the CIX
    # PERFORMANCE protocol), cell 1 is the domain id. Reading cell 0 compares a phandle against a
    # domain number and fails a correct tree.
    for n, want, why in ((0, 4, "A720 -> SCMI perf domain 4 (dom04)"),
                         (4, 2, "A520 -> SCMI perf domain 2 (dom02)")):
        m = re.search(r"clocks = <[^>]*>", cpu_body(n))
        got = dtutil.scmi_domain(m.group(0)) if m else None
        verdict(got == want, "cpu%d-clock" % n, "domain %s (want %d: %s)" % (got, want, why))
    for n, want in ((0, 1024), (1, 403)):
        m = re.search(r"capacity-dmips-mhz = <([^>]+)>", cpu_body(n))
        got = int(m.group(1).split()[0], 0) if m else None
        verdict(got == want, "cpu%d-capacity" % n, "%s" % got)

    # 4. Operating points, when the variant has them: internal consistency only. A table must
    #    exist for every reference, hold >=2 points, carry no voltage we cannot source, and all
    #    cpus sharing a clock domain must share one table (that is what opp-shared promises).
    # ------------------------------------------------------------ compiled-form rule, applies below
    # Everything from here reads the COMPILED artifact, and dtc drops every label on the way in.
    # Measured on build/opp-capped.dtb: a reference is `operating-points-v2 = <0xfc>`, never
    # `<&opp_lit>`; a table is a node named `opp-lit` carrying `compatible = "operating-points-v2"`
    # plus its own `phandle = <0xfd>`; cache level prints zero-padded as `<0x02>`. Checks written
    # against the source spelling silently fail correct trees - that happened three times here.
    has_opp = bool(re.search(r"(?m)^\s*operating-points-v2 = <[0-9a-fA-Fx ]+>;", src))
    if a.variant in ("full", "opp-capped"):
        verdict(has_opp, "opp-present", "yes")
        refs = {}
        for n in sorted(set(cpus), key=int):
            blk = cpu_body(n)
            o = re.search(r"operating-points-v2 = <([^>]+)>", blk)
            c = re.search(r"clocks = <[^>]*>", blk)
            if o:
                refs.setdefault(o.group(1).strip(), []).append(
                    (n, dtutil.scmi_domain(c.group(0)) if c else None))
        # A table is a node whose body declares the binding. Name candidates also include the
        # individual `opp-800000000` points, so the compatible string is what separates a table
        # from a point; without it every point would be gated as a one-point table.
        tables = {}
        for name in sorted(set(re.findall(r"(?m)^\s*(opp-[a-z0-9]+)\s*\{", src))):
            body = dtutil.node_body(src, r"^\s*%s\s*\{" % re.escape(name))
            if 'compatible = "operating-points-v2"' not in body:
                continue
            ph = re.search(r"^\s*phandle = <([^>]+)>;", body, re.M)
            if not ph:
                verdict(False, "opp-%s-phandle" % name, "table has no phandle: nothing can ref it")
                continue
            tables[ph.group(1).strip()] = (name, body.count("opp-hz"), "opp-microvolt" in body)
        missing = sorted(set(refs) - set(tables))
        verdict(not missing, "opp-refs-defined",
                "%d phandles referenced by cpus, %d tables defined%s"
                % (len(refs), len(tables), " ; dangling: %s" % missing if missing else ""))
        for ph, (name, nopp, volt) in sorted(tables.items(), key=lambda kv: kv[1][0]):
            verdict(nopp >= 2, "opp-%s-size" % name, "%d points (phandle %s)" % (nopp, ph))
            verdict(not volt, "opp-%s-voltage" % name,
                    "has opp-microvolt: no measured rail data" if volt else "no voltage claims")
        dom = {}
        for ph, users in refs.items():
            for cpu, dm in users:
                dom.setdefault(dm, set()).add(tables.get(ph, ("?",))[0])
        # Every cpu shares phandle 0x0e, so grouping by that would collapse five tables into one
        # "domain" and fail every build. Group by the domain id (cell 1).
        multi = {k: sorted(v) for k, v in dom.items() if len(v) > 1}
        verdict(not multi, "opp-domain-consistency",
                "one table per SCMI perf domain %s%s"
                % (sorted(d for d in dom if d is not None), ": %s" % multi if multi else ""))
        # One table per domain is not the same as the RIGHT table per domain: a tree with the big0
        # and big1 ladders swapped has exactly one table per domain, so the check above passes it
        # while handing big1 the 2500 MHz ceiling and big0 the 2600 MHz one. Pin the assignment that
        # the PMU-measured domain map gives (dom02 lit, dom03 big0, dom04 big1, dom05 mid0,
        # dom06 mid1) and cap each table at its own measured top, so an over-cap value is caught
        # whatever the --cap was on this run.
        expect = {2: "opp-lit", 3: "opp-gb0", 4: "opp-gb1", 5: "opp-gm0", 6: "opp-gm1"}
        ceiling = {2: 1800, 3: 2500, 4: 2600, 5: 2300, 6: 2200}
        wrong = {d: sorted(t) for d, t in dom.items() if d in expect and t != {expect[d]}}
        verdict(not wrong, "opp-domain-assignment",
                "measured map %s%s" % (sorted(expect.items()), " ; got %s" % wrong if wrong else ""))
        over = []
        unparsed = []
        seen_max = {}
        for ph, users in refs.items():
            name = tables.get(ph, ("?",))[0]
            body = dtutil.node_body(src, r"^\s*%s\s*\{" % re.escape(name))
            hz = []
            # dtc re-prints a 64-bit value here as two raw cells ("<0x00 0x2faf0800>", measured on
            # the board's dtc), but it also accepts and can emit "/bits/ 64 <800000000>" - which is
            # how our own derived source spells it. Match both. With only the raw form, a dtc change
            # would leave hz empty, the guard below would skip, and every over-cap table would pass
            # silently: a check that parsed nothing must never report success.
            for m in re.finditer(r"opp-hz\s*=\s*(?:/bits/\s*\d+\s*)?<([^>]+)>", body):
                v = 0
                for cell in m.group(1).split():
                    v = (v << 32) | int(cell, 0)
                hz.append(v)
            if not hz:
                unparsed.append(name)
                continue
            seen_max[name] = max(hz) // 1000000
            for cpu, dm in users:
                if dm in ceiling and max(hz) > ceiling[dm] * 1000000:
                    over.append("%s(dom%d max %d > %d)" % (name, dm, max(hz) // 1000000, ceiling[dm]))
        verdict(not unparsed, "opp-hz-parsed",
                "%d tables, max MHz %s%s"
                % (len(seen_max), sorted(seen_max.items()),
                   " ; NO opp-hz parsed from: %s" % sorted(unparsed) if unparsed else ""))
        verdict(not over, "opp-ceiling",
                "no table exceeds its domain's measured top%s"
                % (" ; %s" % sorted(set(over)) if over else ""))
    elif a.variant in ("identity", "cache"):
        verdict(not has_opp, "opp-absent", "variant %s must not carry operating points" % a.variant)

    # 5. Cache topology, when the variant has it: 8 private L2 + one L3, chained from the
    #    A720s only. The vendor tree gives the LITTLE cores no L2 at all, so a next-level-cache
    #    on cpu1-4 would be an invention.
    # Count the semantic fact, not the source spelling: dtc does not carry labels into the DTB, so
    # `l2_cache_0:` exists only in the .dts and a check written against it fails a correct tree.
    # Measured on this tree's compiled artifact: 8 nodes with cache-level=<0x02> (suffixes 0,5-11,
    # the A720s) and 1 with <0x03>. Tolerant of hex or decimal printing.
    # Parse the number instead of matching it: the compiled value is zero-padded (`<0x02>`), so a
    # pattern written as `<0x2>` matches nothing and a correct tree fails the gate.
    levels = [int(m.group(1).split()[0], 0)
              for m in re.finditer(r"(?m)^\s*cache-level = <([^>]+)>;", src)]
    l2, l3 = levels.count(2), levels.count(3)
    if a.variant in ("cache", "opp-capped", "full"):
        verdict(l2 == 8, "l2-nodes", "%d (vendor: 8 private, one per A720)" % l2)
        verdict(l3 == 1, "l3-nodes", "%d" % l3)
        lit = [n for n in (1, 2, 3, 4) if "next-level-cache" in cpu_body(n)]
        verdict(not lit, "little-no-l2", "LITTLE cpus with next-level-cache: %s" % lit if lit
                else "cpu1-4 have no L2, as in the vendor tree")
        a720 = [n for n in (0, 5, 6, 7, 8, 9, 10, 11) if "next-level-cache" not in cpu_body(n)]
        verdict(not a720, "big-chained", "A720 cpus without next-level-cache: %s" % a720 if a720
                else "all 8 A720s chained")
    else:
        verdict(l2 == 0 and l3 == 0, "cache-absent",
                "variant %s must not carry cache topology (l2=%d l3=%d)" % (a.variant, l2, l3))

    print("-" * 62)
    if FAILS:
        print("GATE: FAIL %s  (%s)" % (a.variant, ", ".join(FAILS)))
        sys.exit(1)
    print("GATE: PASS %s  id=%s" % (a.variant, expect_id or "?"))
    if a.touch:
        open(a.touch, "w").write("%s ok\n" % expect_id)


if __name__ == "__main__":
    main()
