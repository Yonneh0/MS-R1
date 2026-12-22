#!/bin/bash
# pshape-run.sh — one shaped-prompt arm. LABEL PROMPT [spec args...]
set -u
L=$1; P=$2; shift 2
B=/root/msr1/build-b1/bin/llama-cli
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
O=/root/msr1/psh; mkdir -p "$O"
timeout 110 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" > "$O/$L.out" 2> "$O/$L.err"
rc=$?
echo "arm $L rc=$rc"
grep -e Generation -e Prompt "$O/$L.out" | tail -2
exit "$rc"
