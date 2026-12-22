#!/usr/bin/env python3
"""Semantic diff of two decompiled device trees.

Ignores comments, formatting, phandle bookkeeping and node ordering, so the only
things reported are real structural/property differences. Used to prove what a
dtb/ change does to the tree the kernel actually sees, and to confirm after a
boot that the running /sys/firmware/fdt matches what we installed.

usage: msr1-dt-diff.py A.dts B.dts [--ignore-phandles]
"""

import re
import sys

NODE_RE = re.compile(r"^(/?[A-Za-z0-9_.@,-]+)(\s*\{)?\s*$")
PROP_RE = re.compile(r"^([A-Za-z0-9_,#-]+)\s*=\s*(.*);$")
DROP_PROPS = {"phandle"}          # allocated by dtc, not a design decision


def load(path):
    """-> dict of node-path-tuple -> {prop: canonical value}, plus set of paths."""
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    out, stack, i, n = {}, [], 0, len(lines)
    while i < n:
        s = lines[i].strip()
        if (not s or s.startswith("/*") or s.startswith("//") or s.startswith("*")
                or s.startswith("/dts-v1") or s.startswith("/memreserve/")):
            i += 1
            continue
        m = NODE_RE.match(s)
        if m and s.endswith("{"):
            stack.append(m.group(1))
            out.setdefault(tuple(stack), {})
            i += 1
            continue
        if s in ("};", "}", "}"):
            if stack:
                stack.pop()
            i += 1
            continue
        pm = PROP_RE.match(s)
        if pm and stack:
            end = i
            while not lines[end].rstrip().endswith(";") and end + 1 < n:
                end += 1
            val = " ".join(x.strip() for x in lines[i:end + 1])
            val = val.split("=", 1)[1].strip().rstrip(";")
            val = re.sub(r"\s+", " ", val)
            if pm.group(1) not in DROP_PROPS:
                out[tuple(stack)][pm.group(1)] = val
            i = end + 1
            continue
        i += 1
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 2:
        print(__doc__)
        return 2
    a, b = load(args[0]), load(args[1])
    diffs = 0
    for path in sorted(set(a) | set(b), key=lambda p: "/".join(p).lower()):
        name = "/" + "/".join(path)
        pa, pb = a.get(path), b.get(path)
        if pa is None:
            print("+ node %s  (%d props)" % (name, len(pb)))
            diffs += 1
            continue
        if pb is None:
            print("- node %s" % name)
            diffs += 1
            continue
        for prop in sorted(set(pa) | set(pb)):
            va, vb = pa.get(prop), pb.get(prop)
            if va == vb:
                continue
            if va is None:
                print("  %s: + %s = %s" % (name, prop, vb))
            elif vb is None:
                print("  %s: - %s (was %s)" % (name, prop, va))
            else:
                print("  %s: ~ %s\n      A: %s\n      B: %s" % (name, prop, va, vb))
            diffs += 1
    print("semantic differences: %d" % diffs)
    return 0


if __name__ == "__main__":
    sys.exit(main())
