#!/usr/bin/env bash
# gpu-sampler.sh — 1 Hz telemetry sampler for V100 bench rows (MS-R1).
#
# CSV schema (one row per second):
#   epoch,clocks_sm,clocks_mem,temp_c,power_w,util_pct,mem_used,reasons
#
# TEMPERATURE SOURCE — where the value comes from (recorded 2026-12-20):
#   Driverless primary path: BAR0 + 0x020460 on the GPU's PCI resource0.
#     - This is the nouveau `gp100_temp_get` path, which also covers Volta.
#       FACTS.md, V100 chapter: "GPU temperature is readable with no driver
#       at all" — "no driver => no temperature" is false.
#     - Decode (FACTS.md, same entry): raw 32-bit little-endian read at
#       BAR0+0x020460; bit 0x20000000 = valid, bit 0x40000000 = shadowed;
#       temp_degC = (raw & 0x0001fff8) >> 8.
#     - Measured 52-53 degC idle during bring-up over this exact path
#       (docs/v100/arm64-nvidia-bringup.md, closed-items table).
#   When a driver is up, nvidia-smi temperature.gpu is used instead (richer
#   source: clocks/power/util come with it). The source in use is announced
#   on stderr at start; a mid-run driver loss falls back to BAR0 per row.
#
# FAILURE MARKERS (audit S3-G): a failed sample emits a marker line
#   "# ERR <epoch> <reason>" on stderr instead of a silent gap, so CSV gaps
#   are never indistinguishable from sampler death.
#
# STATUS: repo-side implementation (2026-12-20). The live board copy is
#   /root/b60/gpu-sampler.sh, which still implements the retracted NVML-only
#   view; deploying this file to the board is a board operation and requires
#   lead approval (docs/llama-cpp/known-issues.md). NOT YET RUN ON HARDWARE.
#
# Usage: gpu-sampler.sh [outfile]        (rows to stdout unless redirected)
#        SAMPLES=n gpu-sampler.sh        (n rows then exit — smoke test)
# Env:   GPU_BDF  (default 0000:c1:00.0 — the V100 endpoint per FACTS.md /
#                  cuda-build-bench.md; override for other slots)
# Requires: root (resource0), bash, coreutils, od. No NVML dependency.
#
# SAFETY: reads one aligned 4-byte register from resource0. Do not point this
#   at a powered-down engine's register window (bus-hang trap,
#   arm64-nvidia-bringup.md §5); 0x020460 is the bring-up-measured idle temp
#   path and was read safely at idle during bring-up.

set -u

GPU_BDF="${GPU_BDF:-0000:c1:00.0}"
RES0="/sys/bus/pci/devices/${GPU_BDF}/resource0"
TEMP_OFF_DEC=$((0x020460))   # 132192; 4-byte aligned
SAMPLES="${SAMPLES:-0}"

# --- temperature: BAR0 register read (driverless path) -----------------------
# Prints decoded degC on stdout; non-zero exit with a reason on stderr.
bar0_temp() {
  local raw
  raw=$(dd if="$RES0" bs=1 skip="$TEMP_OFF_DEC" count=4 2>/dev/null | od -An -tu4 | tr -d ' \n')
  if [ -z "$raw" ]; then
    printf 'bar0: resource0 read returned nothing (%s; root? card enumerated?)\n' "$RES0" >&2
    return 1
  fi
  if [ $(( raw & 0x20000000 )) -eq 0 ]; then
    printf 'bar0: raw=%s — valid bit 0x20000000 clear; register not valid\n' "$raw" >&2
    return 1
  fi
  if [ $(( raw & 0x40000000 )) -ne 0 ]; then
    printf 'bar0: shadowed bit 0x40000000 set — value may be a stale copy (noted, still emitted)\n' >&2
  fi
  printf '%s' $(( (raw & 0x0001fff8) >> 8 ))
}

smi_ok() { nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits >/dev/null 2>&1; }

# Full row via nvidia-smi (driver up). Non-zero exit if the query fails.
smi_row() {
  local epoch=$1 t csm cmem pwr util mem reasons
  t=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null) || return 1
  csm=$(nvidia-smi --query-gpu=clocks.sm --format=csv,noheader,nounits 2>/dev/null)
  cmem=$(nvidia-smi --query-gpu=clocks.mem --format=csv,noheader,nounits 2>/dev/null)
  pwr=$(nvidia-smi --query-gpu=power.draw --format=csv,noheader,nounits 2>/dev/null)
  util=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null)
  mem=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null)
  reasons=$(nvidia-smi --query-gpu=clocks_event_reasons.active --format=csv,noheader,nounits 2>/dev/null) || reasons="NA"
  printf '%s,%s,%s,%s,%s,%s,%s,%s\n' "$epoch" "${csm:-NA}" "${cmem:-NA}" "$t" \
    "${pwr:-NA}" "${util:-NA}" "${mem:-NA}" "${reasons:-NA}"
}

# Driverless row: temperature from BAR0, the rest NA.
bar0_row() {
  local epoch=$1 t
  t=$(bar0_temp) || return 1
  printf '%s,NA,NA,%s,NA,NA,NA,NA\n' "$epoch" "$t"
}

# --- main ---------------------------------------------------------------------
src=""
if smi_ok; then
  src="nvidia-smi (driver up)"
elif [ -r "$RES0" ]; then
  src="BAR0 register read (driverless; gp100_temp_get path — FACTS.md V100 chapter)"
else
  printf '# ERR startup: neither nvidia-smi temperature nor %s is readable\n' "$RES0" >&2
  exit 1
fi
printf '# sampler source: %s\n' "$src" >&2
printf 'epoch,clocks_sm,clocks_mem,temp_c,power_w,util_pct,mem_used,reasons\n'

i=0
while :; do
  epoch=$(date +%s)
  row=""
  if [ "$src" = "nvidia-smi (driver up)" ]; then
    row=$(smi_row "$epoch") || row=""
  fi
  if [ -z "$row" ]; then
    if row=$(bar0_row "$epoch"); then
      :
    else
      printf '# ERR %s all temperature sources failed\n' "$epoch" >&2
      row=""
    fi
  fi
  [ -n "$row" ] && printf '%s\n' "$row"
  i=$((i + 1))
  if [ "$SAMPLES" -gt 0 ] && [ "$i" -ge "$SAMPLES" ]; then break; fi
  sleep 1
done