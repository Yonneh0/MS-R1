#!/usr/bin/env python3
"""flash-map.py - map an MS-R1 SPI-NOR dump against the published CIX layout.

The layout comes from the vendor packaging config, verbatim:
  cixtech/cix_package-tool@cix_p1_community_dev/spi_flash_config_all.json
  flash_size 0x800000; ec 0x10000; firmware_header 0x100000; sec_debug 0x107000;
  xip 0x108000; type1 BL1 0x188000/0x100000; type2 BL2 0x288000/0xf8000;
  type100 dummy 0x380000/0x78000; type3 memory_config 0x3f8000/0x4000;
  type4 csu_pm_config 0x3fc000/0x1000; type6 se_config 0x3fd000/0x1000;
  type7 BL33 0x3fe000/0x402000; type8 sfh_fw 0x101000/0x6000.

Read-only. Prints a region table, magic/ASCII probes and every embedded FDT.
usage: flash-map.py <dump.bin> [<dump2.bin> ...]
"""
import hashlib
import math
import struct
import sys

LAYOUT = [
    (0x000000, 0x010000, "rom/zero pad"),
    (0x010000, 0x000000, "ec (ec_fw.bin)"),
    (0x100000, 0x001000, "firmware_header"),
    (0x101000, 0x006000, "sfh_fw (type8)"),
    (0x107000, 0x001000, "sec_debug"),
    (0x108000, 0x080000, "xip (dummy.bin)"),
    (0x188000, 0x100000, "BL1 (type1 bootloader1.img)"),
    (0x288000, 0x0F8000, "BL2 (type2 bootloader2.img)"),
    (0x380000, 0x078000, "type100 (dummy.bin)"),
    (0x3F8000, 0x004000, "memory_config.bin (type3)"),
    (0x3FC000, 0x001000, "csu_pm_config.bin (type4)"),
    (0x3FD000, 0x001000, "se_config.bin (type6)"),
    (0x3FE000, 0x402000, "BL33 = UEFI (type7 bootloader3.img)"),
]
FDT = b"\xd0\x0d\xfe\xed"
ERASE = 0x1000


def ent(b):
    if not b:
        return 0.0
    freq = {}
    for x in b:
        freq[x] = freq.get(x, 0) + 1
    n = len(b)
    return -sum((c / n) * math.log2(c / n) for c in freq.values())


def ascii_of(b):
    return "".join(chr(c) if 32 <= c < 127 else "." for c in b)


def probe(name, data, off, n=32):
    b = data[off:off + n]
    print("      %+08x  %-46s %s" % (off, b.hex(" "), ascii_of(b)))


def main(path):
    data = open(path, "rb").read()
    print("=== %s  %d B (0x%x)  sha256 %s" % (path, len(data), len(data), hashlib.sha256(data).hexdigest()))

    print("  -- erase-pattern summary (per 64 KiB block):")
    blocks = []
    for off in range(0, len(data), 0x10000):
        b = data[off:off + 0x10000]
        ones = b.count(b"\xff")
        blocks.append((off, ones, ent(b[:4096])))
    for off, ones, e in blocks:
        if ones == 0x10000:
            state = "erased"
        elif ones > 0xC000:
            state = "mostly-erased"
        elif e > 7.9:
            state = "high-entropy (compressed/encrypted?)"
        else:
            state = "data"
        print("      %+08x  %-30s ent=%.2f  ff=%5.1f%%" % (off, state, e, 100.0 * ones / 0x10000))

    print("  -- published layout probes:")
    for off, size, label in LAYOUT:
        if off >= len(data):
            continue
        b = data[off:off + ERASE]
        state = "erased" if b.count(b"\xff") == len(b) else "populated"
        print("      %+08x  %-30s %-18s" % (off, label, state))
        if state == "populated":
            probe("", data, off)

    print("  -- embedded FDT (0xd00dfeed) occurrences:")
    i, hits = 0, []
    while True:
        j = data.find(FDT, i)
        if j < 0:
            break
        try:
            tot = struct.unpack(">I", data[j + 4:j + 8])[0]
            otf = struct.unpack(">I", data[j + 8:j + 12])[0]
        except Exception:
            tot = otf = 0
        hits.append((j, tot, otf))
        i = j + 4
    for j, tot, otf in hits[:20]:
        print("      %+08x  totalsize=0x%x (%d)  off_dt_struct=0x%x  plausible=%s"
              % (j, tot, tot, otf, 8 < tot < 0x400000))
    if not hits:
        print("      none")

    print("  -- 16-byte-aligned low-entropy runs at end (tail layout?):")
    tail = data[-0x2000:]
    probe("", data, len(data) - 0x2000)
    print()


if __name__ == "__main__":
    for p in sys.argv[1:]:
        main(p)
