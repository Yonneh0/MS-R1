"""Debug attribution: locate 'ASPM Max Support' / 'PCI Express X8' UTF-16 hits
in the parsed FV and identify exactly which FFS file range contains them."""
import sys, struct
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

def fv_ranges(base, fv_len, data):
    """Re-walk the FV manually, returning (fv_off, size, guid, type) per file."""
    buf = data[base:base+fv_len]
    erase = 0xFF if struct.unpack_from("<I", buf, 44)[0] & 0x800 else 0x00
    hdr_len = struct.unpack_from("<H", buf, 48)[0]
    ext_off = struct.unpack_from("<H", buf, 52)[0]
    off = hdr_len
    if ext_off:
        ext_size = struct.unpack_from("<I", buf, ext_off + 16)[0]
        off = ext_off + ext_size
    off = (off + 7) & ~7
    out = []
    while off + 24 <= len(buf):
        hdr = buf[off:off+24]
        if hdr == bytes([erase])*24:
            break
        size = hdr[20] | (hdr[21] << 8) | (hdr[22] << 16)
        attr = hdr[19]
        hlen = 24
        if attr & 0x01:
            size = struct.unpack_from("<Q", buf, off+24)[0]
            hlen = 32
        if size < hlen or off + size > len(buf):
            break
        import uuid
        g = str(uuid.UUID(bytes_le=hdr[:16])).upper()
        out.append((off, size, g, hdr[18]))
        off = (off + size + 7) & ~7
    return out, buf

for name, path in [("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
                   ("q3", r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
                   ("0429", r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin")]:
    data = open(path, "rb").read()
    base = U.find_fd(data, 0x3fe000)
    fv_len = struct.unpack_from("<Q", data, base+32)[0]
    ranges, buf = fv_ranges(base, fv_len, data)
    print("="*72)
    print(name, "FD base=%#x fv_len=%#x files=%d" % (base, fv_len, len(ranges)))
    for tok in ["ASPM Max Support", "PCI Express X8", "Disable Or Enable ASPM",
                "PCIe 64-bit Window", "SMMU Enable", "LinkUp Timeout", "PCIE Configuration"]:
        needle = tok.encode("utf-16-le")
        pos = buf.find(needle)
        owners = []
        while pos != -1:
            for (fo, fs, g, t) in ranges:
                if fo <= pos < fo+fs:
                    owners.append((pos, g[:8], t, fo, fs))
                    break
            else:
                owners.append((pos, "??OUTSIDE??", -1, -1, -1))
            pos = buf.find(needle, pos+1)
            if len(owners) > 6: break
        print("  %-22s hits=%d" % (tok, len(owners)))
        for (pos, g, t, fo, fs) in owners[:6]:
            print("      fv_off=%#08x file=%s type=%#x file_range=[%#x,%#x) delta_in=%#x" %
                  (pos, g, t, fo, fo+fs, pos-fo if fo>=0 else -1))