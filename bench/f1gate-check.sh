#!/usr/bin/env bash
# f1gate-check.sh — READ-ONLY pre-f1bench gate snapshot (one pass, nothing written,
# no bq lock taken). The four things f1bench.sh (F1 quant A/B: Q4_K_M vs IQ4_XS,
# t8/t7, -ngl 0, p512/n128) needs before it may start:
#   1. verdict.txt  — needle-MTP gate verdict exists and is non-empty
#                      (/root/msr1/needle/verdict.txt: NEEDLE_OK / NEEDLE_DIVERGE / ...)
#   2. llama procs  — zero llama-cli / llama-server / llama-bench processes
#   3. loadavg      — 1-min load below F1_LOAD_MAX (default 3 — the same bar
#                      r1-build.sh waits on before it builds)
#   4. build-b5     — /root/msr1/build-b5/bin exists with llama-cli + llama-server
# bq integration: prints `bq status` (read-only: lock holder, pressure, foreign pids)
# into the snapshot; never runs a bench, never registers a run, never deletes anything.
# exit: 0 = all PASS (f1bench may run) · 1 = at least one FAIL · 4 = usage
set -euo pipefail

VERDICT="${F1_VERDICT:-/root/msr1/needle/verdict.txt}"
B5DIR="${F1_B5:-/root/msr1/build-b5}"
BQ="${BQ_BIN:-/root/msr1/bq}"
LOAD_MAX="${F1_LOAD_MAX:-3}"

case "${1:-}" in
  -h|--help)
    cat <<'EOF'
usage: f1gate-check.sh   (read-only; no options)
prints F1CHECK:<item>=PASS|FAIL lines + F1GATE:PASS|FAIL summary; exit 0 when green.
EOF
    exit 0 ;;
  "") ;;
  *) printf 'f1gate  unknown argument: %s (this script takes none)\n' "$1" >&2; exit 4 ;;
esac

say() { printf 'f1gate  %s\n' "$*"; }
fails=0
check() { # check NAME PASS|FAIL [NOTE]
  say "F1CHECK:$1=$2 ${3:-}"
  if [ "$2" != PASS ]; then fails=$((fails+1)); fi
}

say "f1gate-check $(date -u +%Y-%m-%dT%H:%M:%SZ) host=$(hostname 2>/dev/null || echo '?')"

# ---- 1. verdict.txt (needle-MTP gate done) ----
if [ -s "$VERDICT" ]; then
  vline=$(head -1 "$VERDICT" 2>/dev/null || true)
  check verdict PASS "exists: $VERDICT (first line: $vline)"
else
  check verdict FAIL "missing or empty: $VERDICT (needle-MTP judge not done / not run)"
fi

# ---- 2. llama processes (board quiet) ----
n=0
for pat in llama-cli llama-server llama-bench; do
  c=$(pgrep -c -x "$pat" 2>/dev/null || true)
  n=$(( n + ${c:-0} ))
done
if [ "$n" -eq 0 ]; then
  check procs PASS "0 llama-cli/llama-server/llama-bench processes"
else
  check procs FAIL "$n llama-* process(es) running (board not quiet)"
fi

# ---- 3. loadavg ----
l1=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || true)
if [ -z "$l1" ]; then
  check loadavg FAIL "/proc/loadavg unreadable"
elif awk -v l="$l1" -v m="$LOAD_MAX" 'BEGIN{exit !(l < m)}'; then
  check loadavg PASS "load1=$l1 < $LOAD_MAX"
else
  check loadavg FAIL "load1=$l1 >= $LOAD_MAX (wait for quiet, as r1-build.sh does)"
fi

# ---- 4. build-b5 (F3/F1 target build landed) ----
if [ -d "$B5DIR" ] && [ -x "$B5DIR/bin/llama-cli" ] && [ -x "$B5DIR/bin/llama-server" ]; then
  check build-b5 PASS "$B5DIR/bin has llama-cli + llama-server"
elif [ -d "$B5DIR" ]; then
  check build-b5 FAIL "$B5DIR exists but bin/llama-cli|llama-server missing/incomplete"
else
  check build-b5 FAIL "$B5DIR missing (build-b5 not built yet)"
fi

# ---- bq status (read-only integration; never takes the lock) ----
if [ -x "$BQ" ]; then
  say "-- bq status (read-only) --"
  "$BQ" status 2>/dev/null || say "bq status failed (non-fatal; this check is read-only)"
else
  say "-- bq not found at $BQ (skip status) --"
fi

if [ "$fails" -eq 0 ]; then
  say "F1GATE:PASS all four checks green - f1bench may run (every arm through bq)"
  exit 0
fi
say "F1GATE:FAIL $fails check(s) red - do NOT start f1bench; fix the above first"
exit 1