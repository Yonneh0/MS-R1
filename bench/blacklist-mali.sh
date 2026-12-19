#!/bin/sh
printf 'blacklist mali_kbase\ninstall mali_kbase /bin/false\n' > /etc/modprobe.d/blacklist-mali-v100.conf
cat /etc/modprobe.d/blacklist-mali-v100.conf
ls -la /etc/modprobe.d/ | grep -ai mali
echo MODPROBE-TEST:
modprobe -n -v mali_kbase 2>&1 | head -2
echo LIVE-KBASE:
lsmod | grep -i mali_kbase || echo kbase-not-loaded
echo BAR1-STATE:
lspci -vv -s c1:00.0 2>/dev/null | grep -aE 'Region|LnkSta|Memory Controller'
echo PCI-10DE:
lspci -nn 2>/dev/null | grep -ai '10de' || echo "no nvidia on bus"
echo UPTIME:
uptime
