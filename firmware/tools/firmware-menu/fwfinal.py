"""Final evidence extraction (robust): reuse repo parse_fv tree.
 - fixed UTF-16 extractor (scan every offset) for SetupManagerDxe pool
 - leaf token attribution + context snippets
 - evidence anchors: outer FV image base, type-7 region, per-module offsets
"""
import sys, json, struct
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

IMAGES = [
    ("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
    ("q3",      r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
    ("0429",    r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin"),
]
SETUP_GUID = "7A865134-DB88-4BA0-BA31-26CC569A6890"
FVIMG_GUID = "9E21FD93-9C72-4C15-8C4B-E77F1DB2D792"

TOKENS = [
    "PCIE Configuration","PCI Express X8","Port0","ASPM Max Support","MMIO",
    "Above 4G","64-bit","Resizable","OpROM","Expansion ROM","Link Training",
    "PERST","Soc Configuration","System Manager","PcdPcieRootPort0","MGP1WSB",
    "2026Q3","W43M",
    "PCIe 64-bit Window","SMMU Enable","PCIe Bandwidth","PCIe Max Speed",
    "Max Payload Support","LinkUp Timeout","Target Link Speed","ASPM",
    "Disable Or Enable ASPM","Above 4G Decoding","4G Decoding","Above 4GB",
    "Option ROM","OptionRom","Op ROM","DTI Support","Maximum Read Request",
    "PCI Express X4","PCI Express X1_1","PCI Express X1_0","W18M","STR_",
    "Fixed MBAR","MBAR","SR-IOV","Hot Plug","ACS","DPC","Native Control",
    "PcieRpEnable","PlatformSetupVar","BIOS Version","Setup","American",
]

def utf16_strings_all(d, minlen=4):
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
        else: i+=1
    return out

def ctx16(d,off,back=56,fwd=120):
    start=max(0,off-back)
    if (off-start)%2: start+=1
    end=min(len(d),off+fwd)
    if (end-start)%2: end-=1
    try: t=d[start:end].decode("utf-16-le","replace")
    except Exception: t=""
    return "".join(c if c.isprintable() or c==" " else "?" for c in t).strip()

def ctxa(d,off,back=32,fwd=96):
    t=d[max(0,off-back):off+fwd].decode("latin-1","replace")
    return "".join(c if 32<=ord(c)<127 else "?" for c in t).strip()

def fbytes(f):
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
    print("="*72); print(name,"outerFV_img_base=%#x fv_len=%#x files=%d"%(base,fv_len,len(files)))

    setup=None
    for f in files:
        if f.guid.upper()==SETUP_GUID: setup=f; break
    pool=[]
    if setup:
        sb=fbytes(setup); seen=set()
        for off,s in utf16_strings_all(sb,4):
            k=s.lower()
            if k not in seen: seen.add(k); pool.append((off,s))
    print("  SetupManagerDxe pool strings:",len(pool))

    hits={}
    for f in files:
        gu=f.guid.upper()
        if gu==FVIMG_GUID: continue
        fb=fbytes(f)
        if not fb: continue
        for tok in TOKENS:
            for enc,needle in (("u16",tok.encode("utf-16-le")),("ascii",tok.encode())):
                p=fb.find(needle)
                if p!=-1:
                    hits.setdefault(tok,[]).append({
                        "mod":f.ui_name or gu[:8],"guid":gu,"enc":enc,"off":p,
                        "snip":(ctx16(fb,p) if enc=="u16" else ctxa(fb,p))[:110]})
    report[name]={"outer_fv_img_base":base,"fv_len":fv_len,
                  "pool":[{"off":o,"s":s} for o,s in pool],"hits":hits}
    with open(r"C:\Projects\_scratch\pool2_%s.txt"%name,"w",encoding="utf-8") as fh:
        for o,s in pool: fh.write("%08x  %s\n"%(o,s))
    print("  token hits:")
    for tok in TOKENS:
        if tok in hits:
            mods=sorted(set(h["mod"] for h in hits[tok]))
            print("    %-24s %s"%(tok,", ".join(mods)[:90]))

with open(r"C:\Projects\_scratch\fwfinal-report.json","w") as fh:
    json.dump(report,fh,indent=1)
print("wrote fwfinal-report.json + pool2_*.txt")