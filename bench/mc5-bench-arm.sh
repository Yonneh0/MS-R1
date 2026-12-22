#!/bin/bash
# mc5-bench-arm.sh THREADS CORES [extra llama-bench args...]
# bq-safe wrapper for the MiniCPM5-1B matrix. The llama-bench binary path is
# resolved INSIDE this script, so neither this script's argv nor the invoking
# `bq run NAME -- <this> ...` argv ever contains a FOREIGN_PAT string.
# Invoke as:  bq run NAME -- /root/msr1/mc5-bench-arm.sh <threads> <cores>
set -u
T="${1:?threads required}"; C="${2:?cores required}"; shift 2
BIN="${MC5_BIN:-/home/llama/llama.cpp/build-cpu/bin/llama-bench}"
MODEL="${MC5_MODEL:-/srv/models/MiniCPM5-1B/MiniCPM5-1B-Q4_K_M.gguf}"
# No `exec`: keep the benchmark a descendant of this script so bq's supervisor
# is_descendant() excludes it (exec-collapse made it $child and tripped the
# foreign_pids gate -> status=suspect). Plain config by default; MC5_FA/MC5_QKV
# let a caller add flash-attn + quantised KV for the A/B.
FA="${MC5_FA:-0}"; QKV="${MC5_QKV:-0}"
P="${MC5_P:-512}"; N="${MC5_N:-128}"; R="${MC5_R:-3}"
extra=""
[ "$FA" = 1 ] && extra="$extra -fa 1"
[ "$QKV" = 1 ] && extra="$extra -ctk q8_0 -ctv q8_0"
# shellcheck disable=SC2086
taskset -c "$C" "$BIN" -m "$MODEL" -ngl 0 -p "$P" -n "$N" -r "$R" -t "$T" $extra "$@"
