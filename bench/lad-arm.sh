#!/bin/bash
# lad-arm.sh — one ladder arm. LABEL MODEL [spec args...]
set -u
L=$1; M=$2; shift 2
# B1 was /root/msr1/build-b1 (llama.cpp e010ee1) -- that build label is NOT on the current
# board and must not be recreated as a symlink to some other build, because every published
# number for it carries the e010ee1 identity (bench/README.md "Runs of record"). Default
# stays the historical path; point LAD_BIN at the build you actually mean and cite it.
B="${LAD_BIN:-/root/msr1/build-b1/bin/llama-cli}"
OUT="${LAD_OUT:-/root/msr1/lad}"
P="Write a short technical note explaining what a CPU cache is, precisely and concisely."
mkdir -p "$OUT"
timeout 600 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" > "$OUT/$L.out" 2> "$OUT/$L.err"
rc=$?
echo "arm $L rc=$rc"
grep -e "Generation" -e "Prompt:" "$OUT/$L.out" | tail -2
grep -i -e draft -e accept -e "error" "$OUT/$L.err" | tail -5
exit "$rc"
