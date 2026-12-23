#!/usr/bin/env python3
"""Derive a buildable variant device tree from the master tree.

Master  : dtb/sky1-msr1.dts  (single hand-authored tree; see tools/msr1-dt-patch.py
          for how it was generated from the factory blob, with a cited source per fix)
Variants: full        master as-is
          identity    only the cpu/domain/capacity/idle/cooling-map corrections:
                      operating points AND cache topology removed. This is the bisect
                      unit that attributes a failed boot to one class of change.
          cache       identity corrections + cache topology, no operating points
          opp-capped  cache + operating points limited to <= --cap MHz

Every tree gets a stamp property in the root node:

    msr1-dtb-id = "msr1-<variant>-<md5(master)[0:8]>"

It is readable at /proc/device-tree/msr1-dtb-id by the running kernel, so "which blob
did we actually boot" is a read-back and never an inference from the tool that installed it.

Writes <out>, <out>.id and <out>.report. Exit non-zero on any invariant failure.
"""

import argparse
import hashlib
import os
import re
import sys

import dtutil  # sibling in this directory: brace-depth node extraction. Run as `python3 dtb/derive.py`.

VARIANTS = ("full", "identity", "cache", "opp-capped")


def drop_blocks(text, opener):
    """Remove balanced blocks whose first line matches `opener`."""
    out, i, lines = [], 0, text.splitlines(keepends=True)
    while i < len(lines):
        if re.match(opener, lines[i]):
            depth = 0
            while i < len(lines):
                depth += lines[i].count("{") - lines[i].count("}")
                i += 1
                if depth <= 0:
                    break
            continue
        out.append(lines[i])
        i += 1
    return "".join(out)


CHOSEN_DANGER = ("linux,uefi-", "kaslr-seed", "bootargs")


def strip_uefi_handoff(text):
    """Remove a previous boot's UEFI handoff, which must never be baked into a derived tree.

    The master was captured from a running /sys/firmware/devicetree/base, so `chosen` froze the
    handoff of the boot that produced that dump: `linux,uefi-mmap-start` is the physical address of
    *that boot's* UEFI memory map, `linux,uefi-system-table` likewise, and `bootargs`/`kaslr-seed`
    pin an old command line. The vendor production blob carries only `stdout-path` - firmware
    injects fresh handoff per boot. Hand these to a new boot and the kernel reads a memory map that
    no longer exists. Measured 2026-12-23: a one-shot boot of `full` came up, sat about 30 s and
    panicked; the following boot found /sys/fs/pstore empty.

    Variants only ever remove properties, so the post-check here covers every emitted tree.
    """
    m = re.search(r"(?m)^[ \t]*chosen \{.*?^[ \t]*\};\n", text, re.S)
    gone = []
    if m:
        kept = []
        for line in m.group(0).split("\n"):
            s = line.strip()
            if "=" in s and any(s.startswith(k) for k in CHOSEN_DANGER):
                gone.append(s.split("=")[0].strip())
            else:
                kept.append(line)
        text = text[:m.start()] + "\n".join(kept) + text[m.end():]
    left = sorted({k for k in CHOSEN_DANGER if re.search(r"(?m)^\s*%s" % re.escape(k), text)})
    if left:
        sys.exit("FAIL: derived tree still freezes boot handoff: %s" % left)
    # dtc capture artifacts: useless and misleading in a shipped blob.
    dropped = [a for a in ("__symbols__", "__local_fixups__", "__fixups__")
               if re.search(r"(?m)^\s*%s \{" % a, text)]
    for a in dropped:
        text = drop_blocks(text, r"^\s*%s \{" % a)
    return text, gone + ["%s node" % a for a in dropped]


def strip_opp(text):
    text = re.sub(r"(?m)^\s*operating-points-v2 = <&opp_[a-z0-9]+>;\n", "", text)
    text = drop_blocks(text, r"^\s*opp_[a-z0-9]+: opp-[a-z0-9]+ \{")
    # Syntax only: the master file's prose mentions these words, so match assignment form.
    left = [p for p in (r"(?m)^\s*operating-points-v2\s*=", r"(?m)^\s*opp_[a-z0-9]+: opp-",
                        r"(?m)^\s*opp-\d+ \{") if re.search(p, text)]
    if left:
        sys.exit("FAIL: %s variant still contains operating-point syntax: %s" % (VARIANT, left))
    return text


def strip_cache(text):
    text = re.sub(r"(?m)^\s*[id]-cache-(size|line-size|sets) = <\d+>;\n", "", text)
    text = re.sub(r"(?m)^\s*next-level-cache = <&l2_cache_\d+>;\n", "", text)
    text = drop_blocks(text, r"^\s*l[23]_cache(?:_\d+)?: l[23]-cache")
    left = [p for p in (r"(?m)^\s*[id]-cache-size\s*=", r"(?m)^\s*l[23]_cache",
                        r"(?m)^\s*next-level-cache\s*=") if re.search(p, text)]
    if left:
        sys.exit("FAIL: %s variant still contains cache topology: %s" % (VARIANT, left))
    return text


def main():
    global VARIANT
    ap = argparse.ArgumentParser()
    ap.add_argument("--master", required=True)
    ap.add_argument("--variant", required=True, choices=VARIANTS)
    # 0 = no cap. There is deliberately NO default ceiling: see the opp-capped branch below.
    ap.add_argument("--cap", type=int, default=0)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    VARIANT = a.variant

    master = open(a.master, encoding="utf-8", errors="surrogateescape").read()
    if not master.strip():
        sys.exit("FAIL: master tree is empty")
    digest = hashlib.md5(master.encode("utf-8", "surrogateescape")).hexdigest()[:8]
    dtb_id = "msr1-%s-%s" % (a.variant, digest)

    text = master
    # Applied to every variant, before any variant logic: freezing a boot's UEFI handoff into a
    # shipped blob is not a variant choice, it is a capture artifact that breaks the next boot.
    text, handoff = strip_uefi_handoff(text)
    notes = []
    if handoff:
        notes.append("chosen: dropped capture artifacts (%s)" % ", ".join(handoff))
    if a.variant == "identity":
        text = strip_cache(strip_opp(text))
        notes.append("operating points removed, cache topology removed")
    elif a.variant == "cache":
        text = strip_opp(text)
        notes.append("operating points removed")
    elif a.variant == "opp-capped":
        # No default cap, and that is the whole point. Nothing sourced supports a uniform CPU
        # ceiling on this SoC: the per-domain hardware tops are lit 1800 / gm1 2200 / gm0 2300 /
        # gb0 2500 / gb1 2600, and the only vendor "reduced" figure is a 1800 MHz *sustained*
        # operating point (sustained_idx=3), not a limit. The 1900 that used to be the default here
        # was invented; because `identity` and `cache` strip OPP tables entirely, this branch was
        # the one place where that number could silently redefine what frequencies the kernel may
        # ever request. Build `full` for the measured ladders; pass --cap explicitly only for a
        # deliberate, temporary reduction you can name.
        if a.cap <= 0:
            sys.exit("FAIL: --variant opp-capped needs an explicit --cap MHz. There is no sane "
                     "default: per-domain tops are 1800/2200/2300/2500/2600 and 1900 is unsourced. "
                     "Use --variant full for the measured ladders.")
        text = cap_opp_to(text, a.cap)
        notes.append("operating points above %d MHz removed" % a.cap)

    # Stamp the root node. This master opens it as "/ {" - slash, SPACE, brace, at column 0 - so
    # the pattern must allow whitespace between the slash and the brace. A pattern without it
    # matches nothing in this file and every variant dies right here.
    lines = text.splitlines(keepends=True)
    for i, line in enumerate(lines):
        if re.match(r"^\s*/?\s*\{\s*$", line):
            lines.insert(i + 1, '\tmsr1-dtb-id = "%s";\n' % dtb_id)
            break
    else:
        sys.exit("FAIL: no root node opening brace found to stamp %s" % dtb_id)
    text = "".join(lines)

    # Invariants every variant must keep: these are the corrections the whole exercise is about,
    # read back per node by brace depth. Note the domain is cell 1 of `clocks` (cell 0 is the
    # phandle 0x0e), so a capture of the first cell compares a phandle against a domain number.
    want_dom = {0: 4, 1: 2, 2: 2, 3: 2, 4: 2, 5: 5, 6: 5, 7: 6, 8: 6, 9: 3, 10: 3, 11: 4}
    dom, caps = {}, {}
    for n in range(12):
        blk = dtutil.node_body(text, r"^\s*cpu%d@[0-9a-fA-F]+\s*\{" % n)
        c = re.search(r"clocks = <[^>]*>", blk)
        dom[n] = dtutil.scmi_domain(c.group(0)) if c else None
        m = re.search(r"capacity-dmips-mhz = <([^>]+)>", blk)
        caps[n] = int(m.group(1).split()[0], 0) if m else None
    bad_dom = {n: (dom[n], want_dom[n]) for n in want_dom if dom[n] != want_dom[n]}
    checks = {
        "12 cpu nodes readable": all(dom.get(n) is not None for n in want_dom),
        "scmi perf domains match the measured map": not bad_dom,
        "cpu0 capacity 1024 (A720)": caps.get(0) == 1024,
        "cpu1 capacity 403 (A520)": caps.get(1) == 403,
        "stamp present": ('msr1-dtb-id = "%s"' % dtb_id) in text,
    }
    bad = [k for k, ok in checks.items() if not ok]
    if bad:
        sys.exit("FAIL: master invariants broken by the %s transform: %s | domains %s"
                 % (a.variant, ", ".join(bad), bad_dom or dom))

    # The id and report hang off the artifact stem, NOT off the output filename: the Makefile and
    # tools/msr1-dt-deploy.py both read build/<variant>.id, so "<variant>.dts.id" is invisible.
    base = os.path.splitext(a.out)[0]
    os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
    open(a.out, "w", encoding="utf-8", errors="surrogateescape").write(text)
    open(base + ".id", "w").write(dtb_id + "\n")
    open(base + ".report", "w").write(
        "variant=%s cap=%s master_md5=%s id=%s bytes=%d %s\n"
        % (a.variant, a.cap, digest, dtb_id, len(text), "; ".join(notes) or "no transform"))
    print("DERIVED  %s  %s  (%s)" % (a.out, dtb_id, "; ".join(notes) or "master as-is"))


def cap_opp_to(text, cap):
    """Remove `opp-<kHz> { ... }` points above cap from every opp table. A table left with one
    point is worse than none: the policy could not idle, so refuse rather than emit it."""
    lines = text.splitlines(keepends=True)
    tables = []
    for label in re.findall(r"(?m)^\s*(opp_[a-z0-9]+): opp-", text):
        found = dtutil.find_block(text, r"^\s*%s:\s*opp-[\w-]+\s*\{" % label)
        if not found:
            sys.exit("FAIL: cannot locate opp table %s to cap it" % label)
        start, end, _, body = found
        bl, i, dropped = body.splitlines(keepends=True), 0, 0
        kept = []
        while i < len(bl):
            mm = re.match(r"^\s*opp-(\d+) \{", bl[i])
            # OPP node names are HERTZ (`opp-800000000`) and --cap is MEGAHERTZ. Comparing
            # them raw makes every point look above the cap, every table empties, and the variant
            # is un-derivable - which is how this first shipped.
            if mm and int(mm.group(1)) > cap * 1000000:
                depth = 0
                while i < len(bl):
                    depth += bl[i].count("{") - bl[i].count("}")
                    i += 1
                    if depth <= 0:
                        break
                dropped += 1
                continue
            kept.append(bl[i])
            i += 1
        left = len([l for l in kept if re.match(r"^\s*opp-\d+ \{", l)])
        if left < 2:
            sys.exit("FAIL: capping at %d MHz leaves %s with %d points; refusing" % (cap, label, left))
        sys.stderr.write("  capped %s: -%d points, %d left\n" % (label, dropped, left))
        # end-1 is the table's own closing line; body is everything strictly inside it.
        tables.append((start + 1, end - 1, "".join(kept)))
    # Splice right-to-left so the recorded offsets of earlier tables stay valid.
    for s, e, body in sorted(tables, reverse=True):
        lines[s:e] = [body]
    return "".join(lines)


if __name__ == "__main__":
    main()
