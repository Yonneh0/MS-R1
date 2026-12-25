#!/bin/bash
# msr1-fanctl.sh -- CPU-temperature fan ramp for MS-R1.
#
# The CIX PM mailbox (cix_sysctl_drv -> /sys/cix_scmi_fan/mode) exposes only three modes:
# mute | normal | performance. The firmware's internal curves are flat (the CPU fan holds near
# zero past 40 C), so ramping is ours to synthesize: step to `performance` on the ON threshold,
# fall back to `normal` only after cooling below the OFF threshold for DWELL (hysteresis so the
# fan cannot oscillate). `mute` is never written by any automated path.
#
# The register is shared with our own tooling (msr1-guard writes it on warn/crit paths), so the
# target state machine below compares the file readback every pass and re-asserts against any
# other writer — journalled.
#
# Input: max of the four cpu-*-thermal zones. Live read of the current decision:
#   journalctl -u msr1-fanctl -n
# Thresholds: override in /etc/msr1/fanctl.conf (ON / OFF millideg, POLL sec, DWELL sec).
set -u

FAN=/sys/cix_scmi_fan/mode
ON=60000; OFF=50000; POLL=5; DWELL=60
[ -r /etc/msr1/fanctl.conf ] && . /etc/msr1/fanctl.conf
# A non-numeric POLL makes sleep fail and the loop spin; validate after sourcing.
for v in ON OFF POLL DWELL; do
    case "${!v}" in
        ''|*[!0-9]*)
            logger -t msr1-fanctl "$v='${!v}' non-numeric; using default"
            case $v in ON) ON=60000 ;; OFF) OFF=50000 ;; POLL) POLL=5 ;; DWELL) DWELL=60 ;; esac ;;
    esac
done

want=$(cat "$FAN" 2>/dev/null || echo normal)
coolsince=0
while :; do
    # Max CPU temp, re-resolving zones by type each pass: zone numbers are probe order, types stable.
    t=0
    for z in /sys/class/thermal/thermal_zone*; do
        case "$(cat "$z/type" 2>/dev/null)" in
            cpu-*-thermal) v=$(cat "$z/temp" 2>/dev/null) || v=0 ;;
            *) continue ;;
        esac
        [ "$v" -gt "$t" ] && t=$v
    done

    if [ "$t" -eq 0 ] || [ ! -w "$FAN" ]; then
        logger -t msr1-fanctl "no cpu zones or $FAN missing; sleeping"
        sleep "$POLL"; continue
    fi

    now=$(date +%s)
    tc=$((t/1000))
    if [ "$t" -ge "$ON" ]; then
        want=performance; coolsince=0
    elif [ "$t" -lt "$OFF" ]; then
        [ "$coolsince" -eq 0 ] && coolsince=$now
        if [ "$want" = performance ] && [ $((now - coolsince)) -ge "$DWELL" ]; then
            want=normal
        fi
    else
        coolsince=0   # inside the hysteresis band: hold the target
    fi

    back=$(cat "$FAN" 2>/dev/null)
    if [ "$back" != "$want" ]; then
        if echo "$want" > "$FAN" 2>/dev/null; then
            back2=$(cat "$FAN")
            logger -t msr1-fanctl "cpu ${tc}C: mode '${back}' != target '${want}' -> ${want} (readback ${back2})"
        else
            logger -t msr1-fanctl "write $want FAILED (pm busy?)"; sleep 2
        fi
    fi
    sleep "$POLL"
done
