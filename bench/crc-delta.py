#!/usr/bin/env python3
"""crc-delta.py -- compare a module's required symbol CRCs against the CRCs
exported by the running kernel.

Intended to run ON THE BOARD.

Inputs
  1) <modversions-dump-file>
       output of:  modprobe --dump-modversions /root/nvdriver/kernel-open/nvidia_rs.ko
       one line per referenced symbol:   0xHEX  symbolname
       (the 0x prefix is optional; a __crc_ prefix on the name is tolerated)
  2) <kcrc-file>
       /proc/kallsyms lines for exported CRC symbols, e.g.
         address  t  __crc_symbolname
       the type letter is t/T/r/R/d on the boards seen so far (on some
       aarch64 builds the CRCs appear as 'r'); any letter is accepted.

Output
  one row per referenced symbol:
      MATCH                 kernel exports the symbol with the same CRC
      MISMATCH              kernel exports it, CRC differs (both CRCs shown)
      ABSENT-FROM-RUNNING   kernel does not export it (fatal for module load)
  then a summary line:   MATCH=n MISMATCH=m ABSENT=a

Exit status
  0  only if MISMATCH=0 and ABSENT=0
  1  otherwise
  2  usage / I-O error
"""

import re
import sys

# "0xHEX  symbolname"  (0x optional, hex and name separated by whitespace)
DUMP_RE = re.compile(r'^\s*(?:0x)?([0-9a-fA-F]+)\s+(\S+)\s*$')
# "address <type> __crc_<name>"  (kallsyms style)
KALLSYMS_RE = re.compile(r'^\s*([0-9a-fA-F]+)\s+([A-Za-z])\s+__crc_(\S+)\s*$')


def read_lines(path):
    try:
        with open(path, 'r', errors='replace') as fh:
            return fh.read().splitlines()
    except OSError as exc:
        sys.stderr.write('error: cannot read %s: %s\n' % (path, exc))
        sys.exit(2)


def strip_crc_prefix(name):
    """__crc_foo -> foo (kallsyms and modversions names may differ)."""
    return name[6:] if name.startswith('__crc_') else name


def main(argv):
    if len(argv) != 3:
        sys.stderr.write('usage: %s <modversions-dump-file> <kcrc-file>\n'
                         % (argv[0],))
        return 2
    dump_path, kcrc_path = argv[1], argv[2]

    # --- kernel side: symbol -> (crc-hex-string, kallsyms type letter) -----
    kernel = {}
    skipped = 0
    for line in read_lines(kcrc_path):
        m = KALLSYMS_RE.match(line)
        if m is None:
            if line.strip():
                skipped += 1
            continue
        val, typ, name = m.group(1), m.group(2), strip_crc_prefix(m.group(3))
        if name in kernel:
            if kernel[name][0].lower() != val.lower():
                sys.stderr.write(
                    'warning: duplicate kernel entry for %s '
                    '(keeping 0x%s, ignoring 0x%s)\n'
                    % (name, kernel[name][0], val))
            continue
        kernel[name] = (val, typ)
    if skipped:
        sys.stderr.write('note: %s: %d non-conforming line(s) skipped\n'
                         % (kcrc_path, skipped))

    # --- module side: ordered list of (crc-hex-string, symbol) -------------
    refs = []
    bad = 0
    for line in read_lines(dump_path):
        if not line.strip():
            continue
        m = DUMP_RE.match(line)
        if m is None:
            bad += 1
            sys.stderr.write('warning: unparsed dump line: %r\n' % (line,))
            continue
        refs.append((m.group(1), strip_crc_prefix(m.group(2))))
    if bad:
        sys.stderr.write('warning: %d unparsed line(s) in %s\n'
                         % (bad, dump_path))

    rows = []
    n_match = n_mismatch = n_absent = 0
    for crc, name in refs:
        if name not in kernel:
            rows.append((name, 'ABSENT-FROM-RUNNING', '0x' + crc, '-'))
            n_absent += 1
            continue
        kval = kernel[name][0]
        if int(crc, 16) == int(kval, 16):
            rows.append((name, 'MATCH', '0x' + crc, '0x' + kval))
            n_match += 1
        else:
            rows.append((name, 'MISMATCH', '0x' + crc, '0x' + kval))
            n_mismatch += 1

    if not refs:
        sys.stderr.write('warning: no symbol references parsed from %s\n'
                         % (dump_path,))

    hdr = ('SYMBOL', 'STATUS', 'MODULE_CRC', 'KERNEL_CRC')
    w = [max(len(hdr[i]),
             max((len(r[i]) for r in rows), default=0)) + 2
         for i in range(len(hdr))]
    out = sys.stdout
    out.write(''.join(h.ljust(w[i]) for i, h in enumerate(hdr)).rstrip()
              + '\n')
    for r in rows:
        out.write(''.join(c.ljust(w[i]) for i, c in enumerate(r)).rstrip()
                  + '\n')
    out.write('MATCH=%d MISMATCH=%d ABSENT=%d\n'
              % (n_match, n_mismatch, n_absent))

    sys.stderr.write('# %s: %d referenced symbol(s); %s: %d kernel CRC(s)\n'
                     % (dump_path, len(refs), kcrc_path, len(kernel)))
    return 0 if (n_mismatch == 0 and n_absent == 0) else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))