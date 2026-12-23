#!/usr/bin/env python3
"""Semantic delta between two flattened device trees.

Why this exists: comparing `dtc -O dts` output line-by-line is worthless for a tree that was
re-derived from a live /sys/firmware/devicetree/base capture, because dtc renumbers every phandle.
The line diff shows dozens of changes that mean nothing, and buries the ones that do. This tool
resolves phandle-valued cells to their node paths first, so renumbering cancels out and only real
semantic differences are reported.

Exit status: 0 = no unexpected differences, 1 = differences outside the allowlist, 2 = usage/parse.

Usage:
  dtb-delta.py --a SKY1-EVB-PROBE.DTB --b build/identity.dtb [--allow allowlist.txt]
"""
import argparse
import re
import subprocess
import sys

# Properties whose value cells are phandles (first cell at least). Compared by resolved path.
PHANDLE_PROPS = (
    "clocks", "clocks-extended", "power-domains", "interrupts-extended", "cpu-idle-states",
    "next-level-cache", "operating-points-v2", "iommus", "gpio-parent", "phy-handle",
    "leds", "pinctrl-0", "pinctrl-1", "panel", "backlight", "vcc-supply", "assigned-clocks",
)
IGNORE_PROPS = {"phandle", "linux,phandle", "name"}


def run(cmd):
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit("FAIL: %s -> %s" % (" ".join(cmd), p.stderr.strip()[:200]))
    return p.stdout


def to_dts(dtb, dtc):
    return run([dtc, "-I", "dtb", "-O", "dts", dtb])


def _statements(text):
    """Split `a = <1>; b = "x"; y;` into statements, respecting <> and quotes.

    Needed because a hand-written tree may put a leaf node on one line (`foo { bar = <1>; };`).
    Splitting on ';' alone would break a string containing a semicolon.
    """
    out, cur, depth, quote = [], "", 0, None
    for ch in text:
        if quote:
            cur += ch
            if ch == quote:
                quote = None
            continue
        if ch in '"':
            quote = ch
        elif ch == "<":
            depth += 1
        elif ch == ">":
            depth = max(0, depth - 1)
        if ch == ";" and depth == 0:
            if cur.strip():
                out.append(cur.strip())
            cur = ""
            continue
        cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def parse(text):
    """Return {path: {prop: raw_value_string}} and {phandle_int: path} from a dtc dts dump."""
    props, ph2path, stack = {}, {}, []
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.startswith("//") or line.startswith("/dts-v1") or \
           line.startswith("/memreserve/"):
            continue
        if line == "};" or line.startswith("};"):
            if stack:
                stack.pop()
            continue
        # A hand-written tree may label a node line (`pd1: rts5453@31 {`). dtc output never does,
        # but this parser is pointed at the master as well, and a skipped node-open corrupts every
        # path recorded beneath it.
        head, brace, tail = line.partition("{")
        if brace and "=" not in head:
            lbl = re.match(r"^[A-Za-z0-9_-]+:\s*(.*)$", head)
            if lbl:
                line = lbl.group(1) + "{" + tail
        m = re.match(r"^([A-Za-z0-9_.@,+,-]*)\s*\{(.*)$", line)
        if m:
            name, rest = m.group(1), m.group(2).strip()
            one_line = rest.endswith("};")      # `foo { bar = <1>; };` - push AND pop
            if one_line:
                rest = rest[:-2].strip()
            rest = rest.rstrip(";").strip()
            stack.append(name)
            path = "/" + "/".join([p for p in stack if p])
            props.setdefault(path, {})
            for stmt in _statements(rest):
                mm = re.match(r'^([#A-Za-z0-9_,.-]+)\s*=\s*(.+)$', stmt)
                if mm:
                    props[path][mm.group(1)] = mm.group(2)
                    if mm.group(1) == "phandle":
                        c = cell_list(mm.group(2))
                        if c and len(c) == 1:
                            ph2path[c[0]] = path
                else:
                    # dtc prints a zero-length property as a bare `name;` (e.g. `usb-role-switch;`).
                    # Requiring `=` silently discarded these, so a present-but-empty property looked
                    # absent and a real boolean difference could never appear in the diff at all.
                    bm = re.match(r'^([#A-Za-z0-9_,.-]+)$', stmt)
                    if bm:
                        props[path][bm.group(1)] = "<no value>"
            if one_line:
                stack.pop()
            continue
        m = re.match(r'^([#A-Za-z0-9_,.-]+)\s*=\s*(.+?);$', line)
        if m:
            key, val = m.group(1), m.group(2)
            path = "/" + "/".join([p for p in stack if p])
            props.setdefault(path, {})[key] = val
            # dtc emits a node's phandle as an ordinary property line, so this branch - not the
            # dedicated one below, which can never be reached for it - is where the map gets built.
            # Without it every phandle-valued comparison falls back to raw numbers and the diff is
            # meaningless noise from renumbering.
            if key == "phandle":
                cells = cell_list(val)
                if cells and len(cells) == 1:
                    ph2path[cells[0]] = path
            continue
        bm = re.match(r'^([#A-Za-z0-9_,.-]+);$', line)
        if bm:
            path = "/" + "/".join([p for p in stack if p])
            props.setdefault(path, {})[bm.group(1)] = "<no value>"
            continue
    return props, ph2path


def cell_list(val):
    """Numeric cells from `<0x1 0x2>` or `<0x1 0x2 0x3 0x4>` / strings / bare refs."""
    m = re.search(r"<(.*)>", val, re.S)
    if not m:
        return None
    out = []
    for tok in m.group(1).replace("\n", " ").split():
        try:
            out.append(int(tok, 16))
        except ValueError:
            return None
    return out


# Properties that are (phandle, #X-cells specifiers...) groups. Resolving every cell of these as a
# phandle is wrong and dangerously convincing: `clocks = <&scmi_dvfs 2>` would print as
# "/protocol@13 /cpus/cpu0@0" because domain id 2 collides with cpu0@0's phandle number.
SPECCED_PROPS = {
    "clocks": "#clock-cells", "clocks-extended": "#clock-cells",
    "assigned-clocks": "#clock-cells", "power-domains": "#power-domain-cells",
    "iommus": "#iommu-cells", "interrupts-extended": "#interrupt-cells",
    "gpios": "#gpio-cells", "io-channels": "#io-channel-cells",
    "cooling-device": "#cooling-cells", "power-supply": "#power-supply-cells",
}


def resolve(node, prop, val, props, ph2path):
    """Render a property value so phandle renumbering cannot masquerade as a difference.

    Phandle-valued cells become node paths; specifier cells stay numbers, counted from the target
    node's #clock-cells / #power-domain-cells / #iommu-cells.
    """
    cells = cell_list(val)
    if cells is None or not cells:
        return val
    spec_key = SPECCED_PROPS.get(prop)
    out, i = [], 0
    while i < len(cells):
        target = ph2path.get(cells[i])
        if spec_key and target:
            k = 0
            raw = props.get(target, {}).get(spec_key)
            kc = cell_list(raw) if raw else None
            if kc and len(kc) == 1:
                k = kc[0]
            label = target + (" [" + " ".join("0x%x" % c for c in cells[i + 1:i + 1 + k]) + "]" if k else "")
            out.append(label)
            i += 1 + k
        elif prop in PHANDLE_PROPS:
            out.append(target or "PHANDLE-0x%x" % cells[i])
            i += 1
        else:
            out.append("0x%x" % cells[i])
            i += 1
    return " ".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--a", required=True, help="reference blob (the one known to boot)")
    ap.add_argument("--b", required=True, help="candidate blob")
    ap.add_argument("--dtc", default="dtc")
    ap.add_argument("--allow", help="file of path-substrings considered intended changes")
    ap.add_argument("--list-props", action="store_true")
    ap.add_argument("--emit-allow", action="store_true",
                    help="print `path property` for every difference and exit (bootstrap an allowlist)")
    a = ap.parse_args()

    pa, ha = parse(to_dts(a.a, a.dtc))
    pb, hb = parse(to_dts(a.b, a.dtc))
    allow = []
    if a.allow:
        try:
            allow = [l.strip() for l in open(a.allow) if l.strip() and not l.startswith("#")]
        except IOError:
            print("NOTE: no allowlist at %s - reporting every difference." % a.allow)

    only_a = sorted(set(pa) - set(pb))
    only_b = sorted(set(pb) - set(pa))
    diffs = []
    for path in sorted(set(pa) & set(pb)):
        keys = set(pa[path]) | set(pb[path])
        for k in sorted(keys):
            if k in IGNORE_PROPS:
                continue
            va, vb = pa[path].get(k), pb[path].get(k)
            if va == vb:
                continue
            ra = resolve(path, k, va if va is not None else "(absent)", pa, ha)
            rb = resolve(path, k, vb if vb is not None else "(absent)", pb, hb)
            if ra == rb:
                continue          # phandle renumbering only
            diffs.append((path, k, ra, rb))

    if a.emit_allow:
        for path, k, ra, rb in diffs:
            print("%s %s" % (path, k))
        return

    # An allowlist line is `path-substring` or `path-substring property`. The two-field form exists
    # because path-only matching is too blunt for this tree: excusing `/cpus/cpu` would also excuse a
    # regression of the very SCMI domain mapping that the intended changes are about, which is the
    # opposite of a gate.
    def allowed(path, key):
        for line in allow:
            f = line.split()
            if not f or f[0] not in path:
                continue
            if len(f) == 1 or f[1] == key:
                return True
        return False

    unexpected = [d for d in diffs if not allowed(d[0], d[1])]
    print("A=%s  nodes=%d" % (a.a, len(pa)))
    print("B=%s  nodes=%d" % (a.b, len(pb)))
    print("nodes only in A: %d   only in B: %d" % (len(only_a), len(only_b)))
    for p in only_a[:15]:
        print("  A-only  %s" % p)
    for p in only_b[:15]:
        print("  B-only  %s" % p)
    print("\nSEMANTIC PROPERTY DIFFERENCES: %d total, %d outside allowlist"
          % (len(diffs), len(unexpected)))
    shown = diffs if a.list_props else unexpected
    for path, k, ra, rb in shown[:80]:
        print("  %-52s %-22s A=%s" % (path[:52], k, str(ra)[:60]))
        print("  %-52s %-22s B=%s" % ("", "", str(rb)[:60]))
    if unexpected:
        print("\nRESULT: FAIL - %d unexplained differences. These are the candidates for what "
              "breaks boot." % len(unexpected))
        return 1
    print("\nRESULT: OK - every semantic difference is covered by the allowlist.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
