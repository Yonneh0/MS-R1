#!/usr/bin/env bash
# gate-qwen4.sh — Qwen4-35B-A3B first-serving gate, REWRITTEN per serve/QWEN4-GATE.md
# as it reads 2026-12-19: CANONICAL k0t8 arm ONLY.
#
# KILLED (per the doc's KleidiAI correction + calibration facts):
#   - the legacy GGML_CPU_KLEIDIAI=0/1 env legs — measured NO-OP (+-1%), the switch is
#     compile-time; the verdict rests on the SINGLE canonical binary arm
#   - the t12 leg — decode collapse (-42%) on big.LITTLE is EXPECTED; never serve past
#     the big-core count
#   - the 3-draw x 2-threads x 2-env matrix (12 runs) — this is the fast pass/fail gate
#
# KEPT (serve/QWEN4-GATE.md decision table, canonical k0t8 medians):
#   tg128 < 2                     -> NO-GO       exit 1
#   2 <= tg128 < 6               -> BATCH-ONLY  exit 2
#   tg128 >= 6 and pp512 >= 25   -> GO          exit 0
#   tg128 >= 6 but pp512 < 25    -> BATCH-ONLY  exit 2
#   swap active / MemAvailable < 4 GiB / any zone > 75 C  -> ABORT exit 3
#   usage / prereq / unparseable                          -> exit 4
# Healthy band (NOT a gate — doc calibration, measured baseline minus 20%):
#   tg128 >= 9.05 and pp512 >= 29.81  (baseline 11.31 / 37.26 @ k0t8, GAP-ANALYSIS)
#
# Arms (each timeout-guarded <= 2 min; bq run-id + status registered; BQ_STRICT=1):
#   gate-k0t8-a : llama-bench -ngl 0 -t 8 -p 512 -n 128 -r 1  -> pp512 + tg128 (verdict)
#   gate-k0t8-b : llama-bench -ngl 0 -t 8 -p 2048 -n 1 -r 1   -> pp2048 (baseline
#                 completeness only; skip with GATE_SKIP_PP2048=1; verdict unaffected)
# Both arms: taskset -c 0,1,6-11 (big8) · 'bq precheck' first · logs under gate-logs/.
#
# Emits ONE JSON verdict line  GATE_JSON: {...}  and appends GATE: + GATE_JSON lines to
# /root/msr1/gate-report.txt (house style; never delete history).
#
# usage: gate-qwen4.sh [--dry-run]        ('arm a|b' = internal, runs inside bq)
# env:   GATE_BIN_DIR GATE_LLAMA_BENCH GATE_MODEL_DIR GATE_WORKDIR GATE_TASKSET
#        GATE_SKIP_PP2048 GATE_SKIP_SWAP GATE_ARM_TIMEOUT GATE_TG_NOGO GATE_TG_BATCH
#        GATE_PP512_GO GATE_HEALTHY_TG GATE_HEALTHY_PP GATE_TEMP_MAX GATE_MEM_MIN_KB
#        BQ_BIN BQ_STRICT
set -euo pipefail

WORKDIR="${GATE_WORKDIR:-/root/msr1}"
MODEL_DIR="${GATE_MODEL_DIR:-}"
BIN_DIR="${GATE_BIN_DIR:-}"
BIG8="${GATE_TASKSET:-0,1,6-11}"
ARM_TIMEOUT="${GATE_ARM_TIMEOUT:-115}"        # s — keeps each arm inside the 2-min ceiling
TG_NOGO="${GATE_TG_NOGO:-2}"
TG_BATCH="${GATE_TG_BATCH:-6}"
PP512_GO="${GATE_PP512_GO:-25}"
HEALTHY_TG="${GATE_HEALTHY_TG:-9.05}"         # 11.31 * 0.8 (doc: healthy = baseline -20%)
HEALTHY_PP="${GATE_HEALTHY_PP:-29.81}"        # 37.26 * 0.8
TEMP_MAX="${GATE_TEMP_MAX:-75000}"            # milli-C
MEM_MIN_KB="${GATE_MEM_MIN_KB:-4194304}"      # 4 GiB
SKIP_PP2048="${GATE_SKIP_PP2048:-0}"
SKIP_SWAP="${GATE_SKIP_SWAP:-0}"            # 1 = skip the swap ABORT leg (bq-style escape hatch)
BQ="${BQ_BIN:-/root/msr1/bq}"
DRY=0
export BQ_STRICT="${BQ_STRICT:-1}"

LOG_DIR="$WORKDIR/gate-logs"
REPORT_FILE="$WORKDIR/gate-report.txt"

say() { printf 'gate  %s\n' "$*"; }
die() { printf 'gate ERROR: %s\n' "$*" >&2; exit "${2:-4}"; }
ts()  { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

usage() {
  cat <<'EOF'
usage: gate-qwen4.sh [--dry-run]
  canonical k0t8 gate: bq-registered llama-bench arms (pp512+tg128, pp2048),
  decision-table verdict (GO / BATCH-ONLY / NO-GO) + ABORT env gates, one JSON line.
options:
  --dry-run   print the plan, execute nothing
env: GATE_BIN_DIR GATE_LLAMA_BENCH GATE_MODEL_DIR GATE_WORKDIR GATE_TASKSET
     GATE_SKIP_PP2048 GATE_SKIP_SWAP GATE_ARM_TIMEOUT GATE_TG_NOGO GATE_TG_BATCH
     GATE_PP512_GO GATE_HEALTHY_TG GATE_HEALTHY_PP GATE_TEMP_MAX GATE_MEM_MIN_KB
     BQ_BIN BQ_STRICT
EOF
}

# ---- args (flags first, so '--dry-run' works as first or last argument) ----
SUB=""
TAG=""
POSITIONALS=()
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) POSITIONALS+=("$a") ;;
  esac
done
if [ "${#POSITIONALS[@]}" -gt 0 ]; then SUB="${POSITIONALS[0]}"; fi
SUB="${SUB:-bench}"
if [ "$SUB" = arm ]; then
  if [ "${#POSITIONALS[@]}" -lt 2 ]; then die "usage: gate-qwen4.sh arm <a|b>"; fi
  TAG="${POSITIONALS[1]}"
fi

# ---- helpers ----
fcmp() { # fcmp A B -> -1 / 0 / 1 (NA treated as -inf)
  awk -v a="${1:-NA}" -v b="${2:-NA}" 'BEGIN {
    if (a == "NA") a = -1e9
    if (b == "NA") b = -1e9
    if (a + 0 < b + 0)      print -1
    else if (a + 0 > b + 0) print 1
    else                    print 0
  }'
}

bench_val() { # bench_val FILE PATTERN -> first number after the test marker, else NA
  awk -v pat="$2" '
    { if (match($0, pat)) {
        rest = substr($0, RSTART + RLENGTH)
        if (match(rest, /[0-9]+([.][0-9]+)?/)) { print substr(rest, RSTART, RLENGTH); found = 1; exit }
      } }
    END { if (!found) print "NA" }' "$1"
}

jnum() { case "$1" in NA|"") printf 'null' ;; *) printf '%s' "$1" ;; esac; }

discover_model() { # prints shard-1 path, empty when not found
  local m
  m=$(find "$MODEL_DIR" -maxdepth 3 -type f -name '*-00001-of-00002.gguf' 2>/dev/null | sort | head -n 1 || true)
  printf '%s' "$m"
}

find_bench() { # prints llama-bench path or fails
  local d
  if [ -n "$BIN_DIR" ] && [ -x "$BIN_DIR/llama-bench" ]; then printf '%s' "$BIN_DIR/llama-bench"; return 0; fi
  for d in "$WORKDIR/build-b1/bin" "$WORKDIR"/build*/bin "$WORKDIR"/BUILD_KLEIDIAI*/bin "$WORKDIR"/llama.cpp*/bin; do
    if [ -x "$d/llama-bench" ]; then printf '%s' "$d/llama-bench"; return 0; fi
  done
  return 1
}

ABORT_REASON=""
env_gates() { # doc ABORT conditions: swap / MemAvailable / thermal. Returns 3 on trip.
  local st sf used memkb t v m=0
  if [ "$SKIP_SWAP" != 1 ]; then
    st=$(awk '/^SwapTotal:/{print $2; exit}' /proc/meminfo)
    sf=$(awk '/^SwapFree:/{print $2; exit}' /proc/meminfo)
    used=$(( ${st:-0} - ${sf:-0} ))
    if [ "$used" -gt 0 ]; then ABORT_REASON="swap active (${used} KiB used)"; return 3; fi
  fi
  memkb=$(awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo)
  if [ -n "$memkb" ] && [ "$memkb" -lt "$MEM_MIN_KB" ]; then
    ABORT_REASON="MemAvailable ${memkb} KiB < ${MEM_MIN_KB} KiB"; return 3
  fi
  for t in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$t" ] || continue
    v=$(cat "$t" 2>/dev/null) || continue
    case "$v" in *[!0-9]*) continue ;; esac
    if [ "$v" -gt "$m" ]; then m=$v; fi
  done
  if [ "$m" -gt "$TEMP_MAX" ]; then ABORT_REASON="thermal ${m} mC > ${TEMP_MAX} mC"; return 3; fi
  return 0
}

# ---- internal arm mode (runs INSIDE bq; keeps the bq command line simple) ----
inner_arm() { # inner_arm a|b
  local tag="$1" ps np
  case "$tag" in
    a) ps=512;  np=128 ;;
    b) ps=2048; np=1 ;;
    *) die "inner arm: unknown tag $tag" ;;
  esac
  mkdir -p "$LOG_DIR"
  say "inner arm $tag: taskset -c $BIG8 timeout $ARM_TIMEOUT llama-bench -ngl 0 -t 8 -p $ps -n $np -r 1"
  taskset -c "$BIG8" timeout "$ARM_TIMEOUT" "$BENCH" \
      -m "$MODEL" -ngl 0 -t 8 -p "$ps" -n "$np" -r 1 \
      > "$LOG_DIR/gate-k0t8-$tag.log" 2>&1
}

if [ "$SUB" = arm ]; then
  BENCH="${GATE_LLAMA_BENCH:-}"
  if [ -z "$BENCH" ]; then
    BENCH=$(find_bench || true)
    [ -n "$BENCH" ] || die "llama-bench not found (set GATE_LLAMA_BENCH)"
  fi
  [ -n "${GATE_MODEL_DIR:-}" ] || MODEL_DIR="$WORKDIR/models"
  MODEL=$(discover_model)
  [ -n "$MODEL" ] || die "no *-00001-of-00002.gguf under $MODEL_DIR"
  inner_arm "$TAG"
  exit 0
fi

if [ "$SUB" != bench ]; then usage >&2; die "unknown subcommand: $SUB"; fi

# ---- discovery ----
[ -n "$MODEL_DIR" ] || MODEL_DIR="$WORKDIR/models"
MODEL=$(discover_model)
if [ -z "$MODEL" ]; then die "no *-00001-of-00002.gguf under $MODEL_DIR (set GATE_MODEL_DIR)"; fi
BENCH="${GATE_LLAMA_BENCH:-}"
if [ -z "$BENCH" ]; then
  BENCH=$(find_bench || true)
  if [ -z "$BENCH" ]; then die "llama-bench not found (set GATE_LLAMA_BENCH or GATE_BIN_DIR)"; fi
fi
say "model: $MODEL"
say "bench: $BENCH"

# ---- dry run ----
if [ "$DRY" -eq 1 ]; then
  say "[dry-run] plan (canonical k0t8 only; KleidiAI env legs + t12 killed):"
  say "[dry-run]   bq precheck"
  say "[dry-run]   env gates: swap==0 · MemAvailable>=${MEM_MIN_KB}KiB · max temp<=${TEMP_MAX}mC"
  say "[dry-run]   bq run gate-k0t8-a -- bash $0 arm a   # taskset -c $BIG8 timeout ${ARM_TIMEOUT} llama-bench -ngl 0 -t 8 -p 512 -n 128 -r 1"
  if [ "$SKIP_PP2048" != 1 ]; then
    say "[dry-run]   bq run gate-k0t8-b -- bash $0 arm b   # ... -p 2048 -n 1 -r 1"
  else
    say "[dry-run]   (gate-k0t8-b skipped: GATE_SKIP_PP2048=1)"
  fi
  say "[dry-run]   verdict: tg128<$TG_NOGO NO-GO | <$TG_BATCH BATCH-ONLY | >=$TG_BATCH & pp512>=$PP512_GO GO"
  say "[dry-run]   healthy band (baseline -20%): tg128>=$HEALTHY_TG pp512>=$HEALTHY_PP"
  exit 0
fi

# ---- bq precheck (mandatory discipline) ----
rc=0
if [ -x "$BQ" ]; then
  "$BQ" precheck || rc=$?
  if [ "$rc" -ne 0 ]; then say "bq precheck refused (exit $rc) - board busy"; exit 75; fi
else
  say "WARN: $BQ not found - arms will be UNREGISTERED"
fi

# ---- ABORT env gates (doc: swap / RAM / thermal) ----
erc=0
env_gates || erc=$?
if [ "$erc" -ne 0 ]; then
  say "ABORT: $ABORT_REASON"
  aj=$(printf '{"gate":"qwen4-k0t8","verdict":"ABORT","exit":3,"healthy":false,"tg128":null,"pp512":null,"pp2048":null,"reason":"%s","model":"%s"}' "$ABORT_REASON" "$MODEL")
  say "GATE_JSON: $aj"
  mkdir -p "$LOG_DIR" 2>/dev/null || true
  printf '%s GATE:bench_verdict=ABORT %s\n%s GATE_JSON: %s\n' "$(ts)" "$ABORT_REASON" "$(ts)" "$aj" >> "$REPORT_FILE" 2>/dev/null || say "WARN: cannot write $REPORT_FILE"
  exit 3
fi

# ---- the arms ----
run_registered() { # run_registered NAME TAG
  local name="$1" tag="$2" arc=0
  if [ -x "$BQ" ]; then
    say "arm: bq run $name -- bash $0 arm $tag"
    "$BQ" run "$name" -- bash "$0" arm "$tag" || arc=$?
  else
    say "WARN: no $BQ — arm $name UNREGISTERED"
    inner_arm "$tag" || arc=$?
  fi
  say "arm $name rc=$arc"
  return "$arc"
}

say "=== canonical k0t8 gate: arm a (pp512 + tg128) ==="
arc_a=0
run_registered gate-k0t8-a a || arc_a=$?

pp2048="NA"
if [ "$SKIP_PP2048" != 1 ]; then
  say "=== canonical k0t8 gate: arm b (pp2048, baseline completeness) ==="
  arc_b=0
  run_registered gate-k0t8-b b || arc_b=$?
else
  say "arm gate-k0t8-b skipped (GATE_SKIP_PP2048=1)"
fi

# ---- parse + verdict ----
tg=$(bench_val "$LOG_DIR/gate-k0t8-a.log" 'tg[ _]?128' 2>/dev/null || echo NA)
pp=$(bench_val "$LOG_DIR/gate-k0t8-a.log" 'pp[ _]?512' 2>/dev/null || echo NA)
if [ "$SKIP_PP2048" != 1 ] && [ -f "$LOG_DIR/gate-k0t8-b.log" ]; then
  pp2048=$(bench_val "$LOG_DIR/gate-k0t8-b.log" 'pp[ _]?2048' 2>/dev/null || echo NA)
fi
say "parsed: tg128=$tg pp512=$pp pp2048=$pp2048 (arm rc a=$arc_a)"

verdict=""
vrc=0
if [ "$arc_a" -ne 0 ]; then
  verdict="NO-GO (arm gate-k0t8-a failed rc=$arc_a; a crashed arm is NEVER citable — inspect $LOG_DIR/gate-k0t8-a.log)"
  vrc=1
elif [ "$tg" = NA ] || [ "$pp" = NA ]; then
  verdict="NO-GO (no measured values — hollow/failed arm; inspect $LOG_DIR/gate-k0t8-a.log)"
  vrc=1
elif [ "$(fcmp "$tg" "$TG_NOGO")" = "-1" ]; then
  verdict="NO-GO (tg128 $tg < $TG_NOGO)"
  vrc=1
elif [ "$(fcmp "$tg" "$TG_BATCH")" = "-1" ]; then
  verdict="BATCH-ONLY ($TG_NOGO <= tg128 $tg < $TG_BATCH)"
  vrc=2
elif [ "$(fcmp "$pp" "$PP512_GO")" = "-1" ]; then
  verdict="BATCH-ONLY (tg128 $tg ok but pp512 $pp < $PP512_GO)"
  vrc=2
else
  verdict="GO (tg128 $tg >= $TG_BATCH, pp512 $pp >= $PP512_GO)"
  vrc=0
fi

healthy=false
if [ "$tg" != NA ] && [ "$pp" != NA ] \
   && [ "$(fcmp "$tg" "$HEALTHY_TG")" != "-1" ] && [ "$(fcmp "$pp" "$HEALTHY_PP")" != "-1" ]; then
  healthy=true
fi
vlabel="${verdict%% *}"

json_line=$(printf '{"gate":"qwen4-k0t8","verdict":"%s","exit":%s,"healthy":%s,"tg128":%s,"pp512":%s,"pp2048":%s,"baseline":{"tg128":11.31,"pp512":37.26},"healthy_band":{"tg128":%s,"pp512":%s},"threads":8,"ngl":0,"taskset":"%s","model":"%s","logs":["%s","%s"]}' \
  "$vlabel" "$vrc" "$healthy" "$(jnum "$tg")" "$(jnum "$pp")" "$(jnum "$pp2048")" \
  "$HEALTHY_TG" "$HEALTHY_PP" "$BIG8" "$MODEL" "$LOG_DIR/gate-k0t8-a.log" "$LOG_DIR/gate-k0t8-b.log")

say "GATE_JSON: $json_line"
mkdir -p "$LOG_DIR" 2>/dev/null || true
gres=PASS
if [ "$vrc" -ne 0 ]; then gres=FAIL; fi
printf '%s GATE:bench_verdict=%s %s\n%s GATE_JSON: %s\n' "$(ts)" "$gres" "$verdict" "$(ts)" "$json_line" >> "$REPORT_FILE" 2>/dev/null || say "WARN: cannot write $REPORT_FILE"

say "GATE-QWEN4-DONE verdict=$vlabel exit=$vrc $(date -u)"
exit "$vrc"