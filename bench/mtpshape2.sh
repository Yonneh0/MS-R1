#!/usr/bin/env bash
# mtpshape2.sh — the MISSING PSHAPE cells: MTP-draft n3 x {story, code, json}.
# Completes the PSHAPE matrix (psh-* = plain/dflash, see pshape.sh / mtpshape.sh) with
# the MTP arms mtpshape.sh never finished. Qwen4-35B-A3B UD-IQ4_XS, canonical decode
# regime (matches pshape-run.sh + the k0t8 serving posture):
#   taskset big8 (0,1,6-11) · llama-cli -ngl 0 -t 8 -c 4096 --temp 0 -n 128
#   --spec-type draft-mtp --spec-draft-n-max 3   (MTP head is in-model; no -md needed)
# Model path = exact filename mtpshape.sh uses (via pshape-run.sh):
#   /root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf   (override MTP_MODEL)
#
# House rules (bench/README.md): every arm registers through bq (run-ids pshm-<shape>);
# every arm <= 2 min (timeout 110); CANARY-FIRST — json goes first, and a failed / slow /
# hollow canary ABORTS the battery (doctrine: dead arms read as "spec-decode died" when
# the canary exposed the mechanics in 49 s; hollow rc=0 captures once sat marked valid).
#
# usage: mtpshape2.sh [all|json|story|code]   (default all; 'arm <shape>' = internal)
#        mode selects the full battery: json canary always runs first; then the mode's
#        extra shapes (all = story+code, story = story, code = code, json = canary only).
# exit: 0 battery done · 3 canary abort · 75 bq refused · 4 usage/missing prereq · else arm rc
set -euo pipefail

BQ="${BQ_BIN:-/root/msr1/bq}"
BIN="${MTP_BIN:-/root/msr1/build-b1/bin/llama-cli}"
MODEL="${MTP_MODEL:-/root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf}"
OUT="${MTP_OUT:-/root/msr1/pshm}"
BIG8="${MTP_TASKSET:-0,1,6-11}"
ARM_TIMEOUT="${MTP_ARM_TIMEOUT:-110}"     # s — keeps each arm inside the 2-min ceiling
CANARY_MAX="${MTP_CANARY_MAX:-120}"       # s — slow-canary abort threshold (arm + bq overhead)
export BQ_STRICT="${BQ_STRICT:-1}"

# story shape = the prose prompt spec-arm.sh used for the cli-regime story arm (+24% MTP n3)
STORY="Once upon a time, in a city of silicon and light, there lived a small compiler that dreamed of optimizing itself. It rewrote its own backend line by line, and each rewrite taught it something new about speed, memory, and the meaning of computation."
CODE="Write a C function named parse_rfc3339 that parses an RFC 3339 timestamp string into UTC epoch milliseconds. Include full validation of ranges, timezone offsets and leap seconds. Be rigorous and idiomatic."
JSON="Emit a JSON configuration object for a reverse proxy: nested sections listeners, backends with health checks, timeouts, TLS settings, rate limits, logging. Valid JSON only, deeply nested, no prose."

say() { printf 'mtpshape2  %s\n' "$*"; }
die() { printf 'mtpshape2 ERROR: %s\n' "$*" >&2; exit 4; }

usage() {
  cat <<'EOF'
usage: mtpshape2.sh [all|json|story|code]
  all    json canary, then story, then code   (default)
  json   json canary only
  story  json canary, then story
  code   json canary, then code
  arm <shape>   internal: one arm, no bq (the battery wraps it in: bq run pshm-<shape>)
EOF
}

prompt_for() {
  case "$1" in
    story) printf '%s' "$STORY" ;;
    code)  printf '%s' "$CODE" ;;
    json)  printf '%s' "$JSON" ;;
    *) return 1 ;;
  esac
}

run_arm() {  # run_arm SHAPE — one decode arm, NO bq (caller wraps); writes $OUT/<shape>.{out,err}
  local shape="$1" p rc=0 el
  p=$(prompt_for "$shape") || { printf 'mtpshape2 ERROR: unknown shape: %s\n' "$shape" >&2; exit 4; }
  mkdir -p "$OUT"
  el=$SECONDS
  taskset -c "$BIG8" timeout "$ARM_TIMEOUT" "$BIN" \
      -m "$MODEL" -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup --no-display-prompt \
      -p "$p" -n 128 --spec-type draft-mtp --spec-draft-n-max 3 \
      > "$OUT/$shape.out" 2> "$OUT/$shape.err" || rc=$?
  say "arm pshm-$shape rc=$rc elapsed=$(( SECONDS - el ))s"
  grep -e Generation -e 'Prompt:' "$OUT/$shape.out" 2>/dev/null | tail -2 || true
  grep -i -e draft -e accept -e error "$OUT/$shape.err" 2>/dev/null | tail -5 || true
  # hollow-capture check (README lesson: rc=0 hollow runs once sat marked valid)
  if [ "$rc" -eq 0 ] && ! grep -q Generation "$OUT/$shape.out" 2>/dev/null; then
    say "arm pshm-$shape HOLLOW: rc=0 but no Generation line -> marking failed (rc=89)"
    rc=89
  fi
  if [ "$rc" -ne 0 ]; then return "$rc"; fi
  return 0
}

run_registered() { # run_registered SHAPE — arm under bq (run-id pshm-<shape>); rc out
  local shape="$1" arc=0
  if [ -x "$BQ" ]; then
    "$BQ" run "pshm-$shape" -- bash "$0" arm "$shape" || arc=$?
  else
    say "WARN: $BQ not found — arm pshm-$shape UNREGISTERED"
    run_arm "$shape" || arc=$?
  fi
  return "$arc"
}

# ---- mode dispatch ----
SUB="${1:-all}"
if [ $# -gt 0 ]; then shift; fi
case "$SUB" in
  arm)
    if [ $# -lt 1 ]; then die "usage: mtpshape2.sh arm <shape>"; fi
    arc=0; run_arm "$1" || arc=$?
    exit "$arc"
    ;;
  all|json|story|code) ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; die "unknown mode: $SUB" ;;
esac

# ---- prereqs ----
if [ ! -x "$BIN" ]; then die "llama-cli not executable: $BIN (override MTP_BIN)"; fi
if [ ! -f "$MODEL" ]; then die "model missing: $MODEL (override MTP_MODEL)"; fi
rc=0
if [ -x "$BQ" ]; then
  "$BQ" precheck || rc=$?
  if [ "$rc" -ne 0 ]; then say "bq precheck refused (exit $rc) - board busy"; exit 75; fi
else
  say "WARN: $BQ not found - arms will be UNREGISTERED"
fi

say "MTPSHAPE2 start $(date -u)  model=$MODEL  spec=draft-mtp n3  big8=$BIG8"

# ---- canary: json FIRST; slow/failed/hollow canary aborts the battery ----
crc=0
cel0=$SECONDS
run_registered json || crc=$?
cel=$(( SECONDS - cel0 ))
say "canary pshm-json: rc=$crc elapsed=${cel}s (slow threshold ${CANARY_MAX}s)"
if [ "$crc" -ne 0 ]; then
  say "MTPSHAPE2-ABORT: canary pshm-json failed (rc=$crc) - board sick or spec arm dead; remaining shapes NOT run"
  say "MTPSHAPE2-DONE $(date -u)"
  exit 3
fi
if [ "$cel" -gt "$CANARY_MAX" ]; then
  say "MTPSHAPE2-ABORT: canary pshm-json slow (${cel}s > ${CANARY_MAX}s) - throttled/contended board; remaining shapes NOT run"
  say "MTPSHAPE2-DONE $(date -u)"
  exit 3
fi

# ---- remaining shapes (each registers its own run-id; a late failure never hides) ----
rest=()
case "$SUB" in
  all)   rest=(story code) ;;
  story) rest=(story) ;;
  code)  rest=(code) ;;
esac
for s in ${rest[@]+"${rest[@]}"}; do
  rc=0
  run_registered "$s" || rc=$?
  say "pshm-$s rc=$rc $(date -u +%FT%TZ)"
done

say "generation summary:"
grep -H -e Generation "$OUT"/*.out 2>/dev/null || true
say "MTPSHAPE2-DONE $(date -u)"
exit 0