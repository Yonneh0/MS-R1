"""Compute the reproducible evidence chain offsets:
outer FV base -> 9E21FD93 FFS file offset -> LZMA section data offset ->
absolute image offset of the compressed stream, per image."""
import sys, struct, uuid
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

IMAGES = [
    ("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
    ("q3",      r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
    ("0429",    r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin"),
]
FVIMG = "9E21FD93-9C72-4C15-8C4B-E77F1DB2D792"

for name, path in IMAGES:
    data = open(path, "rb").read()
    base = U.find_fd(data, 0x3fe000)
    fv_len = struct.unpack_from("<Q", data, base+32)[0]
    buf = data[base:base+fv_len]
    # walk outer FV
    erase = 0xFF if struct.unpack_from("<I", buf, 44)[0] & 0x800 else 0x00
    hdr_len = struct.unpack_from("<H", buf, 48)[0]
    ext_off = struct.unpack_from("<H", buf, 52)[0]
    off = hdr_len
    if ext_off:
        off = ext_off + struct.unpack_from("<I", buf, ext_off+16)[0]
    off = (off+7) & ~7
    print("="*60); print(name, "outer FV img base=%#x len=%#x" % (base, fv_len))
    while off + 24 <= len(buf):
        hdr = buf[off:off+24]
        if hdr == bytes([erase])*24: break
        size = hdr[20] | (hdr[21] << 8) | (hdr[22] << 16)
        attr = hdr[19]; hlen = 24
        if attr & 0x01:
            size = struct.unpack_from("<Q", buf, off+24)[0]; hlen = 32
        g = str(uuid.UUID(bytes_le=hdr[:16])).upper()
        if g == FVIMG:
            body = buf[off+hlen:off+size]
            # find LZMA GUID-defined section in body
            p = 0
            while p + 4 <= len(body):
                ssize = body[p] | (body[p+1] << 8) | (body[p+2] << 16)
                stype = body[p+3]
                if ssize < 4: break
                if stype == 0x02:
                    guid = uuid.UUID(bytes_le=body[p+4:p+20])
                    if guid == U.LZMA_GUID:
                        data_off = struct.unpack_from("<H", body, p+20)[0]
                        abs_payload = base + off + hlen + p + data_off
                        comp_len = ssize - data_off
                        print("  FVIMG FFS @fv_off=%#x (img %#x) size=%#x" % (off, base+off, size))
                        print("  LZMA section @fv_off=%#x payload img_off=%#x comp_len=%#x" %
                              (off+hlen+p, abs_payload, comp_len))
                        # verify decompresses
                        import lzma
                        out = lzma.decompress(body[p+data_off:p+ssize], format=lzma.FORMAT_ALONE)
                        print("  decompressed=%#x bytes; inner _FVH at blob+%#x" %
                              (len(out), out.find(b"_FVH")))
                p = (p + ssize + 3) & ~3
        off = (off + size + 7) & ~7