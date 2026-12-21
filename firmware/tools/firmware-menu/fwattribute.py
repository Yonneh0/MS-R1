"""Attribute token hits to owning FFS files; capture context snippets;
inventory setup strings per image; check variant spellings."""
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
    "PCIe 64-bit Window","SMMU Enable","PCIe Bandwidth","PCIe Max Speed",
    "Max Payload Support","LinkUp Timeout","Target Link Speed","ASPM",
    "Above 4G Decoding","Option ROM","OptionRom","4G","PERST#","SMMU",
    "IORT","Above 4GB","Decoding","BAR","Fixed MBAR","MMIO High","MMIO Size",
]

VARIANTS = ["Above 4G","OpROM","PERST","PcdPcieRootPort0"]

def ctx16(d, off, back=64, fwd=128):
    start = max(0, off-back)
    if (off-start)%2: start += 1
    end = min(len(d), off+fwd)
    if (end-start)%2: end -= 1
    try: t = d[start:end].decode("utf-16-le","replace")
    except Exception: t = ""
    return "".join(c if c.isprintable() or c==" " else "?" for c in t).strip()

def ctxa(d, off, back=32, fwd=96):
    t = d[max(0,off-back):off+fwd].decode("latin-1","replace")
    return "".join(c if 32<=ord(c)<127 else "?" for c in t).strip()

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

report={}
for name,path in IMAGES:
    data=open(path,'rb').read()
    base = U.find_fd(data, 0x3fe000)
    fv_len = struct.unpack_from('<Q', data, base+32)[0]
    files = U.parse_fv(data[base:base+fv_len])
    print("="*72); print(name, "files:", len(files))
    # per-file: collect all bytes with provenance
    hits=[]          # token hits with file attribution
    setup_files=[]   # files whose utf16 strings look like setup prompts
    raw_files=[]
    for f in files:
        if f.type in ("RAW","PAD"):
            raw_files.append((f.guid,f.ui_name,f.type,len(f.data)))
            continue
        # flatten this file's sections into one buffer with section map
        buf=bytearray(); smap=[]
        for s in f.walk_sections():
            if s.data:
                smap.append((len(buf), len(s.data), s.type, s.guid))
                buf.extend(s.data)
        buf=bytes(buf)
        # utf16 string inventory for this file
        strs = utf16_strings(buf, 6)
        prompt_like = [s for _,s in strs if re.search(r"(?i)(pcie|pci express|aspm|port|mmio|4g|resiz|oprom|expansion rom|link|perst|smmu|soc config|system manager|bandwidth|payload|timeout|64-bit|window|root|hot|sriov|dpc|acs|native|control|iommu|setup|configuration|watchdog|restore|voltage|power|onboard|usb|sata|nvme|network|console|serial|tpm|secure|boot|password|admin|user|default|optimized|standard|features|platform|memory|cpu|acpi|smbios|pci sub|advanced|chipset|north|south|integrated|peripheral|super i/o|hardware monitor|quiet|logo|language|date|time)", s)]
        if prompt_like:
            setup_files.append({"guid":f.guid,"ui":f.ui_name,"type":f.type_name,
                                "n_strings":len(prompt_like),
                                "sample":prompt_like[:40]})
        # token attribution
        for tok in TOKENS:
            for enc,needle in (("u16",tok.encode("utf-16-le")),("ascii",tok.encode())):
                pos=buf.find(needle)
                while pos!=-1:
                    snip = ctx16(buf,pos) if enc=="u16" else ctxa(buf,pos)
                    hits.append({"tok":tok,"enc":enc,"file":f.guid,"ui":f.ui_name,
                                 "ftype":f.type_name,"off":pos,"snip":snip[:120]})
                    pos=buf.find(needle,pos+1)
                    if sum(1 for h in hits if h["tok"]==tok and h["enc"]==enc)>=4: break
    report[name]={"files":len(files),"hits":hits,"setup_files":setup_files,"raw_files":raw_files}
    # summary
    seen=set()
    print(" tokens -> owning files:")
    for h in hits:
        k=(h["tok"],h["enc"],h["file"])
        if k in seen: continue
        seen.add(k)
        print("   %-22s %-5s %-38s ui=%-28s off=%#x" % (h["tok"],h["enc"],h["file"][:36],h["ui"][:28],h["off"]))
    print(" setup-ish files:", len(setup_files))
    for sf in setup_files:
        print("   ", sf["guid"][:36], "ui=",sf["ui"], "n=",sf["n_strings"])
    print(" raw/pad files:", raw_files)

with open(r"C:\Projects\_scratch\fwattr-report.json","w") as fh:
    json.dump(report,fh,indent=1)
print("wrote fwattr-report.json")