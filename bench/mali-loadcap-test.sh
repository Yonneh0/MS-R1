#!/bin/sh
# Does the tzgt cooling-state cap actually reach silicon UNDER LOAD?
#
# The cooling-device writes were already known to be accepted and echoed back, and devfreq's
# max_freq visibly follows them (1000000000 -> 600000000 at state 2, 2026-12-21 22:03). What that
# does NOT prove is that a loaded GPU is held down by the cap - a QoS ceiling that the devfreq
# governor never has to honour is still just a number. This separates the two: same load, cap off
# vs cap on, with devfreq's own transition counters zeroed between runs and cur_freq sampled
# through the load.
#
# Load generator: clpeak --opencl --compute (docs/platform/mali-kbase.md: "took tzgt from 37.05 C
# to a 40.05 C plateau over ~20 s"). The LD_LIBRARY_PATH override is required: without it, binary
# resolution picks the vendor libOpenCL, which SIGSEGVs (docs/platform/opencl-mali-on-the-r1.md).
#
# Run detached (a GPU load is not an SSH-length operation):
#   nohup sh /root/msr1/loadcap.sh > /root/msr1/loadcap.log 2>&1 &
#   tail -30 /root/msr1/loadcap.log
# Nothing here unloads a module, so it is safe on a boot where mali_kbase is already up.
set -u
DV=/sys/class/devfreq/CIXH5000:00
LOADSECS=${LOADSECS:-20}
OUT=/root/msr1
CD=$(dirname "$(grep -l tzgt-gpu /sys/class/thermal/cooling_device*/type 2>/dev/null | head -1)")
[ -n "$CD" ] || { echo "no tzgt-gpu cooling device - load the shim first"; exit 1; }
[ -e "$DV/trans_stat" ] || { echo "no devfreq node $DV - load mali_kbase first"; exit 1; }
echo "cdev=$CD  max_state=$(cat $CD/max_state)  freqs=$(cat $DV/available_frequencies)"

run() { # run <label> <cooling state>
	echo "--- $(date -u +%T) $1: writing state $2"
	echo 1 > $DV/trans_stat			# zero devfreq's own counters
	echo "$2" > $CD/cur_state
	sleep 1
	{
		for i in $(seq 1 $((LOADSECS * 2))); do
			echo "$(cat $DV/cur_freq) $(cat $DV/target_freq)"
			sleep 0.5
		done
	} > $OUT/samples-$1.txt &
	SAMPER=$!
	LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu timeout $((LOADSECS + 10)) clpeak --opencl --compute \
		> $OUT/clpeak-$1.log 2>&1
	echo "clpeak rc=$? log:"; head -4 $OUT/clpeak-$1.log
	wait $SAMPER
	echo "$1 transitions:"; cat $DV/trans_stat
	echo "$1 cur_freq range: $(sort -n $OUT/samples-$1.txt | head -1) .. $(sort -n $OUT/samples-$1.txt | tail -1)  (max_freq was $(cat $DV/max_freq) during)"
	echo "$1 zone temp: $(cat /sys/class/thermal/thermal_zone5/temp 2>/dev/null)"
	echo "$2" > $CD/cur_state			# release
	sleep 3
}

run uncapped 0
run capped 2
echo ALLDONE
