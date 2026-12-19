#!/usr/bin/env python3
# gguf-dtype-probe.py — read-only GGUF tensor-info table dumper: counts dtypes overall
# and for name-pattern groups (engram/ple/embeddings). Usage: probe FILE [pattern...]
import struct, sys, collections
DT = {0:"FP32",1:"FP16",2:"BF16",3:"Q4_0",4:"Q4_1",5:"Q5_0",6:"Q5_1",7:"Q8_0",8:"Q8_1",
      9:"Q2_K",10:"Q3_K_S",11:"Q3_K_M",12:"Q3_K_L",13:"Q4_K_S",14:"Q4_K_M",15:"Q5_K_S",
      16:"Q5_K_M",17:"Q6_K",18:"IQ2_XXS",19:"IQ2_XS",20:"Q2_K_S",21:"IQ3_XS",22:"IQ3_XXS",
      23:"IQ1_S",24:"IQ4_NL",25:"IQ3_S",26:"IQ3_M",27:"IQ2_S",28:"IQ2_M",29:"Q4_0_4_4",
      30:"Q4_0_4_8",31:"Q4_0_8_8",32:"Q4_0_4_4",33:"IQ1_M",34:"BF16",35:"Q2_K_XL",
      36:"Q3_K_XL",37:"Q4_K_XL",38:"Q5_K_XL",39:"Q6_K_XL",40:"Q8_K_XL",41:"IQ4_XS"}
def rstr(f):
    l,=struct.unpack("<Q",f.read(8)); b=f.read(l)
    return b.decode("utf-8","replace")
def rval(f,t):
    if t in (0,1): return f.read(1)      # uint8/int8
    if t in (2,3): return f.read(2)      # uint16/int16
    if t in (4,5): return f.read(4)      # uint32/int32
    if t==6: return f.read(4)            # float32
    if t==7: return f.read(1)            # bool
    if t==8: return rstr(f)              # string
    if t==9:                             # array: elem_type u32 + count u64
        et,=struct.unpack("<I",f.read(4))
        n,=struct.unpack("<Q",f.read(8))
        for _ in range(n): rval(f,et)
        return None
    if t in (10,11,12): return f.read(8) # u64/i64/f64
    raise Exception("kv type %d"%t)
fn=sys.argv[1]; pats=[p.lower() for p in sys.argv[2:]] or ["ple","engram","ngram","embedding"]
f=open(fn,"rb")
if f.read(4)!=b"GGUF": sys.exit("not GGUF")
ver,=struct.unpack("<I",f.read(4))
nt,nkv=struct.unpack("<QQ",f.read(16))
# collect kv keys of interest while skipping
KLOOK=("ple","gram","mtp","engram","nextn","offload","tensor_type","expert")
kvs={}
for _ in range(nkv):
    k=rstr(f); t,=struct.unpack("<I",f.read(4))
    kl=k.lower()
    if any(x in kl for x in KLOOK): kvs[k]=repr(rval(f,t))[:80]
    else: rval(f,t)
groups=collections.defaultdict(lambda: collections.Counter())
overall=collections.Counter()
samples=collections.defaultdict(list)
huge=[]
for _ in range(nt):
    name=rstr(f)
    nd,=struct.unpack("<I",f.read(4))
    dims=[struct.unpack("<Q",f.read(8))[0] for _ in range(nd)]
    dt,=struct.unpack("<I",f.read(4))
    f.read(8)
    prod=1
    for d in dims: prod*=d
    if prod>5e7: huge.append((prod,dt,name,dims))
    overall[dt]+=1
    dtn=DT.get(dt,str(dt))
    low=name.lower()
    for p in pats:
        if p in low:
            groups[p][dtn]+=1
            if len(samples[(p,dtn)])<2: samples[(p,dtn)].append("%s %s"%(name,dims))
print("file=%s version=%d n_tensors=%d"%(fn,ver,nt))
print("OVERALL dtype-id:count:", dict(overall))
print("KV keys of interest:")
for k,v in sorted(kvs.items()): print("  %s = %s"%(k,v))
huge.sort(reverse=True)
print("TENSERS >5e7 elements (top 15): prod dtype_id name dims")
for prod,dt,name,dims in huge[:15]: print("  %12d id=%-3s %s %s"%(prod,dt,name,dims))
for p in pats:
    if groups[p]:
        print("PATTERN '%s': %s"%(p,dict(groups[p])))
        for (pp,d),s in samples.items():
            if pp==p:
                for ex in s[:1]: print("   e.g. %s"%ex)
