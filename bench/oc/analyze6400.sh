#!/bin/bash
cd /root/b60 || exit 1
echo "=== PER-ZONE PEAK TEMPS (whole temp6400.log) ==="
awk '{for(i=2;i<=5;i++) if($i+0>m[i]) m[i]=$i+0} END{for(i=2;i<=5;i++) printf "zone%d peak: %.1f C\n", i-2, m[i]/1000}' temp6400.log
echo "=== peak during sustained window 09:55-10:10 ==="
awk '$1>="09:55:00" && $1<="10:10:59" {for(i=2;i<=5;i++) if($i+0>m[i]) m[i]=$i+0} END{for(i=2;i<=5;i++) printf "zone%d peak: %.1f C\n", i-2, m[i]/1000}' temp6400.log
echo "=== CPU freq governor + cur range (kHz) ==="
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null
cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null | sort -n | sed -n '1p;$p'
echo "=== FAN mode ==="
cat /sys/cix_fan/mode 2>/dev/null
echo "=== DMESG scan (error/mce/panic/edac/watchdog/thermal), benign filtered ==="
dmesg -T 2>/dev/null | grep -i -e error -e mce -e panic -e edac -e watchdog -e thermal | grep -v -e rts5453 -e Parted -e "lockup detector" -e sdei -e NUMA | tail -15
echo "=== throttle/freq dmesg ==="
dmesg 2>/dev/null | grep -i -e throttl -e "frequency" | tail -5
echo ANALYZE_DONE