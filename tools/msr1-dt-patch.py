#!/usr/bin/env python3
"""Apply the MS-R1 board corrections to the factory device tree.

Input  : a pristine DTS decompiled from the DTB the firmware actually passes to
         the kernel  ( dtc -I dtb -O dts /sys/firmware/fdt )
Output : dtb/sky1-msr1.dts, which is what we compile and boot.

The factory blob is the CIX *Sky1-EVB* tree. MS-R1 (board code MGP1WSB in the
vendor UEFI tree: reference/q3-research/edk2-cix-sky1/edk2-project/Platform/CIX/
Sky1/MGP1WSB/) is a different board, so several nodes describe hardware that is
not present, or pins/lanes that are routed differently. Every entry in FIXES
names the source that proves the change. Nothing here is guessed.

The tool is idempotent and fails loudly if a fix does not match, so a future
firmware blob that moves things around is detected rather than silently ignored.

usage: msr1-dt-patch.py [-i IN.dts] [-o OUT.dts] [--list]
"""

import argparse
import fnmatch
import re
import sys

# --------------------------------------------------------------------------
# fix table
#   id       : short tag, appears as "MSR1-FIX(id)" in the output
#   path     : tuple of node-name patterns from the root; '*' wildcards a name
#   props    : { name: value } to set (value is the literal text after '=',
#              including the ';'). value None deletes the property.
#   add      : raw lines to insert into the node body if not already present
#   why      : one line of provenance, quoted from the vendor board source
# --------------------------------------------------------------------------
#
# Things that LOOK like they should change but must not. Recorded here because
# two of these were changed in batch 1 on an unverified reading of the vendor
# header, and one of them wedged the machine on boot. Verify before editing.
NOT_FIXES = [
    dict(
        node="soc@0/usb-phy@{9030000,90A0000,9110000,9180000}: default_conf = [03]",
        verdict="CORRECT AS SHIPPED - leave it.",
        proof="reference/q3-research/edk2-cix-sky1/.../MGP1WSB/LinuxAcpiConfig.h lines 30-47 "
              "set USBC0..USBC3_PD_EN=1 and USBC0..USBC3_DEF_PMODE=USBC_PHY_MODE_COMBO for "
              "the MS-R1 board variant (DefaultLinuxAcpiConfig.h agrees), and Dsdt-SUSB.asl "
              "emits 'default_conf = USBCx_DEF_PMODE' straight from it. "
              "USBC_PHY_MODE_USB=0x1, DP=0x2, COMBO=0x3. So [03] is the firmware's intent "
              "for every port, and the earlier claim that USBC2/USBC3 were PD_EN=0 with "
              "DP/USB modes was simply wrong - it was never checked against this header.",
        consequence="Batch 1 rewrote 9110000 to [02] and 9180000 to [01]. The [02] edit made "
                    "the box boot-loop (observed by the operator 2026-12-22): default_conf is "
                    "consumed by the PHY power-on path (udphy_usb3_phy_power_on / "
                    "udphy_dp_phy_power_on) even though udphy_set_default_mode() is a stub, so "
                    "re-muxing the lanes of the PHY that already drives the live display hangs "
                    "the DPTX path before the network comes up. Both edits are withdrawn.",
        real_fix="The DP-not-ready fault ('Wait too long for phy ready!') is not a lane-mode "
                 "problem at all: nothing ever writes dp_phy->attrs.mode = PHY_MODE_DP because "
                 "usbdp_set_dpphy_mode() is only called from the typec-mux callback and no "
                 "typec_mux is registered for these connectors. Fix it in code "
                 "(drivers/msr1-usbdp-dpconn), not in the tree.",
    ),
]

FIXES = [
    dict(
        id="pd01-shared-irq",
        path=("soc@0", "i2c@04080000", "rts5453@31"),
        props={"interrupt-parent": None, "interrupts": None},
        why="MGP1WSB ACPI I2cPD.asl: PD00 and PD01 both declare GpioInt(GPI4, pin 7) "
            "- one line for both sockets. drivers/usb/typec/rts5453.c requests it "
            "without IRQF_SHARED, so the second requester loses with "
            "'genirq: Flags mismatch' and is polled by the first (rts5453h_irq_rts_handle).",
    ),
    dict(
        id="no-edp-dptx",
        path=("soc@0", "dp@14140000"),
        props={"status": '"disabled";'},
        why="MS-R1 has no eDP panel; this DPTX exists only to drive panel_edp0 in the "
            "EVB blob and probed with 'no dp_phy' plus a disconnected eDP-1 connector.",
    ),
    dict(
        id="no-edp-panel",
        path=("panel_edp0",),
        props={"status": '"disabled";'},
        why="MGP1WSB (MS-R1) has no eDP panel. The EVB panel node produced "
            "'supply power not found', 'Specify missing bus_format', "
            "'Expected bpc in {6,8} but got: 0'.",
    ),
    dict(
        id="dp-ports-cells",
        path=("soc@0", "dp@*", "ports"),
        add=["#address-cells = <0x01>;", "#size-cells = <0x00>;"],
        why="The EVB blob omits these on the DPTX 'ports' node, so dtc parses every "
            "port@N reg with the SoC default (#address-cells=2, #size-cells=1) and "
            "reports 'property has invalid length'.",
    ),
]


# --------------------------------------------------------------------------
# minimal decompiled-DTS block reader
# --------------------------------------------------------------------------
NODE_RE = re.compile(r"^(/?[A-Za-z0-9_.@,-]+)(\s*\{)?\s*$")
PROP_RE = re.compile(r"^([A-Za-z0-9_,#-]+)\s*=\s*(.*);$")


class Node:
    __slots__ = ("name", "path", "body_start", "body_end", "props", "children")

    def __init__(self, name, path, body_start):
        self.name = name
        self.path = path
        self.body_start = body_start      # first line inside the braces
        self.body_end = None              # index of the closing '};'
        self.props = {}                   # prop name -> (start_line, end_line)
        self.children = []


def parse(lines):
    """Return (root_node_list, flat dict of path-tuple -> Node)."""
    stack = []
    roots, allnodes = [], {}
    depth = 0
    i, n = 0, len(lines)
    while i < n:
        s = lines[i].strip()
        if not s or s.startswith("/*") or s.startswith("//") or s.startswith("*"):
            i += 1
            continue
        m = NODE_RE.match(s)
        if m and s.endswith("{"):
            name = m.group(1)
            path = tuple(x.name.lstrip("/") for x in stack) + (name,)
            node = Node(name, path, i + 1)
            if stack:
                stack[-1].children.append(node)
            else:
                roots.append(node)
            stack.append(node)
            # dtc prints the '/' root as a bare '/', which NODE_RE does not match,
            # so every recorded path is already relative to the root.
            allnodes[path] = node
            depth += 1
            i += 1
            continue
        if s in ("};", "}", "}"):
            if stack:
                stack[-1].body_end = i
                stack.pop()
            depth = max(0, depth - 1)
            i += 1
            continue
        pm = PROP_RE.match(s)
        if pm and stack:
            end = i
            # dtc wraps long property values; keep consuming until the ';'
            while not lines[end].rstrip().endswith(";") and end + 1 < n:
                end += 1
            stack[-1].props.setdefault(pm.group(1), (i, end))
            i = end + 1
            continue
        i += 1
    return roots, allnodes


def match(path, pattern):
    if len(path) != len(pattern):
        return False
    for p, g in zip(path, pattern):
        # dtc prints unit addresses with inconsistent case (usb-phy@90A0000 vs
        # iommu@0b0e0000), so node names are compared case-insensitively, and a
        # pattern segment may glob (dp@*).
        if not fnmatch.fnmatch(p.lower(), g.lower()):
            return False
    return True


def find(allnodes, pattern):
    return [n for p, n in allnodes.items() if match(p, pattern)]


# --------------------------------------------------------------------------
# patching (all edits collected first, applied bottom-up)
# --------------------------------------------------------------------------
def indent_of(lines, idx):
    return re.match(r"[\t ]*", lines[idx]).group(0)


def apply_fix(lines, node, fix):
    """Return list of (line_idx, n_delete, [new_lines]) or None if already clean."""
    edits = []
    seen_comment = set()

    def comment(ind):
        text = "%s/* MSR1-FIX(%s): %s */" % (ind, fix["id"], fix["why"])
        if text in seen_comment:
            return []
        seen_comment.add(text)
        return [text]

    props = fix.get("props") or {}
    for name, value in props.items():
        if name not in node.props:
            if value is None:
                continue          # already absent -> that IS the fix, nothing to do
            raise KeyError("%s: property %s not in %s" % (fix["id"], name, node.path))
        a, b = node.props[name]
        ind = indent_of(lines, a)
        if value is None:
            edits.append((a, b - a + 1, comment(ind)))
        else:
            cur = " ".join(lines[a:b + 1]).split("=", 1)[1].strip().rstrip(";").strip()
            want = value.rstrip(";").strip()
            if cur == want:
                continue
            edits.append((a, b - a + 1, comment(ind) + ["%s%s = %s" % (ind, name, value)]))
    for raw in fix.get("add") or []:
        text = raw.strip().split("=", 1)[0].strip()
        if text and text in node.props:
            continue
        a = node.body_start
        ind = indent_of(lines, node.body_start + 1) if node.body_end and node.body_end > a else "\t"
        edits.append((a, 0, comment(ind) + ["%s%s" % (ind, raw)]))
    return edits


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-i", "--in", dest="inp", default="dtb/factory/sky1-evb.dts")
    ap.add_argument("-o", "--out", dest="out", default="dtb/sky1-msr1.dts")
    ap.add_argument("--list", action="store_true", help="list the fix table and exit")
    a = ap.parse_args()

    if a.list:
        for f in FIXES:
            tag = "  [BLOCKED]" if f.get("blocked") else ""
            print("%-16s %s%s\n%37s%s" % (f["id"], "/".join(f["path"]), tag, "", f["why"]))
            if f.get("blocked"):
                print("%37sBLOCKED: %s" % ("", f["blocked"]))
        print("\nverified-correct-as-shipped, do not edit:")
        for n in NOT_FIXES:
            print("  %s\n      %s\n      %s\n      %s\n      real fix: %s"
                  % (n["node"], n["verdict"], n["proof"], n["consequence"], n["real_fix"]))
        return 0

    with open(a.inp, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    _, allnodes = parse(lines)

    todo, report = [], []
    for fix in FIXES:
        if fix.get("blocked"):
            report.append("%-16s SKIPPED - blocked: %s" % (fix["id"], fix["blocked"]))
            continue
        nodes = find(allnodes, fix["path"])
        if not nodes:
            print("MISS  %-16s no node matches %s" % (fix["id"], "/".join(fix["path"])),
                  file=sys.stderr)
            return 2
        for node in nodes:
            try:
                edits = apply_fix(lines, node, fix)
            except KeyError as exc:
                print("MISS  %-16s %s" % (fix["id"], exc), file=sys.stderr)
                return 2
            if edits:
                todo.extend(edits)
                report.append("%-16s %s" % (fix["id"], "/".join(node.path)))
            else:
                report.append("%-16s %s  (already applied)" % (fix["id"], "/".join(node.path)))

    for idx, ndel, new in sorted(todo, key=lambda e: e[0], reverse=True):
        if ndel:
            del lines[idx:idx + ndel]
        lines[idx:idx] = new

    with open(a.out, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")

    for r in report:
        print("ok    " + r)
    print("wrote %s (%d lines, %d edits)" % (a.out, len(lines), len(todo)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
