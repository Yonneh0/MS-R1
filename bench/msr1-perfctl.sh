#!/usr/bin/env bash
# msr1-perfctl.sh - drive and measure the CIX Sky1 SCMI performance domains on the MS-R1.
#
# Backend: /sys/kernel/msr1_perf/ (drivers/msr1-scmi-perfctl). Writes go through
# perf_ops->freq_set(), so the PM firmware performs the level translation; this script never
# computes an SCMI level itself. Measured level scales (Hz per level): big/mid CPU 317407,
# LITTLE CPU 806465, dsu/npu/vpu/ci700/mmhub/gpu 1000000. Do not hand-roll levels.
#
# SEMANTICS MEASURED 2026-12-23: freq_set ROUNDS UP to the next vendor ladder point. Asking for
# 2147483647 Hz on dom03 yielded 2200 MHz, not 2147 - the firmware never produces an off-ladder
# core clock through this path. (The board's boot-time values 1900/1600 are therefore not
# freq_set results; they come from the firmware's own PLL bring-up.)
#
# ARITHMETIC WARNING - do not "simplify" the Hz maths back to awk. On this board
#   awk -v m=2200 'BEGIN{printf "%d", m*1000000}'  ->  2147483647
# i.e. awk's %d saturates at INT32_MAX, so every request of 2148 MHz or above silently became
# 2147483647. The old read-back check then fired a correct-looking warning for the wrong reason.
# 2200 MHz was still reached only because the firmware rounds up. Bash arithmetic here is 64-bit.
#
# Ladder source: /etc/msr1/cpu-ladder.tsv (repo etc/msr1/cpu-ladder.tsv), transcribed from CIX's
# opp_config_custom.h. `safe` is what this board is certified at; see that file for why.
#
# Every `set` is refused unless a baseline snapshot exists, so `revert` can always restore the
# state the board came up in. This script does NOT change clocks by itself except for `set`,
# `apply-safe` and `revert`.
#
# usage:
#   msr1-perfctl.sh status
#   msr1-perfctl.sh ladder            vendor ladder table (read-only)
#   msr1-perfctl.sh safe              per-domain certified ceiling (read-only)
#   msr1-perfctl.sh snapshot [name]
#   msr1-perfctl.sh set     <dom> <MHz>
#   msr1-perfctl.sh apply-safe        drive every CPU domain to its ceiling from the table
#   msr1-perfctl.sh revert  [name]
#   msr1-perfctl.sh clock [cpu]
#
# dom: 02 lit | 03 big0 | 04 big1 | 05 mid0 | 06 mid1 | 07 dsu0   (bare number also accepted)
set -uo pipefail

PERF=/sys/kernel/msr1_perf
STATE=/var/lib/msr1
BASE=$STATE/perf-baseline.txt
LADDER=${LADDER:-/etc/msr1/cpu-ladder.tsv}
CPU_DOMAINS=(02 03 04 05 06 07)
PERF_BIN=${PERF_BIN:-$(command -v perf || echo /usr/share/cix/bin/perf)}

die() { echo "msr1-perfctl: $*" >&2; exit 1; }
[ -d "$PERF" ] || die "$PERF absent - insmod drivers/msr1-scmi-perfctl first"

domname() { cat "$PERF/dom$1/name" 2>/dev/null || echo "?"; }
domfreq() { cat "$PERF/dom$1/freq_hz" 2>/dev/null || echo 0; }
domlevel() { cat "$PERF/dom$1/level" 2>/dev/null || echo 0; }

# mhz <Hz> -> one-decimal MHz (awk is fine for DISPLAY: only the printf is broken above INT32)
mhz() { awk -v f="$1" 'BEGIN{printf "%.1f", f/1000000}'; }

# hz_of <MHz> -> Hz, in 64-bit bash arithmetic. Never awk.
hz_of() { local m="${1%%.*}"; [ -n "$m" ] || die "bad MHz '$1'"; echo $(( m * 1000000 )); }

# clock_of <cpu> -> measured core MHz from the PMU: counted cycles over task-clock.
# This is the ONLY frequency this script reports as fact. cpuclock(1) divides a dependency chain
# by elapsed time and so assumes 1 cycle per link; that is wrong on the A520s, where the same
# chain costs 2 cycles - it read ~930 MHz on cores the PMU said were running at 1800 MHz.
clock_of() {
	local c="${1:-0}" out cyc tc
	[ -x "$PERF_BIN" ] || { echo "?"; return; }
	out=$(taskset -c "$c" "$PERF_BIN" stat -e cycles,task-clock timeout 1 md5sum /dev/zero 2>&1)
	cyc=$(echo "$out" | awk '/cycles/ { gsub(/,/, "", $1); print $1; exit }')
	tc=$(echo "$out"  | awk '/task-clock/ { print $1; exit }')
	[ -n "$cyc" ] && [ -n "$tc" ] || { echo "?"; return; }
	awk -v c="$cyc" -v t="$tc" 'BEGIN { if (t+0 > 0) printf "%.0f", c/t*1000/1000000; else print "?" }'
}

cmd_status() {
	printf '%-6s %-12s %8s %10s\n' dom name level MHz
	for d in 00 01 02 03 04 05 06 07 08 09 10 11; do
		[ -d "$PERF/dom$d" ] || continue
		printf '%-6s %-12s %8s %10s\n' "$d" "$(domname $d)" "$(domlevel $d)" "$(mhz $(domfreq $d))"
	done
	printf '\nPMU-measured core clocks (cycles/task-clock):\n'
	local c m part
	for c in 0 1 2 3 4 5 6 7 8 9 10 11; do
		[ -d "/sys/devices/system/cpu/cpu$c" ] || continue
		# MIDR part number is bits [15:4]; 0xd80 = Cortex-A520, 0xd81 = Cortex-A720.
		# Shell hex arithmetic: this awk has no strtonum() and saturates %d.
		m=$(cat /sys/devices/system/cpu/cpu$c/regs/identification/midr_el1 2>/dev/null)
		case "$m" in 0x*) ;; *) m="0x$m" ;; esac
		part=$(( ( $((m)) >> 4 ) & 0xFFF ))
		case "$part" in 3456) part=A520 ;; 3457) part=A720 ;; *) part=$(printf '0x%x' "$part") ;; esac
		printf '  cpu%-3s %-5s %s MHz\n' "$c" "$part" "$(clock_of "$c")"
	done
	printf 'fan mode: %s\n' "$(cat /sys/cix_scmi_fan/mode 2>/dev/null || echo absent)"
	printf 'cpufreq policies: %s\n' "$(ls -d /sys/devices/system/cpu/cpufreq/policy* 2>/dev/null | wc -l)"
	printf 'baseline: %s\n' "$([ -f "$BASE" ] && head -1 "$BASE" || echo NONE)"
}

# Records from the ladder table. The table is TAB separated, so every reader must say -F'\t'.
# awk's default OFS is a space, and anything piped from it into `cut -f` then splits on the wrong
# character - which is how apply-safe first shipped: it iterated over domain *names*.
safe_pairs() { [ -f "$LADDER" ] && awk -F'\t' '$1=="safe" { print $2, $3, $4 }' "$LADDER"; }

# near <Hz> <Hz> -> 0 if within 0.5% of each other, else 1. freq_hz is a firmware-reported rate
# (2199947917 for a 2200 MHz point), never a round number, so exact equality is meaningless.
near() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; print (d <= b*0.005) ? 0 : 1 }'; }

cmd_ladder() {
	[ -f "$LADDER" ] || die "no ladder table at $LADDER"
	printf 'vendor ladder (CIX opp_config_custom.h) - %s\n' "$LADDER"
	printf '%-5s %-12s %8s %6s %10s\n' dom name MHz mV note
	awk -F'\t' '$1=="ladder" { printf "%-5s %-12s %8s %6s %10s\n", $2, $3, $4, $5, ($6=="sustained"?"sustained":"-") }' "$LADDER"
	printf '\napplied ceiling (vendor ladder tops; DSU is firmware-capped):\n'
	awk -F'\t' '$1=="safe" { printf "  dom%-3s %-12s %s MHz\n", $2, $3, $4 }' "$LADDER"
	printf '\nlive state:\n'
	printf '%-5s %-12s %10s %10s\n' dom name now ceiling
	local rec name want
	while read -r rec name want; do
		[ -n "$rec" ] || continue
		printf '  %-3s %-12s %10s %10s\n' "$rec" "$name" \
			"$(mhz $(domfreq "$(printf '%02d' "$rec")"))" "${want:-?}"
	done < <(safe_pairs)
}

cmd_safe() { safe_pairs; }

cmd_snapshot() {
	mkdir -p "$STATE"
	local tag="${1:-auto}"
	{ echo "# snapshot $tag $(date -Is) kernel $(uname -r)"
	  for d in "${CPU_DOMAINS[@]}"; do echo "$d $(domfreq $d)"; done
	} > "$BASE"
	echo "msr1-perfctl: baseline saved -> $BASE ($tag)"
	cat "$BASE"
}

cmd_revert() {
	[ -f "$BASE" ] || die "no baseline at $BASE - refusing to guess frequencies"
	while read -r d f; do
		case "$d" in \#*) continue ;; esac
		echo "$f" > "$PERF/dom$d/freq_hz" 2>/dev/null \
			&& echo "msr1-perfctl: dom$d $(domname $d) -> $(mhz $f) MHz (restored)" \
			|| echo "msr1-perfctl: dom$d restore FAILED" >&2
	done < "$BASE"
}

cmd_set() {
	local d="${1:-}" mhz="${2:-}"
	[ -n "$d" ] && [ -n "$mhz" ] || die "usage: set <dom> <MHz>"
	d=$(printf '%02d' "$d" 2>/dev/null) || die "bad domain '$1'"
	[ -d "$PERF/dom$d" ] || die "no domain dom$d"
	[[ "$mhz" =~ ^[0-9]+$ ]] || die "MHz must be a whole number, got '$mhz'"
	[ -f "$BASE" ] || die "no baseline snapshot - run: snapshot <name>  (refusing an unrestorable change)"

	local hz want got diff
	hz=$(hz_of "$mhz")
	want=$(domfreq "$d")
	if ! echo "$hz" > "$PERF/dom$d/freq_hz" 2>/dev/null; then
		echo "msr1-perfctl: dom$d $(domname $d): firmware refused $mhz MHz (was $(mhz $want) MHz)" >&2
		return 1
	fi
	got=$(domfreq "$d")
	printf 'msr1-perfctl: dom%s %s: %s -> %s MHz (requested %s Hz, firmware reports %s MHz)\n' \
		"$d" "$(domname $d)" "$(mhz $want)" "$mhz" "$hz" "$(mhz $got)"
	# Firmware rounds UP to its ladder, so a read-back ABOVE the request is normal; a read-back
	# BELOW it means the request was clamped and we are not running where we think we are.
	diff=$(awk -v a="$got" -v b="$hz" 'BEGIN { d = a - b; if (d < 0) d = -d; printf "%.0f", d }')
	if [ "$got" -lt "$hz" ] && [ "$diff" -gt 2000000 ]; then
		echo "msr1-perfctl: WARNING read-back $(mhz $got) is BELOW the $(mhz $hz) request - firmware clamped it" >&2
		return 1
	fi
}

cmd_apply_safe() {
	[ -f "$LADDER" ] || die "no ladder table at $LADDER"
	[ -f "$BASE" ] || echo "msr1-perfctl: NOTE no baseline snapshot - run 'snapshot <name>' first if you want revert available"
	local rc=0 rec name want d have
	while read -r rec name want; do
		[ -n "$rec" ] || continue
		d=$(printf '%02d' "$rec")
		[ -d "$PERF/dom$d" ] || { echo "msr1-perfctl: dom$d absent, skipped"; continue; }
		have=$(domfreq "$d")
		if [ "$(near "$have" "$(hz_of "$want")")" = 0 ]; then
			printf 'msr1-perfctl: dom%s %-12s already at %s MHz (reports %s)\n' \
				"$d" "$name" "$want" "$(mhz $have)"
			continue
		fi
		cmd_set "$d" "$want" || rc=1
	done < <(safe_pairs)
	return $rc
}

cmd_clock() {
	local c
	if [ -n "${1:-}" ]; then
		clock_of "$1"
		return
	fi
	for c in $(seq 0 11); do
		[ -d "/sys/devices/system/cpu/cpu$c" ] || continue
		printf 'cpu%-3s %s MHz\n' "$c" "$(clock_of "$c")"
	done
}

case "${1:-status}" in
	status)      cmd_status ;;
	ladder)      cmd_ladder ;;
	safe)        cmd_safe ;;
	snapshot)    cmd_snapshot "${2:-}" ;;
	set)         shift; cmd_set "$@" ;;
	apply-safe)  cmd_apply_safe ;;
	revert)      cmd_revert "${2:-}" ;;
	clock)       shift; cmd_clock "${1:-}" ;;
	*) printf 'usage: %s {status|ladder|safe|snapshot [name]|set <dom> <MHz>|apply-safe|revert|clock [cpu]}\n' "$0" >&2; exit 4 ;;
esac
