import re,sys
def tables(path):
    data=open(path,'rb').read()
    out={}
    for m in re.finditer(rb'(DSDT|SSDT|MCFG|IORT|APIC)', data):
        sig=m.group(1).decode()
        off=m.start()
        try:
            ln=int.from_bytes(data[off+4:off+8],'little')
        except Exception:
            continue
        if 40 < ln < 2_000_000:
            blob=data[off:off+ln]
            if sig=='DSDT':
                out.setdefault(sig,[]).append((off,ln,blob))
    return out
for p in sys.argv[1:]:
    print('====',p)
    t=tables(p)
    for sig,lst in t.items():
        for off,ln,blob in lst:
            has_tzgt=b'tzgt' in blob
            has_TZGT=b'TZGT' in blob
            oem=blob[10:26].split(b'\x00')[0].decode('ascii','replace')
            rev=int.from_bytes(blob[8:12],'little')
            print(f'  {sig} off 0x{off:x} len {ln} rev {rev} oem {oem!r} tzgt={has_tzgt} TZGT={has_TZGT}')
            if has_tzgt:
                for m in re.finditer(rb'tzgt', blob):
                    s=max(0,m.start()-48); print('    ctx:', ''.join(chr(c) if 32<=c<127 else '.' for c in blob[s:m.start()+24]))
