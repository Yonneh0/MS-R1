#!/bin/bash
# pshape-arm.sh PROMPT [extra llama-cli args...] — one arm, launched as bq's child.
# Deliberately does NOT exec: keeps this process's argv free of bench-pattern words,
# with llama-cli only as a descendant (bq's foreign-pid check excludes descendants).
set -u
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
P="$1"; shift
timeout --kill-after=10 150 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" < /dev/null
exit $?
