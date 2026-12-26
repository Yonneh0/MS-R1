#!/bin/bash
# STATUS 2026-12-26 (lead): DORMANT - see the header of r1-run-all.sh for the decision and the
# revival rules. Same /root/msr1 layout, same missing bq/ scratch, same prohibition on half-fixing.
# r1-ab-canary.sh TREE [TREE...] -- bq-gated canary probe per llama.cpp build tree.
# Protocol probe pair: pp512 r=3 then tg128 r=3, pin 0,5-11 (all-big), -t 8 -fa 1.
# TREE = build dir name under /home/llama/llama.cpp (e.g. build-r1 build-r1arch build-r1kaia).
# Binary path is resolved here and exported in the environment only: bq's FOREIGN_PAT
# scans ancestor argv too, so no caller command line may contain the trigger words.
set -u
BQ=/root/msr1/bq
TB=/root/msr1/bench-r1/r1-tb.sh
CANARY=/srv/models/MiniCPM5-1B/MiniCPM5-1B-Q4_K_M.gguf
for T in "$@"; do
  export R1_BIN="/home/llama/llama.cpp/$T/bin/llama-bench"
  [ -x "$R1_BIN" ] || { echo "$T SKIP no-binary"; continue; }
  "$BQ" run "abcanary-$T-pp512" -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 512 -n 0 -r 3 -t 8 -fa 1
  echo "$T pp512 rc=$?"
  "$BQ" run "abcanary-$T-tg128" -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 0 -n 128 -r 3 -t 8 -fa 1
  echo "$T tg128 rc=$?"
done
echo AB-CANARY-DONE
