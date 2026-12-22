#!/bin/bash
#
# SUPERSEDED — DO NOT USE FOR GATING  (marked 2026-12-22).
#   This serve/ copy is the pre-rewrite gate driver and still runs the killed
#   GGML_CPU_KLEIDIAI=0/1 env legs. The CANONICAL gate is bench/gate-qwen4.sh
#   (the eb68d48 rewrite: canonical k0t8 arm only) — see
#   docs/llama-cpp/qwen4-gate.md (Files) and repo-qa finding F20.
#   KleidiAI is a CLOSED lever for this board (docs/llama-cpp/gap-analysis.md F5:
#   SVE kernels gated to 256-bit VL, A720 is 128-bit; FACTS.md: +7-9% pp /
#   -1-7% tg), and re-enabling it needs a GitHub tarball fetch, which is banned
#   on R1.  Kept for history only — do not delete, do not run for gating.
# =============================================================================
# gate-qwen4.sh — Qwen4-35B-A3B first-serving-trial gate for MS-R1
#
# Board: Minisforum MS-R1 (CIX CP8180 Sky1, aarch64, 62 GiB LPDDR5-6400,
#        Debian 12, llama.cpp CPU-only). Binary set: the BUILD_KLEIDIAI build
#        (GGML_CPU_KLEIDIAI runtime switch, llama-patches 0003); env
#        GGML_CPU_KLEIDIAI=0 opts out, unset/1 = on.
# Model: Qwen4-35B-A3B UD-IQ4_XS GGUF, 2 shards, staged under $WORKDIR/models.
#
# Subcommands:
#   check   model discovery, shard sizes, sha256 of shard 1, tensor/load check
#           (llama-cli -m MODEL -p "Reply with OK" --check-tensors -t 8)
#           with GGML_CPU_KLEIDIAI=0 and =1
#   bench   llama-bench -m MODEL -ngl 0 -p 512,2048 -n 128 at -t 8 and -t 12,
#           KLEIDIAI 0/1, >=3 draws per config, medians + GO/BATCH/NO-GO
#   soak    background llama-server on big8 via taskset, 10-min sampler
#           (temps / MemAvailable / load -> gate-temp.log every 5 s),
#           auto-abort on thermal/RAM/swap gates, then ~32K-context needle
#           test via POST /completion (NEEDLE_OK / NEEDLE_CORRUPT)
#   report  tail structured summary (gate-report.txt) + latest verdicts
#
# Every gate decision is echoed as  GATE:<name>=PASS|FAIL  (grep-able) and
# appended to $WORKDIR/gate-report.txt.
# Exit: 0 = all gates passed, 1 = a gate failed / abort tripped, 2 = usage.
#
# Deploy: copy this dir to /root/msr1/serve on the board; run via `bash` or
# chmod +x. No hardcoded model paths: discovery + env overrides only.
# =============================================================================
set -u
export LC_ALL=C

VERSION="1.0.0"
PROG="${0##*/}"

# --------------------------------------------------------------- defaults ---
WORKDIR="${GATE_WORKDIR:-/root/msr1}"
MODEL_DIR="${GATE_MODEL_DIR:-}"
BIN_DIR="${GATE_BIN_DIR:-}"
DRAWS="${GATE_DRAWS:-3}"
PORT="${GATE_SERVER_PORT:-8080}"
SOAK_SECONDS="${GATE_SOAK_SECONDS:-600}"
SAMPLE_INTERVAL="${GATE_SAMPLE_INTERVAL:-5}"
READY_TIMEOUT="${GATE_READY_TIMEOUT:-300}"
TG_NOGO="${GATE_TG_NOGO:-2}"               # t/s below this => NO-GO
TG_BATCH="${GATE_TG_BATCH:-6}"            # t/s below this => batch-only
PP512_GO="${GATE_PP512_GO:-25}"           # t/s pp512 floor for GO
TEMP_MAX="${GATE_TEMP_MAX:-75000}"        # milli-C; abort above
MEM_MIN_KB="${GATE_MEM_MIN_KB:-4194304}"  # MemAvailable floor (KiB) = 4 GiB
SOAK_KLEIDIAI="${GATE_SOAK_KLEIDIAI:-0}"  # decode-serving regime default
DECODE_THREADS=8
BIG8="0,1,6-11"
DRY=0

LOG_DIR=""
REPORT_FILE=""
TEMP_LOG=""
SCRIPT_DIR=""
LLAMA_CLI=""
LLAMA_BENCH=""
LLAMA_SERVER=""
MODEL=""
SERVER_PID=""
SAMPLER_PID=""
ABORT_FLAG=""
GATE_FAILED=0

usage() {
  cat <<'EOF'
gate-qwen4.sh — Qwen4-35B-A3B first-serving gate (MS-R1, aarch64, CPU-only)

usage: gate-qwen4.sh <check|bench|soak|report> [options]

  check    model discovery + shard sizes + sha256(shard 1) + tensor/load
           check (llama-cli --check-tensors, -t 8) with KLEIDIAI=0 and =1
  bench    llama-bench -p 512,2048 -n 128 at -t 8 and -t 12, KLEIDIAI 0/1,
           >=3 draws each; medians + GO / BATCH-ONLY / NO-GO verdict
  soak     llama-server on big8 (taskset), 10-min sampler (temps /
           MemAvailable / load -> gate-temp.log), auto-abort on thermal /
           RAM / swap gates, then ~32K needle test (NEEDLE_OK/CORRUPT)
  report   print structured summary + latest verdict per gate

options:
  --dry-run         print commands, execute nothing
  --workdir DIR     board work dir   (default $GATE_WORKDIR or /root/msr1)
  --model-dir DIR   model dir        (default $GATE_MODEL_DIR or DIR/models)
  -h, --help        this help

env overrides: GATE_BIN_DIR, GATE_LLAMA_CLI, GATE_LLAMA_BENCH,
  GATE_LLAMA_SERVER, GATE_DRAWS, GATE_SERVER_PORT, GATE_SOAK_SECONDS,
  GATE_SAMPLE_INTERVAL, GATE_READY_TIMEOUT, GATE_TG_NOGO, GATE_TG_BATCH,
  GATE_PP512_GO, GATE_TEMP_MAX, GATE_MEM_MIN_KB, GATE_SOAK_KLEIDIAI,
  GATE_NEEDLE_DIR, GATE_NEEDLE_JSON, GATE_NEEDLE_FACT
EOF
}

ts()  { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
log() { printf '[%s] %s\n' "$(ts)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 2; }

is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# gate NAME PASS|FAIL [note] — grep-able decision line + persistent record
gate() {
  local name="$1" res="$2"; shift 2
  printf 'GATE:%s=%s\n' "$name" "$res"
  if [ "$#" -gt 0 ]; then printf '         %s\n' "$*"; fi
  case "$res" in PASS) ;; *) GATE_FAILED=1 ;; esac
  [ "$DRY" -eq 1 ] && return 0
  if [ "$#" -gt 0 ]; then
    printf '%s GATE:%s=%s %s\n' "$(ts)" "$name" "$res" "$*" >> "$REPORT_FILE"
  else
    printf '%s GATE:%s=%s\n' "$(ts)" "$name" "$res" >> "$REPORT_FILE"
  fi
}

# run CMD... — execute (or, in --dry-run, print) one command
run() {
  if [ "$DRY" -eq 1 ]; then
    if [ -w /dev/tty ] 2>/dev/null; then
      printf '[dry-run] %s\n' "$*" > /dev/tty
    else
      printf '[dry-run] %s\n' "$*"
    fi
    return 0
  fi
  log "RUN: $*"
  "$@"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

ensure_dirs() {
  [ "$DRY" -eq 1 ] && return 0
  mkdir -p "$LOG_DIR" || die "cannot create $LOG_DIR"
}

# ------------------------------------------------------------- discovery ---
find_tool() {  # find_tool NAME -> prints path, rc 0 when found
  local name="$1" d
  if [ -n "$BIN_DIR" ] && [ -x "$BIN_DIR/$name" ]; then
    printf '%s\n' "$BIN_DIR/$name"; return 0
  fi
  for d in "$WORKDIR" "$WORKDIR"/BUILD_KLEIDIAI* "$WORKDIR"/build-kleidi* \
           "$WORKDIR"/llama.cpp* "$WORKDIR"/build* "$WORKDIR"/bin \
           "$WORKDIR"/install/bin "$WORKDIR"/*/bin; do
    if [ -x "$d/$name" ]; then printf '%s\n' "$d/$name"; return 0; fi
  done
  d=$(find "$WORKDIR" -maxdepth 5 -type f -name "$name" -perm -u+x 2>/dev/null | head -n 1)
  if [ -n "$d" ]; then printf '%s\n' "$d"; return 0; fi
  return 1
}

need_tool() {  # need_tool BINARY PATH ENVVAR
  if [ -z "$2" ] || [ ! -x "$2" ]; then
    printf 'ERROR: %s not found.\n' "$1" >&2
    printf '  searched: $GATE_BIN_DIR, $WORKDIR (+ BUILD_KLEIDIAI/build*/llama.cpp* layouts)\n' >&2
    printf '  fix: set %s=/path/to/%s  or GATE_BIN_DIR=/dir\n' "$3" "$1" >&2
    exit 2
  fi
}

resolve_tools() {
  LLAMA_CLI="${GATE_LLAMA_CLI:-}"
  LLAMA_BENCH="${GATE_LLAMA_BENCH:-}"
  LLAMA_SERVER="${GATE_LLAMA_SERVER:-}"
  [ -n "$LLAMA_CLI" ]    || LLAMA_CLI=$(find_tool llama-cli || true)
  [ -n "$LLAMA_BENCH" ]  || LLAMA_BENCH=$(find_tool llama-bench || true)
  [ -n "$LLAMA_SERVER" ] || LLAMA_SERVER=$(find_tool llama-server || true)
}

discover_model() {  # prints shard-1 path, empty when not found
  find "$MODEL_DIR" -maxdepth 3 -type f -name '*-00001-of-00002.gguf' 2>/dev/null | sort | head -n 1
}

# ----------------------------------------------------------------- check ---
cmd_check() {
  resolve_tools
  need_tool llama-cli "$LLAMA_CLI" GATE_LLAMA_CLI
  ensure_dirs

  log "=== model discovery under $MODEL_DIR ==="
  MODEL=$(discover_model)
  if [ -z "$MODEL" ]; then
    gate model_found FAIL "no *-00001-of-00002.gguf under $MODEL_DIR"
    return 1
  fi
  gate model_found PASS "$MODEL"

  local base="${MODEL%-00001-of-00002.gguf}" s
  for s in "$base-00001-of-00002.gguf" "$base-00002-of-00002.gguf"; do
    if [ -f "$s" ]; then
      log "shard: $s  bytes=$(stat -c %s "$s")"
    else
      gate model_shards FAIL "missing shard: $s"
      return 1
    fi
  done
  gate model_shards PASS "2/2 shards present"

  log "sha256 of shard 1 (single full read):"
  if [ "$DRY" -eq 1 ]; then
    printf '[dry-run] sha256sum %s\n' "$MODEL"
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$MODEL" | tee -a "$REPORT_FILE"
    gate model_sha256 PASS "recorded in $REPORT_FILE"
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$MODEL" | tee -a "$REPORT_FILE"
    gate model_sha256 PASS "recorded in $REPORT_FILE"
  else
    gate model_sha256 FAIL "no sha256sum/shasum available"
  fi

  local k out rc
  for k in 0 1; do
    out="$LOG_DIR/check-kleidi$k.log"
    log "--- tensor/load check with GGML_CPU_KLEIDIAI=$k ---"
    run env GGML_CPU_KLEIDIAI="$k" "$LLAMA_CLI" \
        -m "$MODEL" -ngl 0 -p "Reply with OK" --check-tensors \
        -t "$DECODE_THREADS" -n 24 > "$out" 2>&1
    rc=$?
    if [ "$DRY" -eq 1 ]; then
      gate "tensor_check_kleidi$k" PASS "dry-run, not executed"
      continue
    fi
    if [ "$rc" -ne 0 ] && grep -qiE 'unknown argument|invalid argument|unrecognized' "$out"; then
      log "--check-tensors not accepted by this build; retrying without the flag"
      run env GGML_CPU_KLEIDIAI="$k" "$LLAMA_CLI" \
          -m "$MODEL" -ngl 0 -p "Reply with OK" \
          -t "$DECODE_THREADS" -n 24 > "$out" 2>&1
      rc=$?
    fi
    if [ "$rc" -eq 0 ] && grep -qiE '(^|[^A-Za-z])ok([^A-Za-z]|$)' "$out"; then
      gate "tensor_check_kleidi$k" PASS "rc=0, reply contains OK (log: $out)"
    elif [ "$rc" -eq 0 ]; then
      gate "tensor_check_kleidi$k" FAIL "rc=0 but no OK in reply - inspect $out"
    else
      gate "tensor_check_kleidi$k" FAIL "rc=$rc - inspect $out"
    fi
  done
}

# ------------------------------------------------------------------ bench ---
bench_val() {  # bench_val FILE REGEX -> last field of matching line, or NA
  awk -v pat="$2" '$0 ~ pat { v = $NF } END { if (v != "") printf "%s\n", v; else printf "NA\n" }' "$1"
}

median_for() {  # median_for DIR T K TEST -> median (or NA) over draws
  local dir="$1" t="$2" k="$3" test="$4" pat v f vals=""
  case "$test" in
    pp512)  pat='pp[ _]?512' ;;
    pp2048) pat='pp[ _]?2048' ;;
    tg128)  pat='tg[ _]?128' ;;
    *) printf 'NA'; return ;;
  esac
  for f in "$dir"/t${t}-k${k}-d*.log; do
    [ -f "$f" ] || continue
    v=$(bench_val "$f" "$pat")
    case "$v" in
      NA|"") ;;
      *[!0-9.]*) ;;
      *) vals="$vals $v" ;;
    esac
  done
  if [ -z "$vals" ]; then printf 'NA'; return; fi
  printf '%s\n' "$vals" | tr ' ' '\n' | grep -v '^$' | sort -n | awk '
    { a[NR] = $1 }
    END {
      if (NR == 0)     { print "NA" }
      else if (NR % 2) { printf "%.2f\n", a[(NR + 1) / 2] }
      else             { printf "%.2f\n", (a[NR / 2] + a[NR / 2 + 1]) / 2 }
    }'
}

fcmp() {  # fcmp A B -> -1 / 0 / 1 (NA treated as -inf)
  awk -v a="${1:-NA}" -v b="${2:-NA}" 'BEGIN {
    if (a == "NA") a = -1e9
    if (b == "NA") b = -1e9
    if (a + 0 < b + 0)      print -1
    else if (a + 0 > b + 0) print 1
    else                    print 0
  }'
}

cmd_bench() {
  resolve_tools
  need_tool llama-bench "$LLAMA_BENCH" GATE_LLAMA_BENCH
  ensure_dirs

  MODEL=$(discover_model)
  if [ -z "$MODEL" ]; then
    gate bench_model FAIL "no *-00001-of-00002.gguf under $MODEL_DIR"
    return 1
  fi
  gate bench_model PASS "$MODEL"

  local vals_dir="$LOG_DIR/bench" t k d out
  [ "$DRY" -eq 1 ] || mkdir -p "$vals_dir"

  log "=== llama-bench matrix: threads {8,12} x KLEIDIAI {0,1} x $DRAWS draws ==="
  for t in 8 12; do
    for k in 0 1; do
      for d in $(seq 1 "$DRAWS"); do
        out="$vals_dir/t${t}-k${k}-d${d}.log"
        run env GGML_CPU_KLEIDIAI="$k" "$LLAMA_BENCH" \
            -m "$MODEL" -ngl 0 -p 512,2048 -n 128 -t "$t" > "$out" 2>&1
      done
    done
  done

  if [ "$DRY" -eq 1 ]; then
    log "[dry-run] bench plan complete ($(( 2 * 2 * DRAWS )) commands); medians/verdict skipped"
    return 0
  fi

  log "=== bench medians ==="
  printf '%-8s %-9s %-10s %-10s %-10s\n' "threads" "KLEIDIAI" "pp512" "pp2048" "tg128"
  for t in 8 12; do
    for k in 0 1; do
      printf '%-8s %-9s %-10s %-10s %-10s\n' \
        "$t" "$k" \
        "$(median_for "$vals_dir" "$t" "$k" pp512)" \
        "$(median_for "$vals_dir" "$t" "$k" pp2048)" \
        "$(median_for "$vals_dir" "$t" "$k" tg128)"
    done
  done

  # serving config = t 8; pick the KleidiAI arm with the better tg128
  local tg8k0 tg8k1 best_tg best_k pp_best
  tg8k0=$(median_for "$vals_dir" 8 0 tg128)
  tg8k1=$(median_for "$vals_dir" 8 1 tg128)
  if [ "$(fcmp "$tg8k0" "$tg8k1")" = "1" ]; then
    best_tg="$tg8k1"; best_k=1
  else
    best_tg="$tg8k0"; best_k=0
  fi
  pp_best=$(median_for "$vals_dir" 8 "$best_k" pp512)

  local verdict
  if [ "$(fcmp "$best_tg" "$TG_NOGO")" = "-1" ]; then
    verdict="NO-GO (tg128 $best_tg < $TG_NOGO)"
  elif [ "$(fcmp "$best_tg" "$TG_BATCH")" = "-1" ]; then
    verdict="BATCH-ONLY ($TG_NOGO <= tg128 $best_tg < $TG_BATCH)"
  elif [ "$(fcmp "$pp_best" "$PP512_GO")" = "-1" ]; then
    verdict="BATCH-ONLY (tg128 $best_tg ok but pp512 $pp_best < $PP512_GO)"
  else
    verdict="GO (tg128 $best_tg >= $TG_BATCH, pp512 $pp_best >= $PP512_GO)"
  fi
  log "bench verdict: $verdict"

  case "$verdict" in
    GO*)  gate bench_verdict PASS "$verdict; best arm KLEIDIAI=$best_k" ;;
    *)    gate bench_verdict FAIL "$verdict; best arm KLEIDIAI=$best_k" ;;
  esac
  if [ "$(fcmp "$best_tg" "$TG_BATCH")" != "-1" ]; then
    gate bench_tg PASS "tg128 $best_tg >= $TG_BATCH"
  else
    gate bench_tg FAIL "tg128 $best_tg < $TG_BATCH"
  fi
  if [ "$(fcmp "$pp_best" "$PP512_GO")" != "-1" ]; then
    gate bench_pp512 PASS "pp512 $pp_best >= $PP512_GO"
  else
    gate bench_pp512 FAIL "pp512 $pp_best < $PP512_GO"
  fi
}

# ------------------------------------------------------------------- soak ---
max_thermal() {  # prints max thermal-zone temp in milli-C (0 when unreadable)
  local m=0 t f
  for f in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$f" ] || continue
    t=$(cat "$f" 2>/dev/null) || continue
    case "$t" in *[!0-9]*) continue ;; esac
    [ "$t" -gt "$m" ] && m=$t
  done
  printf '%s' "$m"
}

kill_server() {
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    sleep 2
    kill -9 "$SERVER_PID" 2>/dev/null || true
  fi
}

cleanup() {
  trap - INT TERM EXIT
  kill_server
  if [ -n "$SAMPLER_PID" ] && kill -0 "$SAMPLER_PID" 2>/dev/null; then
    kill "$SAMPLER_PID" 2>/dev/null || true
  fi
}

soak_sampler() {  # runs in background subshell; aborts on gate trips
  local end tmax memkb swap_t swap_f swap_used load1
  end=$(( $(date +%s) + SOAK_SECONDS ))
  while [ "$(date +%s)" -lt "$end" ]; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
      printf '\n!!! ERROR: llama-server (pid %s) died during soak !!!\n\n' "$SERVER_PID" >&2
      gate soak_server FAIL "server process died during soak"
      touch "$ABORT_FLAG" 2>/dev/null || true
      exit 1
    fi
    tmax=$(max_thermal)
    memkb=$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo)
    swap_t=$(awk '/^SwapTotal:/ { print $2; exit }' /proc/meminfo)
    swap_f=$(awk '/^SwapFree:/ { print $2; exit }' /proc/meminfo)
    swap_used=$(( ${swap_t:-0} - ${swap_f:-0} ))
    load1=$(cut -d' ' -f1 /proc/loadavg)
    printf '%s temp_max_mc=%s mem_avail_kb=%s load1=%s swap_used_kb=%s\n' \
      "$(ts)" "$tmax" "${memkb:-0}" "$load1" "$swap_used" >> "$TEMP_LOG"
    if [ "$tmax" -gt "$TEMP_MAX" ]; then
      printf '\n!!! ERROR: THERMAL GATE TRIPPED: %s mC > %s mC - aborting soak !!!\n\n' "$tmax" "$TEMP_MAX" >&2
      gate soak_temp FAIL "thermal ${tmax} mC > ${TEMP_MAX} mC"
      touch "$ABORT_FLAG" 2>/dev/null || true
      kill_server
      exit 1
    fi
    if [ -n "${memkb:-}" ] && [ "$memkb" -lt "$MEM_MIN_KB" ]; then
      printf '\n!!! ERROR: RAM GATE TRIPPED: MemAvailable %s KiB < %s KiB - aborting soak !!!\n\n' "$memkb" "$MEM_MIN_KB" >&2
      gate soak_ram FAIL "MemAvailable ${memkb} KiB < ${MEM_MIN_KB} KiB"
      touch "$ABORT_FLAG" 2>/dev/null || true
      kill_server
      exit 1
    fi
    if [ "$swap_used" -gt 0 ]; then
      printf '\n!!! ERROR: SWAP GATE TRIPPED: %s KiB swap used - aborting soak !!!\n\n' "$swap_used" >&2
      gate soak_swap FAIL "swap active: ${swap_used} KiB used"
      touch "$ABORT_FLAG" 2>/dev/null || true
      kill_server
      exit 1
    fi
    sleep "$SAMPLE_INTERVAL"
  done
  gate soak_sampler PASS "completed ${SOAK_SECONDS}s window (samples in $TEMP_LOG)"
}

cmd_soak() {
  resolve_tools
  need_tool llama-server "$LLAMA_SERVER" GATE_LLAMA_SERVER
  require_cmd taskset
  require_cmd curl
  ensure_dirs

  MODEL=$(discover_model)
  if [ -z "$MODEL" ]; then
    gate soak_model FAIL "no *-00001-of-00002.gguf under $MODEL_DIR"
    return 1
  fi
  gate soak_model PASS "$MODEL"

  # needle artifacts — resolved up front so we fail before burning the window
  local needle_dir needle_json needle_fact_file needle_fact
  needle_dir="${GATE_NEEDLE_DIR:-$WORKDIR/gate-needle}"
  needle_json="${GATE_NEEDLE_JSON:-}"
  needle_fact_file="${GATE_NEEDLE_FACT:-}"
  if [ -z "$needle_json" ]; then
    if [ ! -f "$needle_dir/needle_prompt.json" ]; then
      if [ -f "$SCRIPT_DIR/gen-needle.sh" ]; then
        if [ "$DRY" -ne 1 ]; then
          log "generating needle harness into $needle_dir"
          bash "$SCRIPT_DIR/gen-needle.sh" "$needle_dir" \
            || { gate soak_needle FAIL "gen-needle.sh failed"; return 1; }
        fi
      else
        gate soak_needle FAIL "no $needle_dir/needle_prompt.json and no gen-needle.sh next to $PROG"
        return 1
      fi
    fi
    needle_json="$needle_dir/needle_prompt.json"
    needle_fact_file="$needle_dir/needle_fact.txt"
  fi
  needle_fact=$(cat "$needle_fact_file" 2>/dev/null || true)
  if [ -z "$needle_fact" ]; then
    gate soak_needle FAIL "needle fact empty/missing: $needle_fact_file"
    return 1
  fi

  local srv_log="$LOG_DIR/soak-server.log"
  local needle_out="$LOG_DIR/needle-response.json"
  local curl_rc

  if [ "$DRY" -eq 1 ]; then
    printf '[dry-run] env GGML_CPU_KLEIDIAI=%s taskset -c %s %s -m %s -ngl 0 -t %d -c 32768 -b 2048 -ub 512 -fa on --host 127.0.0.1 --port %d > %s 2>&1 &\n' \
      "$SOAK_KLEIDIAI" "$BIG8" "$LLAMA_SERVER" "$MODEL" "$DECODE_THREADS" "$PORT" "$srv_log"
    printf '[dry-run] sampler: every %ss for %ss -> %s; abort when temp>%s mC | MemAvailable<%s KiB | swap>0 | server dies\n' \
      "$SAMPLE_INTERVAL" "$SOAK_SECONDS" "$TEMP_LOG" "$TEMP_MAX" "$MEM_MIN_KB"
    printf '[dry-run] needle: curl -sS -m 2400 -H "Content-Type: application/json" --data-binary @%s http://127.0.0.1:%s/completion > %s ; grep -qF fact => NEEDLE_OK / NEEDLE_CORRUPT\n' \
      "$needle_json" "$PORT" "$needle_out"
    return 0
  fi

  log "starting llama-server on big8 ($BIG8), KLEIDIAI=$SOAK_KLEIDIAI, port $PORT"
  env GGML_CPU_KLEIDIAI="$SOAK_KLEIDIAI" taskset -c "$BIG8" \
    "$LLAMA_SERVER" -m "$MODEL" -ngl 0 -t "$DECODE_THREADS" \
    -c 32768 -b 2048 -ub 512 -fa on \
    --host 127.0.0.1 --port "$PORT" > "$srv_log" 2>&1 &
  SERVER_PID=$!
  log "server pid=$SERVER_PID log=$srv_log"

  local waited=0 healthy=0
  while [ "$waited" -lt "$READY_TIMEOUT" ]; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
      log "ERROR: server died during startup; tail of $srv_log:"
      tail -n 20 "$srv_log" >&2 || true
      gate soak_server FAIL "died during startup (see $srv_log)"
      return 1
    fi
    if curl -sf -m 3 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
      healthy=1
      break
    fi
    sleep 3
    waited=$((waited + 3))
  done
  if [ "$healthy" -ne 1 ]; then
    log "ERROR: server not healthy after ${READY_TIMEOUT}s; tail of $srv_log:"
    tail -n 20 "$srv_log" >&2 || true
    gate soak_server FAIL "not healthy after ${READY_TIMEOUT}s (see $srv_log)"
    kill_server
    return 1
  fi
  gate soak_server PASS "healthy on 127.0.0.1:$PORT (pid $SERVER_PID)"

  ABORT_FLAG="$LOG_DIR/soak-abort.flag"
  rm -f "$ABORT_FLAG"
  soak_sampler &
  SAMPLER_PID=$!
  log "sampler pid=$SAMPLER_PID -> $TEMP_LOG (every ${SAMPLE_INTERVAL}s for ${SOAK_SECONDS}s)"

  # needle test: repeated-pattern filler, unique indices, embedded fact
  log "needle test: POST /completion with ~32K-token prompt"
  run curl -sS -m 2400 -H 'Content-Type: application/json' \
      --data-binary @"$needle_json" \
      "http://127.0.0.1:$PORT/completion" > "$needle_out"
  curl_rc=$?
  if [ "$curl_rc" -ne 0 ]; then
    log "NEEDLE_CORRUPT"
    gate soak_needle FAIL "curl rc=$curl_rc (server unreachable or timeout); see $needle_out"
  elif grep -qF "$needle_fact" "$needle_out"; then
    log "NEEDLE_OK"
    gate soak_needle PASS "fact '$needle_fact' present in completion response"
  else
    log "NEEDLE_CORRUPT"
    gate soak_needle FAIL "fact '$needle_fact' NOT found in response - output garbled/lost"
  fi

  # let the sampling window finish, then tear down
  if [ -n "$SAMPLER_PID" ]; then
    wait "$SAMPLER_PID" || true
    SAMPLER_PID=""
  fi
  kill_server
  SERVER_PID=""

  if [ -f "$ABORT_FLAG" ]; then
    log "ERROR: soak aborted by a gate trip - see $TEMP_LOG and $REPORT_FILE"
    return 1
  fi
  gate soak_temp PASS "no thermal trip during ${SOAK_SECONDS}s window (samples in $TEMP_LOG)"
  gate soak_ram PASS "MemAvailable stayed >= ${MEM_MIN_KB} KiB"
  gate soak_swap PASS "no swap activity during window"
  return 0
}

# ----------------------------------------------------------------- report ---
cmd_report() {
  echo "== $REPORT_FILE (last 80 lines) =="
  if [ -f "$REPORT_FILE" ]; then
    tail -n 80 "$REPORT_FILE"
  else
    echo "(no $REPORT_FILE yet)"
  fi
  echo
  echo "== latest verdict per gate =="
  local g line
  for g in model_found model_shards model_sha256 \
           tensor_check_kleidi0 tensor_check_kleidi1 \
           bench_model bench_tg bench_pp512 bench_verdict \
           soak_model soak_server soak_sampler soak_temp soak_ram soak_swap soak_needle; do
    line=$(grep " GATE:$g=" "$REPORT_FILE" 2>/dev/null | tail -n 1)
    if [ -n "$line" ]; then printf '%s\n' "$line"; else printf 'GATE:%s= (never run)\n' "$g"; fi
  done
  echo
  if [ -f "$TEMP_LOG" ]; then
    echo "== $TEMP_LOG (last 5 samples) =="
    tail -n 5 "$TEMP_LOG"
  fi
}

# ------------------------------------------------------------------- main ---
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
trap cleanup EXIT

SUBCMD="${1:-}"
[ $# -gt 0 ] && shift
case "$SUBCMD" in -h|--help) usage; exit 0 ;; esac

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)   DRY=1; shift ;;
    --workdir)   [ $# -ge 2 ] || die "--workdir needs a value"; WORKDIR="$2"; shift 2 ;;
    --model-dir) [ $# -ge 2 ] || die "--model-dir needs a value"; MODEL_DIR="$2"; shift 2 ;;
    -h|--help)   usage; exit 0 ;;
    *)           printf 'unknown option: %s\n' "$1" >&2; usage; exit 2 ;;
  esac
done

[ -n "$MODEL_DIR" ] || MODEL_DIR="$WORKDIR/models"
LOG_DIR="$WORKDIR/gate-logs"
REPORT_FILE="$WORKDIR/gate-report.txt"
TEMP_LOG="$WORKDIR/gate-temp.log"
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)

# sanity on numeric knobs (fall back to defaults, loudly)
for pair in "DRAWS:$DRAWS" "SOAK_SECONDS:$SOAK_SECONDS" "SAMPLE_INTERVAL:$SAMPLE_INTERVAL" "PORT:$PORT"; do
  name="${pair%%:*}"; val="${pair#*:}"
  if ! is_uint "$val" || [ "$val" -lt 1 ]; then
    log "WARN: $name='$val' not a positive integer; using compiled default"
    case "$name" in
      DRAWS) DRAWS=3 ;; SOAK_SECONDS) SOAK_SECONDS=600 ;;
      SAMPLE_INTERVAL) SAMPLE_INTERVAL=5 ;; PORT) PORT=8080 ;;
    esac
  fi
done

if [ -z "$SUBCMD" ]; then usage; exit 2; fi
case "$SUBCMD" in
  check)  cmd_check ;;
  bench)  cmd_bench ;;
  soak)   cmd_soak ;;
  report) cmd_report ;;
  *) printf 'unknown subcommand: %s\n' "$SUBCMD" >&2; usage; exit 2 ;;
esac
rc=$?
if [ "$GATE_FAILED" -ne 0 ] || [ "$rc" -ne 0 ]; then
  log "RESULT: gate failures present - see GATE: lines above and $REPORT_FILE"
  exit 1
fi
log "RESULT: all executed gates passed"
exit 0