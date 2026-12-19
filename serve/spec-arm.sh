#!/bin/bash
# spec-arm.sh LABEL EXTRA... — one llama-cli decode run, fixed prompt, temp 0 (identity-checkable)
set -u
LABEL="$1"; shift
M=/root/b60/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
BIN=/root/b60/build-b1/bin/llama-cli
D=/root/b60/spec; mkdir -p "$D"
PROMPT="Once upon a time, in a city of silicon and light, there lived a small compiler that dreamed of optimizing itself. It rewrote its own backend line by line, and each rewrite taught it something new about speed, memory, and the meaning of computation."
timeout 600 "$BIN" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-display-prompt --no-warmup -p "$PROMPT" -n 128 "$@" < /dev/null > "$D/$LABEL.out" 2> "$D/$LABEL.err"
rc=$?
{ echo "== $LABEL rc=$rc"; grep -a -e "tokens per second" -e "accept" "$D/$LABEL.err" | head -4; } > "$D/$LABEL.summary"
cat "$D/$LABEL.summary"
