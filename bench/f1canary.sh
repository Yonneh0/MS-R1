#!/usr/bin/env bash
# f1canary.sh - F1 canary arm (FIRST arm only): f1-q4km-t8 via bq.
# BQ_STRICT=1, per-arm timeout 120s, taskset big-cores 0,1,6-11, build-b1 canonical.
# Prints the t/s table tail so whoever runs it can sanity-check magnitude (~5-15 t/s tg)
# BEFORE the remaining arms (f1rest.sh) are launched.
set -u
BENCH=/root/msr1/build-b1/bin/llama-bench
Q4KM=/root/msr1/models/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
# POC-MODEL-GATE (operator 2026-12-22): Qwen4-35B is proof-of-concept only — no benchmark runs
# on it. Refuse a resolved 35B model path unless POC_QWEN4_OK=1 is set deliberately (logged then).
case "${Q4KM}" in
  *Qwen4-35B*)
    if [ "${POC_QWEN4_OK:-0}" = 1 ]; then
      printf 'poc  POC-MODEL-GATE: POC_QWEN4_OK=1 override ACTIVE — Qwen4-35B run intentional, NOT comparable to canary data: %s\n' "${Q4KM}" >&2
    else
      printf 'POC-MODEL-GATE: Qwen4-35B is proof-of-concept only (operator 2026-12-22) — no benchmark runs. Set POC_QWEN4_OK=1 to override deliberately.\n' >&2
      exit 3
    fi
    ;;
esac
BQ=/root/msr1/bq
OUT=/root/msr1/f1out
mkdir -p "$OUT"
export BQ_STRICT=1
"$BQ" run f1-q4km-t8 -- timeout 120 taskset -c 0,1,6-11 "$BENCH" -m "$Q4KM" -ngl 0 -p 512 -n 128 -r 2 -t 8 > "$OUT/f1-q4km-t8.bq.out" 2>&1
rc=$?
echo "$(date -u +%FT%TZ) ARM f1-q4km-t8 canary exit=$rc" >> "$OUT/arms.log"
echo "CANARY_RC=$rc"
echo "--- bq out tail ---"; tail -4 "$OUT/f1-q4km-t8.bq.out"
d=$(ls -dt /root/benchruns/*-f1-q4km-t8 2>/dev/null | head -1)
echo "--- stdout.log ($d) ---"; [ -n "$d" ] && tail -15 "$d/stdout.log" 2>/dev/null
