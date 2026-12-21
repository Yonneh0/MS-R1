"""Drive the repo's own scripts/extract/uefi.py to decompress each MS-R1 image
and hunt setup-menu tokens in the fully-expanded firmware."""
import sys, json, struct, re
sys.path.insert(0, r"C:\Projects\MS-R1\reference\q3-research\edk2-cix-sky1\scripts\extract")
import uefi as U

IMAGES = [
    ("factory", r"C:\Projects\MS-R1\firmware\r1-spi-backup.bin"),
    ("q3",      r"C:\Projects\MS-R1\b60-efficiency\ms-r1_2026Q3.bin"),
    ("0429",    r"C:\Projects\MS-R1\ref\extract\MS-R1-BIOS-20260429\cix_flash_all2_MGP1WSB_20260429.bin"),
]

TOKENS = [
    "PCIE Configuration","PCI Express X8","Port0","ASPM Max Support","MMIO",
    "Above 4G","64-bit","Resizable","OpROM","Expansion ROM","Link Training",
    "PERST","Soc Configuration","System Manager","PcdPcieRootPort0","MGP1WSB",
    "2026Q3","W43M",
    # corroborating
    "PCIe 64-bit Window","SMMU Enable","PCIe Bandwidth","PCIe Max Speed",
    "Max Payload Support","LinkUp Timeout","Target Link Speed","ASPM",
    "Above 4G Decoding","SetupManager","PcieConfig","PlatformSetupVar",
    "11/17/2026","04/29/2026","10/25/2025","BIOS Version","Soc",
]

def find_all(d, needle, cap=8):
    out=[]; i=d.find(needle)
    while i!=-1 and len(out)<cap:
        out.append(i); i=d.find(needle,i+1)
    return out

def hunt(blob, base_off=0):
    res={}
    for tok in TOKENS:
        a=find_all(blob, tok.encode())
        u=find_all(blob, tok.encode('utf-16-le'))
        if a or u:
            res[tok]={"ascii":[base_off+x for x in a],"u16":[base_off+x for x in u]}
    return res

def utf16_strings(d, minlen=5):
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

report={}
for name,path in IMAGES:
    data=open(path,'rb').read()
    print("="*70); print(name, len(data))
    try:
        base = U.find_fd(data, 0x3fe000)
    except Exception as e:
        print("  find_fd failed:", e); report[name]={"error":str(e)}; continue
    fv_len = struct.unpack_from('<Q', data, base+32)[0]
    print("  FD base=%#x fv_len=%#x" % (base, fv_len))
    try:
        files = U.parse_fv(data[base:base+fv_len])
    except Exception as e:
        import traceback; traceback.print_exc()
        report[name]={"error":"parse_fv: "+str(e)}; continue
    print("  FFS files (flattened):", len(files))
    # collect UI names + module identity
    uinames=[]
    for f in files:
        try:
            n=f.ui_name
        except Exception:
            n=""
        if n: uinames.append(n)
    uniq=sorted(set(uinames))
    print("  unique UI/module names:", len(uniq))
    # build fully-expanded blob: all section data recursively
    blob=bytearray()
    spans=[]  # (blob_offset, file_guid, ui_name)
    def add_file(f):
        off=len(blob)
        for s in f.walk_sections():
            if s.data:
                blob.extend(s.data)
        # also include the raw file body? sections cover it.
        return off
    fileinfo=[]
    for f in files:
        off=add_file(f)
        fileinfo.append({"guid":f.guid,"type":f.type_name,"ui":f.ui_name,"blob_off":off,"blob_len":len(blob)-off})
    blob=bytes(blob)
    print("  expanded blob bytes:", len(blob))
    # token hunt on expanded blob (offsets relative to blob)
    hits=hunt(blob)
    # also hunt the WHOLE original image (in case something is outside FD)
    hits_img=hunt(data)
    report[name]={
        "fd_base":base,"fv_len":fv_len,"n_files":len(files),
        "ui_names":uniq,
        "files":fileinfo[:400],
        "blob_len":len(blob),
        "hits_in_blob":hits,
        "hits_in_image":hits_img,
    }
    print("  tokens found in expanded blob:")
    for t,h in hits.items():
        print("    %-24r ascii=%d u16=%d" % (t,len(h["ascii"]),len(h["u16"])))
    # save expanded blob for further analysis
    with open(r"C:\Projects\_scratch\blob_%s.bin"%name,"wb") as fh:
        fh.write(blob)

with open(r"C:\Projects\_scratch\fwextract-report.json","w") as fh:
    json.dump(report,fh,indent=1)
print("\nwrote fwextract-report.json + blob_*.bin")