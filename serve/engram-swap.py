#!/usr/bin/env python3
# engram-swap.py v2 — single-file GGUF = IQ4_XS weights (shard1 data) + Q8_0 engram table.
# Two-pass header sizing so remapped offsets are exact. Usage: engram-swap.py SHARD1 Q8_ENGRAM OUT
import struct, sys, os

def rstr(f):
    l, = struct.unpack("<Q", f.read(8)); return f.read(l)
def wstr(b, s):
    b += struct.pack("<Q", len(s)); b += s; return b
def skip_kv(f, t):
    if t in (0,1,7): f.read(1)
    elif t in (2,3): f.read(2)
    elif t in (4,5,6): f.read(4)
    elif t == 8: rstr(f)
    elif t == 9:
        et, = struct.unpack("<I", f.read(4)); n, = struct.unpack("<Q", f.read(8))
        for _ in range(n): skip_kv(f, et)
    elif t in (10,11,12): f.read(8)
    else: raise Exception("kv type %d" % t)
def read_kv(f, t):
    s = f.tell(); skip_kv(f, t); f.seek(s); v = f.read(f.tell() + 0) if False else None
    f.seek(s); skip_kv(f, t); e = f.tell(); f.seek(s); return f.read(e - s)
def parse(path):
    f = open(path, "rb")
    assert f.read(4) == b"GGUF", path
    ver, = struct.unpack("<I", f.read(4))
    nt, nkv = struct.unpack("<QQ", f.read(16))
    kvs = []
    for _ in range(nkv):
        k = rstr(f); t, = struct.unpack("<I", f.read(4)); kvs.append([k, t, read_kv(f, t)])
    tensors = []
    for _ in range(nt):
        name = rstr(f); nd, = struct.unpack("<I", f.read(4))
        dims = [struct.unpack("<Q", f.read(8))[0] for _ in range(nd)]
        dt, = struct.unpack("<I", f.read(4)); off, = struct.unpack("<Q", f.read(8))
        tensors.append([name, dims, dt, off])
    return ver, kvs, tensors, f.tell()

def header_bytes(ver, kvs, tensors):
    b = b"GGUF" + struct.pack("<I", ver) + struct.pack("<QQ", len(tensors), len(kvs))
    for k, t, v in kvs:
        b = wstr(b, k); b += struct.pack("<I", t); b += v
    for name, dims, dt, off in tensors:
        b = wstr(b, name); b += struct.pack("<I", len(dims))
        for d in dims: b += struct.pack("<Q", d)
        b += struct.pack("<I", dt) + struct.pack("<Q", off)
    return b

m1, q8p, out = sys.argv[1], sys.argv[2], sys.argv[3]
v1, kv1, t1, ds1 = parse(m1)
v2, kv2, t2, ds2 = parse(q8p)
ENGRAM = b"per_layer_token_embd.weight"
t1 = [t for t in t1 if t[0] != ENGRAM]
table = [t for t in t2 if t[0] == ENGRAM]
assert table, "no per_layer_token_embd.weight in q8 file"
wsize = os.path.getsize(m1) - ds1
ALIGN = 32
# GGUF semantics: tensor offsets are RELATIVE to aligned data_start. Layout:
# header -> align -> weights(rel 0) -> align -> q8 table(rel qb).
def algn(x): return (x + ALIGN - 1) // ALIGN * ALIGN
qb = algn(wsize)
tensors = t1 + [[t[0], t[1], t[2], t[3] + qb] for t in table]
hb = header_bytes(v1, kv1, tensors); ds_out = algn(len(hb))
print("hdr=%d data_start=%d wsize=%d table_rel=%d" % (len(hb), ds_out, wsize, qb + table[0][3]))
qsize = os.path.getsize(q8p) - ds2
with open(out, "wb") as o:
    o.write(hb); o.write(b"\0" * (ds_out - len(hb)))
    mf = open(m1, "rb"); mf.seek(ds1)
    rem = wsize
    while rem > 0:
        c = mf.read(min(1 << 24, rem)); o.write(c); rem -= len(c)
    o.write(b"\0" * (qb - wsize))
    qf = open(q8p, "rb"); qf.seek(ds2)
    rem = qsize
    while rem > 0:
        c = qf.read(min(1 << 24, rem)); o.write(c); rem -= len(c)
print("WROTE", out, os.path.getsize(out))
