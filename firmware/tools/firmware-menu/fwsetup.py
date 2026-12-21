"""Definitive setup-menu extraction:
 - dump SetupManagerDxe UTF-16 string pool per image (the setup menu inventory)
 - leaf-level token attribution (skip the 9E21FD93 aggregate FV blob)
 - substring variants for Above 4G / OpROM / PERST / Expansion ROM
"""
import sys, json, struct, re
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

IMAGES = [
    ("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
    ("q3",      r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
    ("0429",    r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin"),
]
SETUP_GUID = "7A865134-DB88-4BA0-BA31-26CC569A6890"   # SetupManagerDxe
AGG_GUID   = "9E21FD93-9C72-4C15-8C4B-E77F1DB2D792"   # FV_IMAGE aggregate (skip for attribution)
SHELL_GUID = "7C04A583-9E3E-4F1C-AD65-E05268D0B4D1"   # Shell (tool, not setup)

TOKENS = [
    "PCIE Configuration","PCI Express X8","Port0","ASPM Max Support","MMIO",
    "Above 4G","64-bit","Resizable","OpROM","Expansion ROM","Link Training",
    "PERST","Soc Configuration","System Manager","PcdPcieRootPort0","MGP1WSB",
    "2026Q3","W43M","PCIe 64-bit Window","SMMU Enable","PCIe Bandwidth",
    "PCIe Max Speed","Max Payload Support","LinkUp Timeout","Target Link Speed",
    "ASPM","Above 4G Decoding","Option ROM","DTI Support","Maximum Read Request",
    "4G Decoding","Above 4GB","PERST#","OpRom","OPROM","option rom",
]

def utf16_strings(d, minlen=4):
    out=[]; n=len(d); i=0
    while i < n-1:
        if d[i+1]==0 and 32<=d[i]<127:
            j=i; ch=[]
            while j<n-1:
                lo,hi=d[j],d[j+1]
                if hi==0 and (32<=lo<127 or lo==9):
                    ch.append(chr(lo)); j+=2
                else: break
            if len(ch)>=minlen:
                s="".join(ch).strip()
                if len(s)>=minlen: out.append((i,s))
            i=max(j,i+2)
        else: i+=2
    return out

def ctx16(d, off, back=48, fwd=100):
    start=max(0,off-back)
    if (off-start)%2: start+=1
    end=min(len(d),off+fwd)
    if (end-start)%2: end-=1
    try: t=d[start:end].decode("utf-16-le","replace")
    except Exception: t=""
    return "".join(c if c.isprintable() or c==" " else "?" for c in t).strip()

def file_bytes(f):
    """concatenate all section data of a file (recursively via walk_sections)."""
    buf=bytearray()
    for s in f.walk_sections():
        if s.data: buf.extend(s.data)
    return bytes(buf)

report={}
for name,path in IMAGES:
    data=open(path,'rb').read()
    base=U.find_fd(data,0x3fe000)
    fv_len=struct.unpack_from('<Q',data,base+32)[0]
    files=U.parse_fv(data[base:base+fv_len])
    print("="*72); print(name,"files",len(files))

    # --- SetupManagerDxe string pool ---
    setup_pool=[]
    setup_file=None
    for f in files:
        if f.guid.upper()==SETUP_GUID:
            setup_file=f; break
    if setup_file is not None:
        sb=file_bytes(setup_file)
        setup_pool=[s for _,s in utf16_strings(sb,4)]
        # dedupe keep order
        seen=set(); pool=[]
        for s in setup_pool:
            k=s.lower()
            if k not in seen: seen.add(k); pool.append(s)
        setup_pool=pool
        print("  SetupManagerDxe bytes=%d unique-utf16-strings=%d" % (len(sb),len(setup_pool)))
    else:
        print("  SetupManagerDxe NOT FOUND")

    # --- leaf-level token attribution (skip aggregate + shell) ---
    attr={}
    for f in files:
        gu=f.guid.upper()
        if gu==AGG_GUID: continue
        fb=file_bytes(f)
        if not fb: continue
        for tok in TOKENS:
            for enc,needle in (("u16",tok.encode("utf-16-le")),("ascii",tok.encode())):
                pos=fb.find(needle)
                if pos!=-1:
                    attr.setdefault(tok,[]).append({
                        "mod":f.ui_name or gu[:8],"guid":gu,"enc":enc,"off":pos,
                        "snip":(ctx16(fb,pos) if enc=="u16" else fb[max(0,pos-24):pos+72].decode("latin-1","replace"))[:90]})
    report[name]={"setup_pool":setup_pool,"attr":attr,
                  "n_setup_strings":len(setup_pool)}
    # print compact token presence
    print("  token -> modules (leaf):")
    for tok in TOKENS:
        if tok in attr:
            mods=sorted(set(a["mod"] for a in attr[tok]))
            print("    %-22s %s" % (tok, ", ".join(mods)[:80]))
    # save setup pool
    with open(r"C:\Projects\_scratch\setuppool_%s.txt"%name,"w",encoding="utf-8") as fh:
        for s in setup_pool: fh.write(s+"\n")

with open(r"C:\Projects\_scratch\fwsetup-report.json","w") as fh:
    json.dump(report,fh,indent=1)
print("\nwrote fwsetup-report.json + setuppool_*.txt")