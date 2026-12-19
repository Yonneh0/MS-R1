#!/bin/sh
# boardcheck.sh — full state via wifi ssh. READ-ONLY.
echo "=== REBOOT HISTORY ==="
uptime
last reboot 2>/dev/null | head -8
journalctl --list-boots 2>/dev/null | tail -5
echo "=== WHO REBOOTS: timers/cron/at ==="
crontab -l 2>&1 | head -10
ls /etc/cron.d/ 2>/dev/null
systemctl list-timers --all --no-pager 2>/dev/null | head -12
atq 2>&1 | head -3
systemctl status reboot.target 2>/dev/null | head -4
echo "=== CRASH SIGNATURES (boot 0) ==="
journalctl -b 0 -p err --no-pager 2>/dev/null | head -30
journalctl -b 0 | grep -cE "tzgt|Unable to handle kernel|Internal error|hardWareError" || true
echo "=== FIRMWARE/FLASH ARTIFACTS ==="
dmidecode -s bios-version; dmidecode -s bios-release-date
ls -la /boot/efi/ /boot/efi/EFI/UPD/ 2>/dev/null
ls -lat /root/ 2>/dev/null | head -12
tail -40 /root/.bash_history 2>/dev/null
echo "=== NET WHY ==="
ip -br a
ss -tlnp | head -12
iptables -L -n 2>&1 | head -12
grep -E "ListenAddress|Port " /etc/ssh/sshd_config 2>/dev/null
echo "=== MEM + LOAD + PROCS ==="
dmidecode -t 17 | grep -i "configured memory speed" | sort -u
uptime
ps -eo pid,etimes,comm --sort=-%cpu --no-headers | head -8
free -g | head -2
echo "=== ESP MOUNT ==="
mount | grep -i efi
echo CHECK-DONE
