#!/usr/bin/env bash
# sve-read.sh — 15-second PURE readout of SVE facts on MS-R1. No bench run, no writes,
# no bq lock, nothing to revert. One compact block:
#   1. /proc/cpuinfo aarch64 features (sve/sve2/i8mm/bf16 flags + CPU implementer/part)
#   2. lscpu summary (when present)
#   3. kernel-exposed SVE vector-length probe: /proc/sys/abi/* via python3 when present,
#      else raw /proc reads — read whatever exists, degrade gracefully (mainline arm64
#      kernels expose no VL file; absence is expected, not an error)
#   4. llama system_info SVE lines: (a) llama-cli --version-style run from
#      /root/msr1/build-b1/bin/ (stderr+stdout grep, 10 s cap), (b) grep of pre-existing
#      llama logs under /root/msr1 for system_info / SVE_CNT (the line is free at any
#      bench/server start — GAP-ANALYSIS F3).
# Fact sheet: SVE_CNT=16 => 128-bit SVE VL (Cortex-A720) => KleidiAI-SVE (gated to
# 256-bit) excluded; GAP-ANALYSIS F4 (#34219 128-bit SVE prefill regression) relevant.
set -euo pipefail

BIN_DIR="${SVE_BIN_DIR:-/root/msr1/build-b1/bin}"

say() { printf '%s\n' "$*"; }

say "=== SVE-READ MS-R1 $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="

# ---- 1. /proc/cpuinfo ----
say "-- /proc/cpuinfo --"
if [ -r /proc/cpuinfo ]; then
  n=$(grep -c '^processor' /proc/cpuinfo || true)
  say "processors: ${n:-?}"
  impl=$(grep -m1 'CPU implementer' /proc/cpuinfo 2>/dev/null | awk '{print $NF}' || true)
  part=$(grep -m1 'CPU part' /proc/cpuinfo 2>/dev/null | awk '{print $NF}' || true)
  say "cpu0 implementer=${impl:-?} part=${part:-?}"
  feat=$(grep -m1 '^Features' /proc/cpuinfo || true)
  say "${feat:-no Features line}"
  for f in sve sve2 i8mm bf16 asimdhp; do
    case " $feat " in
      *" $f "*) say "feature $f: yes" ;;
      *)        say "feature $f: no" ;;
    esac
  done
else
  say "/proc/cpuinfo not readable"
fi

# ---- 2. lscpu ----
say "-- lscpu --"
if command -v lscpu >/dev/null 2>&1; then
  lscpu 2>/dev/null | grep -E '^(Model name|Vendor|CPU \(s\)|Thread|Core|Socket|NUMA|CPU max MHz|CPU min MHz|BIOS Model name)' || true
else
  say "lscpu not present (skip)"
fi

# ---- 3. kernel-exposed SVE VL probe ----
say "-- kernel SVE-VL probe (/proc/sys/abi) --"
HAVE_PY=0
if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then
  HAVE_PY=1   # real interpreter (a Store-stub 'python3' fails the import probe)
fi
if [ "$HAVE_PY" -eq 1 ]; then
  python3 - <<'PY' || true
import glob
found = False
for pat in ("/proc/sys/abi/*", "/proc/sys/abi/sve*", "/sys/devices/system/cpu/sve*"):
    for f in sorted(glob.glob(pat)):
        try:
            with open(f, "rb") as fh:
                data = fh.read(256).decode("utf-8", "replace").strip()
            print("kernel-file %s = %r" % (f, data))
            found = True
        except OSError as exc:
            print("kernel-file %s: unreadable (%s)" % (f, exc.strerror))
if not found:
    print("no kernel-exposed SVE vector-length file (mainline kernels expose none;"
          " /proc/sys/abi absent or empty) - degrading gracefully")
PY
else
  # /proc-only fallback (no python3)
  if [ -d /proc/sys/abi ]; then
    found=0
    for f in /proc/sys/abi/*; do
      [ -f "$f" ] || continue
      v=$(cat "$f" 2>/dev/null | head -1 || true)
      say "kernel-file $f = $v"
      found=1
    done
    if [ "$found" -ne 1 ]; then say "no readable files under /proc/sys/abi"; fi
  else
    say "/proc/sys/abi absent - no kernel-exposed SVE VL; degrading gracefully"
  fi
fi

# ---- 4. llama system_info (SVE_CNT) ----
say "-- llama system_info (SVE_CNT) --"
if [ -x "$BIN_DIR/llama-cli" ]; then
  vrc=0
  vout=$(timeout 10 "$BIN_DIR/llama-cli" --version 2>&1) || vrc=$?
  sve=$(printf '%s\n' "$vout" | grep -iE 'system_info|SVE' | head -3 || true)
  if [ -n "$sve" ]; then
    say "llama-cli --version (rc=$vrc) carried a system_info/SVE line:"
    printf '%s\n' "$sve"
  else
    say "llama-cli --version (rc=$vrc) printed no system_info/SVE line (stock --version exits before backend init; see log grep below)"
  fi
else
  say "no llama-cli at $BIN_DIR/llama-cli (skip version-run; override SVE_BIN_DIR)"
fi

hits=""
for pat in /root/msr1/gate-logs/*.log /root/msr1/*server*.log /root/msr1/psh/*.err /root/msr1/lad/*.err /root/msr1/f1out/*.out /root/msr1/build-b5-smoke.txt; do
  [ -e "$pat" ] || continue
  h=$(grep -h -m2 -E 'system_info|SVE_CNT' "$pat" 2>/dev/null || true)
  if [ -n "$h" ]; then hits="$hits$h"$'\n'; fi
done
if [ -n "$hits" ]; then
  say "system_info/SVE lines from existing logs:"
  printf '%s' "$hits" | head -8
else
  say "no system_info/SVE line in existing logs yet (run any bench/server once, then re-read)"
fi

say "fact: SVE_CNT=16 => 128-bit SVE VL (A720); KleidiAI-SVE is 256-bit-gated => excluded (GAP-ANALYSIS F5)"
say "=== END SVE-READ ==="
exit 0