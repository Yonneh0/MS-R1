#!/usr/bin/env bash
# r1-performance.sh — MS-R1 performance posture, applied idempotently and at every boot.
#
# WHY THIS EXISTS (kernel 6.6.10-cix-build-generic, DT boot / acpi=off):
#   * CPU DVFS works: `msr1-scmi-cpufreq` binds and 5 cpufreq policies exist (tops 2600/2500/2300/
#     2200/1800 kHz), so the `performance`-governor path below is live, not a no-op. It was dead
#     before that driver ("scmi-cpufreq … registering cpufreq failed, err: -19", no policy*), which
#     is why the fallback branch is still here.
#   * Measured core clocks under load (perf stat -e cycles,task-clock): cpu0 (A720) = 1.900 GHz
#     pinned, cpu2 (A520) = 1.747 GHz. The firmware DMI string also says "CPU @ 1.9GHz".
#   * Consequence for the desktop: power-profiles-daemon has no backend (no /sys/firmware/acpi/*,
#     and its "performance" profile needs an ACPI platform_profile driver that does not exist on
#     arm64), so GNOME shows no Performance entry and its "balanced" is inert.
#   * The EC (google,cros-ec-i2c at i2c-6:0x76) does not ACK, so there is no fan hwmon and the
#     EC-backed fan "performance" state is unreachable from Linux. Same dead EC also blocks the
#     second RTL8127 — see firmware/FLASH-HISTORY.md and docs/platform/power-posture.md.
#
# So the reachable posture is: accelerators at ceiling + wake-latency floor, and CPU governor
# handling that only activates if a future kernel/firmware restores cpufreq.
#
# usage: r1-performance.sh [status|apply]     (default: apply)
set -uo pipefail

MODE="${1:-apply}"
DEVFREQ_PERF=(/sys/class/devfreq/15000000.gpu /sys/class/devfreq/14230000.vpu)
IDLE_DEEP=(cpu-sleep-1 cluster-sleep-0)
STAMP=/run/r1-performance.stamp

cur() { cat "$1" 2>/dev/null || echo '?'; }

report() {
  printf 'r1-performance  CPU cpufreq policies: %s\n' "$(ls -d /sys/devices/system/cpu/cpufreq/policy* 2>/dev/null | wc -l)"
  for d in "${DEVFREQ_PERF[@]}"; do
    [ -d "$d" ] && printf 'r1-performance  %s governor=%s cur=%s max=%s\n' \
      "$(basename "$d")" "$(cur "$d/governor")" "$(cur "$d/cur_freq")" "$(cur "$d/max_freq")"
  done
  for s in /sys/devices/system/cpu/cpu0/cpuidle/state*; do
    [ -d "$s" ] && printf 'r1-performance  idle %-16s lat=%-6sus disable=%s\n' \
      "$(cur "$s/name")" "$(cur "$s/latency")" "$(cur "$s/disable")"
  done
}

apply() {
  for d in "${DEVFREQ_PERF[@]}"; do
    [ -w "$d/governor" ] && echo performance > "$d/governor" \
      && printf 'r1-performance  %s -> governor=performance (ceiling %s Hz)\n' "$(basename "$d")" "$(cur "$d/max_freq")"
  done

  # AIPU devfreq is userspace-governed and already at its 1.2 GHz ceiling; assert, don't guess.
  a=/sys/class/devfreq/14260000.aipu
  if [ -w "$a/max_freq" ] && [ -w "$a/min_freq" ]; then
    mx=$(cur "$a/max_freq"); echo "$mx" > "$a/min_freq" 2>/dev/null || true
    printf 'r1-performance  aipu held at min=%s (was ceiling %s)\n' "$(cur "$a/min_freq")" "$mx"
  fi

  # Deep idle costs 110-145 us to wake; floor it for latency-sensitive work. WFI stays enabled.
  n=0
  for sname in "${IDLE_DEEP[@]}"; do
    for s in /sys/devices/system/cpu/cpu*/cpuidle/state*; do
      [ -f "$s/name" ] || continue
      [ "$(cur "$s/name")" = "$sname" ] || continue
      echo 1 > "$s/disable" 2>/dev/null && n=$((n+1))
    done
  done
  printf 'r1-performance  deep idle states disabled: %d (WFI kept)\n' "$n"

  # Future-proof: only fires if a kernel/firmware brings cpufreq back.
  pols=(/sys/devices/system/cpu/cpufreq/policy*)
  if [ -e "${pols[0]}/scaling_governor" ]; then
    for p in "${pols[@]}"; do
      echo performance > "$p/scaling_governor" 2>/dev/null || true
      hw=$(cur "$p/cpuinfo_max_freq"); [ "$hw" != '?' ] && echo "$hw" > "$p/scaling_max_freq" 2>/dev/null || true
    done
    printf 'r1-performance  cpufreq present: %d policies set to performance at cpuinfo_max\n' "${#pols[@]}"
  else
    echo 'r1-performance  cpufreq absent (SCMI perf domain ENODEV) - CPU ceiling is firmware-pinned'
  fi

  { date -Is; report; } > "$STAMP" 2>/dev/null || true
}

case "$MODE" in
  apply)  apply; report ;;
  status) report ;;
  *) printf 'usage: %s [status|apply]\n' "$0" >&2; exit 4 ;;
esac
