#!/usr/bin/env python3
"""Gate: find mojibake (UTF-8 bytes that were decoded as cp1252) in tracked text files.

    python3 tools/mojibake-scan.py            # gate: all tracked text files; exit 1 on findings
    python3 tools/mojibake-scan.py --all      # same, but also dump benign non-ASCII runs
    python3 tools/mojibake-scan.py FILE...    # same gate over those files, with every run dumped

WHY THIS REWRITE EXISTS. The first version was a debug dump: it scanned ONLY the files named on the
command line and always exited 0. So the bare `python tools/mojibake-scan.py` - which this repo's
own docs told people to run as the encoding check - opened no files at all, printed nothing, and
returned success for any tree, mangled or not. Silence from it proved nothing. Any "encoding clean"
reading recorded before this rewrite is void; re-run it.

DETECTION. A non-ASCII run is SUSPECT if `run.encode('cp1252').decode('utf-8')` succeeds and yields
different text: that round-trip is exactly what double-encoded UTF-8 is, e.g. an em dash stored as
"â€"". Ordinary legitimate non-ASCII does not survive it - "—" re-encodes to b'\x97', which is not
valid UTF-8, so real em dashes, §, → and CJK are never flagged here. Suspects are printed as
file:line with the codepoints, so a human can confirm rather than trust the heuristic.

EXIT CODES. 0 clean · 1 suspects found · 2 could not enumerate files (no git, or nothing to scan).
The verdict is the same in either mode: non-zero means the named files carry a suspect run, so the
per-file form is usable as a pre-commit check on exactly what you edited.
"""
import io
import os
import re
import subprocess
import sys


def _force_utf8_stdout():
    """The findings ARE non-ASCII, so printing them can crash on a cp1252 console - and a tool that
    dies halfway through its own report is exactly the failure mode this repo keeps hitting
    (console rendering is not file corruption). Never let the display decide the verdict."""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding='utf-8', errors='replace')
        except Exception:                                     # noqa: BLE001 - older/redirected streams
            pass


RUN = re.compile(r'[^\x00-\x7F]+')
# A file may document mojibake (tools/repair-mojibake.py shows what the signature looks like). Such
# a line carries `mojibake-allow` and is counted separately - visible in the summary, never silent.
ALLOW = 'mojibake-allow'
ALLOWED = []
EXTS = {'.md', '.py', '.sh', '.c', '.h', '.rs', '.txt', '.dts', '.dtsi', '.ini', '.cfg', '.conf',
        '.json', '.yaml', '.yml', '.toml', '.mk', '.service', '.patch', '.edit'}
NAMES = {'Makefile', 'Kconfig', 'README', 'LICENSE', '.gitignore', '.gitattributes'}
MAX_BYTES = 2 << 20


def tracked_files():
    """`git ls-files` - the tracked tree, not the working-directory litter."""
    try:
        out = subprocess.run(['git', 'ls-files', '-z'], capture_output=True, check=True).stdout
    except Exception as e:                                    # noqa: BLE001 - report, never guess
        sys.stderr.write('cannot enumerate tracked files (%s)\n' % e)
        return None
    return [p.replace('\0', '/') for p in out.decode('utf-8', 'replace').split('\0') if p]


def in_scope(path):
    base = os.path.basename(path)
    return os.path.splitext(path)[1].lower() in EXTS or base in NAMES


def suspect(run):
    """Return the repaired text if `run` looks like UTF-8 read as cp1252, else None."""
    try:
        fixed = run.encode('cp1252').decode('utf-8')
    except Exception:                                         # noqa: BLE001 - that means "not mojibake"
        return None
    return fixed if fixed != run else None


def scan(path, dump_benign):
    """-> (n_suspects, lines_to_print)"""
    try:
        if os.path.getsize(path) > MAX_BYTES:
            return 0, ['%s: SKIP over %d B' % (path, MAX_BYTES)]
        raw = open(path, 'rb').read()
    except Exception as e:                                    # noqa: BLE001
        return 1, ['%s: READ-FAIL %s' % (path, e)]
    enc = 'utf-8'
    try:
        text = raw.decode('utf-8')
    except UnicodeDecodeError:
        # Not mojibake - a different encoding. UTF-16 captures (Windows tooling, some firmware
        # dumps) are scanned as-is; anything else is reported and skipped, never counted against
        # the tree.
        for alt in ('utf-16', 'utf-16-le', 'utf-16-be'):
            try:
                text = raw.decode(alt)
                enc = alt
                break
            except Exception:                                 # noqa: BLE001
                continue
        else:
            return 0, ['%s: SKIP not utf-8/utf-16 (binary?)' % path]
    note = [] if enc == 'utf-8' else ['%s: scanned as %s' % (path, enc)]
    bad, lines, shown = 0, [], 0
    for lineno, line in enumerate(text.splitlines(), 1):
        if ALLOW in line:
            ALLOWED.append('%s:%d' % (path, lineno))
            continue
        for m in RUN.finditer(line):
            run = m.group(0)
            fixed = suspect(run)
            if fixed:
                bad += 1
                lines.append('%s:%d: %s  [%s] -> probably "%s" [%s]'
                             % (path, lineno, run,
                                ' '.join('U+%04X' % ord(c) for c in run), fixed,
                                ' '.join('U+%04X' % ord(c) for c in fixed)))
            elif dump_benign:
                shown += 1
                if shown <= 3:
                    lines.append('%s:%d: (benign non-ASCII) %s [%s]'
                                 % (path, lineno, run, ' '.join('U+%04X' % ord(c) for c in run)))
    return bad, note + lines


def main(argv):
    _force_utf8_stdout()
    dump = False
    args = []
    for a in argv:
        if a == '--all':
            dump = True
        elif a in ('-h', '--help'):
            sys.stdout.write(__doc__)
            return 0
        else:
            args.append(a)

    if args:                                                  # explicit files = original debug dump
        dump = True
        targets = args
    else:
        targets = tracked_files()
        if targets is None:
            return 2
        targets = [p for p in targets if in_scope(p)]
        if not targets:
            sys.stderr.write('no tracked text files found to scan\n')
            return 2

    total = 0
    for path in targets:
        bad, lines = scan(path, dump)
        total += bad
        for l in lines:
            print(l)
    label = 'file(s)' if args else 'tracked text file(s)'
    if ALLOWED:
        print('allowed, documented examples: %s' % ', '.join(sorted(ALLOWED)))
    if total:
        print('MOJIBAKE: %d suspect run(s) in %d %s scanned' % (total, len(targets), label))
        return 1
    print('clean: %d %s scanned, 0 suspect runs' % (len(targets), label))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
