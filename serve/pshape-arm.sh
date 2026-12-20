#!/bin/bash
# pshape-arm.sh PROMPT [extra llama-cli args...] — one arm, launched as bq's child.
# Deliberately does NOT exec: keeps this process's argv free of bench-pattern words,
# with llama-cli only as a descendant (bq's foreign-pid check excludes descendants).
set -u
B=/root/b60/build-b1/bin/llama-cli
M=/root/b60/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
P="$1"; shift
timeout --kill-after=10 150 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" < /dev/null
exit $?
