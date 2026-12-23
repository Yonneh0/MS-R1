#!/usr/bin/env python3
"""fdt-read.py — minimal, dependency-free Flat Device Tree (FDT/DTB) reader.

Reads a binary .dtb (FDT blob, magic 0xd00dfeed) and prints its nodes and
properties as path -> {prop: value}. Big-endian throughout, per the FDT spec.
Pure Python, no third-party libraries.

Why this exists: there is no dtc/fdtget on the MS-R1 dev host, so binary DTBs
under ref/dtbs/ cannot be decompiled with the usual tools. This is a small
durable reader for exactly that gap (see docs/usb/CIX-USB-CAPABILITY-RE.md).

FDT struct-block token walk (matches libfdt's fdt_next_tag()):
  FDT_BEGIN_NODE (0x1)  tag + NUL-terminated node name (no padding after name)
  FDT_END_NODE   (0x2)  tag only
  FDT_PROP       (0x3)  tag + u32 len + u32 nameoff + len bytes (value padded to 4)
  FDT_NOP        (0x4)  tag only
  FDT_END        (0x9)  tag only

Usage:
  python fdt-read.py <file.dtb> [substring-filter]
Prints every node whose path contains [substring-filter] (case-insensitive),
or all nodes if no filter is given.
"""
import struct
import sys

FDT_MAGIC = 0xd00dfeed
T_BEGIN, T_END_NODE, T_PROP, T_NOP, T_END = 0x1, 0x2, 0x3, 0x4, 0x9


def _cstr(buf, off):
    """Return (string, offset_after_nul) for the NUL-terminated string at off."""
    end = buf.index(b"\x00", off)
    return buf[off:end].decode("utf-8", "replace"), end + 1


def _printable(b):
    return all(c == 9 or c == 10 or 32 <= c < 127 for c in b)


def _decode(v):
    """Render a property value: boolean, NUL-joined string list, or <cell cell>.

    Trailing NULs are ignored (dtc may or may not store them); a value whose
    NUL-separated segments are all printable ASCII is a string, otherwise it is
    rendered as big-endian uint32 cells when its length is a multiple of 4.
    """
    if not v:
        return "<boolean>"
    parts = [p for p in v.split(b"\x00")]
    nonempty = [p for p in parts if p]
    # A value that starts with NUL is a cell (big-endian, high bytes zero), not a
    # string; only treat it as text when the first byte is printable and every
    # NUL-separated segment is printable (covers multi-string props like compatible).
    if nonempty and v[0] != 0 and all(_printable(p) for p in nonempty):
        return " ".join(p.decode("utf-8", "replace") for p in nonempty)
    if len(v) % 4 == 0:
        cells = struct.unpack(">%dI" % (len(v) // 4), v)
        return "<" + " ".join("0x%x" % c for c in cells) + ">"
    return "<%d raw bytes>" % len(v)


def read_fdt(data):
    """Parse an FDT blob -> {node_path: {prop_name: decoded_value}}."""
    if len(data) < 40 or struct.unpack(">I", data[:4])[0] != FDT_MAGIC:
        raise ValueError("not an FDT blob (bad magic)")
    (_magic, _total, off_struct, off_strings, _off_rsv, _ver, _lvc,
     _boot, size_strings, size_struct) = struct.unpack(">10I", data[:40])
    strings = data[off_strings:off_strings + size_strings]
    blk = data[off_struct:off_struct + size_struct]

    nodes, stack, cur = {}, [], {}
    off, end = 0, len(blk)
    while off < end:
        tag = struct.unpack(">I", blk[off:off + 4])[0]
        off += 4
        if tag == T_BEGIN:
            name, off = _cstr(blk, off)
            off = (off + 3) & ~3          # dtc pads the node name to 4 bytes
            stack.append(name)
            cur = {}
            nodes["/" + "/".join(p for p in stack if p)] = cur
        elif tag == T_END_NODE:
            if stack:
                stack.pop()
        elif tag == T_PROP:
            length, nameoff = struct.unpack(">II", blk[off:off + 8])
            off += 8
            name, _ = _cstr(strings, nameoff)
            cur[name] = _decode(blk[off:off + length])
            off += length
            off = (off + 3) & ~3          # property value padded to 4 bytes
        elif tag == T_NOP:
            pass
        elif tag == T_END:
            break
        else:
            raise ValueError("unknown FDT token 0x%x at offset %d" % (tag, off - 4))
    return nodes


def main(argv):
    if len(argv) < 2:
        sys.stderr.write("usage: fdt-read.py <file.dtb> [substring-filter]\n")
        return 2
    try:
        with open(argv[1], "rb") as fh:
            nodes = read_fdt(fh.read())
    except (OSError, ValueError) as exc:
        sys.stderr.write("error: %s\n" % exc)
        return 2
    filt = argv[2].lower() if len(argv) > 2 else ""
    shown = 0
    for path in sorted(nodes):
        if filt and filt not in path.lower():
            continue
        shown += 1
        print(path)
        for prop, val in nodes[path].items():
            print("    %s = %s" % (prop, val))
    if not shown:
        print("(no nodes matched %r)" % (argv[2] if len(argv) > 2 else "",))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
