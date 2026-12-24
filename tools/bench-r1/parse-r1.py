#!/usr/bin/env python3
"""parse-r1.py OUTDIR -- aggregate the R1 battery.
Spec: manifest.jsonl zipped with [perf] lines (same semantics as X1 parse-spec.ps1:
Drop=1 first rep, warm mean of decode/AL/width=drafted/rounds).
Targets: llama-bench stdout tables from /root/benchruns/<id>/stdout.log for ids
containing the run stamp.
"""
import json, re, sys, os, statistics as st
from collections import defaultdict

OUT = sys.argv[1]
drop = 1

def mean_sd(vals):
    vals = [v for v in vals if v is not None]
    if not vals:
        return None
    m = sum(vals) / len(vals)
    s = st.stdev(vals) if len(vals) > 1 else 0.0
    return (m, s)

# ---------- spec ----------
perf = defaultdict(list)
pat = re.compile(r'\[perf\].*gen=\d+ decode=([\d.]+) t/s')
pat2 = re.compile(r'spec acc=([\d.]+) \((\d+)/(\d+) drafted, (\d+) rounds\)')
for f in sorted(os.listdir(OUT)):
    if not (f.startswith('srv-') and f.endswith('.err')):
        continue
    with open(os.path.join(OUT, f), encoding='utf-8', errors='replace') as fh:
        for line in fh:
            m = pat.search(line)
            if not m:
                continue
            dec = float(m.group(1))
            al = wd = None
            m2 = pat2.search(line)
            if m2:
                al = float(m2.group(1))
                rd = int(m2.group(4))
                if rd > 0:
                    wd = int(m2.group(3)) / rd
            perf[f].append((dec, al, wd))

rows = []
idx = defaultdict(int)
for line in open(os.path.join(OUT, 'manifest.jsonl'), encoding='utf-8'):
    o = json.loads(line)
    srv = o['srvlog']
    i = idx[srv]
    if i >= len(perf[srv]):
        print('WARN no perf line for', o['tag'], o['arm'], o['domain'], 'rep', o['rep'])
        continue
    d, al, wd = perf[srv][i]
    idx[srv] += 1
    rows.append((o['tag'], o['arm'], o['domain'], int(o['rep']), d, al, wd))

spec = defaultdict(dict)
for tag, arm, dom, rep, d, al, wd in rows:
    if rep <= drop:
        continue
    spec[(tag, arm)].setdefault(dom, {'d': [], 'al': [], 'wd': []})
    g = spec[(tag, arm)][dom]
    g['d'].append(d)
    if al is not None:
        g['al'].append(al)
    if wd is not None:
        g['wd'].append(wd)

print('===== SPEC =====')
for key in sorted(spec):
    tag, arm = key
    cells = []
    means = []
    for dom in ('math', 'prose', 'code'):
        g = spec[key].get(dom)
        if not g:
            cells.append(dom + ':-')
            continue
        m = mean_sd(g['d'])
        means.append(m[0])
        al = mean_sd(g['al'])
        wd = mean_sd(g['wd'])
        cells.append('%s:%.1f±%.1f AL%.2f W%.2f' % (dom, m[0], m[1],
                       al[0] if al else float('nan'), wd[0] if wd else float('nan')))
    mm = sum(means) / len(means) if means else float('nan')
    print('%s %s  mean=%.1f  %s' % (tag, arm, mm, '  '.join(cells)))

# ---------- targets ----------
print('===== TARGETS =====')
runs_root = '/root/benchruns'
stamp = os.path.basename(OUT)
for rid in sorted(os.listdir(runs_root)):
    full = os.path.join(runs_root, rid)
    if stamp not in rid or not os.path.isdir(full):
        continue
    log = os.path.join(full, 'stdout.log')
    if not os.path.exists(log):
        continue
    out = []
    for line in open(log, encoding='utf-8', errors='replace'):
        if '|' not in line or ('±' not in line and '+/-' not in line):
            continue
        # llama-bench row: | model | size | params | test-n | test-t | ... | <test> | <value> | <sd> |
        cells = [c.strip() for c in line.split('|') if c.strip()]
        if len(cells) < 3:
            continue
        test, val, sd = cells[-3], cells[-2], cells[-1]
        if re.match(r'^(pp|tg)\d+', test):
            out.append('%s %s ± %s' % (test, val, sd))
    if out:
        print('--- %s' % rid)
        for o in out:
            print('   ', o)
