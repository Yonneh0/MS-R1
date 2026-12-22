#!/usr/bin/env bash
# gov-arm.sh — performance-governor arm for the MS-R1 recovery day.
# Board: MS-R1 (CIX CP8180, aarch64): big = CPU 0,1,6-11 (A720), small = 2-5 (A520).
# Sets scaling_governor=performance + scaling_max_freq=<hardware max> on EVERY cpufreq
# policy, prints per-policy before/after, holds the window ~1 minute (arm), then reverts
# every policy cleanly via the EXIT trap (also on INT/TERM/any failure path).
#
# usage:  gov-arm.sh [HOLD_SECONDS] [-- CMD...]
#   HOLD_SECONDS  idle hold length when no CMD given (default 60)
#   CMD...        command to run inside the perf window; wrapped as:
#                 bq run gov-perf-arm -- CMD   (registry run-id + status)
#
# bq integration (bench/README.md policy): 'bq precheck' first (mandatory discipline);
# the arm registers run-id 'gov-perf-hold' (no CMD) or 'gov-perf-arm' (with CMD) under
# $BQ_RUNS (default /root/benchruns on the board). BQ_STRICT=1 by default: mid-flight
# contention kills the arm — a perf window must never overlap another bench.
#
# SVE_CNT: NOT read here by design — the llama-server 'system_info' line is read by the
# separate helper sve-read.sh (run it after any server/bench start). As a courtesy this
# script greps pre-existing logs under /root/msr1 for an already-present system_info/SVE
# line and prints it when found.
#
# exit: 0 ok · 4 usage · 75 bq refused · 77 no write access to cpufreq (not root)
set -euo pipefail

BQ="${BQ_BIN:-/root/msr1/bq}"
CPUFREQ_DIR="${CPUFREQ_DIR:-/sys/devices/system/cpu/cpufreq}"
HOLD_DEFAULT=60
LOG_HINT_DIR="${LOG_HINT_DIR:-/root/msr1}"
export BQ_STRICT="${BQ_STRICT:-1}"

say() { printf 'gov-arm  %s\n' "$*"; }
die() { printf 'gov-arm ERROR: %s\n' "$*" >&2; exit "${2:-4}"; }

usage() {
  cat <<'EOF'
usage: gov-arm.sh [HOLD_SECONDS] [-- CMD...]
  HOLD_SECONDS  idle perf-window hold (default 60)
  CMD...        run CMD under bq inside the perf window (run-id gov-perf-arm)
EOF
}

# ---- args ----
HOLD=""
CMD=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --) shift; CMD=("$@"); break ;;
    *) if [ -z "$HOLD" ]; then HOLD="$1"; else die "unexpected argument: $1"; fi; shift ;;
  esac
done
if [ -n "$HOLD" ]; then
  case "$HOLD" in ''|*[!0-9]*) die "HOLD_SECONDS must be a positive integer: $HOLD" ;; esac
  if [ "$HOLD" -lt 1 ]; then die "HOLD_SECONDS must be >= 1"; fi
fi

# ---- bq precheck (mandatory discipline) ----
rc=0
if [ -x "$BQ" ]; then
  "$BQ" precheck || rc=$?
  if [ "$rc" -ne 0 ]; then
    say "bq precheck refused (exit $rc) - board busy; fix the environment, then retry"
    exit 75
  fi
else
  say "WARN: $BQ not found - arm will run UNREGISTERED (no run-id in registry)"
fi

# ---- cpufreq policies ----
shopt -s nullglob
POLS=( "$CPUFREQ_DIR"/policy* )
shopt -u nullglob
if [ "${#POLS[@]}" -eq 0 ]; then die "no cpufreq policies under $CPUFREQ_DIR (not an arm64 Linux?)"; fi

show_policies() { # show_policies LABEL
  local label="$1" p g m c j=0
  say "-- $label --"
  for p in "${POLS[@]}"; do
    g=$(cat "$p/scaling_governor" 2>/dev/null || echo '?')
    m=$(cat "$p/scaling_max_freq" 2>/dev/null || echo '?')
    c=$(cat "$p/scaling_cur_freq" 2>/dev/null || echo 'NA')
    say "policy$j governor=$g scaling_max_freq=$m scaling_cur_freq=$c"
    j=$((j+1))
  done
}

OLD_GOV=()
OLD_MAX=()
i=0
for p in "${POLS[@]}"; do
  if [ ! -w "$p/scaling_governor" ]; then die "not writable: $p/scaling_governor (run as root)" 77; fi
  OLD_GOV[$i]=$(cat "$p/scaling_governor")
  OLD_MAX[$i]=$(cat "$p/scaling_max_freq")
  i=$((i+1))
done

show_policies "BEFORE"

# ---- apply performance on every policy ----
HW_MAX=$(cat "${POLS[0]}/cpuinfo_max_freq" 2>/dev/null || echo '')
if [ -z "$HW_MAX" ]; then HW_MAX=$(cat "${POLS[0]}/scaling_max_freq"); fi
for p in "${POLS[@]}"; do
  printf 'performance\n' > "$p/scaling_governor"
  printf '%s\n' "$HW_MAX" > "$p/scaling_max_freq"
done
show_policies "AFTER (performance)"
say "hardware max freq: ${HW_MAX} kHz pinned on ${#POLS[@]} policy/policies"

# ---- SVE_CNT courtesy readout (the real readout lives in sve-read.sh) ----
say "SVE_CNT: live readout = separate helper sve-read.sh (llama system_info line)."
sve=$(grep -h -m1 'SVE_CNT' "$LOG_HINT_DIR"/gate-logs/*.log "$LOG_HINT_DIR"/*server*.log 2>/dev/null || true)
if [ -n "$sve" ]; then
  say "pre-existing system_info line: $sve"
else
  say "no pre-existing SVE_CNT line in logs yet (expected before the first bench/server start)"
fi

# ---- EXIT trap: revert cleanly ----
RESTORED=0
restore() {
  if [ "$RESTORED" -eq 1 ]; then return 0; fi
  RESTORED=1
  local j=0 p
  for p in "${POLS[@]}"; do
    if [ -w "$p/scaling_governor" ]; then
      printf '%s\n' "${OLD_GOV[$j]}" > "$p/scaling_governor" 2>/dev/null || true
      printf '%s\n' "${OLD_MAX[$j]}"  > "$p/scaling_max_freq"   2>/dev/null || true
    fi
    j=$((j+1))
  done
  show_policies "REVERTED (EXIT trap)"
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- the arm (~1 min) ----
if [ "${#CMD[@]}" -gt 0 ]; then
  arm_name="gov-perf-arm"
  say "arm: running CMD under bq ($arm_name, strict=$BQ_STRICT)"
  arc=0
  if [ -x "$BQ" ]; then
    "$BQ" run "$arm_name" -- "${CMD[@]}" || arc=$?
  else
    "${CMD[@]}" || arc=$?
  fi
else
  HOLD="${HOLD:-$HOLD_DEFAULT}"
  arm_name="gov-perf-hold"
  say "arm: idle perf-window hold ${HOLD}s under bq ($arm_name, strict=$BQ_STRICT)"
  arc=0
  if [ -x "$BQ" ]; then
    "$BQ" run "$arm_name" -- sleep "$HOLD" || arc=$?
  else
    sleep "$HOLD"
  fi
fi

say "GOV-ARM-DONE exit=$arc $(date -u)"
exit "$arc"