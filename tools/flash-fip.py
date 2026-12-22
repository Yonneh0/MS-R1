#!/usr/bin/env python3
"""flash-fip.py - parse ARM Trusted Firmware FIP Tables-of-Contents in an MS-R1 SPI dump.

Why: the vendor build (cix_package-tool/cix-build.sh) creates BL2 with
  fiptool create --soc-fw tf-a.bin --soc-fw-key-cert ... --nt-fw SKY1_BL33_UEFI.fd
and the flash regions at 0x288000 and 0x3FE000 both begin with little-endian
0xAA640001, which is the TF FIP ToC entry magic. This walks the ToC and prints
{index, offset, size, uuid} with sanity checks, then probes each payload.

usage: flash-fip.py <dump.bin> <toc_offset_hex> [<toc_offset_hex> ...]
"""
import struct
import sys

TOC_MAGIC = 0xAA640001
# TF-A toc_entry: u32 magic, u32 offset, u64 size, u64 flags, u8 uuid[16]
STRIDE = 40
# well-known UUIDs from TF-A (include/common/tf_sec_headers.h style)
KNOWN = {
    bytes.fromhex("f2e5ddc1c2ba2c4a97821b8689bd5c8e"): "FWU_BL2_PARAM?",
    bytes.fromhex("0ff6dac8d1b1e84eb6e89ba4750a1f21"): "TOWS",
    bytes.fromhex("eefc16724c9041a1b3e32fa27e6fbecf"): "BL2",
    bytes.fromhex("47d658d6f0e9044f81823aebf5111a29"): "BL2_EL3_RUNTIME?",
    bytes.fromhex("c207f4d1e5e5dc4ebac751ef6dae0e87"): "BL31",
    bytes.fromhex("b4acdd820f0e4d17b80811f8f9f1cbae"): "BL32",
    bytes.fromhex("d9cde69ad53b9c4ea56ea01cb868f472"): "DTB",
    bytes.fromhex("0bb3f2eafde5c8459a659bd1e1d201e0"): "SOC_FW_CONFIG",
    bytes.fromhex("f89a343e5dc4cf4cb97dfb2ce488b97b"): "HW_CONFIG",
    bytes.fromhex("1d57665efaca5c4ea4c5e987b0f4787b"): "NT_FW_CONFIG",
    bytes.fromhex("6d0eb567a9e2ba4989f7b25a32e4eb53"): "FW_IMAGE(NT_FW/UEFI)",
    bytes.fromhex("03ec93681dd9934fa9d43278cd514420"): "AUTH_IMG(Trusted Boot Key Cert)",
    bytes.fromhex("05d4e6d39e928444a41d4f2f1a30ed42"): "AUTH_IMG(SoC FW Key Cert)",
    bytes.fromhex("153cc9a8b4bc2f449b4f28ba6ed9b920"): "AUTH_IMG(SoC FW Content Cert)",
    bytes.fromhex("157e5e98f5c6734ea0837f6f7e6fae32"): "CONFIG?",
}


def name(uuid):
    h = uuid.hex()
    for k, v in KNOWN.items():
        if k.hex() == h:
            return v
    # compare in the byte order TF stores (mixed-endian GUIDs are common in dumps)
    return "?"


def walk(data, off, label):
    print("=== FIP ToC at 0x%x in %s" % (off, label))
    entries, i = [], 0
    while True:
        p = off + i * STRIDE
        if p + STRIDE > len(data):
            print("   ran past end of image")
            break
        magic, eoff = struct.unpack_from("<II", data, p)
        size, flags = struct.unpack_from("<QQ", data, p + 8)
        uuid = data[p + 24:p + 40]
        if magic == 0:
            print("   [%d] terminator (magic 0)  buf=%r" % (i, bytes(uuid).rstrip(b"\0")))
            break
        if magic != TOC_MAGIC:
            print("   [%d] magic=0x%08x != FIP -> stop (stride wrong or end)" % (i, magic))
            break
        plausible = (eoff < 0x800000 and 0 < size < 0x800000)
        print("   [%d] off=0x%06x size=0x%06x (%7d) flags=0x%016x uuid=%s %-24s %s"
              % (i, eoff, size, size, flags, uuid.hex(), name(uuid), "" if plausible else "IMPLAUSIBLE"))
        if plausible:
            entries.append((eoff, size, uuid))
        i += 1
        if i > 40:
            print("   >40 entries, aborting")
            break

    print("   -- payload probes (first 16 B at each payload):")
    for eoff, size, uuid in entries:
        b = data[off + eoff: off + eoff + 16]
        if not b:
            continue
        ent = len(set(b))
        tag = "zero" if ent == 1 and b[0] == 0 else ("erased" if ent == 1 and b[0] == 0xFF else "code/data")
        print("      +0x%06x  %-26s %s" % (eoff, b.hex(" "), tag))
    return entries


if __name__ == "__main__":
    path = sys.argv[1]
    data = open(path, "rb").read()
    for o in sys.argv[2:]:
        walk(data, int(o, 16), path)
    print()
