#!/bin/bash
# pshape.sh - dflash2 prompt-SHAPE battery on Qwen4-35B-A3B (lead TASK A, 2026-12-19)
# Arms: {code,json} x {plain, df7, df3}, sequential, each through bq via pshape-arm.sh wrapper.
# Extracts "[ Prompt: X t/s | Generation: Y t/s ]" from each run's merged log.
set -u
OUT=/root/msr1/pshape-results.txt
: > "$OUT"

CODE_PROMPT='Write a C function that parses RFC 3339 timestamps into epoch milliseconds with full validation'
JSON_PROMPT='Generate a JSON configuration object with nested sections for a web service. Include sections named server, database, cache, logging, and feature_flags, each with realistic nested key-value pairs. Output only the JSON object, no commentary.'

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$OUT"; }

quiet_check() {
  local i
  for i in 1 2 3 4 5 6; do
    if ! pgrep -x llama-cli >/dev/null && ! pgrep -x llama-server >/dev/null && ! pgrep -x llama-bench >/dev/null; then
      return 0
    fi
    log "WAIT: llama procs still running (try $i/6): $(pgrep -x llama-cli | tr '\n' ' ')"
    sleep 5
  done
  return 1
}

run_arm() {
  local name="$1" prompt="$2"; shift 2
  quiet_check || { log "SKIP $name: llama procs not clear after 30s"; return; }
  local t0 t1 rc wall logf
  t0=$(date +%s)
  timeout --kill-after=10 200 /root/msr1/bq run "$name" -- /bin/bash /root/msr1/pshape-arm.sh "$prompt" "$@" < /dev/null > "/root/msr1/pshape-$name.bqout" 2>&1
  rc=$?
  t1=$(date +%s)
  wall=$((t1 - t0))
  logf=$(grep -o 'log=[^ ]*' "/root/msr1/pshape-$name.bqout" 2>/dev/null | tail -1 | cut -d= -f2)
  log "ARM $name rc=$rc wall=${wall}s log=$logf"
  if [ -n "$logf" ] && [ -f "$logf" ]; then
    grep -a 'Prompt:.*Generation:' "$logf" | tail -1 | sed 's/^/  TIMING /' | tee -a "$OUT"
    grep -a -iE 'accept|draft' "$logf" | head -6 | sed 's/^/  SPEC /' | tee -a "$OUT"
    if [ "$rc" -ne 0 ]; then
      log "  FAIL rc=$rc, tail of run log:"
      tail -8 "$logf" | sed 's/^/    /' | tee -a "$OUT"
    fi
  else
    log "  could not locate run log; bq output tail:"
    tail -5 "/root/msr1/pshape-$name.bqout" 2>/dev/null | sed 's/^/    /' | tee -a "$OUT"
  fi
}

log "=== pshape battery start (Qwen4-35B-A3B-UD-IQ4_XS, -ngl 0 -t 8 -c 4096 --temp 0 -n 128) ==="
run_arm psh-code-plain "$CODE_PROMPT"
run_arm psh-code-df7   "$CODE_PROMPT" -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7
run_arm psh-code-df3   "$CODE_PROMPT" -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 3
run_arm psh-json-plain "$JSON_PROMPT"
run_arm psh-json-df7   "$JSON_PROMPT" -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7
run_arm psh-json-df3   "$JSON_PROMPT" -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 3
log "=== pshape battery done ==="
