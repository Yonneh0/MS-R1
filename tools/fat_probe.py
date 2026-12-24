#!/usr/bin/env python3
"""Probe a raw disk image for FAT partitions, list files, carve SKY1*/Image* + md5."""
import struct, sys, os, hashlib

IMG = r'C:\Projects\MS-R1\ref\20260419-UpdateNPUSupport\linux-fs-20260429-001\linux-fs-20260429.sdcard'
OUT = r'C:\Projects\MS-R1\ref\extracted'
os.makedirs(OUT, exist_ok=True)

f = open(IMG, 'rb')

def rd(off, n):
    f.seek(off); return f.read(n)

def parse_mbr():
    b = rd(0, 512)
    parts = []
    if b[510:512] == b'\x55\xAA':
        for i in range(4):
            e = b[446+16*i:462+16*i]
            typ = e[2]
            lba = struct.unpack('<I', e[8:12])[0]
            cnt = struct.unpack('<I', e[12:16])[0]
            if typ and cnt:
                parts.append((f'mbr{i}:type=0x{typ:02x}', lba*512, cnt*512))
    gpt = rd(512, 92)
    if gpt[:8] == b'EFI PART':
        enter_lba = struct.unpack('<Q', gpt[72:80])[0]
        cnt = struct.unpack('<I', gpt[80:84])[0]
        esz = struct.unpack('<I', gpt[84:88])[0]
        for i in range(min(cnt, 128)):
            e = rd(enter_lba*512 + i*esz, esz)
            if e[:16] == b'\x00'*16: continue
            name = e[56:128].decode('utf-16-le', 'ignore').split('\x00')[0]
            lba = struct.unpack('<Q', e[32:40])[0]
            clba = struct.unpack('<Q', e[40:48])[0]
            parts.append((f'gpt{i}:{name}', lba*512, clba*512))
    return parts

def try_fat(base):
    b = rd(base, 512)
    if b[510:512] != b'\x55\xAA': return None
    bps = struct.unpack('<H', b[11:13])[0]
    if bps not in (512, 1024, 2048, 4096): return None
    spc = b[13]; resv = struct.unpack('<H', b[14:16])[0]
    nfats = b[16]; rootent = struct.unpack('<H', b[17:19])[0]
    tot16 = struct.unpack('<H', b[19:21])[0]
    sec0 = struct.unpack('<H', b[480:482])[0]
    fatid = b[82:90]
    if spc == 0 or spc > 128 or nfats == 0 or nfats > 2 or resv == 0 or resv > 65535:
        return None
    if fatid.startswith(b'FAT32'):
        spf = struct.unpack('<I', b[36:40])[0]
        tot32 = struct.unpack('<I', b[40:44])[0]
        rootcl = struct.unpack('<I', b[44:48])[0]
        total = tot32 or sec0
        if spf == 0 or total == 0 or rootcl < 2: return None
        return dict(kind='FAT32', bps=bps, spc=spc, resv=resv, nfats=nfats, spf=spf,
                    rootcl=rootcl, total=total, data=(resv + nfats*spf))
    elif b[54:62] in (b'FAT16   ', b'FAT12   ') or b[3:11] in (b'MSWIN4.1', b'MSDOS5.0'):
        spf = struct.unpack('<H', b[24:26])[0]
        total = tot16 or sec0
        if spf == 0 or rootent == 0: return None
        return dict(kind=(b[54:62] or fatid).decode().strip(), bps=bps, spc=spc, resv=resv,
                    nfats=nfats, spf=spf, rootcl=None, rootsec=(rootent*32 + bps - 1)//bps,
                    rootent=rootent, total=total, data=(resv + nfats*spf))
    return None

def fat_chain(fs, cl):
    """yield cluster numbers"""
    seen = set()
    bps = fs['bps']
    if fs['kind'] == 'FAT32':
        while cl >= 2 and cl not in seen:
            seen.add(cl)
            yield cl
            off = fs['resv'] * bps + (cl * 4)
            v = struct.unpack('<I', rd(fs['base'] + off, 4))[0] & 0x0FFFFFFF
            cl = v
    else:
        while cl >= 2 and cl not in seen:
            seen.add(cl)
            yield cl
            off = fs['resv'] * bps + (cl * 2)
            v = struct.unpack('<H', rd(fs['base'] + off, 2))[0]
            cl = v

def cluster_off(fs, cl):
    return fs['base'] + (fs['data'] + (cl - 2) * fs['spc']) * fs['bps']

def list_dir(fs, start_clusters, label):
    out = []
    for cstart in start_clusters:
        for cl in fat_chain(fs, cstart):
            d = rd(cluster_off(fs, cl), fs['bps'] * fs['spc'])
            for i in range(0, len(d), 32):
                e = d[i:i+32]
                if e[0] == 0x00: break
                if e[0] in (0xE5, 0x0F):
                    continue
                attr = e[11]
                if attr == 0x0F: continue
                name = e[11-11:11].decode('ascii', 'ignore')
                stem = e[0:8].decode('ascii', 'ignore').rstrip()
                ext = e[8:11].decode('ascii', 'ignore').rstrip()
                fn = (stem + ('.' + ext if ext else ''))
                clh = struct.unpack('<H', e[20:22])[0]
                cl = struct.unpack('<H', e[26:28])[0] | (clh << 16)
                size = struct.unpack('<I', e[28:32])[0]
                out.append((label, fn, size, cl))
    return out

def carve(fs, cl, size, path):
    with open(path, 'wb') as o:
        left = size
        for c in fat_chain(fs, cl):
            n = min(left, fs['bps'] * fs['spc'])
            o.write(rd(cluster_off(fs, c), n))
            left -= n
            if left <= 0: break
        return left == 0

parts = parse_mbr()
print(f'image={IMG}')
print(f'partitions={len(parts)}')
hits = []
for (lbl, off, size) in parts:
    fs = try_fat(off)
    if not fs:
        # scan first 64MB of partition region for a FAT boot sector
        found = None
        for probe in range(0, min(size, 64 << 20), 512):
            if try_fat(off + probe):
                found = off + probe; break
        if found is None: continue
        fs = try_fat(found); off = found
    fs['base'] = off
    print(f'{lbl} @ {off}: {fs["kind"]} sectors={fs["total"]} bytes~{fs["total"]*fs["bps"]>>20}MB')
    if fs['kind'] == 'FAT32':
        entries = list_dir(fs, [fs['rootcl']], lbl)
    else:
        # FAT16 fixed root
        d = rd(off + fs['data'] * 0 + fs['rootsec'] * fs['bps'], fs['rootent'] * 32)
        entries = []
        for i in range(0, len(d), 32):
            e = d[i:i+32]
            if e[0] == 0: break
            if e[11] == 0x0F: continue
            stem = e[0:8].decode('ascii', 'ignore').rstrip()
            ext = e[8:11].decode('ascii', 'ignore').rstrip()
            if not stem: continue
            fn = stem + ('.' + ext if ext else '')
            cl = struct.unpack('<H', e[26:28])[0]
            size2 = struct.unpack('<I', e[28:32])[0]
            entries.append((lbl, fn, size2, cl))
    for (l2, fn, sz, cl) in entries[:60]:
        print(f'  {fn:<26} {sz:>12}  cl={cl}')
    for (l2, fn, sz, cl) in entries:
        if fn.upper().startswith('SKY1') or fn.upper() in ('IMAGE', 'IMAGE.SAFE'):
            hits.append((fs, fn, sz, cl, l2))

print(f'\ncarving {len(hits)} interesting files -> {OUT}')
for (fs, fn, sz, cl, l2) in hits:
    if sz == 0: continue
    dest = os.path.join(OUT, f'{l2}__{fn}')
    ok = carve(fs, cl, sz, dest)
    h = hashlib.md5(open(dest, 'rb').read()).hexdigest()
    print(f'  {fn} size={sz} carved={ok} md5={h}')
print('DONE')
