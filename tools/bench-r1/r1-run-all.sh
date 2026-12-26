#!/bin/bash
# STATUS 2026-12-26 (lead): DORMANT. Nothing on the board or in this repo invokes it; the llama.cpp
# A/B procedure this encodes is the only copy, so it is kept rather than deleted. The paths below
# name the pre-2026-12-25 /root/msr1 layout AND a scratch tree (bq/, RUNSTAMP, out/) that exists in
# neither place. If revived: root everything at /usr/src/msr1-bench/bench-r1 (the bench home -
# /usr/src/msr1/bench does not exist), hang every path off one variable, create the output dirs, and
# re-verify the canary thresholds before trusting a number. Do not repair paths alone: a script with
# live paths and dead inputs looks alive, which is exactly how the guard's no-op load hid (0214f7a).
# r1-run-all.sh -- master: targets then spec battery, every arm bq-gated.
# Pins: all rows all-big 0,5-11 (board rated ceiling, matches the 20261222 final canary run).
# Ordering: spec battery BEFORE big-model 32K prefill (phase2) - the spec arms are the
# mission's payload; long pp on 30B dense would gate them for a day.
set -u
TB=/root/msr1/bench-r1/r1-tb.sh
SP=/root/msr1/bench-r1/r1-spec-phase.sh
BQ=/root/msr1/bq
CANARY=/srv/models/MiniCPM5-1B/MiniCPM5-1B-Q4_K_M.gguf
Q4=/srv/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
GXL=/srv/models/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf
RUN=$(cat /root/msr1/bench-r1/RUNSTAMP)
OUT=/root/msr1/bench-r1/out/$RUN
MASTER=$OUT/master.log
mkdir -p "$OUT"

# --- canary targets (cheap, full matrix) ---
"$BQ" run "$RUN-canary-pp"    -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 256,512,1024,2048,4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN canary-pp rc=$?" >>$MASTER
"$BQ" run "$RUN-canary-pp32k" -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 32768 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN canary-pp32k rc=$?" >>$MASTER
"$BQ" run "$RUN-canary-ppb4k" -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 2048 -b 4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN canary-ppb4k rc=$?" >>$MASTER
"$BQ" run "$RUN-canary-tgf16" -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 0 -n 128,256,2048 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN canary-tgf16 rc=$?" >>$MASTER
"$BQ" run "$RUN-canary-tgq8"  -- $TB 0,5-11 -m "$CANARY" -ngl 0 -p 0 -n 128,256 -r 3 -t 8 -fa 1 -ctk q8_0 -ctv q8_0 >>$MASTER 2>&1
echo "$RUN canary-tgq8 rc=$?" >>$MASTER

# --- q4 targets except pp32k (phase2) ---
"$BQ" run "$RUN-q4-pp"    -- $TB 0,5-11 -m "$Q4" -ngl 0 -p 256,512,1024,2048,4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN q4-pp rc=$?" >>$MASTER
"$BQ" run "$RUN-q4-ppb4k" -- $TB 0,5-11 -m "$Q4" -ngl 0 -p 2048 -b 4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN q4-ppb4k rc=$?" >>$MASTER
"$BQ" run "$RUN-q4-tgf16" -- $TB 0,5-11 -m "$Q4" -ngl 0 -p 0 -n 128,256,2048 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
echo "$RUN q4-tgf16 rc=$?" >>$MASTER
"$BQ" run "$RUN-q4-tgq8"  -- $TB 0,5-11 -m "$Q4" -ngl 0 -p 0 -n 128,256 -r 3 -t 8 -fa 1 -ctk q8_0 -ctv q8_0 >>$MASTER 2>&1
echo "$RUN q4-tgq8 rc=$?" >>$MASTER

# --- spec battery: the mission payload, before any long-pp ---
for TAG in q4 gxl; do
  if [ "$TAG" = gxl ] && [ ! -f "$GXL" ]; then continue; fi
  for ARM in nospec static3 static7 adaptive; do
    "$BQ" run "$RUN-spec-$TAG-$ARM" -- $SP "$TAG" "$ARM" >>$MASTER 2>&1
    echo "$RUN spec $TAG $ARM rc=$?" >>$MASTER
  done
done

# --- gxl targets except pp32k (phase2); tg2048 kept, it is minutes ---
if [ -f "$GXL" ]; then
  "$BQ" run "$RUN-gxl-pp"    -- $TB 0,5-11 -m "$GXL" -ngl 0 -p 256,512,1024,2048,4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
  echo "$RUN gxl-pp rc=$?" >>$MASTER
  "$BQ" run "$RUN-gxl-ppb4k" -- $TB 0,5-11 -m "$GXL" -ngl 0 -p 2048 -b 4096 -n 0 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
  echo "$RUN gxl-ppb4k rc=$?" >>$MASTER
  "$BQ" run "$RUN-gxl-tgf16" -- $TB 0,5-11 -m "$GXL" -ngl 0 -p 0 -n 128,256,2048 -r 3 -t 8 -fa 1 >>$MASTER 2>&1
  echo "$RUN gxl-tgf16 rc=$?" >>$MASTER
  "$BQ" run "$RUN-gxl-tgq8"  -- $TB 0,5-11 -m "$GXL" -ngl 0 -p 0 -n 128,256 -r 3 -t 8 -fa 1 -ctk q8_0 -ctv q8_0 >>$MASTER 2>&1
  echo "$RUN gxl-tgq8 rc=$?" >>$MASTER
fi
echo ALLDONE >>$MASTER
