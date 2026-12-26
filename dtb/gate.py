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
    ap.add_argument("--base-log", help="dtc log of the blob this tree was derived from. A "
                     "master-derived tree must fix reg_format outright; a tree derived from the "
                     "vendor SKY1-MSR1 blob inherits its dp-port reg_format defects, and the gate "
                     "then forbids increasing them rather than demanding an impossible zero.")
    ap.add_argument("--cache-model", choices=("hw", "pptt"), default="hw",
                    help="which cache topology the tree claims to reproduce. 'hw' (default) = the "
                         "silicon from the CLIDR/CCSIDR sweep: 8 private A720 L2, NO little L2, one "
                         "shared L3, and any size-0 cache node is a fabrication. 'pptt' = the "
                         "published firmware table (dtb/msr1-c5.dts): 12 L2 domains, four of them "
                         "size-0 Hayes slots that do not exist in hardware. The two are kept apart on "
                         "purpose, and the model is printed, so an artifact's record says which truth "
                         "it was gated against instead of leaving that to a README. See "
                         "docs/platform/cpu-cache.md.")
    ap.add_argument("--base-dts", help="the tree this artifact was built from (dtb/sky1-msr1.dts for "
                     "a derived variant, the round-tripped vendor blob for a hand tree). Its "
                     "/memreserve/ entries must all still be present in the compiled artifact.")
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
    mine = ours.get("reg_format", 0)
    if a.base_log:
        base = warn_kinds(a.base_log).get("reg_format", 0)
        verdict(mine <= base, "reg-format",
                "%d reg_format warnings, base blob %d (must not grow)" % (mine, base))
    else:
        verdict(mine == 0, "reg-format",
                "%d reg_format warnings (was the original defect)" % mine)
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
    # The core type is read from the tree, never assumed from the node name: node numbering
    # follows MPIDR order (cpu0@0..cpu3@300 are the A520s, cpu4@400..cpu11@b00 the A720s), and
    # a check that hard-wires "cpu0 = big" fails a correct tree. Grouping key: L1 I-cache size,
    # 32 KiB on A520, 64 KiB on A720 - both measured from CLIDR/CCSIDR on silicon (CLIDR/CCSIDR
    # sweep, see docs/platform/cpu-cache.md) and stable under either boot path.
    def cpu_fact(body, prop):
        m = re.search(r"%s = <([^>]+)>" % prop, body)
        return int(m.group(1).split()[0], 0) if m else None

    lit, bign = [], []
    for n in sorted(set(cpus), key=int):
        body = cpu_body(n)
        icache = cpu_fact(body, "i-cache-size")
        cap = cpu_fact(body, "capacity-dmips-mhz")
        dom = dtutil.scmi_domain(re.search(r"clocks = <[^>]*>", body).group(0)) \
            if re.search(r"clocks = <[^>]*>", body) else None
        (lit if icache == 32768 else bign if icache == 65536 else []).append((n, cap, dom))
    verdict(len(lit) == 4 and len(bign) == 8, "cpu-groups",
            "A520 %s A720 %s (want 4 + 8 by L1 size)" % ([c[0] for c in lit], [c[0] for c in bign]))
    badcap = [c for c in lit + bign if c[1] != (403 if c in lit else 1024)]
    verdict(not badcap, "cpu-capacity",
            "A520 403 / A720 1024 (measured PMU ratios); offenders: %s" % badcap if badcap
            else "403/1024 everywhere")
    lit_dom = sorted({c[2] for c in lit})
    verdict(lit_dom == [2], "lit-clock",
            "A520 domains %s (want [2]: single SCMI perf domain)" % lit_dom)
    bign_dom = sorted({c[2] for c in bign})
    counts = {d: sum(1 for c in bign if c[2] == d) for d in bign_dom}
    verdict(bign_dom == [3, 4, 5, 6] and set(counts.values()) == {2}, "big-clock",
            "A720 domains %s (want 2 cores each of dom03-06)" % counts)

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

    # 5. Cache topology, when the variant has it, checked as a GRAPH of compiled cache nodes,
    #    not as line counts. Ground truth is silicon, read from CLIDR/CCSIDR on the running
    #    cores (drivers/msr1-clidr, decoded in docs/platform/cpu-cache.md):
    #      A720: L1 64K -> private L2 524288 B / 8w / 1024 sets -> shared L3 12582912 B / 16384 sets
    #      A520: L1 32K -> the shared L3 directly (CLIDR reports 2 levels: NO private L2 exists)
    #    A `cache-size = <0>` node - the shape the firmware PPTT uses for the Hayes L2 slot - is
    #    rejected here: it describes nothing real and renders as a degraded cacheinfo entry.
    cache_nodes = {}
    for name in sorted(set(re.findall(r"(?m)^\s*([A-Za-z0-9,_-]*cache[A-Za-z0-9,_-]*)\s*\{", src))):
        body = dtutil.node_body(src, r"^\s*%s\s*\{" % re.escape(name))
        if 'compatible = "cache"' not in body:
            continue
        def cprop(prop, body=body):
            m = re.search(r"%s = <([^>]+)>" % prop, body)
            return int(m.group(1).split()[0], 0) if m else None
        cache_nodes[name] = dict(level=cprop("cache-level"), size=cprop("cache-size"),
                                 sets=cprop("cache-sets"), ph=cprop("phandle"),
                                 nxt=cprop("next-level-cache"))
    l2 = {k: v for k, v in cache_nodes.items() if v["level"] == 2}
    l3 = {k: v for k, v in cache_nodes.items() if v["level"] == 3}
    if a.variant in ("cache", "opp-capped", "full"):
        zero = sorted(k for k, v in l2.items() if not v["size"])
        real = {k: v for k, v in l2.items() if v["size"]}
        bad_l2 = sorted(k for k, v in real.items() if (v["size"], v["sets"]) != (524288, 1024))
        if a.cache_model == "hw":
            verdict(not zero, "no-zero-size-cache",
                    "fabricated slot nodes (CLIDR reports no little L2): %s" % zero if zero else "none")
            verdict(len(real) == 8 and not bad_l2, "l2-nodes",
                    "%d nodes %s, want 8x(524288/1024s); off: %s"
                    % (len(real), sorted(real), bad_l2) if len(real) != 8 or bad_l2
                    else "8 private A720 L2, 512 KiB/1024 sets each")
        else:
            # The shape dtb/msr1-c5.dts actually declares. Checked as what it is - the published
            # PPTT table, four size-0 slots included - and never as a hardware claim.
            verdict(len(l2) == 12 and len(real) == 8 and len(zero) == 4 and not bad_l2, "l2-nodes",
                    "%d L2 nodes (%d real, %d size-0 slots), want 8x(524288/1024s) + 4 slots; off: %s"
                    % (len(l2), len(real), len(zero), bad_l2)
                    if len(l2) != 12 or len(real) != 8 or len(zero) != 4 or bad_l2
                    else "PPTT shape: 8 real L2 + 4 size-0 Hayes slots")
            verdict(True, "cache-model",
                    "pptt: asserts the FIRMWARE table, which the CLIDR sweep contradicts for the "
                    "little cores (docs/platform/cpu-cache.md sec.2)", hard=False)
        bad_l3 = sorted(k for k, v in l3.items() if (v["size"], v["sets"]) != (12582912, 16384))
        verdict(len(l3) == 1 and not bad_l3, "l3-nodes",
                "%d nodes %s, want 1x(12582912/16384s); off: %s"
                % (len(l3), sorted(l3), bad_l3) if len(l3) != 1 or bad_l3
                else "one shared L3, 12 MiB/16384 sets")
        l3ph = next(iter(l3.values()))["ph"] if len(l3) == 1 else None
        orphans = sorted(k for k, v in real.items() if v["nxt"] != l3ph)
        verdict(not orphans and l3ph is not None, "l2-chain",
                "L2 nodes not chained to the L3: %s" % orphans if orphans else "all real L2 -> L3")
        l2ph = {v["ph"]: k for k, v in l2.items()}
        wrong_lit = [n for n, _, _ in lit if re.search(r"next-level-cache", cpu_body(n))
                     and not re.search(r"next-level-cache = <0x%x>" % l3ph, cpu_body(n))] \
            if l3ph is not None else [n for n, _, _ in lit if "next-level-cache" in cpu_body(n)]
        if a.cache_model == "hw":
            verdict(not wrong_lit, "lit-chain",
                    "A520 next-level must be the L3 directly (no private L2 in HW): %s" % wrong_lit
                    if wrong_lit else "cpu0-3 chain L1 -> L3")
        else:
            # Under the PPTT model the little cores point at their size-0 slot, so this is reported
            # and not asserted: asserting it would reject c5 for being c5.
            verdict(True, "lit-chain",
                    "pptt model: not asserted (L3-direct would be %s)"
                    % ("ok" if not wrong_lit else "offending: %s" % wrong_lit), hard=False)
        bad_big = [n for n, _, _ in bign if not any(
            re.search(r"next-level-cache = <0x%x>" % ph, cpu_body(n)) for ph in l2ph)]
        verdict(not bad_big, "big-chained",
                "A720 cpus not chained to a private L2: %s" % bad_big if bad_big
                else "all 8 A720s chained to private L2s")
    else:
        verdict(not cache_nodes, "cache-absent",
                "variant %s must not carry cache topology (%d cache nodes)"
                % (a.variant, len(cache_nodes)))

    # 6. The reserve map. Dropping it is not cosmetic: handing firmware-owned RAM (96 MiB at the
    #    base of memory@80000000) back to the kernel is what made the audio DTB panic-loop, and
    #    `dtc -I fs /proc/device-tree` cannot even represent /memreserve/, so a rebuild routed that
    #    way loses it silently. docs/platform/audio-msr1.md has long claimed a pipeline guard for
    #    this; until now nothing checked our own artifact, so the claim was false. This reads the
    #    COMPILED blob - dtc re-emits the map, so an entry that did not survive is absent here.
    def reserves(text):
        out = set()
        for line in text.splitlines():
            if line.lstrip().startswith("/memreserve/"):
                toks = line.split()
                if len(toks) >= 3:
                    out.add((toks[1].rstrip(";"), toks[2].rstrip(";")))
        return out

    mine_res = reserves(src)
    if a.base_dts:
        base_res = reserves(open(a.base_dts, encoding="utf-8", errors="replace").read())
        lost = sorted(base_res - mine_res)
        verdict(not lost, "memreserve-parity",
                "artifact %s base %s%s" % (sorted(mine_res) or "NONE", sorted(base_res) or "NONE",
                                           " ; LOST: %s" % lost if lost else ""))
    else:
        verdict(True, "memreserve", "%s (no --base-dts given)" % (sorted(mine_res) or "NONE"),
                hard=False)

    print("-" * 62)
    if FAILS:
        print("GATE: FAIL %s  (%s)" % (a.variant, ", ".join(FAILS)))
        sys.exit(1)
    print("GATE: PASS %s  id=%s" % (a.variant, expect_id or "?"))
    if a.touch:
        open(a.touch, "w").write("%s ok\n" % expect_id)


if __name__ == "__main__":
    main()
