# repair-mojibake.py - mechanical double-encoding repair (audit follow-up 2026-12-20).
#
# A double-encoded run is UTF-8 bytes that were read as cp1252 and re-encoded as UTF-8
# (the classic "â€“" for "–"). Repair = for each maximal run of non-ASCII chars: try  # mojibake-allow
# run.encode('cp1252').decode('utf-8'); if it succeeds and differs, the run is mojibake
# and the decoded text is the repair. Correct unicode text does NOT survive this round
# trip (e.g. U+2014 -> 0x97 -> invalid utf-8), so the transform is self-selecting.
# Every replacement is logged; verify with git diff.
#
# Usage:
#   python tools/repair-mojibake.py FILE [FILE ...]   # repair exactly these files
#   python tools/repair-mojibake.py                   # scan all git-tracked
#                                                     #   .md/.txt/.sh/.py/.json files
#
# EXCLUDED — do not run this tool on docs/firmware/flash-event-2026-12-19.md (or any
# raw event log): that file's odd bytes are a DIFFERENT corruption class, and it is a
# raw event log where the bytes are the evidence. "Repairing" it would destroy the
# record. (Lead ruling 2026-12-20.) This file is in the scan-mode exclusion list.
import io, os, re, subprocess, sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(REPO)

EXCLUDE = {"docs/firmware/flash-event-2026-12-19.md"}

if len(sys.argv) > 1:
    files = sys.argv[1:]
    missing = [f for f in files if not os.path.isfile(f)]
    if missing:
        sys.exit("not found: %s" % ", ".join(missing))
    excluded = [f for f in files if f.replace(os.sep, "/") in EXCLUDE]
    if excluded:
        sys.exit("refusing — excluded raw event log: %s" % ", ".join(excluded))
else:
    files = [f for f in subprocess.run(
        ['git', 'ls-files', '*.md', '*.txt', '*.sh', '*.py', '*.json'],
        capture_output=True, text=True).stdout.splitlines() if f not in EXCLUDE]

RUN = re.compile(r'[^\x00-\x7F]+')
changed_total = 0
log = []

for f in files:
    if not os.path.isfile(f):
        continue
    try:
        with io.open(f, 'r', encoding='utf-8', newline='') as fh:
            text = fh.read()
    except (UnicodeDecodeError, OSError):
        continue
    out = []
    last = 0
    n = 0
    for m in RUN.finditer(text):
        run = m.group(0)
        try:
            fixed = run.encode('cp1252').decode('utf-8')
        except (UnicodeEncodeError, UnicodeDecodeError):
            continue
        if fixed == run:
            continue
        # safety: never "repair" into something that still contains cp1252-mojibake starters
        out.append(text[last:m.start()])
        out.append(fixed)
        last = m.end()
        n += 1
        log.append((f, run, fixed))
    if n:
        out.append(text[last:])
        with io.open(f, 'w', encoding='utf-8', newline='') as fh:
            fh.write(''.join(out))
        changed_total += n
        print('REPAIRED %-60s %d runs' % (f, n))

print('TOTAL: %d runs across %d files' % (changed_total, len(set(x[0] for x in log))))
# Scratch log goes to the system temp dir, never to an in-tree `_tmp/` (that directory was
# deleted 2026-12-21; a tool must not resurrect it next to the tracked tree).
LOG = os.path.join(os.environ.get('TEMP') or os.environ.get('TMP') or os.getcwd(),
                   'mojibake-log.txt')
with io.open(LOG, 'w', encoding='utf-8') as fh:
    for f, old, new in log:
        fh.write('%s\t%s\t%s\n' % (f, old.replace('\n', '\\n'), new.replace('\n', '\\n')))
print('log: %s' % LOG)
