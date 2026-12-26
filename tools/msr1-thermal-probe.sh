#!/bin/bash
# R1 thermal behaviour probe - answers three questions with numbers:
#   1. does /sys/cix_scmi_fan/mode change anything measurable under load?
#      ANSWERED 2026-12-26: yes, and by how much - performance vs normal is 8-10 C under an
#      identical 8-core load, mute tracks normal. docs/platform/cooling.md sec.6 has the numbers,
#      the method (stop msr1-fanctl first, or you measure the loop) and the limits. This script is
#      how to re-run it; it still cannot answer the acoustic question, which stays open.
#   2. does anything throttle (CPU clock fall, trip fire) when it gets hot?
#   3. how hot does it actually get, per zone?
#
# It writes exactly one thing - the fan mode - and always restores the mode it
# found, even if interrupted. Nothing else on the board is modified.
#
#   bash tools/msr1-thermal-probe.sh [load-seconds] [workdir]
#
# No fan tach and no PWM exist on this board (measured: no fan*_input, no pwm*
# in any hwmon), so the only evidence that a mode does anything is the
# temperature response, which is what this measures.

LOAD=${1:-60}
MSR1_HOME=${MSR1_HOME:-/usr/src/msr1}   # board home since 2026-12-25; the old default /root/msr1/logs is gone
WORK=${2:-$MSR1_HOME/logs}
MODES=${3:-}
export MODES
FAN=/sys/cix_scmi_fan/mode
mkdir -p "$WORK"
OUT="$WORK/thermal-$(date -u +%Y%m%dT%H%M%SZ).txt"
exec > "$OUT" 2>&1

ORIG=$(cat "$FAN" 2>/dev/null)
restore() { [ -n "$ORIG" ] && echo "$ORIG" > "$FAN" 2>/dev/null; pkill -f 'msr1-thermal-burn' 2>/dev/null; }
trap restore EXIT INT TERM
echo "fan mode at entry: $ORIG"
echo "available: $(cat /sys/cix_scmi_fan/available_mode 2>/dev/null)"
echo "cooling devices bound to any zone: $(find /proc/device-tree -name cooling-maps 2>/dev/null | wc -l) cooling-maps in DT"
echo "load duration per phase: ${LOAD}s"
echo

temps() {
  for z in /sys/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    printf "%s=%s " "$(cat $z/type 2>/dev/null)" "$(cat $z/temp 2>/dev/null)"
  done
  echo
}

core_clocks() {
  awk '/core[0-9]+_clk/ {printf "%s=%s ", $1, $5}' /sys/kernel/debug/clk/clk_summary 2>/dev/null
  echo
}

maxtemp() {
  m=0
  for z in /sys/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    t=$(cat $z/temp 2>/dev/null); [ -n "$t" ] || continue
    [ "$t" -gt "$m" ] && m=$t
  done
  echo "$m"
}

burn() {
  # One spinning calculator per CPU, named so the trap can find them.
  n=$(nproc)
  have_ts=0
  command -v taskset >/dev/null 2>&1 && have_ts=1
  i=0
  while [ $i -lt "$n" ]; do
    if [ "$have_ts" = 1 ]; then
      taskset -c "$i" sh -c "exec -a msr1-thermal-burn sh -c 'e=\$((\$(date +%s)+$LOAD)); while [ \$(date +%s) -lt \$e ]; do :; done'" &
    else
      sh -c "exec -a msr1-thermal-burn sh -c 'e=\$((\$(date +%s)+$LOAD)); while [ \$(date +%s) -lt \$e ]; do :; done'" &
    fi
    i=$((i+1))
  done
  [ "$have_ts" = 1 ] || echo "  (taskset not installed: load is unpinned)"
}

# 'mute' is tried last and only if asked for, since it removes the only
# actuator this board has and nothing in the kernel can compensate (no
# cooling device is bound to any zone).
for mode in ${MODES:-normal performance}; do
  grep -qw "$mode" /sys/cix_scmi_fan/available_mode 2>/dev/null || { echo "### $mode: not available, skipped"; continue; }
  echo "================ mode=$mode ================"
  echo "$mode" > "$FAN" 2>/dev/null
  echo "mode now: $(cat $FAN)"
  echo "idle  temps: $(temps)"
  echo "idle  clocks: $(core_clocks)"
  start=$(date +%s)
  burn "$LOAD"
  peak=0; peak_at=0
  while [ $(( $(date +%s) - start )) -lt "$LOAD" ]; do
    sleep 5
    t=$(maxtemp); [ "$t" -gt "$peak" ] && { peak=$t; peak_at=$(( $(date +%s) - start )); }
    printf "  t+%3ds max=%s  clocks=%s\n" "$(( $(date +%s) - start ))" "$(temps)" "$(core_clocks)"
  done
  wait 2>/dev/null
  echo "PEAK=${peak} mC at +${peak_at}s"
  echo "recovery 30s:"
  r=0
  while [ $r -lt 30 ]; do sleep 10; r=$((r+1)); printf "  r+%2ds %s\n" "$r" "$(temps)"; done
  echo
done

echo "fan mode restored to: $(cat $FAN)"
echo "=== THERMAL-PROBE-DONE ==="
echo "wrote $OUT"
