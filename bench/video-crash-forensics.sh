#!/bin/sh
# video-crash-forensics.sh — mine logs from the Q3-firmware crash-boot era (2026-12-19 ~14:30-15:10 UTC)
echo "=== BOOT LIST ==="
journalctl --list-boots --no-pager | tail -15
echo "=== JOURNAL BOOT -2 (probable crash era) - err+ ==="
journalctl -b -2 -p err --no-pager 2>/dev/null | tail -40
echo "=== JOURNAL BOOT -3 err+ ==="
journalctl -b -3 -p err --no-pager 2>/dev/null | tail -25
echo "=== LAST LINES BOOT -2 (any level - what it said before death) ==="
journalctl -b -2 --no-pager 2>/dev/null | tail -25
echo "=== KMSG/DMESG NOW (linlon/dp/smmu/gpu class) ==="
dmesg | grep -iE 'linlon|\bdp\b|dp_|smmu|display|gpu|mali' | tail -30
echo "=== PSTORE NOW ==="
ls -la /sys/fs/pstore/ 2>/dev/null; mount | grep -i pstore
echo "=== KCRASH/VAR-CRASH ==="
ls -la /var/crash /var/lib/kdump 2>/dev/null; ls /proc/vmcore 2>/dev/null
echo "=== KERNEL CMDLINE NOW ==="
cat /proc/cmdline
echo "=== OLD CRASH BOOT CMDLINE (from grubby history: all entries) ==="
grubby --info=ALL 2>/dev/null | grep -E '^index|^kernel|^args' | head -12
echo "=== FORCERESTART EVIDENCE (reboot reason drivers) ==="
dmesg | grep -iE 'reboot|watchdog|reset' | tail -12
echo "=== TIMESYNC SANITY ==="
timedatectl | head -4
echo FORENSICS-DONE
