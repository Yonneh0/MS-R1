#!/bin/bash
# pshape-run.sh — one shaped-prompt arm. LABEL PROMPT [spec args...]
set -u
L=$1; P=$2; shift 2
B=/root/b60/build-b1/bin/llama-cli
M=/root/b60/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
O=/root/b60/psh; mkdir -p "$O"
timeout 110 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" > "$O/$L.out" 2> "$O/$L.err"
rc=$?
echo "arm $L rc=$rc"
grep -e Generation -e Prompt "$O/$L.out" | tail -2
exit "$rc"
