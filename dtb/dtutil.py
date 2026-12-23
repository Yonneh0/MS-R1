#!/usr/bin/env python3
"""Brace-depth node extraction for DTS text, shared by dtb/derive.py and dtb/gate.py.

A regex span like `\\{(.*?)^\\s*\\};` truncates at the first NESTED child's close. That is not
theoretical here: once dtc has re-printed a tree, an operating-point table holds one entry per
line and each entry ends with its own `};` at line start, so the span reads a five-point table
as an empty one and a correct tree fails the gate. Depth scanning is the only form correct for
both the hand-carried master (entries on one line) and `dtc -I dtb -O dts` output (one per
line), so both tools use this instead of inventing their own spans.

Braces are counted outside comments and quoted strings: the master carries long prose comment
blocks, and this tree already bit us once with `cpu*/regs/...` inside a comment closing it.
"""

import re


def _delta(line, in_comment):
    """Return (brace delta, comment state at end of line)."""
    delta, i, n = 0, 0, len(line)
    while i < n:
        c = line[i]
        if in_comment:
            if c == "*" and i + 1 < n and line[i + 1] == "/":
                in_comment = False
                i += 2
                continue
            i += 1
            continue
        if c == "/" and i + 1 < n and line[i + 1] == "*":
            in_comment = True
            i += 2
            continue
        if c == "/" and i + 1 < n and line[i + 1] == "/":
            break
        if c == '"':
            i += 1
            while i < n and line[i] != '"':
                i += 2 if line[i] == "\\" else 1
            i += 1
            continue
        if c == "{":
            delta += 1
        elif c == "}":
            delta -= 1
        i += 1
    return delta, in_comment


def find_block(text, header_re):
    """Locate the first node whose header line matches header_re AND opens a brace.

    Returns (start_line, end_line_exclusive, header_text, body_text) with 0-based line
    indices into text.splitlines(keepends=True), or None. Header lines that sit inside a
    block comment are not nodes."""
    lines = text.splitlines(keepends=True)
    in_comment = False
    for i, line in enumerate(lines):
        was_comment = in_comment
        depth, in_comment = _delta(line, in_comment)
        if was_comment or depth <= 0 or not re.match(header_re, line):
            continue
        j, open_depth = i + 1, depth
        while j < len(lines) and open_depth > 0:
            d, in_comment = _delta(lines[j], in_comment)
            open_depth += d
            j += 1
        return i, j, line, "".join(lines[i + 1:j - 1])
    return None


def node_body(text, header_re):
    found = find_block(text, header_re)
    return found[3] if found else ""


def cells(prop_value):
    """Parse the integers of a `<0x0e 0x04>` style value. Returns [] when there is no cell list."""
    m = re.search(r"<([^>]*)>", prop_value)
    if not m:
        return []
    out = []
    for tok in m.group(1).replace(",", " ").split():
        tok = tok.strip()
        try:
            out.append(int(tok, 0))
        except ValueError:
            pass
    return out


def scmi_domain(clocks_prop):
    """The SCMI performance domain carried by a cpu's `clocks` property.

    Cell 0 is the phandle of the SCMI dvfs node (0x0e in this tree, protocol@13 = the
    PERFORMANCE protocol on CIX, not a clock: reference/q3-research/edk2-cix-sky1/.../
    ScmiPrivate.h). Cell 1 is the domain id. Reading cell 0 - which is what a naive
    `clocks = <(0x..)>` capture does - compares the phandle against a domain number."""
    c = cells(clocks_prop)
    return c[1] if len(c) > 1 else None
