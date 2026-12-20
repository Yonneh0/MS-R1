#!/bin/sh
# READ-ONLY probe 4: origin of enable_fb=N, 7.3.9 timeline, current DP link state.
echo "===== P4A origin of linlon enable_fb ====="
echo "-- sysfs param perms/value --"; ls -l /sys/module/linlon_dp/parameters/ 2>/dev/null; echo "enable_fb=$(cat /sys/module/linlon_dp/parameters/enable_fb 2>/dev/null)"
echo "-- grep enable_fb/linlon/trilin in all modprobe+modules-load+grub configs --"
grep -rn -e enable_fb -e linlon -e trilin /etc/modprobe.d /etc/modules-load.d /etc/modules /lib/modprobe.d /usr/lib/modprobe.d /usr/lib/modules-load.d /boot/grub 2>/dev/null | head -30
echo "-- any options linlon anywhere under /etc /usr/lib /lib --"
grep -rln -e "options linlon" -e "options trilin" /etc /usr/lib /lib 2>/dev/null | head
echo "-- initramfs: does it carry linlon + any enable_fb config? --"
if command -v lsinitramfs >/dev/null 2>&1; then lsinitramfs /boot/initrd.img-$(uname -r) 2>/dev/null | grep -i -e linlon -e trilin -e modprobe.d | head -20; else echo "(no lsinitramfs)"; fi
echo "-- systemd/udev/scripts referencing linlon/enable_fb/modprobe --"
grep -rn -e enable_fb -e linlon -e "modprobe.*dp" -e "rmmod.*dp" /etc/systemd /usr/lib/systemd /usr/local /opt /root /etc/init.d 2>/dev/null | grep -v -e "\.bak" | head -20
echo "-- (end P4A) --"

echo; echo "===== P4B current-boot dmesg video/dp state ====="
dmesg 2>/dev/null | grep -i -e trilin -e linlon -e dptx -e mali -e CIXH5000 -e CIXH502F -e edid -e "DP-3" -e connector -e "enable fb" -e link -e usbdp -e typec -e "type-c" -e drm -e framebuffer -e fb0 -e aux | tail -70
echo "-- (end P4B) --"

echo; echo "===== P4C 7.3.9 install/remove timeline (dpkg/apt logs) ====="
for f in /var/log/dpkg.log /var/log/dpkg.log.1 /var/log/apt/history.log /var/log/apt/history.log.1; do
  [ -f "$f" ] && { echo "## $f"; grep -i -e "7.3.9" -e "linux-image" -e "linux-headers" "$f" 2>/dev/null | tail -25; }
done
echo "-- zgrep rotated --"; zgrep -h -i -e "7\.3\.9" /var/log/dpkg.log.*.gz /var/log/apt/history.log.*.gz 2>/dev/null | tail -20
echo "-- dpkg -L 7.3.9 image (what it claims) --"; dpkg -L linux-image-7.3.9-cix-r1 2>/dev/null | head -20
echo "-- (end P4C) --"

echo; echo "===== P4D drm card fb binding + which card is Type-C ====="
echo "-- /proc/fb --"; cat /proc/fb 2>/dev/null
echo "-- per-card connector + fb --"
for c in /sys/class/drm/card[0-9]; do
  [ -e "$c" ] || continue
  n=$(basename "$c")
  conns=$(ls "$c" 2>/dev/null | grep -E "^DP-|^eDP-|^HDMI-" | tr '\n' ',')
  st=$(for s in "$c"/DP-*/status "$c"/eDP-*/status; do [ -e "$s" ] && echo "$(basename $(dirname $s))=$(cat $s)"; done | tr '\n' ' ')
  echo "$n conns=[$conns] $st"
done
echo "-- card3 DP-3 detail --"; ls /sys/class/drm/card3-DP-3/ 2>/dev/null | tr '\n' ' '; echo; echo "status=$(cat /sys/class/drm/card3-DP-3/status 2>/dev/null) enabled=$(cat /sys/class/drm/card3-DP-3/enabled 2>/dev/null)"; echo "dp_status=$(cat /sys/class/drm/card3-DP-3/status 2>/dev/null)"
echo "-- usbdp phy state --"; for p in /sys/class/drm/card3-DP-3/display/*; do echo "$p"; done 2>/dev/null | head
echo "-- (end P4D) --"
echo "===== P4 END ====="