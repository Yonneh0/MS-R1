#!/usr/bin/env python3
"""Grep binary blobs for plain-text evidence (DTB string tables, firmware images).

A flattened device tree keeps every node name and property name as plain ASCII in
its string block, so answering "does any vendor blob mention usb4 / thunderbolt"
needs no dtc - just a byte scan. Same trick works for firmware images.

  binstrings.py <pattern> [<pattern>...] <file|dir> [...]
  binstrings.py --counts ...        one line per file per pattern
  --max-hits N   per file per pattern (default 3)
"""

import os
import re
import sys

DEFAULT_PATTERNS = ["usb4", "thunderbolt", "tbt", "tb4", "router", "drom"]


def scan(path, patterns, max_hits):
    try:
        data = open(path, "rb").read()
    except OSError as exc:
        print("ERR   %s: %s" % (path, exc))
        return
    hits = {}
    for pat in patterns:
        expr = re.escape(pat.lower()).replace("\\*", ".*").encode("ascii")
        rx = re.compile(expr, re.IGNORECASE)
        matches = list(rx.finditer(data))
        found = []
        for m in matches[:max_hits]:
            ctx = data[max(0, m.start() - 48):m.end() + 48]
            ctx = bytes(c if 32 <= c < 127 else 32 for c in ctx)
            found.append("%d: %s" % (m.start(), ctx.decode("ascii", "replace").strip()))
        if matches:
            hits[pat] = (len(matches), found)
    return hits


def main():
    args = sys.argv[1:]
    counts = "--counts" in args
    args = [a for a in args if a != "--counts"]
    max_hits = 3
    if "--max-hits" in args:
        i = args.index("--max-hits")
        max_hits = int(args[i + 1])
        del args[i:i + 2]
    if not args:
        print(__doc__)
        return 2
    pats, paths = [], []
    for a in args:
        (paths if os.path.exists(a) else pats).append(a)
    if not pats:
        pats = DEFAULT_PATTERNS
    files = []
    for p in paths:
        if os.path.isdir(p):
            for root, _, names in os.walk(p):
                files += [os.path.join(root, n) for n in names]
        else:
            files.append(p)
    total = 0
    for f in files:
        hits = scan(f, pats, max_hits)
        if not hits:
            continue
        for pat, (n, found) in sorted(hits.items()):
            if counts:
                print("%-6s %-70s %d" % (pat, f, n))
            else:
                print("== %s  [%s x%d]" % (f, pat, n))
                for h in found:
                    print("   %s" % h)
            total += n
    print("total matches: %d over %d files" % (total, len(files)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
