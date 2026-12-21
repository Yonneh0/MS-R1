#!/bin/sh
# Does the tzgt cooling-state cap actually reach silicon UNDER LOAD?
#
# The cooling-device writes were already known to be accepted and echoed back, and devfreq's
# max_freq visibly follows them (1000000000 -> 600000000 at state 2, 2026-12-21 22:03). What that
# does NOT prove is that a loaded GPU is held down by the cap - a QoS ceiling the governor never
# has to honour is still just a number. This separates the two: same load, cap off vs cap on,
# with devfreq's own transition counters snapshotted around each run and cur_freq sampled through
# the load.
#
# Load generator: clpeak --opencl --compute (docs/platform/mali-kbase.md: "took tzgt from 37.05 C
# to a 40.05 C plateau over ~20 s"), run WITHOUT the LD_LIBRARY_PATH override. That override is the
# mitigation for the no-/dev/mali0 case; with the device present it HIDES the GPU - measured
# 2026-12-21 22:04, clpeak under the override printed "clGetPlatformIDs (-1001) no platforms found"
# (Debian's ICD loader carries only nvidia.icd), while plain clinfo enumerates
# "Mali-G720-Immortalis r0p0". This test needs the device, so it needs no override.
#
# trans_stat is not resettable here: `echo 1 > trans_stat` and printf '1\n' both fail with EINVAL
# on this kernel, so each run copies the counters before and after and the delta is the result.
#
# Run detached (a GPU load is not an SSH-length operation):
#   nohup sh /root/msr1/loadcap.sh > /root/msr1/loadcap.log 2>&1 &
#   tail -40 /root/msr1/loadcap.log
# Nothing here unloads a module, so it is safe on a boot where mali_kbase is already up.
set -u
DV=/sys/class/devfreq/CIXH5000:00
LOADSECS=${LOADSECS:-20}
OUT=/root/msr1
CD=$(dirname "$(grep -l tzgt-gpu /sys/class/thermal/cooling_device*/type 2>/dev/null | head -1)")
[ -n "$CD" ] || { echo "no tzgt-gpu cooling device - load the shim first"; exit 1; }
[ -e "$DV/trans_stat" ] || { echo "no devfreq node $DV - load mali_kbase first"; exit 1; }
echo "cdev=$CD  max_state=$(cat $CD/max_state)  freqs=$(cat $DV/available_frequencies)"

# ALWAYS leave the GPU un-capped. The first version of this script ended each run with
# `echo $2 > cur_state` ("release"), which re-applied the run's own cap: after the capped run the
# board sat at cooling state 2 = 600 MHz ceiling, and benchmarks came back abysmal until someone
# looked. A test that measures a throttle must be unable to leave one behind.
release() { echo 0 > $CD/cur_state 2>/dev/null; }
trap release EXIT INT TERM

run() { # run <label> <cooling state>
	echo "--- $(date -u +%T) $1: writing state $2"
	echo "$2" > $CD/cur_state
	sleep 1
	cp $DV/trans_stat $OUT/trans-$1-before.txt
	{
		for i in $(seq 1 $((LOADSECS * 2))); do
			echo "$(cat $DV/cur_freq) $(cat $DV/target_freq)"
			sleep 0.5
		done
	} > $OUT/samples-$1.txt &
	SAMPER=$!
	timeout $((LOADSECS + 10)) clpeak --opencl --compute > $OUT/clpeak-$1.log 2>&1
	echo "clpeak rc=$? log:"; head -4 $OUT/clpeak-$1.log
	wait $SAMPER
	cp $DV/trans_stat $OUT/trans-$1-after.txt
	echo "$1 transitions BEFORE:"; cat $OUT/trans-$1-before.txt
	echo "$1 transitions AFTER:"; cat $OUT/trans-$1-after.txt
	echo "$1 cur_freq sampled min/max: $(sort -n $OUT/samples-$1.txt | head -1) .. $(sort -n $OUT/samples-$1.txt | tail -1)  (max_freq during: $(cat $DV/max_freq))"
	echo "$1 zone temp: $(cat /sys/class/thermal/thermal_zone5/temp 2>/dev/null)"
	release					# never carry a cap into the next run
	sleep 3
}

run uncapped 0
run capped 2
echo ALLDONE
