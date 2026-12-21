"""Debug attribution v2: use the DECOMPRESSED file tree; report which FFS file
(range+size) contains each target token, and the file's own size."""
import sys, struct
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

TOKENS = ["ASPM Max Support","PCI Express X8","Disable Or Enable ASPM",
          "PCIe 64-bit Window","SMMU Enable","LinkUp Timeout","PCIE Configuration",
          "System Manager","Soc Configuration","Expansion ROM","Above 4G","PERST"]

def file_bytes(f):
    buf = bytearray()
    for s in f.walk_sections():
        if s.data: buf.extend(s.data)
    return bytes(buf)

for name, path in [("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
                   ("q3", r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
                   ("0429", r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin")]:
    data = open(path, "rb").read()
    base = U.find_fd(data, 0x3fe000)
    fv_len = struct.unpack_from("<Q", data, base+32)[0]
    files = U.parse_fv(data[base:base+fv_len])
    print("="*72)
    print(name, "files:", len(files))
    # precompute file bytes + sizes
    info = []
    for f in files:
        fb = file_bytes(f)
        info.append((f, fb))
    for tok in TOKENS:
        needle = tok.encode("utf-16-le")
        hits = []
        for f, fb in info:
            p = fb.find(needle)
            if p != -1:
                hits.append((f.ui_name or f.guid[:8], f.type_name, len(fb), p))
        print("  %-22s -> %s" % (tok, "; ".join("%s(%s,%dB)@%#x" % h for h in hits[:6]) or "NONE"))
    # size of the two setup modules
    for f, fb in info:
        if f.guid.upper().startswith(("7A865134","8BA8F66D")):
            print("   MODULE %-12s %-28s bytes=%d" % (f.guid[:8], f.ui_name, len(fb)))