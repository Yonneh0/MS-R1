#!/bin/bash
# lad-arm.sh — one ladder arm. LABEL MODEL [spec args...]
set -u
L=$1; M=$2; shift 2
B=/root/b60/build-b1/bin/llama-cli
P="Write a short technical note explaining what a CPU cache is, precisely and concisely."
mkdir -p /root/b60/lad
timeout 600 "$B" -m "$M" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt -p "$P" -n 128 "$@" > "/root/b60/lad/$L.out" 2> "/root/b60/lad/$L.err"
rc=$?
echo "arm $L rc=$rc"
grep -e "Generation" -e "Prompt:" "/root/b60/lad/$L.out" | tail -2
grep -i -e draft -e accept -e "error" "/root/b60/lad/$L.err" | tail -5
exit "$rc"
