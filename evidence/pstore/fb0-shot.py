#!/usr/bin/env python3
# fb0-shot.py — dump /dev/fb0 to PNG (no deps)
import struct, zlib, glob
fb = open("/dev/fb0", "rb").read()
w, h = [int(x) for x in open("/sys/class/graphics/fb0/virtual_size").read().split(",")]
try:
    st = int(open("/sys/class/graphics/fb0/stride").read())
except Exception:
    st = w * 4
bpp = int(open("/sys/class/graphics/fb0/bits_per_pixel").read())
print("fb0: %dx%d stride=%d bpp=%d bytes=%d" % (w, h, st, bpp, len(fb)))
raw = b"".join(b"\x00" + fb[y * st:w * 4] for y in range(h))
def ch(t, d):
    c = t + zlib.compress(d, 6)
    return struct.pack("<I", len(d)) + c + struct.pack("<I", zlib.crc32(c))
png = b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + ch(b"IDAT", raw) + ch(b"IEND", b"")
open("/root/b60/fb0-shot.png", "wb").write(png)
print("wrote /root/b60/fb0-shot.png", len(png))
