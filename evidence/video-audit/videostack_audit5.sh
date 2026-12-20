#!/bin/sh
# READ-ONLY probe 5: enable_fb origin (scoped), DP-3 flap poll, today dmesg, journal crash corroboration.
echo "===== P5A enable_fb origin (scoped, no big trees) ====="
echo "-- cmdline --"; cat /proc/cmdline
echo "-- param perms/value --"; ls -l /sys/module/linlon_dp/parameters/ 2>/dev/null; echo "enable_fb=[$(cat /sys/module/linlon_dp/parameters/enable_fb 2>/dev/null)]"
echo "-- grep in config dirs only --"
grep -rn -e enable_fb -e linlon -e trilin /etc/modprobe.d /etc/modules-load.d /etc/modules /lib/modprobe.d /usr/lib/modprobe.d /usr/lib/modules-load.d /boot/grub 2>/dev/null | head -20
echo "-- any 'linlon' under /etc (small tree) --"; grep -rln linlon /etc 2>/dev/null | head
echo "-- initramfs carries linlon/modprobe.d? --"; lsinitramfs /boot/initrd.img-$(uname -r) 2>/dev/null | grep -i -e linlon -e trilin -e "modprobe.d" | head
echo "-- (end P5A) --"

echo; echo "===== P5B DP-3 status flap poll (~60s, 12x5s) ====="
i=0; while [ $i -lt 12 ]; do
  ts=$(date +%H:%M:%S)
  st=$(cat /sys/class/drm/card3-DP-3/status 2>/dev/null)
  en=$(cat /sys/class/drm/card3-DP-3/enabled 2>/dev/null)
  dp=$(cat /sys/class/drm/card3-DP-3/display/DP-3/status 2>/dev/null)
  echo "$ts status=$st enabled=$en"
  i=$((i+1)); [ $i -lt 12 ] && sleep 5
done
echo "-- (end P5B) --"

echo; echo "===== P5C today dmesg: hpd/link/linlon/trilin/edid/typec/usb14 ====="
dmesg 2>/dev/null | grep -i -e linlon -e trilin -e hpd -e edid -e "dp-3" -e typec -e usb14 -e "cannot enable" -e "bad cable" -e hotplug -e disconnect -e "link" -e aux -e drm | tail -70
echo "-- (end P5C) --"

echo; echo "===== P5D typec port0 partner + usb14 context ====="
echo "-- typec port0 --"; ls /sys/class/typec/ 2>/dev/null; for p in /sys/class/typec/port0*; do [ -d "$p" ] && { echo "== $p =="; for f in data_role power_role partner; do [ -e "$p/$f" ] && echo "  $f: $(cat $p/$f 2>/dev/null)"; done; }; done 2>/dev/null | head -30
echo "-- usb14 / cannot-enable lines --"; dmesg 2>/dev/null | grep -i -e "usb14\|cannot enable\|bad cable\|hub" | tail -15
echo "-- (end P5D) --"

echo; echo "===== P5E journal crash corroboration (all retained boots) ====="
journalctl --no-pager 2>/dev/null | grep -i -e "linlondp_platform_remove" -e "__clk_put" -e "delete_module" -e "kernel BUG" -e "Oops" -e "kernel panic" -e "reboot now" -e "set reboot reason" -e "watchdog.*did not" -e "linlon_dp" | head -40
echo "-- boots around repair window (Dec16-18) any linlon/dptx/mali error --"
journalctl --since "2026-12-16" --until "2026-12-19" --no-pager 2>/dev/null | grep -i -e linlon -e trilin -e dptx -e mali -e "call trace" -e oops -e panic | head -30
echo "-- (end P5E) --"
echo "===== P5 END ====="