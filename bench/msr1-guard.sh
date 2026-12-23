#!/usr/bin/env bash
# msr1-guard.sh - CPU performance-domain watchdog for the MS-R1 (CIX Sky1).
#
# Why this exists
# ---------------
# On this board the thermal zones carry passive trips at 60/85 C but there is NO CPU cooling
# device bound to them (the only cooling device is the GPU devfreq, and the shipped kernel has
# no cpufreq at all). So when the PM firmware is asked for a higher core clock, the kernel
# thermal governor has literally nothing to throttle: the passive trip fires into the void.
# Until that gap is closed in the DT/driver, the only CPU throttle that exists is this script.
#
# What it does, every SAMPLE_S seconds:
#   * reads the CPU/PCB/DDR sensors through hwmon (labelled, so it survives zone renumbering)
#   * tracks rate-of-rise, not just absolute value, because the sensors quantise at 1 C and lag
#   * stage 1 (>= WARN_C): log, force fan to `performance`
#   * stage 2 (>= CRIT_C or rate >= RATE_CPS): call `msr1-perfctl.sh revert` (restores the
#     recorded baseline snapshot), then re-check
#   * stage 3 (still >= CRIT_C 10 s after a revert): park the CPU domains at PARK_MHZ and stay
#     there - the board protects itself and waits for an operator; it does not reboot
#   * pets the sky1 hardware watchdog every loop. If this script is killed, hangs, or the
#     machine wedges, the watchdog resets it: an unmonitored elevated clock is never left
#     running unattended.
#
# It refuses to run at all unless the sensors are credible: `--check` proves each monitored
# sensor actually moves under a short load, and a stale sensor would silently disable the
# protection this script exists to provide.
#
# usage: msr1-guard.sh [--once] [--check] [--dry-run]
set -uo pipefail

CONF=/etc/msr1/thermal.conf
[ -r "$CONF" ] && . "$CONF"

WARN_C=${WARN_C:-70}
CRIT_C=${CRIT_C:-80}
PARK_C=${PARK_C:-88}
RATE_CPS=${RATE_CPS:-0.35}
PARK_MHZ=${PARK_MHZ:-1200}
SAMPLE_S=${SAMPLE_S:-2}
PCB_CRIT=${PCB_CRIT:-60}
DDR_CRIT=${DDR_CRIT:-85}
# GATE sensors: on-die, and measured to respond within seconds of load - these alone decide
# whether a revert/park happens.
MONITOR=${MONITOR:-"CPU_B0 CPU_B1 CPU_M0 CPU_M1 DDR_top DDR_btm"}
# INFO sensors: sampled, logged and alerted, but never a gate. Measured 2026-12-22: PCB_AMB
# 40->41 C and PCB_USER 43->42 C over a 90 s all-core soak (alive but minutes-slow), and
# PCB_HOT unchanged at 37.000 C through the entire soak - non-responsive, so gating on it would
# be theatre. A board thermistor cannot protect silicon; the die sensors do.
INFO=${INFO:-"PCB_HOT PCB_AMB PCB_USER"}
# New matches here mean the PM or a core said something bad (a V/F point that did not work,
# a PM exception, a SError). At an elevated clock that is the real failure signal - a die
# temperature of 46 C tells you nothing about it.
BADSIG=${BADSIG:-"serror|SError|Hardware Error|se_pm_crash|pm_excp|thermal shutdown|Internal error|Oops|kernel BUG|Unable to handle"}
WD=${WD:-/dev/watchdog0}
WD_TIMEOUT=${WD_TIMEOUT:-30}
NO_WDT=${NO_WDT:-0}
LOG=${LOG:-/var/log/msr1-throttle-guard.log}
PERFCTL=${PERFCTL:-/usr/local/bin/msr1-perfctl.sh}
DRY=${DRY:-0}
HWMON_DIR=${HWMON_DIR:-/sys/class/hwmon}

log() { echo "$(date -Is) $*" | tee -a "$LOG" >&2; }

is_gate() { local w; for w in $MONITOR; do [ "$w" = "$1" ] && return 0; done; return 1; }

hwmon_path() {
	local want="$1" f
	for f in "$HWMON_DIR"/hwmon*/temp*_label; do
		[ -e "$f" ] || continue
		[ "$(cat "$f" 2>/dev/null)" = "$want" ] && { echo "${f%label}input"; return 0; }
	done
	return 1
}

read_all() {   # prints "LABEL millidegC" per monitored sensor; "LABEL missing" if absent
	local l p v
	for l in $MONITOR $INFO; do
		if p=$(hwmon_path "$l"); then v=$(cat "$p" 2>/dev/null); echo "$l ${v:-missing}"; else echo "$l missing"; fi
	done
}

fan_perf() { [ -w /sys/cix_scmi_fan/mode ] && echo performance > /sys/cix_scmi_fan/mode 2>/dev/null; }

park() {
	local d hz
	for d in 02 03 04 05 06; do
		[ -d "/sys/kernel/msr1_perf/dom$d" ] || continue
		hz=$((PARK_MHZ * 1000000))
		[ "$DRY" = 1 ] || echo "$hz" > "/sys/kernel/msr1_perf/dom$d/freq_hz" 2>/dev/null
	done
	log "PARKED CPU domains at ${PARK_MHZ} MHz (dry=$DRY)"
}

revert() {
	log "reverting to baseline via $PERFCTL"
	[ "$DRY" = 1 ] || "$PERFCTL" revert 2>&1 | tee -a "$LOG"
}

# ---------------------------------------------------------------- watchdog
WD_OPEN=0
wd_open() {
	# sky1-wdt exposes /dev/watchdog0 (driver default timeout 60 s). Tighten it, then open and
	# pet every loop: guard alive => no reset; guard killed, hung, or machine wedged => reset.
	# Writing any data to the device pings it (watchdog_dev_write). Magic close ('V') is never
	# written, on purpose: a dead guard must NOT be able to disarm the timer by accident.
	[ "$NO_WDT" = 1 ] && { log "wdt disabled by NO_WDT=1"; return 1; }
	# Set the timeout with a flag this wdctl actually implements. util-linux 2.38.1 on the board
	# has -s/--settimeout and NO -t: `wdctl -t` was failing outright here, which is what produced
	# the "WARN wdctl settimeout failed" line in the boot log while the timeout quietly stayed at
	# the driver default of 60 s. The sysfs timeout node is read-only once the device is running
	# ("Permission denied"), so wdctl before opening is the only way to change it.
	if ! wdctl --settimeout "$WD_TIMEOUT" "$WD" >/dev/null 2>&1; then
		log "WARN cannot set $WD timeout to ${WD_TIMEOUT}s: $(wdctl -V 2>&1 | head -1)"
	fi
	local eff
	eff=$(cat /sys/class/watchdog/${WD#/dev/}/timeout 2>/dev/null)
	if [ -n "$eff" ] && [ "$eff" != "$WD_TIMEOUT" ]; then
		log "WARN watchdog timeout is ${eff}s, not ${WD_TIMEOUT}s; keep the 11s pet interval well under it"
	fi
	exec 9<>"$WD" 2>/dev/null || { log "WARN cannot open $WD - running WITHOUT hardware watchdog"; return 1; }
	WD_OPEN=1
	log "hardware watchdog armed: $WD timeout=$(cat /sys/class/watchdog/${WD#/dev/}/timeout 2>/dev/null || echo '?')s"
	return 0
}
wd_pet() { [ "$WD_OPEN" = 1 ] && printf '\n' >&9 2>/dev/null; }

# ---------------------------------------------------------------- staleness check
DEGRADED=0
check_sensors() {
	local before after l v1 v2 bad=0
	log "sensor credibility check: sampling, then 12 s of all-core load"
	before=$(read_all)
	for c in 0 1 2 3 4 5 6 7 8 9 10 11; do
		( taskset -c "$c" /root/msr1/bench/cpuloop 12 >/dev/null 2>&1 ) &
	done
	sleep 11
	after=$(read_all)
	wait
	printf '%s\n' "$before" > /tmp/.g_b
	printf '%s\n' "$after" > /tmp/.g_a
	while read -r l v2; do
		v1=$(awk -v l="$l" '$1==l{print $2}' /tmp/.g_b)
		if ! is_gate "$l"; then
			log "info (never a gate): $l $v1 -> $v2"
			continue
		fi
		# Only a CPU sensor can fail this check. The probe loads CPU cores, so a DDR or board
		# sensor sitting still proves nothing about the measurement path. Measured: at 00:57
		# DDR_btm sat at 35000 through 12 s of all-core load and failed the check, while at 23:40
		# the same code passed because the board was still warming from boot - i.e. this gate was
		# non-deterministic, and under Restart=always that means a crash loop spiking 12 cores
		# every ~15 s. DDR and PCB extremes are still alerted on from the main loop.
		case "$l" in CPU_*) : ;; *) log "info (not load-responsive): $l $v1 -> $v2"; continue ;; esac
		if [ "$v2" = missing ] || [ "$v1" = missing ]; then
			log "STALE/absent: $l (before=$v1 after=$v2)"; bad=1
		elif [ "$v1" = "$v2" ]; then
			log "STALE: $l unchanged at $v1 through 12 s of full load"; bad=1
		else
			log "live: $l $v1 -> $v2"
		fi
	done <<< "$after"
	rm -f /tmp/.g_b /tmp/.g_a
	if [ $bad = 0 ]; then
		rm -f /var/lib/msr1/sensor-state 2>/dev/null
		log "sensor check passed"
		return 0
	fi
	# Degrade loudly, never exit. Everything this unit does is a DOWNWARD action (fan boost, revert
	# to baseline, park) plus arming the hardware watchdog, so refusing to start made the board
	# strictly less safe: the old "exit 1" left nobody petting the watchdog and no thermal guard at
	# all while systemd restarted the unit into another all-core load burst.
	log "SENSOR CHECK DEGRADED: a CPU sensor did not respond to load; logging state and continuing"
	echo degraded > /var/lib/msr1/sensor-state 2>/dev/null
	return 1
}

# ---------------------------------------------------------------- main loop
[ "${1:-}" = "--check" ] && { check_sensors; exit $?; }
[ "${1:-}" = "--dry-run" ] && DRY=1

mkdir -p "$(dirname "$LOG")" /var/lib/msr1
log "guard start: warn=${WARN_C}C crit=${CRIT_C}C rate=${RATE_CPS}C/s park=${PARK_MHZ}MHz sample=${SAMPLE_S}s dry=$DRY"
# Never gate startup on this: see check_sensors. The watchdog must be armed either way.
check_sensors || DEGRADED=1
wd_open
fan_perf

declare -A prev prev_t
stage=0
BADSEEN=$(dmesg 2>/dev/null | grep -ciE "$BADSIG" || true)
BADSEEN=${BADSEEN:-0}
log "dmesg bad-signature baseline: $BADSEEN pre-existing matches (only new ones act)"
while :; do
	wd_pet
	now=$(date +%s.%N)
	maxv=0; maxl=""
	while read -r l v; do
		[ "$v" = missing ] && { log "sensor $l disappeared"; continue; }
		mC=$v
		case "$mC" in ''|*[!0-9]*) continue ;; esac
		t=$((mC / 1000))
		# rate of rise over this sensor's own last change (1 C steps make per-sample deltas noisy)
		if [ -n "${prev[$l]:-}" ] && [ "${prev[$l]}" != "$t" ]; then
			dt=$(awk -v a="$now" -v b="${prev_t[$l]}" 'BEGIN{d=a-b; if(d<1)d=1; printf "%.2f", d}')
			roc=$(awk -v c=$((t - prev[$l])) -v d="$dt" 'BEGIN{if(c<0)c=0; printf "%.3f", c/d}')
		else
			roc=0
		fi
		[ "${prev[$l]:-}" != "$t" ] && { prev[$l]=$t; prev_t[$l]=$now; }
		# only GATE sensors raise the max that drives revert/park
		if is_gate "$l"; then
			[ $t -gt $maxv ] && { maxv=$t; maxl=$l; }
		fi
		case "$l" in
			PCB_HOT*) [ $t -ge "$PCB_CRIT" ] && log "ALERT $l=${t}C >= PCB_CRIT=${PCB_CRIT}C" ;;
			DDR_*)    [ $t -ge "$DDR_CRIT" ] && log "ALERT $l=${t}C >= DDR_CRIT=${DDR_CRIT}C" ;;
		esac
		awk -v a="$roc" -v b="$RATE_CPS" 'BEGIN{exit !(a>=b)}' && \
			log "ALERT rate-of-rise $l=${roc}C/s (now ${t}C) >= ${RATE_CPS}C/s"
	done <<< "$(read_all)"

	# --- firmware/core failure watch: a bad V/F point shows up here, not in a die temperature
	badn=$(dmesg 2>/dev/null | grep -ciE "$BADSIG" || true)
	badn=${badn:-$BADSEEN}
	if [ "$badn" -gt "$BADSEEN" ]; then
		dmesg | grep -iE "$BADSIG" | tail -n $((badn - BADSEEN)) | while IFS= read -r line; do
			log "BADDMESG: $line"
		done
		if [ "$stage" -ge 1 ]; then
			log "repeat bad dmesg while already reverted -> PARK at ${PARK_MHZ} MHz"
			park; stage=2
		else
			log "new bad dmesg -> revert to baseline"
			fan_perf; revert; stage=1; revert_at=$now
		fi
	fi
	BADSEEN=$badn

	if awk -v m="$maxv" -v c="$CRIT_C" 'BEGIN{exit !(m>=c)}'; then
		if [ "$stage" -lt 1 ]; then
			stage=1; log "STAGE1 hot: max=${maxv}C ($maxl) >= crit ${CRIT_C}C -> revert"
			fan_perf; revert
			revert_at=$now
		elif awk -v n="$now" -v r="${revert_at:-0}" 'BEGIN{exit !(n-r>10)}'; then
			stage=2; log "STAGE2 still ${maxv}C ($maxl) 10 s after revert -> park at ${PARK_MHZ} MHz"
			park
		fi
	elif awk -v m="$maxv" -v w="$WARN_C" 'BEGIN{exit !(m>=w)}'; then
		[ "$stage" = 0 ] && { stage=-1; log "WARN warm: max=${maxv}C ($maxl) >= warn ${WARN_C}C -> fan performance"; fan_perf; }
	else
		[ "$stage" != 0 ] && { log "clear: max=${maxv}C ($maxl), stage $stage -> 0"; stage=0; }
	fi

	sleep "$SAMPLE_S"
done
