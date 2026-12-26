#!/bin/bash
# sustained-thermal.sh - does this board's thermal path cost clocks while it is doing real work?
#
# WHY THIS EXISTS. The scoreboard's per-engine numbers were taken in short bursts, and the standing
# worry is silent throttling: a cooling map acting during a benchmark changes the number without
# changing any output line. The board makes that cheap to detect, because the cpufreq governor is
# `performance` (docs/platform/power-posture.md sec.2) - so under load, scaling_cur_freq should sit at
# cpuinfo_max_freq, and a cooling device acting shows up as scaling_max_freq pulled DOWN by the thermal
# core. Those two facts together mean a dip here is not "the governor felt like it": it is thermal.
#
# It samples by TYPE and by POLICY NAME, never by thermal_zoneNN: zone numbers are probe order, not
# identity (measured: thermal_zone0 is `vpu-thermal`, and a recipe that read it printed a VPU number
# while claiming to track CPU load).
#
#   ./sustained-thermal.sh [seconds] [load_workers]      defaults: 120, nproc
#
# Read-only apart from the load it starts and the files it writes in /tmp. It never writes a cooling
# device, never writes /sys/cix_scmi_fan/mode, and never stops a service - the deployed configuration
# is the thing under test.

set -u

DUR=${1:-120}
N=${2:-$(nproc)}
OUT=$(mktemp /tmp/sustained-thermal-XXXXXXXX.txt)
INTERVAL=5

# The load: sha256sum /dev/zero per core, the same generator msr1-guard's self-test and the fan
# differential use, so the phases are comparable across captures.
pids=()
for _ in $(seq "$N"); do sha256sum /dev/zero >/dev/null & pids+=($!); done
cleanup() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; }
trap cleanup EXIT INT TERM

# Field 1 is the WHOLE zone directory, not the basename: writing "thermal_zone$z" while the
# variable already held "thermal_zone11" doubled the prefix and printed "-" for every temperature.
# Resolve a zone by its TYPE, never by a remembered thermal_zoneNN: the numbers are probe order, not
# identity (measured: thermal_zone0 is `vpu-thermal` and cpu-b0-thermal is thermal_zone11, so a recipe
# that read zone 0 while claiming to track CPU load printed a VPU number). It returns the directory so
# callers never re-assemble the path - an earlier draft stored the basename and prefixed it again,
# printing "-" for every temperature.
zone_of() {
	local z
	for z in /sys/class/thermal/thermal_zone*; do
		[ "$(cat "$z/type" 2>/dev/null)" = "$1-thermal" ] && { echo "$z"; return 0; }
	done
	return 1
}


echo "# sustained-thermal: ${DUR}s of ${N}x sha256sum /dev/zero, kernel $(uname -r)"
echo "# dtb=$(tr -d '\0' < /proc/device-tree/msr1-dtb-id 2>/dev/null)"
echo "# fan mode=$(cat /sys/cix_scmi_fan/mode 2>/dev/null || echo GONE) fanctl=$(systemctl is-active msr1-fanctl 2>/dev/null || echo absent) guard=$(systemctl is-active msr1-guard 2>/dev/null || echo absent)"
echo "# governor=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null)"
for c in /sys/class/thermal/cooling_device*; do
	[ -e "$c/type" ] || continue
	echo "# cdev $(cat "$c/type") max=$(cat "$c/max_state") start=$(cat "$c/cur_state" 2>/dev/null)"
done
for p in /sys/devices/system/cpu/cpufreq/policy*; do
	h=$(basename "$p")
	echo "# $h cpus=[$(cat "$p/affected_cpus")] cpuinfo_max=$(cat "$p/cpuinfo_max_freq") opps=$(wc -w < "$p/scaling_available_frequencies")"
done
echo "# columns: elapsed load(n) cpu-b0 cpu-m0 cpu-b1 cpu-m1 gpu1 ci700 | cur_freq per policy | cooled-by(cdev cur_state)"

peak=0
peakzone=""
start=$(date +%s)
while :; do
	now=$(date +%s)
	el=$((now - start))
	[ "$el" -gt "$DUR" ] && break

	cpu=""
	for t in cpu-b0 cpu-m0 cpu-b1 cpu-m1 gpu1 ci700; do
		z=$(zone_of "$t")
		v=$(cat "$z/temp" 2>/dev/null || echo "")
		[ -n "$v" ] || { cpu="$cpu -"; continue; }
		v=$((v / 1000))
		cpu="$cpu $v"
		if [ "$v" -gt "$peak" ]; then peak=$v; peakzone=$t; fi
	done

	freq=""
	for p in /sys/devices/system/cpu/cpufreq/policy*; do
		[ -e "$p/scaling_cur_freq" ] || continue
		freq="$freq $(basename "$p")=$(($(cat "$p/scaling_cur_freq") / 1000))"
		mx=$(cat "$p/scaling_max_freq" 2>/dev/null)
		[ -n "$mx" ] && echo "$mx" >> "$OUT.max.$(basename "$p")"
	done

	cold=""
	for c in /sys/class/thermal/cooling_device*; do
		[ -e "$c/cur_state" ] || continue
		s=$(cat "$c/cur_state")
		[ "$s" != "0" ] && cold="$cold $(cat "$c/type")=$s"
	done
	[ -n "$cold" ] && echo "$cold" >> "$OUT.act"

	printf "%4ds %2d %s |%s |%s\n" "$el" "$(jobs -rp | wc -l)" "$cpu" "$freq" "${cold:- none}"
	sleep "$INTERVAL"
done

echo
echo "== verdict"
echo "hottest sample: ${peak}C at ${peakzone}; margin to the 60C cpu trip: $((60 - peak))C"
echo "first-trip crossings seen: $([ "$peak" -ge 60 ] && echo YES || echo "no - the cpufreq trips were never reached")"
for t in cpu-b0 cpu-m0 cpu-b1 cpu-m1; do
		z=$(zone_of "$t")
	v=$(cat "$z/temp" 2>/dev/null || echo 0)
	echo "  $t: now=$(($v / 1000))C trips=$(($(cat "$z/trip_point_0_temp") / 1000))/$(($(cat "$z/trip_point_1_temp") / 1000))C links=$(ls "$z" | grep -cE "^cdev[0-9]+$")"
done
for p in /sys/devices/system/cpu/cpufreq/policy*; do
	h=$(basename "$p")
	[ -e "$p/cpuinfo_max_freq" ] || continue
	echo "  $h min scaling_max_freq seen during load: $(($(sort -n "$OUT.max.$h" 2>/dev/null | head -1) / 1000))MHz vs cpuinfo_max $(($(cat "$p/cpuinfo_max_freq") / 1000))MHz"
done
if [ -s "$OUT.act" ]; then
	echo "  cooling devices that acted: $(sort -u "$OUT.act" | tr '\n' ' ')"
else
	echo "  cooling devices that acted: NONE (every cur_state stayed 0 throughout)"
fi
echo "  fan mode at end: $(cat /sys/cix_scmi_fan/mode 2>/dev/null || echo GONE)"
echo "capture: $OUT"
