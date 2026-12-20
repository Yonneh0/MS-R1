#!/bin/bash
# temp logger: 5s cadence, 600 samples (~50 min), UTC timestamps
for i in $(seq 1 600); do
  date -u +%H:%M:%S
  for z in /sys/class/thermal/thermal_zone*; do cat $z/temp; done
  sleep 5
done