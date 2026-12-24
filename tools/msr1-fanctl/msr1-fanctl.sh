#!/bin/bash
# msr1-fanctl.sh -- CPU-temperature fan ramp for MS-R1.
#
# The CIX PM mailbox (cix_sysctl_drv -> /sys/cix_scmi_fan/mode) exposes only three modes:
# mute | normal | performance. The firmware's internal curves are flat (the CPU fan holds near
# zero past 40 C), so ramping is ours to synthesize: step to `performance` on the ON threshold,
# fall back to `normal` only after cooling below the OFF threshold (hysteresis + min dwell so
# the fan cannot oscillate). `mute` is never written by any automated path.
#
# Input: max of the four cpu-*-thermal zones. Live read of the current decision:
#   systemctl status msr1-fanctl ; journalctl -u msr1-fanctl -n
# Thresholds: override in /etc/msr1/fanctl.conf (ON_MILLIDEG / OFF_MILLIDEG / POLL_SEC / DWELL_SEC).
set -u

FAN=/sys/cix_scmi_fan/mode
ZONES=(/sys/class/thermal/thermal_zone8/temp   # cpu-m1
       /sys/class/thermal/thermal_zone9/temp   # cpu-b1
       /sys/class/thermal/thermal_zone10/temp  # cpu-m0
       /sys/class/thermal/thermal_zone11/temp) # cpu-b0
ON=60000; OFF=50000; POLL=5; DWELL=60
[ -r /etc/msr1/fanctl.conf ] && . /etc/msr1/fanctl.conf

state=unknown
since=0
while :; do
    # Re-resolve zones by type each pass: zone numbers are probe order, types are stable.
    t=0
    for z in /sys/class/thermal/thermal_zone*; do
        case "$(cat "$z/type" 2>/dev/null)" in
            cpu-*-thermal) v=$(cat "$z/temp" 2>/dev/null) || v=0 ;;
            *) continue ;;
        esac
        [ "$v" -gt "$t" ] && t=$v
    done

    if [ -z "$t" ] || [ ! -w "$FAN" ]; then
        logger -t msr1-fanctl "no cpu zones or $FAN missing; sleeping"
        sleep "$POLL"; continue
    fi

    now=$(date +%s)
    want=$state
    [ "$state" = normal ] && [ "$t" -ge "$ON" ] && want=performance
    [ "$state" = performance ] && [ "$t" -le "$OFF" ] && \
        [ $((now - since)) -ge "$DWELL" ] && want=normal
    [ "$state" = unknown ] && want=normal

    if [ "$want" != "$state" ]; then
        if echo "$want" > "$FAN" 2>/dev/null; then
            back=$(cat "$FAN")
            logger -t msr1-fanctl "cpu max $((t/1000)).$(( (t/100)%10 ))C -> $want (readback $back)"
            state=$want; since=$now
        else
            logger -t msr1-fanctl "write $want FAILED (pm busy?)"; sleep 2
        fi
    fi
    sleep "$POLL"
done
