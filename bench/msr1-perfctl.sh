#!/usr/bin/env bash
# msr1-perfctl.sh - drive and measure the CIX Sky1 SCMI performance domains on the MS-R1.
#
# Backend: /sys/kernel/msr1_perf/ (drivers/msr1-scmi-perfctl). Writes go through
# perf_ops->freq_set(), so the PM firmware performs the level translation; this script never
# computes an SCMI level itself. Measured level scales (Hz per level): big/mid CPU 317407,
# LITTLE CPU 806465, dsu/npu/vpu/ci700/mmhub/gpu 1000000. Do not hand-roll levels.
#
# Every `set` is refused unless a baseline snapshot exists, so `revert` can always restore the
# state the board came up in. This script does NOT change clocks by itself except for `set`,
# `probe-max` and `revert`.
#
# usage:
#   msr1-perfctl.sh status
#   msr1-perfctl.sh snapshot [name]
#   msr1-perfctl.sh set     <dom> <MHz>
#   msr1-perfctl.sh revert  [name]
#   msr1-perfctl.sh clock [cpu]
#
# dom: 02 lit | 03 big0 | 04 big1 | 05 mid0 | 06 mid1 | 07 dsu0   (bare number also accepted)
set -uo pipefail

PERF=/sys/kernel/msr1_perf
STATE=/var/lib/msr1
BASE=$STATE/perf-baseline.txt
CPU_DOMAINS=(02 03 04 05 06 07)
CPUCLOCK=${CPUCLOCK:-/root/msr1/bench/cpuclock}

die() { echo "msr1-perfctl: $*" >&2; exit 1; }
[ -d "$PERF" ] || die "$PERF absent - insmod drivers/msr1-scmi-perfctl first"

domname() { cat "$PERF/dom$1/name" 2>/dev/null || echo "?"; }
domfreq() { cat "$PERF/dom$1/freq_hz" 2>/dev/null || echo 0; }
domlevel() { cat "$PERF/dom$1/level" 2>/dev/null || echo 0; }

mhz() { awk -v f="$1" 'BEGIN{printf "%.1f", f/1000000}'; }

# cpuclock prints "chains=... elapsed=... => 1801.3 MHz"; take the number, not the unit word.
clock_of() { taskset -c "${1:-0}" "$CPUCLOCK" 2>/dev/null | sed -n 's/.*=>[[:space:]]*\([0-9.]*\) MHz.*/\1/p'; }

cmd_status() {
	printf '%-6s %-12s %8s %10s   %s\n' dom name level MHz cores
	for d in 00 01 02 03 04 05 06 07 08 09 10 11; do
		[ -d "$PERF/dom$d" ] || continue
		printf '%-6s %-12s %8s %10s\n' "$d" "$(domname $d)" "$(domlevel $d)" "$(mhz $(domfreq $d))"
	done
	printf '\nmeasured core clocks: '
	if [ -x "$CPUCLOCK" ]; then
		for c in 0 2 6 11; do printf "cpu%s=%sMHz " "$c" "$(clock_of $c)"; done
		printf '\n'
	else
		printf '(no %s)\n' "$CPUCLOCK"
	fi
	printf 'fan mode: %s\n' "$(cat /sys/cix_scmi_fan/mode 2>/dev/null || echo absent)"
	printf 'baseline: %s\n' "$([ -f "$BASE" ] && head -1 "$BASE" || echo NONE)"
}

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
	[[ "$mhz" =~ ^[0-9]+([.][0-9]+)?$ ]] || die "MHz must be numeric, got '$mhz'"
	[ -f "$BASE" ] || die "no baseline snapshot - run: snapshot <name>  (refusing an unrestorable change)"

	local want hz got
	hz=$(awk -v m="$mhz" 'BEGIN{printf "%d", m*1000000}')
	want=$(domfreq "$d")
	if ! echo "$hz" > "$PERF/dom$d/freq_hz" 2>/dev/null; then
		echo "msr1-perfctl: dom$d $(domname $d): firmware refused $mhz MHz (was $(mhz $want) MHz)" >&2
		exit 1
	fi
	got=$(domfreq "$d")
	printf 'msr1-perfctl: dom%s %s: %s -> %s MHz (firmware reports %s MHz)\n' \
		"$d" "$(domname $d)" "$(mhz $want)" "$mhz" "$(mhz $got)"
	if [ $(( $(awk -v a="$got" -v b="$hz" 'BEGIN{print (a<b-2000000 || a>b+2000000)?"1":"0"}') )) = 1 ]; then
		echo "msr1-perfctl: WARNING read-back differs from request by >2 MHz - firmware clamped or ignored" >&2
	fi
}

cmd_clock() {
	[ -x "$CPUCLOCK" ] || die "no $CPUCLOCK"
	if [ -n "${1:-}" ]; then taskset -c "$1" "$CPUCLOCK"; return; fi
	for c in $(seq 0 11); do printf 'cpu%-3s %s MHz\n' "$c" "$(clock_of "$c")"; done
}

case "${1:-status}" in
	status)   cmd_status ;;
	snapshot) cmd_snapshot "${2:-}" ;;
	set)      shift; cmd_set "$@" ;;
	revert)   cmd_revert "${2:-}" ;;
	clock)    cmd_clock "${2:-}" ;;
	*) printf 'usage: %s {status|snapshot [name]|set <dom> <MHz>|revert|clock [cpu]}\n' "$0" >&2; exit 4 ;;
esac
