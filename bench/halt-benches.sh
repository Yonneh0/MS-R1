#!/bin/sh
# halt-benches.sh — full bench stop tool (lead-authored; the "operator-ordered" attribution was withdrawn 2026-12-20 — no operator order exists; see bench/README.md). Parent-first kills. No deletes.
echo "=== BEFORE ==="
ps -eo pid,ppid,etimes,comm,args --no-headers | grep -E 'needle|llama-|r1-build|f1bench|bq ' | grep -v grep || echo "(none)"
# parents first: wrapper scripts, then runner, then servers
for pat in needle-mtp.sh r1-build.sh f1bench.sh f1rest.sh; do
  pids=$(pgrep -f "$pat" || true)
  [ -n "$pids" ] && echo "KILL $pat -> $pids" && kill $pids 2>/dev/null
done
sleep 2
for pat in "bq run" llama-server llama-cli llama-bench; do
  pids=$(pgrep -f "$pat" || true)
  [ -n "$pids" ] && echo "KILL $pat -> $pids" && kill $pids 2>/dev/null
done
sleep 3
pids=$(pgrep -f 'llama-|needle|bq run|r1-build' || true)
[ -n "$pids" ] && { echo "force: $pids"; kill -9 $pids 2>/dev/null; }
sleep 1
echo "=== AFTER ==="
pgrep -af 'llama-|needle|r1-build|f1bench|bq run' || echo "ALL-CLEAR"
free -g | head -2
echo HALT-DONE
