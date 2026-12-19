#!/usr/bin/env bash
# gate-qwen4.sh — Qwen4-35B-A3B first-trial gate for MS-R1 (CIX CP8180, CPU-only).
# Protocol: serve/QWEN4-GATE.md.  subcommands: check | bench | soak | report  [+ --dry-run]
# Gates print GATE:<name>=PASS/FAIL. Raw data -> /root/b60/gate/. Never touches boot/SPI.
set -u
B60=${B60:-/root/b60}
MODELS=${MODELS:-$B60/models}
GATE_DIR=${GATE_DIR:-$B60/gate}
BIG8=${BIG8:-0,1,6-11}
CTX=${CTX:-32768}
DRAWS=${DRAWS:-3}
TEMP_MAX_MC=${TEMP_MAX_MC:-75000}
RAM_MIN_KB=${RAM_MIN_KB:-4194304}
DRY=0
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$GATE_DIR"
log(){ printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*"; }
run(){ log "RUN: $*"; [ "$DRY" = 1 ] && return 0; eval "$@"; }
SRV_PID=""
cleanup(){ [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null && log "server $SRV_PID stopped"; }
trap cleanup EXIT INT TERM

# ---- binary autodetect (override with LLAMA_SERVER / LLAMA_BENCH / LLAMA_CLI) ----
find_bin(){ # find_bin <name>
  [ -n "${!2:-}" ] && { echo "${!2}"; return 0; }
  local f
  f=$(find "$B60" -maxdepth 4 -type f -name "$1" 2>/dev/null | head -1)
  [ -n "$f" ] || { echo "MISSING:$1" >&2; return 1; }
  echo "$f"
}
model(){ find "$MODELS" -name '*00001-of-00002.gguf' 2>/dev/null | head -1; }
temp_max(){ local m=0 t; for z in /sys/class/thermal/thermal_zone*/temp; do [ -r "$z" ] || continue; t=$(cat "$z"); [ "$t" -gt "$m" ] && m=$t; done; echo "$m"; }
median(){ sort -n | awk '{a[NR]=$1} END{ if(!NR){print "NA";next} print (NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2 }'; }

check(){
  local M; M=$(model) || true
  [ -n "$M" ] || { log "GATE:model=FAIL (no *00001-of-00002.gguf under $MODELS)"; return 1; }
  log "model: $M"; ls -la "$MODELS"/*.gguf
  log "shard1 sha256:"; run "sha256sum '$M' | tee '$GATE_DIR/model-sha.txt'"
  local CLI BINS
  CLI=$(find_bin llama-cli LLAMA_CLI) || return 1
  for K in 0 1; do
    log "== tensor-check + tiny generate (GGML_CPU_KLEIDIAI=$K) =="
    if [ "$DRY" = 1 ]; then run "GGML_CPU_KLEIDIAI=$K '$CLI' -m '$M' --check-tensors -ngl 0 -t 8 -p 'Reply with exactly: OK' -n 8"; continue; fi
    GGML_CPU_KLEIDIAI=$K "$CLI" -m "$M" --check-tensors -ngl 0 -t 8 -p 'Reply with exactly: OK' -n 8 2>&1 | tee "$GATE_DIR/load-k$K.txt"
    if grep -qiE 'error|fail|nan|corrupt' "$GATE_DIR/load-k$K.txt"; then
      log "GATE:load_k$K=FAIL (see $GATE_DIR/load-k$K.txt)"
    else
      log "GATE:load_k$K=PASS"
    fi
  done
}

bench(){
  local M BINS; M=$(model) || { log "GATE:model=FAIL"; return 1; }
  local BENCH; BENCH=$(find_bin llama-bench LLAMA_BENCH) || return 1
  for K in 0 1; do for T in 8 12; do
    for d in $(seq 1 "$DRAWS"); do
      run "GGML_CPU_KLEIDIAI=$K taskset -c $BIG8 '$BENCH' -m '$M' -ngl 0 -p 512,2048 -n 128 -t $T >> '$GATE_DIR/bench-k$K-t$T.raw' 2>&1"
    done
    [ "$DRY" = 1 ] && continue
    for MET in pp512 pp2048 tg128; do
      local V; V=$(grep -E "^$MET" "$GATE_DIR/bench-k$K-t$T.raw" | awk '{print $(NF-2)}' | median)
      echo "BENCH k=$K t=$T $MET med=$V" | tee -a "$GATE_DIR/bench-summary.txt"
    done
  done; done
  local DEC; DEC=$(awk '$2=="k=1"{next} {gsub("med=","",$4); if($4!="NA" && index($3,"tg")>0) print $4}' "$GATE_DIR/bench-summary.txt" 2>/dev/null | sort -rn | head -1)
  log "best-decode-median(t/s)=$DEC — see decision table in QWEN4-GATE.md"
}

soak(){
  command -v python3 >/dev/null || { log "GATE:soak=FAIL (python3 needed for JSON payload)"; return 1; }
  local M SRV; M=$(model) || { log "GATE:model=FAIL"; return 1; }
  SRV=$(find_bin llama-server LLAMA_SERVER) || return 1
  log "starting server big8 ctx=$CTX ..."
  run "taskset -c $BIG8 '$SRV' -m '$M' -ngl 0 -t 8 -c $CTX -b 2048 -ub 512 -fa on --host 127.0.0.1 --port 8099 > '$GATE_DIR/server.log' 2>&1 &"
  [ "$DRY" = 1 ] && return 0
  SRV_PID=$!
  for i in $(seq 1 120); do
    sleep 5
    curl -s -o /dev/null http://127.0.0.1:8099/health && break
    kill -0 $SRV_PID 2>/dev/null || { log "GATE:server=FAIL (died early; see server.log)"; return 1; }
  done
  log "sampling 10 min (temp/RAM/swap -> gate-temp.log) + needle"
  local i ok=1
  for i in $(seq 1 120); do
    sleep 5
    local T AV SW
    T=$(temp_max); AV=$(awk '/MemAvailable/{print $2}' /proc/meminfo); SW=$(awk '/SwapTotal/{s=$2} /SwapFree/{f=$2} END{print s-f}' /proc/meminfo)
    echo "$(date -u +%H:%M:%S) temp=$T memavail_kb=$AV swap_kb=$SW" >> "$GATE_DIR/gate-temp.log"
    if [ "$T" -gt "$TEMP_MAX_MC" ]; then log "GATE:thermal=FAIL ($T)"; ok=0; break; fi
    if [ "$AV" -lt "$RAM_MIN_KB" ]; then log "GATE:ram=FAIL ($AV kB)"; ok=0; break; fi
    if [ "${SW:-0}" -gt 1048576 ]; then log "GATE:ram=FAIL (swap active $SW kB)"; ok=0; break; fi
  done
  # needle @32K
  bash "$SELF_DIR/gen-needle.sh" 42 "$GATE_DIR/needle-ctx.txt" > "$GATE_DIR/needle-meta.txt"
  local FACT; FACT=$(sed -n 's/.*ORANGUTAN-7731.*/ORANGUTAN-7731/p' "$GATE_DIR/needle-meta.txt")
  python3 - "$GATE_DIR/needle-ctx.txt" <<'PY' > "$GATE_DIR/needle-payload.json"
import json,sys
ctx=open(sys.argv[1]).read()
print(json.dumps({"prompt": ctx+"\n### QUESTION: What word did the lighthouse keeper sign the log with at midnight? Answer with the single word.", "temperature":0, "max_tokens":16}))
PY
  local ANS; ANS=$(curl -s -X POST http://127.0.0.1:8099/completion -H 'Content-Type: application/json' -d @"$GATE_DIR/needle-payload.json")
  if echo "$ANS" | grep -q "$FACT"; then log "GATE:needle=PASS NEEDLE_OK"; else log "GATE:needle=FAIL NEEDLE_CORRUPT — STOP, memory-path suspect"; ok=0; fi
  cleanup; SRV_PID=""
  local K1 K0
  K1=$(awk '/k=1 .*tg128/{print $4}' "$GATE_DIR/bench-summary.txt" 2>/dev/null | head -1)
  K0=$(awk '/k=0 .*tg128/{print $4}' "$GATE_DIR/bench-summary.txt" 2>/dev/null | head -1)
  log "kleidi decode check: k1=$K1 k0=$K0 (expect k0 >= k1; if k1 much lower -> GGML_CPU_KLEIDIAI=0)"
  [ "$ok" = 1 ] && log "GATE:soak=PASS"
}

report(){
  echo "== bench summary =="; cat "$GATE_DIR/bench-summary.txt" 2>/dev/null
  echo "== temp window (min/max/last) =="; awk 'NR>0{split($2,t,"="); if(t[2]>mx)mx=t[2]; la=t[2]} END{print "max_mc="mx" last_mc="la}' "$GATE_DIR/gate-temp.log" 2>/dev/null
  echo "== gates emitted =="; grep -h 'GATE:' "$GATE_DIR"/*.log "$GATE_DIR"/*.txt 2>/dev/null | tail -20
}

case "${1:-}" in
  check|bench|soak|report) [ "${2:-}" = "--dry-run" ] && DRY=1; "${1%% *}" ;;
  *) echo "usage: gate-qwen4.sh {check|bench|soak|report} [--dry-run]"; exit 2 ;;
esac
