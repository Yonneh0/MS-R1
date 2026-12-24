#!/usr/bin/env python3
"""Scan a raw image for FDT blobs (0xd00dfeed), carve plausible DTBs, log sky1 strings."""
import os, struct, sys

IMG = r'C:\Projects\MS-R1\ref\20260419-UpdateNPUSupport\linux-fs-20260429-001\linux-fs-20260429.sdcard'
OUT = r'C:\Projects\MS-R1\ref\extracted\dtb-hits'
os.makedirs(OUT, exist_ok=True)
MAGIC = b'\xd0\x0d\xfe\xed'
CHUNK = 1 << 30
OVER = 1 << 16
size = os.path.getsize(IMG)
f = open(IMG, 'rb')
hits = 0
carved = 0
off = 0
while off < size:
    f.seek(off)
    buf = f.read(CHUNK + OVER)
    pos = 0
    while True:
        i = buf.find(MAGIC, pos)
        if i < 0: break
        abs_i = off + i
        if i + 16 <= len(buf):
            tot = struct.unpack('>I', buf[i+4:i+8])[0]
            # plausible DTB sizes on this platform
            if 0x10000 < tot < 0x400000:
                # validate structure: struct off sane, block_start sane
                so, bs, es, w, bsr, bsl = struct.unpack('>6I', buf[i+8:i+32])
                if 0 < so < 64 and bs >= so and es > bs and (bsr, bsl) in ((2, 1), (2, 2), (1, 1), (1, 2)):
                    hits += 1
                    name = f'dtb_at_{abs_i:012x}_sz{tot}.dtb'
                    dest = os.path.join(OUT, name)
                    if not os.path.exists(dest):
                        n = min(tot, len(buf) - i)
                        with open(dest, 'wb') as o:
                            o.write(buf[i:i+n])
                            if n < tot:
                                f2 = open(IMG, 'rb'); f2.seek(abs_i + n)
                                o.write(f2.read(tot - n)); f2.close()
                        carved += 1
                        print(f'HIT @{abs_i:#x} size={tot} struct={so} blk={bs}..{es} -> {name}', flush=True)
        pos = i + 4
    off += CHUNK
    print(f'scanned {off>>30}GiB hits={hits}', flush=True)
print(f'DONE hits={hits} carved={carved}')
