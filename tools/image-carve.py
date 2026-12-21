#!/usr/bin/env python3
"""
image-carve.py — locate and extract files from raw disk images by content magic.

Why this exists: the MS-R1 fleet docs recorded a "magic-offset" recipe for pulling
the vendor GPU-driver .deb out of the factory full-disk image at a fixed byte
offset. That offset does NOT hold on the image we actually hold (verified 2026-12-21:
the bytes there are all zero), so any recipe that names a fixed offset is untrust-
worthy. This tool searches instead of trusting, and prints every hit with its
offset, so a documented offset can be checked rather than re-assumed.

Read-only: opens the image 'rb' and never writes to it. Output goes to a separate
file under a path you give it.

Usage
  scan   : python image-carve.py scan <image> [needle ...]
           default needle: ar-deb header. Prints offset + surrounding printable text.
  extract: python image-carve.py extract <image> <offset> <length> <out>
           Carves [offset, offset+length) to <out>, then reports md5/sha256 and,
           if it is a .deb, lists members and optionally extracts one.
  debget : python image-carve.py debget <image> <offset> [member-substring]
           Reads the ar archive at <offset>, verifies each member header, prints the
           member list with sizes, and extracts members whose name matches
           <member-substring> (default: everything) into ./carved-<offset>/ .

Notes
  - ar member headers are 60 bytes: name(16) mtime(12) uid(6) gid(6) mode(8) size(10) magic(2=``) .
    Names ending in '/' are stripped; BSD '#1/' long names are not used by dpkg-deb.
  - Members of a .deb are debian-binary, control.tar.{xz,gz,zst}, data.tar.{xz,gz,zst}.
    tarfile+lzma/zstd handles the rest. .zst needs an external zstd unless Python
    has one; the tool reports honestly instead of guessing.
"""
import hashlib
import io
import os
import re
import struct
import sys
import tarfile

AR_MAGIC = b"!<arch>\n"
DEB_HEAD = b"!<arch>\ndebian-binary"
CHUNK = 64 << 20
OVER = 64


def _printable(b: bytes, n: int = 72) -> str:
    return "".join(chr(c) if 32 <= c < 127 else "." for c in b[:n])


def cmd_scan(image: str, needles) -> int:
    if not needles:
        needles = [DEB_HEAD]
    size = os.path.getsize(image)
    hits = {i: 0 for i in range(len(needles))}
    found = []
    with open(image, "rb") as f:
        pos = 0
        tail = b""
        tail_off = 0
        while pos < size:
            buf = f.read(CHUNK)
            if not buf:
                break
            data = tail + buf
            base = tail_off
            for i, nd in enumerate(needles):
                start = 0
                while True:
                    k = data.find(nd, start)
                    if k < 0:
                        break
                    off = base + k          # data starts at tail_off, so this is the file offset
                    # base already accounts for the carried tail
                    off = base + k
                    hits[i] += 1
                    if len(found) < 400:
                        f.seek(off)
                        ctx = f.read(len(nd) + 48)
                        found.append((i, off, _printable(ctx)))
                    start = k + 1
            # carry the tail so a needle spanning a chunk boundary is not missed
            keep = min(len(needles[0]) + OVER - 1, len(data))
            tail = data[-keep:] if keep > 0 else b""
            tail_off = base + len(data) - len(tail)
            pos += len(buf)
    for i, nd in enumerate(needles):
        print(f"needle {i} {nd!r}: {hits[i]} hit(s)")
    for i, off, ctx in found[:120]:
        print(f"  needle {i}  offset 0x{off:x} ({off})  {ctx}")
    if hits and sum(hits.values()) == 0:
        print("NO HITS — the magic is not in this image.")
    return 0 if sum(hits.values()) else 3


def _read_at(f, off, n) -> bytes:
    f.seek(off)
    return f.read(n)


def cmd_extract(image: str, offset: int, length: int, out: str) -> int:
    with open(image, "rb") as f, open(out, "wb") as g:
        f.seek(offset)
        left = length
        while left > 0:
            b = f.read(min(CHUNK, left))
            if not b:
                break
            g.write(b)
            left -= len(b)
    st = os.stat(out)
    md5 = hashlib.md5()
    sha = hashlib.sha256()
    with open(out, "rb") as h:
        for b in iter(lambda: h.read(CHUNK), b""):
            md5.update(b)
            sha.update(b)
    head = _read_at(open(image, "rb"), offset, 32)
    print(f"carved {st.st_size} bytes -> {out}")
    print(f"  md5    {md5.hexdigest()}")
    print(f"  sha256 {sha.hexdigest()}")
    print(f"  head   {_printable(head)}")
    if not head.startswith(AR_MAGIC):
        print("  NOTE: not an ar/.deb header.")
    return 0


def _ar_members(f, offset):
    """Yield (name, data_offset, size) for each ar member starting at offset."""
    if not _read_at(f, offset, len(AR_MAGIC)).startswith(AR_MAGIC):
        raise ValueError(f"no ar magic at 0x{offset:x}")
    p = offset + len(AR_MAGIC)
    while True:
        hdr = _read_at(f, p, 60)
        if len(hdr) < 60 or not hdr[58:60] == b"`\n":
            break
        name = hdr[0:16].decode("ascii", "replace").rstrip()
        size = int(hdr[48:58].decode().strip())
        name = name.rstrip("/")
        yield name, p + 60, size
        p += 60 + size + (size & 1)


def cmd_debget(image: str, offset: int, want: str) -> int:
    outdir = f"carved-0x{offset:x}"
    os.makedirs(outdir, exist_ok=True)
    with open(image, "rb") as f:
        members = list(_ar_members(f, offset))
        if not members:
            print("no ar members parsed — offset is not a .deb")
            return 3
        print(f"{len(members)} ar member(s) at 0x{offset:x}:")
        for name, doff, size in members:
            print(f"  {name:<24} off 0x{doff:x} size {size}")
        for name, doff, size in members:
            if want and want not in name:
                continue
            data = _read_at(f, doff, size)
            dest = os.path.join(outdir, name)
            with open(dest, "wb") as g:
                g.write(data)
            print(f"  wrote {dest} ({size} bytes)")
            if name.startswith(("data.tar", "control.tar")):
                comp = name.rsplit(".", 1)[-1]
                if comp == "xz":
                    import lzma
                    data = lzma.decompress(data)
                elif comp == "gz":
                    import gzip
                    data = gzip.decompress(data)
                elif comp == "zst":
                    try:
                        import zstandard  # type: ignore
                    except ImportError:
                        print("   .zst member: no zstandard module — left compressed")
                        continue
                    data = zstandard.ZstdDecompressor().decompress(data, max_output_size=512 << 20)
                tf = tarfile.open(fileobj=io.BytesIO(data))
                names = tf.getnames()
                print(f"   tar members: {len(names)}")
                for m in names:
                    if m.endswith(".ko") or "modules-load" in m or "firmware" in m:
                        print(f"     {m}")
                sel = [m for m in names if want and want in m]
                if want:
                    tf.extractall(outdir + "/tar", members=[tf.getmember(m) for m in sel])
                    print(f"   extracted {len(sel)} matching member(s) to {outdir}/tar")
    return 0


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd = argv[1]
    if cmd == "scan":
        return cmd_scan(argv[2], argv[3:])
    if cmd == "extract":
        return cmd_extract(argv[2], int(argv[3], 0), int(argv[4], 0), argv[5])
    if cmd == "debget":
        return cmd_debget(argv[2], int(argv[3], 0), argv[4] if len(argv) > 4 else "")
    print(f"unknown command {cmd}")
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
