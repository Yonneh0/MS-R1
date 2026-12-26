#!/bin/bash
# STATUS 2026-12-26 (lead): DORMANT - see the header of r1-run-all.sh for the decision and the
# revival rules. Same /root/msr1 layout, same missing bq/ scratch, same prohibition on half-fixing.
# r1-run2.sh -- phase 2: long-prefill arms (-r 1 only; 30B pp32768 is hours per rep).
set -u
TB=/root/msr1/bench-r1/r1-tb.sh
BQ=/root/msr1/bq
Q4=/srv/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
GXL=/srv/models/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf
RUN=$(cat /root/msr1/bench-r1/RUNSTAMP)
OUT=/root/msr1/bench-r1/out/$RUN
MASTER=$OUT/master.log
mkdir -p "$OUT"
"$BQ" run "$RUN-q4-pp32k"  -- $TB 0,5-11 -m "$Q4"  -ngl 0 -p 32768 -n 0 -r 1 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN q4-pp32k r1 rc=$?" >>$MASTER
if [ -f "$GXL" ]; then
  "$BQ" run "$RUN-gxl-pp32k" -- $TB 0,5-11 -m "$GXL" -ngl 0 -p 32768 -n 0 -r 1 -t 8 -fa 1 >>$MASTER 2>&1
  echo "$RUN gxl-pp32k r1 rc=$?" >>$MASTER
fi
echo PHASE2-DONE >>$MASTER
