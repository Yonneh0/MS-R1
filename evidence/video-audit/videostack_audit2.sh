#!/bin/sh
# READ-ONLY probe 2: disabling artifacts, histories, config, full-journal crash search.
echo "===== P2A full-journal crash/oops search (all retained boots) ====="
journalctl --no-pager 2>/dev/null | grep -i -e "kernel panic" -e "Oops" -e "BUG:" -e "call trace" -e "unable to handle" -e "internal error" -e "segfault" -e "general protection" -e "rcu.*stall" -e "soft lockup" -e "hard LOCKUP" | head -40
echo "-- (end P2A; empty above = no crash recorded in retained journal) --"

echo; echo "===== P2B modprobe.d blacklist/fbdev contents ====="
echo "## /lib/modprobe.d/fbdev-blacklist.conf"; cat /lib/modprobe.d/fbdev-blacklist.conf 2>/dev/null
echo "## grep video/mali/fb/drm/trilin/linlon/cix/nomodeset in blacklist.conf+aliases+systemd (both dirs)"
grep -in -e video -e mali -e drm -e "fb" -e trilin -e linlon -e cix -e nomodeset -e graphic -e vga -e efifb -e framebuffer /lib/modprobe.d/blacklist.conf /lib/modprobe.d/aliases.conf /lib/modprobe.d/systemd.conf /usr/lib/modprobe.d/blacklist.conf 2>/dev/null | head -40
echo "-- (end P2B) --"

echo; echo "===== P2C yonneh bash_history ====="
if [ -f /home/yonneh/.bash_history ]; then
  echo "-- stat --"; ls -la /home/yonneh/.bash_history; wc -l /home/yonneh/.bash_history
  echo "-- keyword grep --"
  grep -n -i -e modprobe -e modetest -e linlon -e trilin -e mali -e drm -e fbcon -e fbset -e video -e nomodeset -e plymouth -e weston -e blacklist -e "7\.3" -e initrd -e dp -e edid -e upgrade -e kernel /home/yonneh/.bash_history 2>/dev/null
  echo "-- FULL (2379B) --"; cat /home/yonneh/.bash_history
else echo "NO /home/yonneh/.bash_history"; fi
echo "-- (end P2C) --"

echo; echo "===== P2D kernel config: DRM/MALI/FB/TRILIN/DPTX/LINLON/NOMODESET ====="
CFG="/boot/config-$(uname -r)"
grep -n -e CONFIG_DRM -e CONFIG_FB -e CONFIG_MALI -e TRILIN -e DPTX -e LINLON -e NOMODESET -e CONFIG_LOGO -e BACKLIGHT -e CONFIG_VIDEO_OUTPUT -e CONFIG_SYNOPSIS -e DP_ -e CONFIG_AUX "$CFG" 2>/dev/null | head -70
echo "-- (end P2D) --"

echo; echo "===== P2G 7.3 remnants + packages ====="
echo "-- find 7.3 / broken images --"; find / -maxdepth 4 \( -iname "*7.3*" -o -iname "*initrd*old*" -o -iname "*.bak*" -o -iname "*.orig*" \) 2>/dev/null | grep -v -e /proc -e /sys | head -30
echo "-- /boot/efi/EFI --"; ls -laR /boot/efi/EFI 2>/dev/null | head -40
echo "-- dpkg linux images --"; dpkg -l 2>/dev/null | grep -i -e linux-image -e linux-headers -e linux-cix | head
echo "-- (end P2G) --"

echo; echo "===== P2H systemd units referencing video/mali/drm/fb/display ====="
echo "-- cix-check-display.service --"; systemctl cat cix-check-display.service 2>/dev/null | head -40
echo "-- grep units --"; grep -ril -e linlon -e trilin -e mali -e drm -e fbcon -e nomodeset -e display-manager /etc/systemd /lib/systemd/system 2>/dev/null | head -20
echo "-- is-active checks --"
for u in cix-check-display display-manager gdm lightdm plymouth; do echo "  $u: $(systemctl is-enabled $u 2>&1) / $(systemctl is-active $u 2>&1)"; done
echo "-- (end P2H) --"
echo "===== P2 END ====="