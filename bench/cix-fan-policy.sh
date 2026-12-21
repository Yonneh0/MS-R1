#!/bin/bash
# Fan mode controller for the vendor cix_fan sysfs (modes: mute normal performance).
#
# The curve itself is not in Linux: HWMN.SFAT / SFMT / SFPF only forward a mode
# byte to the SoC power-management firmware (PMMX.SFMD -> mailbox MSGA 0x0C7F),
# and this firmware build exposes no duty control (the SFPW/GFPW manual-PWM
# methods the newer vendor driver uses are absent, and the EC path in
# HardwareMonitor.asl is commented out). So the engage/disengage schedule below
# IS the fan curve. `mute` is never written by this unit - to force it:
# systemctl stop cix-fan-policy first.
#
# Measured on this box with every domain at its firmware ceiling, 12 threads of
# pure load, ambient ~22C:
#   normal       -> 53-54 C steady   (max zone)
#   performance  -> 49-51 C steady, still falling
# i.e. the mode is worth ~4-5 C. ACPI passive trip is 85 C, critical 98 C.
# The old curve asked for performance at 65 C, which this box does not reach
# under any load - the fan never engaged. Engage on warmth OR real load, and
# relax only after the package has been both cool and idle for FAN_HOLD samples.
F=/sys/cix_fan/mode
HIGH=${FAN_HIGH:-50000}    # engage performance at/above this hottest zone
LOW=${FAN_LOW:-44000}      # relax only below this
HOLD=${FAN_HOLD:-6}        # consecutive cool+idle 5s samples before relaxing
IDLE=${FAN_IDLE:-0.25}     # loadavg1 per core below this counts as idle
# Demand pin. Any other unit (e.g. mali-thermal-gate.sh --fan) asks for
# performance by touching this file instead of writing $F. This unit stays the
# ONLY writer of $F: measured 2026-12-21, a gate writing `performance` directly
# read back `normal` inside one 5 s policy pass, so two writers cancel each other
# and the requester silently does nothing. The demand expires after TTL so an
# abandoned request cannot pin the fan at full speed forever; /run clears on boot.
D=${FAN_DEMAND:-/run/msr1-fan-demand}
TTL=${FAN_DEMAND_TTL:-600}
COOL=0
while sleep 5; do
  T=$(cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -n1)
  M=$(cat $F 2>/dev/null)
  case "$T" in (''|*[!0-9]*) continue;; esac
  LA=$(cut -d' ' -f1 /proc/loadavg)
  BUSY=$(awk -v l="$LA" -v c="$(nproc)" -v i="$IDLE" 'BEGIN{print (l/c>i)?"1":"0"}')
  DEMAND=0
  if [ -e "$D" ]; then
    AGE=$(( $(date +%s) - $(stat -c %Y "$D" 2>/dev/null || echo 0) ))
    if [ "$AGE" -le "$TTL" ]; then DEMAND=1; else rm -f "$D"; fi
  fi
  if [ "$T" -ge "$HIGH" ] || [ "$BUSY" = 1 ] || [ "$DEMAND" = 1 ]; then
    COOL=0
    if [ "$M" != performance ]; then
      echo "fan: $M -> performance (maxtemp $T loadavg $LA demand $DEMAND)" > /dev/kmsg
      echo performance > $F 2>/dev/null || continue
    fi
  elif [ "$T" -le "$LOW" ]; then
    COOL=$((COOL+1))
    if [ "$M" != normal ] && [ "$COOL" -ge "$HOLD" ]; then
      echo "fan: $M -> normal (maxtemp $T loadavg $LA, held ${COOL} samples)" > /dev/kmsg
      echo normal > $F 2>/dev/null || continue
    fi
  else
    COOL=0
  fi
done
