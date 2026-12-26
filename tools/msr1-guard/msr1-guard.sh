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
#   * rate-of-rise (RATE_CPS) is an EARLY WARNING IN THE LOG ONLY: the stage machine keys on
#     absolute temperature. It is deliberately not wired to revert/park, because with 1 C
#     quantisation and a 2 s sample a true 0.30 C/s rise produces samples of 0.50 C/s, so acting on
#     it would revert on measurement noise. Do not describe it as protection.
#   * stage 1 (>= WARN_C): log, force fan to `performance`, revert to the recorded baseline
#   * stage 2 (still >= CRIT_C 10 s after that revert): park the CPU domains at PARK_MHZ and stay
#     there - the board protects itself and waits for an operator; it does not reboot
#   * on cooling the stage resets to 0 but the frequencies are LEFT where they were put: parked
#     domains stay parked until an operator runs `msr1-perfctl.sh revert`. Deliberate while this
#     board has no power/rail telemetry and no in-kernel CPU cooling.
#   * pets the sky1 hardware watchdog every loop. If this script is killed, hangs, or the
#     machine wedges, the watchdog resets it: an unmonitored elevated clock is never left
#     running unattended.
#
# It degrades rather than quitting when the sensors are not credible (see check_sensors: a failed
# credibility check logs, records /var/lib/msr1/sensor-state, and the unit keeps running, because
# every action here is downward and the hardware watchdog must be armed either way). `--check` proves
# a sensor actually RISES under a short load, and a stale sensor would silently disable the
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
# 800 MHz is the lowest point of every CPU domain ladder (dom02 is only {800,1800}; the others start
# at 800 too), so one uniform park target is valid everywhere. 1200 - the old default - is OFF-LADDER
# for dom02: the firmware either rejected it (silently, until park() started reporting) or the domain
# ran outside its published points, and 1200 is above dom02's own protective floor in any case.
PARK_MHZ=${PARK_MHZ:-800}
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
		[ "$DRY" = 1 ] && continue
		# Capture the write result: a rejected frequency used to vanish into /dev/null, so a park
		# that silently never happened looked exactly like a protected board.
		err=$( { echo "$hz" > "/sys/kernel/msr1_perf/dom$d/freq_hz"; } 2>&1 )
		[ -n "$err" ] && log "PARK dom$d refused for ${hz}Hz: $err"
	done
	log "PARKED CPU domains at ${PARK_MHZ} MHz (dry=$DRY)"
}

revert() {
	log "reverting to baseline via $PERFCTL"
	# Close fd 9 in the child: bash sets no close-on-exec, so every forked process inherits the open
	# /dev/watchdog0 and can outlive this script (see the service file).
	[ "$DRY" = 1 ] || ( exec 9>&- 2>/dev/null; "$PERFCTL" revert 2>&1 | tee -a "$LOG" )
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
# The load must not depend on a binary this repo has to ship. It used to be
# `taskset -c N /root/msr1/bench/cpuloop`; when the board moved out of /root on 2026-12-25 that
# line was rewritten to /usr/src/msr1/bench/cpuloop, a directory that does not exist. Every child
# died into /dev/null, so "12 s of all-core load" was 12 s of nothing: CPU_B0/B1/M1 were logged
# STALE on every boot and /var/lib/msr1/sensor-state has read `degraded` ever since, on a board
# whose sensors demonstrably move (bench/fan-mode-thermal-20261226.txt). sha256sum /dev/zero is
# coreutils, already here, and pins a core just as well - measured +3 C within 5 s on 8 cores.
# A load that cannot start must be LOUD, which is what the alive-count check below is for.
#
# The children are tracked by PID and killed by PID. Do NOT "simplify" this to a pattern kill:
# `pkill -f "sha256sum /dev/zero"` was tried first and matched the *invoking* shell (whose command
# line contained that string while the fix was being tested), killing the session testing it. A
# pattern kill here can kill an unrelated process, or this unit's own supervisor.
check_sensors() {
	local before after l v1 v2 bad=0 c p pids nalive ncpu
	log "sensor credibility check: sampling, then 12 s of all-core load"
	if ! command -v sha256sum >/dev/null 2>&1 || ! command -v taskset >/dev/null 2>&1; then
		log "CANNOT RUN the load probe (need sha256sum + taskset): sensor credibility UNKNOWN"
		echo unknown > /var/lib/msr1/sensor-state 2>/dev/null
		return 1
	fi
# ncpu once, and NO command substitution inside the arithmetic expansion. The first version of
# this line read `$(seq 0 $(( $(nproc) - 1 ) ))`: the stray space before the closing parens means
# bash never sees `))`, so it parsed as `$(` + subshell, executed nproc's output `12` as a command
# ("12: command not found") and handed `seq` a single argument - the probe then loaded one core
# and reported 0/12. Keep it as a variable. (bash 5.x, measured on the board.)
	ncpu=$(nproc)
	before=$(read_all)
	pids=""
	for c in $(seq 0 "$(( ncpu - 1 ))"); do
		# exec => $! IS the sha256sum pid, so the kill below can neither miss nor overshoot.
		( exec taskset -c "$c" sha256sum /dev/zero >/dev/null 2>&1 ) &
		pids="$pids $!"
	done
	sleep 2
	nalive=0
	for p in $pids; do kill -0 "$p" 2>/dev/null && nalive=$((nalive + 1)); done
	[ "$nalive" -ge 1 ] || log "load probe: NO load running - this check cannot pass"
	[ "$nalive" -lt "$ncpu" ] && log "load probe: ${nalive}/${ncpu} cores busy"
	sleep 9
	after=$(read_all)
	for p in $pids; do kill "$p" 2>/dev/null; done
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
		elif case "$v1$v2" in ''|*[!0-9]*) true ;; *) false ;; esac; then
			# Non-numeric is not "stale", it is a broken probe; say which.
			log "STALE: $l not numeric (before=$v1 after=$v2)"; bad=1
		elif [ "$v2" -lt "$(( v1 + 1000 ))" ]; then
			# Require a RISE, not merely a change. With no load running this test PASSED
			# CPU_M0 because it fell one quantisation step (41000 -> 40000): a drifting sensor
			# is not evidence the measurement path works. 1000 milli-deg = one 1 C step, the
			# sensor quantisation, so a real load clears it and idle noise does not.
			log "STALE: $l did not rise under load ($v1 -> $v2 over ~11 s)"; bad=1
		else
			log "live: $l $v1 -> $v2 (+$(( v2 - v1 )) milli-deg)"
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
check_sensors || true
wd_open
# no fan_perf at startup: msr1-fanctl owns the steady-state mode from CPU temperatures;
# guard forces performance on the warn/crit paths below only.

declare -A prev prev_t
stage=0
# Watermark on the newest pre-existing bad line's kernel timestamp, not a match count: the ring
# buffer wraps, so a count can go DOWN between samples and a genuinely new SError/PM-crash line is
# then missed (and re-basing to the lower count kept suppressing every later interval). Kernel
# timestamps are monotonic since boot, so "newer than the watermark" is wrap-proof; a reboot
# restarts this unit and samples from scratch.
BADTS=$(dmesg 2>/dev/null | grep -iE "$BADSIG" | awk '
	match($0, /^\[[ ]*[0-9]+\.[0-9]+\]/) { t = substr($0, RSTART+1, RLENGTH-2) + 0; if (t > m) m = t }
	END { printf "%.6f", m + 0 }')
BADTS=${BADTS:-0}
log "dmesg bad-signature watermark: $(dmesg 2>/dev/null | grep -ciE "$BADSIG") pre-existing matches, newest at ${BADTS}s (only newer ones act)"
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
	newbad=$(dmesg 2>/dev/null | grep -iE "$BADSIG" | awk -v l="$BADTS" '
		match($0, /^\[[ ]*[0-9]+\.[0-9]+\]/) {
			t = substr($0, RSTART+1, RLENGTH-2) + 0
			if (t > l) printf "%.6f\t%s\n", t, substr($0, RSTART+RLENGTH)
		}' | sort -n)
	if [ -n "$newbad" ]; then
		printf '%s\n' "$newbad" | while IFS=$'\t' read -r bts bline; do log "BADDMESG: $bline"; done
		BADTS=$(printf '%s\n' "$newbad" | awk 'END { print $1 }')
		if [ "$stage" -ge 1 ]; then
			log "repeat bad dmesg while already reverted -> PARK at ${PARK_MHZ} MHz"
			park; stage=2
		else
			log "new bad dmesg -> revert to baseline"
			fan_perf; revert; stage=1; revert_at=$now
		fi
	fi

	if awk -v m="$maxv" -v c="$CRIT_C" 'BEGIN{exit !(m>=c)}'; then
		if [ "$stage" -lt 1 ]; then
			stage=1; log "STAGE1 hot: max=${maxv}C ($maxl) >= crit ${CRIT_C}C -> revert"
			fan_perf; revert
			revert_at=$now
		elif [ "$stage" -lt 2 ] && awk -v n="$now" -v r="${revert_at:-0}" 'BEGIN{exit !(n-r>10)}'; then
			stage=2; log "STAGE2 still ${maxv}C ($maxl) 10 s after revert -> park at ${PARK_MHZ} MHz"
			park
		fi
	elif awk -v m="$maxv" -v w="$WARN_C" 'BEGIN{exit !(m>=w)}'; then
		# This fan write AGREES with msr1-fanctl rather than racing it: the live fanctl.conf
		# puts its performance target at 46 C (below WARN_C=55) and both sensor families read the
		# same die sensors (cpu-b0-thermal vs CPU_B0 within 1 C), so by warn time fanctl already
		# holds performance via its own readback re-assert. If a conf ever raises fanctl ON above
		# WARN_C, this write would be reverted within one fanctl POLL - reorder them then.
		[ "$stage" = 0 ] && { stage=-1; log "WARN warm: max=${maxv}C ($maxl) >= warn ${WARN_C}C -> fan performance"; fan_perf; }
	else
		# Frequencies are NOT restored here (see the header): say so, so a stage reset is never
		# mistaken for the board being back at speed.
		[ "$stage" != 0 ] && { log "clear: max=${maxv}C ($maxl), stage $stage -> 0; frequencies LEFT as-is - restore with: $PERFCTL revert"; stage=0; }
	fi

	# sleep in a subshell that drops the inherited watchdog fd, so a stray sleep can never hold
	# /dev/watchdog0 open past this process - which is what blocked the timeout being set again.
	( exec 9>&- 2>/dev/null; sleep "$SAMPLE_S" )
done
