#!/bin/sh
# per-core-class clpeak CPU-backend run: the A720 (big) and A520 (little) contribution to the MT int8
# matrix figure in docs/platform/performance-scoreboard.md §2.
#
# LOGICAL IDS (docs/platform/cpu-cache.md §5, read from midr_el1 + topology/core_id, NOT from DT node
# order — the two differ on this platform): little = logical 1-4, big = logical 0 and 5-11.
# The four cores sampled below are one little core and three big ones, which is enough to separate the
# classes: SVE SMMLA int8 ST came back 2.66 TOPS on logical 0 and 11, 2.35 on logical 5 (a derated
# cpufreq domain, not a different class), and 459 GOPS on logical 2 — 5.8x raw, 4.0x per GHz at the
# 2.6 / 1.8 GHz ceilings, which is the per-clock row of the scoreboard.
#
# PROOF THE PIN WORKS: clpeak's own header under affinity reads "Cores: 12 threads / 12 cores, 1
# usable". If a run prints "12 usable", the pin did not take and the numbers are machine-wide.
#
# USAGE: clpeak-percore.sh STAMP       -> /usr/src/msr1-bench/clpeak-percore-STAMP.txt
# This taskset has no -f option; `taskset -fc 0-11` fails with "invalid option" and writes an empty
# section, so the unipolar case runs clpeak with no affinity mask at all.
STAMP="$1"
[ -n "$STAMP" ] || { echo "usage: $0 STAMP" >&2; exit 2; }
OUT=/usr/src/msr1-bench/clpeak-percore-$STAMP.txt
for c in all 0 2 5 11; do
  echo "=== core=$c  taskset=$( [ "$c" = all ] && echo none || echo "-c $c" )  $(date -u +%T)" | tee -a "$OUT"
  if [ "$c" = all ]; then clpeak --cpu; else taskset -c "$c" clpeak --cpu; fi >> "$OUT" 2>&1
done
echo "DONE $(date -u +%T)" | tee -a "$OUT"
