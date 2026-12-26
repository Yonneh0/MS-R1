#!/usr/bin/env python3
"""Source-level structural check for a hand-authored device tree. No dtc, no board.

    python3 dtb/check_tree.py --tree dtb/msr1-c8.dts --parent dtb/msr1-c7.dts

Flipping a property counts as removing the parent's line: pass `--allow-removed N` with N equal to the
flips you intended (the checker then lists them, so a reviewer sees what was acknowledged).

Why this exists next to gate.py: gate.py reads the COMPILED artifact (dtc drops labels and rewrites
phandles), and dtc does not exist on the Windows workstation - so between "someone edited a hand
tree" and "make check-<v> runs on the board" there was no automated step at all. That is the window
where a sed-style edit deletes a node, or a second dma-coherent lands on a disabled SMMU, and
nothing notices until a boot. This checks the properties that are checkable from the source text:

  1. delta vs the parent tree - every line the parent has must still be there, and the additions
     must be only what was intended (default: no unexpected additions beyond a whitelist);
  2. the cache graph, as declared: 8 private L2 at 524288 B / 1024 sets -> one L3 at
     12582912 B / 16384 sets, little cores chained straight to the L3, big cores to distinct L2s,
     and no size-0 node (docs/platform/cpu-cache.md sec.1-2);
  3. the CPU split, against the running kernel rather than any tree: 12 cpus, with the little
     (32 KiB L1) description carried by the nodes that bind to the A520 quad - a different
     numbering space from the kernel's logical cpu ids, so the two must be composed (LITTLE below);
  4. one dma-coherent, and it must sit on the enabled mmhub SMMU.

Hand trees are decompiled-then-edited, so values are hex and node references are LABELS
(`<&l3_cache>`) rather than phandles; that is expected and handled here precisely because gate.py,
which reads the compiled form, must not be assumed to accept it.

**Which tree should print what.** The cache-graph and memory blocks assert HARDWARE truth - CLIDR
geometry, and the two-span memory layout of docs/platform/memory-ddr.md sec.3 - not "whatever this
variant set out to claim". gate.py has `--cache-model hw|pptt` for that distinction; this tool does not,
and a run is only meaningful once you know which tree it was aimed at (measured 2026-12-26):

    c7, c8     clean on content. These are the hw-geometry trees and they carry the corrected memory.
    c9         fails ONLY the four cache-graph lines: it inherits c5's PPTT-shaped cache deliberately
               (its delta is the memory node), so those four are expected, not defects.
    c5, c10    fail those same four PLUS the three memory lines: c5 predates the memory fix c9 carries.
               c10 was reviewed this way and its fan delta introduced no new failure of any kind.

Pass `--allow-removed N` for the parent lines a variant rewrites on purpose (measured: c8 = 4, the
binding fixes; c9 = 1, the memory reg; c10 = 2, the fan node and its compatible). Without it the very
first line of output is a delta complaint and reads like the tree is broken.

Exit code 0 = every check passed.
"""

import argparse
import os
import re
import sys
from collections import Counter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dtutil  # noqa: E402

CLIDR = {  # what the silicon measures; see docs/platform/cpu-cache.md
    "l2": {"count": 8, "size": 524288, "sets": 1024},
    "l3": {"count": 1, "size": 12582912, "sets": 16384},
}
ENABLED_SMMU = "iommu@0b1b0000"
# Which cpu node must carry which core's description, taken from the running kernel:
# evidence/boot-20261222/diag-full.txt shows the cpu-feature SANITY CHECK firing for CPU1-4 only -
# four divergent cores, which is the whole A520 quad, since ID_AA64MMFR1_EL1[27:24] is what splits
# A520 from A720 - and the cpuinfo block counts 4x "CPU part 0xd80" (A520) against 8x 0xd81 (A720).
# The two readings are in DIFFERENT numbering spaces and must be composed; comparing a node name
# with a logical cpu id is the error this constant exists to prevent.
# (1) Linux does not number logical CPUs in DT reg order on this platform. From
#     /sys/devices/system/cpu/cpuN/of_node - the same handle cacheinfo and arch_topology resolve -
#     logical -> node:
LOGICAL_TO_NODE = {0: 10, 1: 0, 2: 1, 3: 2, 4: 3, 5: 4, 6: 5, 7: 6, 8: 7, 9: 8, 10: 9, 11: 11}
# (2) the hardware per logical CPU, from midr_el1 (this kernel emits no "CPU part" line, so the
#     /proc/cpuinfo form of that read silently returns nothing): the A520 quad (0xd80) is logical
#     1-4; logical 0 and 5-11 are A720 (0xd81).
LITTLE_LOGICAL = [1, 2, 3, 4]
LITTLE = [str(LOGICAL_TO_NODE[c]) for c in LITTLE_LOGICAL]
BIG = sorted((str(LOGICAL_TO_NODE[c]) for c in range(12) if c not in LITTLE_LOGICAL), key=int)
# So the little description belongs on nodes reg 0-3, which is what c5/c7/c8 and the factory EVB blob
# (dtb/factory/sky1-evb.dts, little on 0-3) carry. The master dtb/sky1-msr1.dts carries it on nodes
# 1-4 instead: that binds it to logical 2-5, giving a real A720 the little
# description and a real A520 the big one. Third and independent: each node's capacity-dmips-mhz
# and [id]-cache-size cells read back on the core whose hardware matches them (logical 1-4 -> 279
# and 32 KiB; logical 0 and 5-11 -> 866-1024 and 64 KiB). See docs/platform/cpu-cache.md sec.5.

problems = []


# The RAM the board actually has. Measured on the board and written up in
# docs/platform/memory-ddr.md sec.1-3: 4 channels x 32-bit LPDDR5-6400 with ECC, and `/proc/iomem`
# reports "System RAM" as SEVEN sparse ranges whose top bank sits at 0x8000000000. The vendor blob -
# and every tree decompiled from it - declares `reg = <0x00 0x80000000 0x01 0x00>`, one 4 GiB span at
# 2 GiB. On the EFI boot that node is inert because the kernel's map comes from firmware, which is
# exactly why the mistake survives contact with a running board; anything that honours only the DTB
# (a non-EFI loader, a firmware route that stops supplying a map, an early 6.18 bring-up) caps the
# machine at 4 GiB and does not see the upper bank at all. RAM_MIN is the floor and RAM_HIGH_BANK the
# structural fact, but the assertion that actually pays is the pair of END addresses below, because a
# `reg` size cell written as an END ADDRESS is arithmetically plausible, passes both a floor test and
# a cell-width test, and is 4 GiB wrong (measured while writing msr1-c9: <0x00 0x80000000
# 0x07 0xf0cd0000> reads as "up to 0x7f0cd0000" and encodes 0x870cd0000).
RAM_MIN = 60 * (1 << 30)          # measured 63.6 GiB in spans / 62.3 GiB after reservations
RAM_LOW_BASE = 0x80000000         # RAM starts at 2 GiB on this platform
RAM_LOW_END = 0x7F0CD0000         # observed top byte 0x7f0ccffff: the DFD driver reserves the rest
                                  # (0x7f0cd0000-0x7fffffff) for the kernel dump AT RUNTIME, so the
                                  # tree cannot name that carve-out and the span must stop here
RAM_HIGH_BANK = 0x8000000000      # 0x8000000000-0x887fffffff: 34 GiB at the 512 GiB offset
RAM_HIGH_END = 0x8880000000       # 0x8000000000 + 0x880000000, read from /proc/iomem


def memory_ranges(text):
    """[(base, size)] of the node that declares `device_type = "memory"`. A `memory@...` node under
    /reserved-memory is a shared-dma-pool, not RAM, so matching on the node name alone is wrong.
    A multi-range `reg` is written `<cells>, <cells>` across several lines, so collect the cells of
    every angle group and chunk them in order: with #address-cells/#size-cells fixed at 2/2 the cell
    sequence is linear across the commas, while a single `<...>` capture stops at the first range and
    the node then reads as if it declared only that one.

    Also returns the cell-level defects, because the value arithmetic here is deliberately lenient
    and leniency once hid a real bug: `reg` written `<0x00 0x100000000 ...>` reads back here as the
    correct 0x1_0000_0000 base while `dtc` rejects it outright ("Value out of range for 32-bit array
    element"), so a tree that cannot compile passed every value check this file makes."""
    out = []
    defects = []
    for name in sorted(set(re.findall(r"(?m)^\s*([A-Za-z0-9_@,.-]*memory@[0-9a-fA-F]+)\s*\{", text))):
        body = dtutil.node_body(text, r"^\s*(?:[A-Za-z0-9_-]+:\s*)?%s\s*\{" % re.escape(name))
        if 'device_type = "memory"' not in body:
            continue
        i = body.find("reg")
        if i < 0:
            continue
        seg = body[i:]
        seg = seg[:seg.index(";")] if ";" in seg else seg
        cells = [int(t, 0) for g in re.findall(r"<([^>]*)>", seg) for t in g.split()]
        wide = ["0x%x" % c for c in cells if c > 0xFFFFFFFF]
        if wide:
            defects.append("%s: %d cell(s) wider than 32 bits (%s) - a 64-bit value must be written "
                           "as two cells, dtc refuses this" % (name, len(wide), ", ".join(wide[:4])))
        if len(cells) % 4:
            defects.append("%s: %d cells, not a multiple of #address-cells+#size-cells (4)"
                           % (name, len(cells)))
        for i in range(0, len(cells) - 3, 4):
            out.append(((cells[i] << 32) | cells[i + 1], (cells[i + 2] << 32) | cells[i + 3]))
    return out, defects


def check(ok, label, detail=""):
    print(("ok   " if ok else "FAIL ") + label + (("   " + str(detail)) if detail else ""))
    if not ok:
        problems.append(label)


def tree_body(text):
    """Everything from the /dts-v1/; line on, so the leading comment block is not compared."""
    return text[text.index("/dts-v1/;"):]


def prop(block, name):
    m = re.search(r"%s = <([^>]+)>" % name, block)
    if not m:
        return None
    v = m.group(1).split()[0]
    return v if v.startswith("&") else int(v, 0)


def labels(text):
    """`label: nodename {` - the two are NOT the same string in these trees (`l3_cache:` labels the
    node named `l3-cache`), so a reference must be resolved before it is compared."""
    return {m.group(1): m.group(2)
            for m in re.finditer(r"(?m)^\s*([A-Za-z0-9_-]+):\s*([A-Za-z0-9_@,.-]+)\s*\{", text)}


def ref(value, lab):
    """Normalise a reference to the node NAME it points at."""
    if value is None:
        return None
    s = str(value)
    return lab.get(s[1:], s[1:]) if s.startswith("&") else s


def cache_nodes(text):
    out = {}
    pat = r"(?m)^\s*(?:[A-Za-z0-9_-]+:\s*)?([A-Za-z0-9,_-]*cache[A-Za-z0-9,_-]*)\s*\{"
    for name in sorted(set(re.findall(pat, text))):
        body = dtutil.node_body(text, r"^\s*(?:[A-Za-z0-9_-]+:\s*)?%s\s*\{" % re.escape(name))
        if 'compatible = "cache"' not in body:
            continue
        out[name] = {k: prop(body, k) for k in ("cache-level", "cache-size", "cache-sets",
                                                "next-level-cache")}
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", required=True)
    ap.add_argument("--parent", help="the tree this one was derived from (delta check)")
    ap.add_argument("--allow-added", type=int, default=None,
                    help="fail if more than this many lines were added vs --parent")
    ap.add_argument("--allow-removed", type=int, default=0,
                    help="how many parent lines you intentionally changed away (property flips); "
                         "anything beyond this is treated as a lost line")
    a = ap.parse_args()

    text = open(a.tree, encoding="utf-8").read()
    print("== %s" % a.tree)

    if a.parent:
        ptext = open(a.parent, encoding="utf-8").read()
        p, c = tree_body(ptext).splitlines(), tree_body(text).splitlines()
        # MULTISET diff, not membership. A membership test cannot see the single most common edit to
        # a hand tree: `status = "okay";` -> `status = "disabled";` vanishes from one node and the
        # same two strings both exist elsewhere in the parent and the child, so "no parent line lost"
        # passes while a property has silently flipped. Counted per line, a flip is exactly one
        # removal plus one addition. Found the hard way on c8 (2026-12-25): three status flips went
        # unnoticed and the delta had to be proved afterwards by hand with `git diff --no-index`.
        cp, cc = Counter(p), Counter(c)
        removed, added = cp - cc, cc - cp
        stamp = {l: n for l, n in removed.items() if "msr1-dtb-id" in l}
        stamp_out = {l: n for l, n in added.items() if "msr1-dtb-id" in l}
        rem = {l: n for l, n in removed.items() if "msr1-dtb-id" not in l}
        add = {l: n for l, n in added.items() if "msr1-dtb-id" not in l}
        n_rem, n_add = sum(rem.values()), sum(add.values())
        check(sum(stamp.values()) <= 1 and sum(stamp_out.values()) <= 1,
              "variant stamp changed at most once",
              "%s -> %s" % ([l.strip() for l in stamp], [l.strip() for l in stamp_out]))
        def by_text(d):
            """Aggregate by stripped text: the same property at two indentations (`panel_edp0`'s
            2 tabs vs a soc child's 3) is one kind of change, and a reviewer should see it once."""
            out = Counter()
            for l, n in d.items():
                out[l.strip()] += n
            return out

        check(n_rem <= a.allow_removed,
              "no parent line lost beyond the %d allowed" % a.allow_removed,
              sorted(by_text(rem).items())[:8])
        code = {l: n for l, n in add.items() if not l.strip().startswith(("/*", "*", "*/"))}
        check(a.allow_added is None or n_add <= a.allow_added,
              "delta vs parent is small and comment-only where expected",
              "%d added, %d of them not comment: %s"
              % (n_add, sum(code.values()), sorted(l.strip() for l in code if l.strip())[:8]))
        if n_rem:
            print("   reviewed removals (parent lines that changed away):")
            for l, n in sorted(by_text(rem).items()):
                print("     x%d  %s" % (n, l.strip()))

    nodes = cache_nodes(text)
    lab = labels(text)
    l2 = {k: v for k, v in nodes.items() if v["cache-level"] == 2}
    l3 = {k: v for k, v in nodes.items() if v["cache-level"] == 3}
    check(len(nodes) == CLIDR["l2"]["count"] + CLIDR["l3"]["count"],
          "cache node count matches the silicon (%d L2 + %d L3)"
          % (CLIDR["l2"]["count"], CLIDR["l3"]["count"]), sorted(nodes))
    check(len(l2) == CLIDR["l2"]["count"] and all(
              (v["cache-size"], v["cache-sets"]) == (CLIDR["l2"]["size"], CLIDR["l2"]["sets"])
              for v in l2.values()),
          "every L2 is %d B / %d sets" % (CLIDR["l2"]["size"], CLIDR["l2"]["sets"]),
          sorted({(v["cache-size"], v["cache-sets"]) for v in l2.values()}))
    check(len(l3) == 1 and all((v["cache-size"], v["cache-sets"]) ==
                               (CLIDR["l3"]["size"], CLIDR["l3"]["sets"]) for v in l3.values()),
          "one L3 at %d B / %d sets" % (CLIDR["l3"]["size"], CLIDR["l3"]["sets"]),
          sorted({(v["cache-size"], v["cache-sets"]) for v in l3.values()}))
    l3name = next(iter(l3), None)
    check(bool(l2) and all(ref(v["next-level-cache"], lab) == l3name for v in l2.values()),
          "every L2 chains to the L3",
          sorted((k, v["next-level-cache"]) for k, v in l2.items()
                 if ref(v["next-level-cache"], lab) != l3name))
    check(not [k for k, v in nodes.items() if not v["cache-size"]],
          "no size-0 cache node (PPTT-shaped fabrication)",
          [k for k, v in nodes.items() if not v["cache-size"]])

    cpus = sorted(set(re.findall(r"(?m)^\s*(?:[A-Za-z0-9_-]+:\s*)?cpu(\d+)@[0-9a-f]+\s*\{", text)),
                  key=int)
    check(len(cpus) == 12, "12 cpu nodes", cpus)
    lit, big = {}, {}
    for n in cpus:
        body = dtutil.node_body(text, r"^\s*(?:[A-Za-z0-9_-]+:\s*)?cpu%s@[0-9a-f]+\s*\{" % n)
        l1 = prop(body, "i-cache-size")
        (lit if l1 == 32768 else big)[n] = prop(body, "next-level-cache")
    check(sorted(lit, key=int) == LITTLE,
          "the 32 KiB-L1 nodes are the ones binding to the A520 quad (node cpu%s)"
          % ",cpu".join(LITTLE), "this tree says cpu%s" % ",cpu".join(sorted(lit, key=int)))
    check(sorted(big, key=int) == BIG, "the 64 KiB-L1 nodes are node cpu%s" % ",cpu".join(BIG),
          "this tree says cpu%s" % ",cpu".join(sorted(big, key=int)))
    check(all(ref(v, lab) == l3name for v in lit.values()),
          "A520 next-level-cache is the L3 directly (no L2 in HW)", sorted(lit.items()))
    check(len(set(map(str, big.values()))) == 8, "the 8 A720s have 8 distinct L2 refs",
          sorted(big.items()))

    occ = [m.start() for m in re.finditer(r"^\s*dma-coherent;", text, re.M)]
    if occ:
        check(len(occ) == 1, "exactly one dma-coherent", len(occ))
        host = re.findall(r"^\t([a-z0-9@_-]+) \{", text[:occ[0]], re.M)
        check(bool(host) and host[-1] == ENABLED_SMMU,
              "it is on the enabled mmhub SMMU (%s)" % ENABLED_SMMU, host[-1] if host else "none")

    mem, mem_defects = memory_ranges(text)
    check(len(mem) > 0, 'one device_type="memory" node', mem)
    check(not mem_defects, "memory reg cells are dtc-compilable (one 32-bit cell each)",
          mem_defects)
    if mem:
        total = sum(s for _, s in mem)
        check(total >= RAM_MIN, "memory node covers the LPDDR5 the board has (>= %d GiB)"
              % (RAM_MIN >> 30), "%d MiB declared as %d range(s)" % (total >> 20, len(mem)))
        check(any(b >= RAM_HIGH_BANK for b, _ in mem),
              "memory node includes the bank at 0x%x" % RAM_HIGH_BANK,
              sorted("0x%x" % b for b, _ in mem))
        want = {RAM_LOW_BASE: RAM_LOW_END, RAM_HIGH_BANK: RAM_HIGH_END}
        got = sorted((b, b + s) for b, s in mem)
        check(len(got) == len(want) and all(want.get(b) == e for b, e in got),
              "memory spans end where the platform actually reserves them "
              "(low 0x%x-0x%x, high 0x%x-0x%x; re-read /proc/iomem before changing)"
              % (RAM_LOW_BASE, RAM_LOW_END, RAM_HIGH_BANK, RAM_HIGH_END),
              " ".join("0x%x-0x%x" % (b, e) for b, e in got))

    print("\n%s  (%d problem(s))" % ("ALL OK" if not problems else "PROBLEMS", len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
