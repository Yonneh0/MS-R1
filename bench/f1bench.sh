#!/usr/bin/env bash
# f1bench.sh - F1 quant A/B: Q4_K_M vs IQ4_XS, t8 vs t7, -ngl 0, p512/n128, r2
# Each arm goes through /root/msr1/bq (bench-guard). Exit 75 = refused -> wait 120s, retry (max 3 retries).
set -u
BENCH=/root/msr1/build-b1/bin/llama-bench
Q4KM=/root/msr1/models/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
IQXS=/root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
# POC-MODEL-GATE (operator 2026-12-22): Qwen4-35B is proof-of-concept only — no benchmark runs
# on it. Refuse a resolved 35B model path unless POC_QWEN4_OK=1 is set deliberately (logged then).
for _poc_m in "${Q4KM}" "${IQXS}"; do
  case "${_poc_m}" in
    *Qwen4-35B*)
      if [ "${POC_QWEN4_OK:-0}" = 1 ]; then
        printf 'poc  POC-MODEL-GATE: POC_QWEN4_OK=1 override ACTIVE — Qwen4-35B run intentional, NOT comparable to canary data: %s\n' "${_poc_m}" >&2
      else
        printf 'POC-MODEL-GATE: Qwen4-35B is proof-of-concept only (operator 2026-12-22) — no benchmark runs. Set POC_QWEN4_OK=1 to override deliberately.\n' >&2
        exit 3
      fi
      ;;
  esac
done
BQ=/root/msr1/bq
OUT=/root/msr1/f1out
mkdir -p "$OUT"

run_arm() {
  name="$1"; model="$2"; t="$3"; attempt=1; rc=0
  while :; do
    "$BQ" run "$name" -- taskset -c 0,1,6-11 "$BENCH" -m "$model" -ngl 0 -p 512 -n 128 -r 2 -t "$t" > "$OUT/$name.bq.out" 2>&1
    rc=$?
    if [ "$rc" -eq 75 ] && [ "$attempt" -le 3 ]; then
      echo "$(date -u +%FT%TZ) ARM $name attempt $attempt REFUSED exit=75; retry in 120s" >> "$OUT/arms.log"
      sleep 120
      attempt=$((attempt+1))
      continue
    fi
    echo "$(date -u +%FT%TZ) ARM $name attempt $attempt exit=$rc" >> "$OUT/arms.log"
    break
  done
}

run_arm f1-q4km-t8  "$Q4KM" 8
run_arm f1-q4km-t7  "$Q4KM" 7
run_arm f1-iq4xs-t8 "$IQXS" 8
run_arm f1-iq4xs-t7 "$IQXS" 7
echo "$(date -u +%FT%TZ) ALLDONE" >> "$OUT/arms.log"
