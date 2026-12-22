#!/bin/bash
# R1 full diagnostic probe — READ-ONLY. Usage:
#   Get-Content ops/diag-full.sh -Raw | ssh root@10.255.0.2 'bash -s'
# Prints one section per probe; no writes to the board.
echo "=== 0. identity ==="
hostname; uname -a; cat /proc/cmdline; uptime
echo "=== 1. boot timing ==="
systemd-analyze
systemd-analyze blame 2>/dev/null | head -25
echo "--- critical chain ---"
systemd-analyze critical-chain 2>/dev/null | head -30
echo "=== 2. kernel timeline gaps (>=0.7s between consecutive dmesg lines) ==="
dmesg | awk '{ if (match($0, /^\[[ ]*[0-9]+\.[0-9]+\]/)) { t = substr($0, 2, index($0, "]") - 2) + 0; if (p != "" && t - p >= 0.7) printf "GAP %8.2f -> %8.2f (%5.2fs) : %s\n", p, t, t - p, substr($0, index($0, "]") + 1, 110); p = t } }'
echo "=== 3. dmesg err/warn/crit ==="
dmesg -l err,warn,crit | head -150
echo "=== 4. failed units ==="
systemctl --failed --no-pager
echo "--- networking detail ---"
systemctl status networking.service ifupdown-wait-online.service --no-pager -l 2>&1 | tail -25
cat /etc/network/interfaces 2>/dev/null
echo "=== 5. journal errors this boot ==="
journalctl -b -p err --no-pager 2>/dev/null | head -50
echo "=== 6. PCIe topology ==="
lspci -nnk 2>/dev/null
echo "--- per-device link state ---"
for d in /sys/bus/pci/devices/*; do
  [ -f "$d/current_link_speed" ] || continue
  printf "%s cur=%s x%s max=%s x%s class=%s\n" "$(basename "$d")" \
    "$(cat "$d/current_link_speed")" "$(cat "$d/current_link_width")" \
    "$(cat "$d/max_link_speed")" "$(cat "$d/max_link_width")" "$(cat "$d/class")"
done
echo "--- dmesg pcie/aer/link ---"
dmesg | grep -iE 'pcie|aer|link up|link down|lane' | head -60
echo "=== 7. device tree ==="
tr -d '\0' < /proc/device-tree/model 2>/dev/null; echo
tr -d '\0' < /proc/device-tree/compatible 2>/dev/null; echo
echo "--- wlan-en-supply present anywhere? ---"
find /proc/device-tree -name 'wlan-en-supply' 2>/dev/null
echo "--- ESP contents ---"
ls -la /mnt/esp/ 2>/dev/null || ls -la /boot/efi/ 2>/dev/null
md5sum /mnt/esp/*.DTB 2>/dev/null || md5sum /boot/efi/*.DTB 2>/dev/null
echo "--- DT root ---"
ls /proc/device-tree/ 2>/dev/null
echo "--- soc child count ---"
ls /proc/device-tree/soc@0/ 2>/dev/null | wc -l
echo "=== 8. network undo verification ==="
echo "--- iptables-legacy ---"; iptables-legacy -S 2>&1 | head -8
echo "--- ip6tables-legacy ---"; ip6tables-legacy -S 2>&1 | head -8
echo "--- nft ---"; nft list ruleset 2>&1 | head -5
echo "iperf3 enabled/active: $(systemctl is-enabled iperf3 2>&1)/$(systemctl is-active iperf3 2>&1)"
ss -tlnp 2>/dev/null | grep -E '5201|5202'
ip -br addr
echo "=== 9. thermal / fan ==="
for z in /sys/class/thermal/thermal_zone*; do
  printf "%s type=%s temp=%s\n" "$(basename "$z")" "$(cat "$z/type" 2>/dev/null)" "$(cat "$z/temp" 2>/dev/null)"
done
for h in /sys/class/hwmon/hwmon*; do
  printf "%s name=%s temp_inputs=%s\n" "$(basename "$h")" "$(cat "$h/name" 2>/dev/null)" "$(ls "$h" 2>/dev/null | grep -c '^temp[0-9]_input')"
done
ls -la /sys/cix_scmi_fan /sys/cix_fan 2>&1
echo "--- fan/thermal dmesg ---"
dmesg | grep -iE 'fan|thermal|tz-|pmcf|scmi' | head -40
echo "=== 10. modules / deferred probe ==="
lsmod | head -40
echo "--- devices_deferred ---"
cat /sys/kernel/debug/devices_deferred 2>/dev/null | head -40
echo "--- module load failures ---"
dmesg | grep -iE 'unknown symbol|exec format|module verification|disagrees about|loading out-of-tree' | head -20
echo "=== 11. USB / Type-C / DP / GPU ==="
dmesg | grep -iE 'rts5453|cdns|usbss|usbdp|hpd|typec|role.switch|dptx|linlon|mali|gpu' | head -80
lsusb -t 2>/dev/null | head -40
echo "=== 12. CPU / DVFS ==="
ls /sys/devices/system/cpu/ | tr '\n' ' '; echo
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "no cpufreq"
grep -E '^processor|CPU part' /proc/cpuinfo | sort | uniq -c | head
echo "=== 13. storage / memory ==="
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT 2>/dev/null
free -h
nvme list 2>/dev/null | head -8
echo "=== 14. top consumers ==="
top -bn1 2>/dev/null | head -18
echo "=== 15. gpu nodes ==="
ls -la /dev/mali* /dev/dri 2>&1
echo "=== DIAG-DONE ==="
