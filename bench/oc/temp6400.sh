#!/bin/bash
# 6400-phase temp logger: 5s cadence, 1500 samples (~125 min), one line per sample: time z0 z1 z2 z3 (millideg C)
cd /root/b60 || exit 1
for i in $(seq 1 1500); do
  T=$(date -u +%H:%M:%S)
  Z0=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)
  Z1=$(cat /sys/class/thermal/thermal_zone1/temp 2>/dev/null)
  Z2=$(cat /sys/class/thermal/thermal_zone2/temp 2>/dev/null)
  Z3=$(cat /sys/class/thermal/thermal_zone3/temp 2>/dev/null)
  echo "$T $Z0 $Z1 $Z2 $Z3"
  sleep 5
done