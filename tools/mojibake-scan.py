# debug-runs.py - show non-ASCII runs in suspect files (ASCII-only source).
import io, re, sys
RUN = re.compile(r'[^\x00-\x7F]+')
for f in sys.argv[1:]:
    try:
        t = io.open(f, 'r', encoding='utf-8', newline='').read()
    except Exception as e:
        print(f, 'READ-FAIL', e); continue
    runs = RUN.findall(t)
    uniq = {}
    for r in runs:
        uniq[r] = uniq.get(r, 0) + 1
    print('==', f, '(%d runs, %d unique)' % (len(runs), len(uniq)))
    for r, c in sorted(uniq.items(), key=lambda kv: -kv[1])[:12]:
        cps = ' '.join('U+%04X' % ord(ch) for ch in r)
        enc = ''
        try:
            fixed = r.encode('cp1252').decode('utf-8')
            enc = ' -> REPAIRABLE as ' + ' '.join('U+%04X' % ord(ch) for ch in fixed)
        except Exception as e:
            enc = ' -> not repairable (%s)' % type(e).__name__
        print('   x%d [%s] %s' % (c, cps, enc))
