#!/usr/bin/env bash
# f1bench.sh - F1 quant A/B: Q4_K_M vs IQ4_XS, t8 vs t7, -ngl 0, p512/n128, r2
# Each arm goes through /root/b60/bq (bench-guard). Exit 75 = refused -> wait 120s, retry (max 3 retries).
set -u
BENCH=/root/b60/build-b1/bin/llama-bench
Q4KM=/root/b60/models/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
IQXS=/root/b60/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
BQ=/root/b60/bq
OUT=/root/b60/f1out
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