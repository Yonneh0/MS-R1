#!/bin/sh
# READ-ONLY probe 6: definitive artifact hunt (all histories + repair scripts) + 7.3.9 apt timeline.
echo "===== P6A every bash_history: video/modprobe/kernel-upgrade commands ====="
for h in /root/.bash_history /home/*/.bash_history; do
  [ -f "$h" ] || continue
  echo "== $h ($(wc -l < "$h") lines, mtime $(date -r "$h" '+%Y-%m-%d %H:%M' 2>/dev/null)) =="
  grep -n -i -E "modprobe|rmmod|insmod|modinfo|linlon|trilin|mali|drm|fbcon|fbset|nomodeset|video|edid|enable_fb|blacklist|7\.3|initrd|linux-image|apt (upgrade|install|remove)|purge|dpkg" "$h" 2>/dev/null | head -40
done
echo "-- (end P6A) --"

echo; echo "===== P6B repair scripts touching DP/video modules ====="
grep -r -l -i -E "linlon|trilin|enable_fb|nomodeset|rmmod|mali-dp|modprobe.*dp|dptx" /root /home /usr/local/sbin /usr/local/bin /opt /etc --include="*.sh" --include="*.conf" --include="*.service" 2>/dev/null | head -20
echo "-- content of any hits (linlon/trilin/enable_fb/rmmod) --"
grep -r -n -i -E "linlon|trilin|enable_fb|nomodeset|rmmod|mali-dp|dptx" /root /home /usr/local /etc --include="*.sh" --include="*.conf" --include="*.service" 2>/dev/null | grep -v -e "/opt/ltp/" | head -25
echo "-- (end P6B) --"

echo; echo "===== P6C 7.3.9 apt/dpkg timeline ====="
for f in /var/log/dpkg.log /var/log/dpkg.log.1 /var/log/apt/history.log /var/log/apt/history.log.1; do
  [ -f "$f" ] && { echo "## $f"; grep -i -E "7\.3\.9|linux-image|linux-headers|linux-modules" "$f" 2>/dev/null | tail -20; }
done
echo "-- rotated --"; zgrep -h -i -E "7\.3\.9" /var/log/dpkg.log.*.gz /var/log/apt/history.log.*.gz 2>/dev/null | tail -15
echo "-- apt history Install/Remove blocks mentioning 7.3 --"; grep -i -B2 -A2 "7\.3\.9" /var/log/apt/history.log 2>/dev/null | head -30
echo "-- (end P6C) --"

echo; echo "===== P6D display-manager disable artifacts ====="
echo "-- masked/disabled unit symlinks --"
ls -la /etc/systemd/system/display-manager.service /etc/systemd/system/gdm.service 2>/dev/null
ls -la /lib/systemd/system/display-manager.service 2>/dev/null
echo "-- lightdm/gdm config present? --"; ls -la /etc/lightdm /etc/gdm3 2>/dev/null | head
echo "-- X11/xorg conf --"; ls -la /etc/X11 2>/dev/null | head
echo "-- (end P6D) --"
echo "===== P6 END ====="