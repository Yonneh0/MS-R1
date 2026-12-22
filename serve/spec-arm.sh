#!/bin/bash
# spec-arm.sh LABEL EXTRA... — one llama-cli decode run, fixed prompt, temp 0 (identity-checkable)
set -u
LABEL="$1"; shift
M=/root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
# POC-MODEL-GATE (operator 2026-12-22): Qwen4-35B is proof-of-concept only — no benchmark runs
# on it. Refuse a resolved 35B model path unless POC_QWEN4_OK=1 is set deliberately (logged then).
case "${M}" in
  *Qwen4-35B*)
    if [ "${POC_QWEN4_OK:-0}" = 1 ]; then
      printf 'poc  POC-MODEL-GATE: POC_QWEN4_OK=1 override ACTIVE — Qwen4-35B run intentional, NOT comparable to canary data: %s\n' "${M}" >&2
    else
      printf 'POC-MODEL-GATE: Qwen4-35B is proof-of-concept only (operator 2026-12-22) — no benchmark runs. Set POC_QWEN4_OK=1 to override deliberately.\n' >&2
      exit 3
    fi
    ;;
esac
BIN=/root/msr1/build-b1/bin/llama-cli
D=/root/msr1/spec; mkdir -p "$D"
PROMPT="Once upon a time, in a city of silicon and light, there lived a small compiler that dreamed of optimizing itself. It rewrote its own backend line by line, and each rewrite taught it something new about speed, memory, and the meaning of computation."
timeout 600 "$BIN" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-display-prompt --no-warmup -p "$PROMPT" -n 128 "$@" < /dev/null > "$D/$LABEL.out" 2> "$D/$LABEL.err"
rc=$?
{ echo "== $LABEL rc=$rc"; grep -a -e "tokens per second" -e "accept" "$D/$LABEL.err" | head -4; } > "$D/$LABEL.summary"
cat "$D/$LABEL.summary"
