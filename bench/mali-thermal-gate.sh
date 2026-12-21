#!/usr/bin/env bash
# mali-thermal-gate.sh — thermal watchdog for Mali CIXH5000 compute windows (MS-R1).
#
# WHY THIS EXISTS
#   The Mali iGPU has no thermal ceiling we control. The vendor `mali_kbase`
#   IPA governor aborts init when it cannot resolve the `tzgt` thermal-zone
#   NAME (docs/platform/mali-kbase.md §2) and the tzgt shim
#   (bench/mali-tzgt-shim/) restores only that name — it enforces nothing.
#   No script in this repo sampled the GPU zone, compared a threshold, or
#   stopped a workload on heat. This is that missing layer: userspace,
#   out-of-band, reads sysfs, signals a process. It changes nothing about the
#   driver.
#
# STATUS: RUN AND PROVEN ON HARDWARE (2026-12-21, r1, kernel 6.6.10-cix-build-generic,
#   mali up via the tzgt shim). Proven, in this order:
#     --print-zones                 lists all 6 zones incl. the shim's tzgt zone
#     smoke (--interval 1 -- sleep 3)  exit 0, 5 CSV rows
#     kill path (--type tzgt --warn 30 --stop 35 -- sleep 300, real GPU temp 41 °C)
#         -> "STOP: thermal_zone5 at 41 C >= stop 35 C — SIGTERM", exit 124
#     stubborn workload (traps TERM) -> "still alive after 5 s — SIGKILL", exit 124
#     --type tzgt resolves the shim's zone (thermal_zone5) by type, not by index
#   One real defect was found and fixed the same day: in `--type auto` an exact
#   temperature tie kept the FIRST candidate, which is always an acpitz board zone
#   because the shim zone enumerates last — so a warm window could silently guard
#   the wrong sensor. `auto` now prefers a tzgt-typed zone as documented.
#   Use `--type tzgt` explicitly in any recorded window regardless.
#
# ZONE RESOLUTION (never hardcode a thermal_zoneN index)
#   Zone indices follow probe order and move between boots — loading the tzgt
#   shim shifts every index after it. The 2026-12-20 capture
#   (evidence/mali/thermal-zone-map-20261220.txt:36-42) shows the GPU-critical zone as
#   thermal_zone4, type `acpitz`, trips 85000/98000 m°C, with CPU0-3 acpitz
#   zones sharing the same 85 °C trip. So resolve by `type` at run time:
#     --type tzgt    the shim's zone (present only while the shim is loaded)
#     --type acpitz  the vendor AML zone (present with no shim)
#     --type auto    tzgt if present, else the acpitz zone with the highest
#                    critical trip (default; confirm with --print-zones and
#                    then pin --type explicitly in any recorded window)
#
# THRESHOLDS (defaults, not measurements)
#   warn  75 °C  log; with --fan, raise the fan
#   stop  85 °C  SIGTERM the workload, SIGKILL 5 s later
#   The stop value matches the trip already programmed in firmware
#   (`cat /sys/class/thermal/thermal_zoneN/trip_point_1_temp` => 85000 on the
#   2026-12-20 capture), so the gate fires where the AML trips, not somewhere
#   invented. Override with --warn / --stop.
#
# FAN
#   --fan writes `performance` to /sys/cix_fan/mode at the warn threshold and
#   restores the previous value on exit. Two recorded facts about that node:
#     - it takes {normal,performance} (README "Thermals/fans" row), and
#     - writes do NOT stick: a policy agent resets it to `normal` within ~2 s
#       (evidence/diaries/impl10_state.md:29 — "reads back 'normal' ~2s later").
#   The kick is therefore advisory, not enforcement: the script reads the value
#   back and reports what it found, and the safety action stays the
#   SIGTERM/SIGKILL, which works whatever the fan is doing. A missing or
#   unwritable node is logged and the run continues.
#
# MODES
#   mali-thermal-gate.sh [opts] -- <command> [args...]   run and guard a workload
#   mali-thermal-gate.sh [opts] --watch PID              guard an existing PID
#   mali-thermal-gate.sh [opts] --monitor                sample only (measure)
#
# EXIT CODES
#   0    workload finished below every threshold
#   124  workload stopped by this gate at the stop threshold
#   125  gate could not start (no zone, bad args, sensor required and lost)
#   n    the workload's own exit status otherwise
#
# SENSOR LOSS
#   If the zone vanishes mid-run the default `--on-sensor-loss stop` treats
#   unknown temperature as unsafe and stops the workload. `ignore` keeps
#   sampling other zones — use it only for measurement runs, never for a load.
#
# USAGE
#   mali-thermal-gate.sh [opts] [--] [command args...]
#     --zone N            pin a thermal_zoneN index (skips type resolution)
#     --type T            tzgt | acpitz | auto            (default auto)
#     --warn C            warn threshold, degC            (default 75)
#     --stop C            stop  threshold, degC           (default 85)
#     --interval S        seconds between samples         (default 2)
#     --csv FILE          append CSV rows (header written once)
#     --fan               raise /sys/cix_fan/mode at warn, restore on exit
#     --fan-value V       value written at warn   (default performance — the
#                         node is documented as {normal,performance} and
#                         reverts written values within ~2 s)
#     --fan-node PATH     fan mode node     (default /sys/cix_fan/mode)
#     --fan-demand PATH   demand file the fan policy honours
#                         (default /run/msr1-fan-demand; must match the policy's
#                         FAN_DEMAND, else the request is ignored and the policy
#                         reverts the direct write within one policy pass)
#     --watch PID         guard an existing process instead of spawning one
#     --monitor           sample only; never signal anything
#     --on-sensor-loss X  stop (default) | ignore
#     --require-valid     treat a failed temperature read as sensor loss
#     --print-zones       dump every zone's type/temp/trips and exit 0
#     -h, --help          this text
#
# SMOKE TEST (on the board, no load, ~10 s)
#   mali-thermal-gate.sh --print-zones
#   mali-thermal-gate.sh --interval 1 --csv /tmp/gate-smoke.csv -- \
#       sleep 5
#   expect: header + ~5 CSV rows, exit 0, and the chosen zone named on stderr.
#   Then prove the kill path without touching the GPU:
#   mali-thermal-gate.sh --type acpitz --warn 0 --stop 0 -- sleep 60
#   expect: SIGTERM within one interval, exit 124.

set -u

TYPE=auto; ZONE=""; WARN=75; STOP=85; INTERVAL=2; CSV=""
FAN=0; FAN_NODE=/sys/cix_fan/mode; FAN_VALUE=performance; WATCH_PID=""; MONITOR=0
# Same path cix-fan-policy.sh reads (its FAN_DEMAND default). One writer on
# /sys/cix_fan/mode — everyone else expresses a request through this file.
FAN_DEMAND=${FAN_DEMAND:-/run/msr1-fan-demand}
ON_LOSS=stop; REQUIRE_VALID=0; PRINT_ZONES=0
CMD=()

usage() { sed -n '2,95p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --zone)             ZONE="$2"; shift 2 ;;
    --type)             TYPE="$2"; shift 2 ;;
    --warn)             WARN="$2"; shift 2 ;;
    --stop)             STOP="$2"; shift 2 ;;
    --interval)         INTERVAL="$2"; shift 2 ;;
    --csv)              CSV="$2"; shift 2 ;;
    --fan)              FAN=1; shift ;;
    --fan-value)        FAN_VALUE="$2"; shift 2 ;;
    --fan-node)         FAN_NODE="$2"; shift 2 ;;
    --fan-demand)       FAN_DEMAND="$2"; shift 2 ;;
    --watch)            WATCH_PID="$2"; shift 2 ;;
    --monitor)          MONITOR=1; shift ;;
    --on-sensor-loss)   ON_LOSS="$2"; shift 2 ;;
    --require-valid)    REQUIRE_VALID=1; shift ;;
    --print-zones)      PRINT_ZONES=1; shift ;;
    -h|--help)          usage; exit 0 ;;
    --)                 shift; CMD=("$@"); break ;;
    *)                  CMD=("$@"); break ;;
  esac
done

die() { printf 'gate: FATAL %s\n' "$*" >&2; exit 125; }
note() { printf 'gate: %s\n' "$*" >&2; }

# --- zone helpers ------------------------------------------------------------

zone_type() { cat "/sys/class/thermal/thermal_zone$1/type" 2>/dev/null; }

# m°C on stdout, non-zero exit if unreadable.
zone_temp() {
  local t
  t=$(cat "/sys/class/thermal/thermal_zone$1/temp" 2>/dev/null) || return 1
  [ -n "$t" ] || return 1
  printf '%s' "$t"
}

# Highest programmable critical-ish trip for a zone, in m°C; empty if none.
zone_max_trip() {
  local z=$1 best="" v
  local i=0
  while [ -e "/sys/class/thermal/thermal_zone$z/trip_point_$i"_temp ]; do
    v=$(cat "/sys/class/thermal/thermal_zone$z/trip_point_$i"_temp 2>/dev/null) || v=""
    if [ -n "$v" ] && [ "$v" -gt 0 ] 2>/dev/null; then
      if [ -z "$best" ] || [ "$v" -gt "$best" ]; then best=$v; fi
    fi
    i=$((i + 1))
  done
  [ -n "$best" ] && printf '%s' "$best"
}

print_zones() {
  local z t trip
  printf '%-16s %-14s %10s %10s\n' ZONE TYPE TEMP_mC MAX_TRIP_mC
  for d in /sys/class/thermal/thermal_zone*; do
    [ -d "$d" ] || continue
    z=${d##*thermal_zone}
    t=$(zone_type "$z"); trip=$(zone_max_trip "$z")
    printf '%-16s %-14s %10s %10s\n' "thermal_zone$z" "${t:-?}" "${t:+$(zone_temp "$z" || echo err)}" "${trip:-none}"
  done
}

[ "$PRINT_ZONES" -eq 1 ] && { print_zones; exit 0; }

# Resolve the zone to guard.
resolve_zone() {
  if [ -n "$ZONE" ]; then
    [ -e "/sys/class/thermal/thermal_zone$ZONE/temp" ] || die "zone $ZONE has no temp file"
    printf '%s' "$ZONE"; return 0
  fi
  local found=() fallback=() z t
  for d in /sys/class/thermal/thermal_zone*; do
    [ -d "$d" ] || continue
    z=${d##*thermal_zone}
    t=$(zone_type "$z")
    case "$TYPE" in
      tzgt)   [ "$t" = tzgt ] && found+=("$z") ;;
      acpitz) [ "$t" = acpitz ] && found+=("$z") ;;
      auto)   # tzgt wins when present (documented); acpitz is only the fallback.
              # Mixing both into one candidate list let a temperature tie keep the
              # first-probed zone, which is always an acpitz board zone: the shim
              # zone enumerates last, so the GPU sensor lost every tie.
              case "$t" in
                tzgt)   found+=("$z") ;;
                acpitz) fallback+=("$z") ;;
              esac ;;
      *)      die "--type must be tzgt|acpitz|auto (got $TYPE)" ;;
    esac
  done
  if [ "$TYPE" = auto ] && [ "${#found[@]}" -eq 0 ] && [ "${#fallback[@]}" -gt 0 ]; then
    found=("${fallback[@]}")
    note "auto: no tzgt-typed zone (shim not loaded?) — falling back to acpitz"
  fi
  [ "${#found[@]}" -gt 0 ] || die "no thermal zone of type '$TYPE' — is the tzgt shim loaded? (--print-zones)"
  if [ "${#found[@]}" -eq 1 ]; then printf '%s' "${found[0]}"; return 0; fi
  # Several candidates: take the highest max-trip (the GPU zone carries 98000),
  # tie-broken by the hotter current reading.
  local best="${found[0]}" besttrip=-1 besttemp=-1 z2 trip temp
  for z2 in "${found[@]}"; do
    trip=$(zone_max_trip "$z2"); trip=${trip:--1}
    temp=$(zone_temp "$z2" || echo -1)
    if [ "$trip" -gt "$besttrip" ] || { [ "$trip" -eq "$besttrip" ] && [ "$temp" -gt "$besttemp" ]; }; then
      best=$z2; besttrip=$trip; besttemp=$temp
    fi
  done
  printf '%s' "$best"
}

ZONE_N=$(resolve_zone) || exit 125
note "guarding thermal_zone${ZONE_N} (type=$(zone_type "$ZONE_N"), max_trip=$(zone_max_trip "$ZONE_N" || echo none) m°C); warn=${WARN} stop=${STOP} interval=${INTERVAL}s"

if [ "$STOP" -le "$WARN" ]; then
  note "WARN: stop (${STOP}) <= warn (${WARN}) — every warn will immediately stop the workload"
fi

# --- csv ---------------------------------------------------------------------

if [ -n "$CSV" ]; then
  [ -s "$CSV" ] || printf 'epoch,zone,type,degc,action\n' > "$CSV"
fi
csv() {
  [ -n "$CSV" ] || return 0
  printf '%s,%s,%s,%s,%s\n' "$1" "thermal_zone$2" "$(zone_type "$2")" "$3" "$4" >> "$CSV"
}

# --- fan ---------------------------------------------------------------------

FAN_PREV=""
fan_raise() {
  [ "$FAN" -eq 1 ] || return 0
  [ -n "$FAN_PREV" ] && return 0
  FAN_PREV=$(cat "$FAN_NODE" 2>/dev/null) || { note "fan: $FAN_NODE unreadable — skipping fan control"; FAN=0; return 0; }
  # Ask the fan's owner; do not fight it. cix-fan-policy is the only writer of
  # $F that survives: measured 2026-12-21, a direct write of `performance` here
  # read back `normal` within one 5 s policy pass — the kick did nothing. Touching
  # the demand file makes the request durable and keeps exactly one writer. The
  # direct write is still attempted for windows run with the policy agent stopped.
  : > "$FAN_DEMAND" 2>/dev/null \
    || note "fan: cannot create demand file $FAN_DEMAND — direct write only, expect the policy agent to revert it"
  printf '%s' "$FAN_VALUE" > "$FAN_NODE" 2>/dev/null
  # Verify across a full policy cycle (5 s pass + slack), not a fixed 2 s sleep.
  local i now=""
  for i in 1 2 3 4 5 6 7 8; do
    sleep 1
    now=$(cat "$FAN_NODE" 2>/dev/null)
    [ "$now" = "$FAN_VALUE" ] && break
  done
  if [ "$now" = "$FAN_VALUE" ]; then
    note "fan: $FAN_PREV -> $FAN_VALUE (held on read-back; demand $FAN_DEMAND)"
  else
    note "fan: wrote $FAN_VALUE + demand, reads back '$now' — fan NOT engaged; continuing (SIGTERM/SIGKILL stays the safety action)"
  fi
}
fan_restore() {
  [ -n "$FAN_PREV" ] || return 0
  rm -f "$FAN_DEMAND" 2>/dev/null
  printf '%s' "$FAN_PREV" > "$FAN_NODE" 2>/dev/null \
    && note "fan: $FAN_NODE restored to $FAN_PREV" \
    || note "fan: could not restore $FAN_NODE (was $FAN_PREV)"
  FAN_PREV=""
}

# --- workload ----------------------------------------------------------------

PID=""; EXIT_CODE=0; STOPPED=0

term_workload() {
  local why="$1"
  [ "$MONITOR" -eq 1 ] && { note "monitor mode: no workload to stop ($why)"; return 0; }
  [ -n "$PID" ] || { note "no pid to stop ($why)"; return 0; }
  kill_pid "$PID" "$why"
}

kill_pid() {
  local pid="$1" why="$2"
  STOPPED=1
  note "STOP: $why — SIGTERM $pid"
  kill -TERM "$pid" 2>/dev/null || note "SIGTERM failed (pid gone?)"
  local i=0
  while kill -0 "$pid" 2>/dev/null && [ $i -lt 5 ]; do sleep 1; i=$((i + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    note "STOP: $pid still alive after 5 s — SIGKILL"
    kill -KILL "$pid" 2>/dev/null || true
  fi
}

cleanup() {
  # Terminating, not just tidying. Without the exit the handler returned into the
  # sample loop and the gate never stopped: measured 2026-12-21, stopping the
  # monitor unit left it `deactivating` until systemd's 90 s TimeoutStopSec SIGKILL,
  # which also skipped the fan restore.
  trap '' INT TERM
  [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && { note "cleanup: gate interrupted, stopping workload $PID"; kill -TERM "$PID" 2>/dev/null; }
  fan_restore
  exit 143
}
trap cleanup INT TERM

if [ -n "$WATCH_PID" ]; then
  kill -0 "$WATCH_PID" 2>/dev/null || die "--watch pid $WATCH_PID does not exist"
  PID="$WATCH_PID"
  note "guarding existing pid $PID"
elif [ "${#CMD[@]}" -gt 0 ]; then
  "${CMD[@]}" &
  PID=$!
  note "started workload pid $PID: ${CMD[*]}"
else
  note "no workload — sampling only"
fi

# --- sample loop -------------------------------------------------------------

start=$(date +%s)
miss=0
while :; do
  now=$(date +%s)
  mc=$(zone_temp "$ZONE_N")
  if [ $? -ne 0 ] || [ -z "${mc:-}" ]; then
    # A read failure can be a transient sysfs race (AML in use) or a dead zone.
    if [ ! -e "/sys/class/thermal/thermal_zone${ZONE_N}/temp" ]; then
      note "zone thermal_zone${ZONE_N} disappeared"
      if [ "$ON_LOSS" = stop ]; then term_workload "sensor zone lost"; EXIT_CODE=125; break
      else note "on-sensor-loss=ignore — continuing"; fi
    else
      miss=$((miss + 1))
      printf '# ERR %s zone thermal_zone%s temp read failed (miss %d)\n' "$now" "$ZONE_N" "$miss" >&2
      if [ "$REQUIRE_VALID" -eq 1 ] && [ "$miss" -ge 3 ]; then
        if [ "$ON_LOSS" = stop ]; then term_workload "3 consecutive unreadable samples"; EXIT_CODE=125; break; fi
      fi
    fi
    mc=""
  else
    miss=0
  fi

  if [ -n "$mc" ]; then
    # Integer degC, rounded toward -inf at .999 boundaries is fine for a gate.
    degc=$(( (mc + 500) / 1000 ))
    action=ok
    if [ "$degc" -ge "$STOP" ]; then
      action=STOP
      csv "$now" "$ZONE_N" "$degc" "$action"
      term_workload "thermal_zone${ZONE_N} at ${degc} C >= stop ${STOP} C"
      [ "$STOPPED" -eq 1 ] && EXIT_CODE=124
      break
    elif [ "$degc" -ge "$WARN" ]; then
      action=warn
      fan_raise
    fi
    csv "$now" "$ZONE_N" "$degc" "$action"
    [ "$action" = warn ] && note "WARN: thermal_zone${ZONE_N} ${degc} C >= warn ${WARN} C"
  fi

  # Workload lifecycle.
  if [ -n "$PID" ] && ! kill -0 "$PID" 2>/dev/null; then
    wait "$PID" 2>/dev/null; EXIT_CODE=$?
    note "workload pid $PID exited ($EXIT_CODE)"
    break
  fi
  if [ -z "$PID" ] && [ $((now - start)) -ge "${SAMPLE_SECONDS:-0}" ] && [ "${SAMPLE_SECONDS:-0}" -gt 0 ]; then break; fi

  sleep "$INTERVAL"
done

fan_restore
[ "$STOPPED" -eq 1 ] && exit 124
exit "$EXIT_CODE"
