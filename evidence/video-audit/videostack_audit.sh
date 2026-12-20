#!/bin/sh
# READ-ONLY forensic audit of MS-R1 video stack. No writes, no module load/unload, no kills.
echo "===== S0 identity ====="
uname -a
echo "cmdline:"; cat /proc/cmdline
echo "uptime:"; uptime
echo "date:"; date
echo "kernel release:"; uname -r

echo; echo "===== S1 bash_history ====="
if [ -f /root/.bash_history ]; then
  echo "-- stat --"; ls -la /root/.bash_history; wc -l /root/.bash_history
  echo "-- keyword grep (line numbers) --"
  grep -n -i -e modetest -e plymouth -e fbcon -e fbset -e linlon -e trilin -e mali -e modprobe -e blacklist -e video -e nomodeset -e cma -e weston -e x11 -e drm -e setterm -e con2fbmap -e insmod -e rmmod -e "7\.3" -e initrd -e dp -e edid /root/.bash_history 2>/dev/null
  echo "-- tail 80 --"; tail -n 80 /root/.bash_history
else
  echo "NO /root/.bash_history"
fi
echo "-- other histories --"; ls -la /root/.*history* /home/*/.bash_history 2>/dev/null

echo; echo "===== S2 modprobe/modules config ====="
for d in /etc/modprobe.d /etc/modules-load.d /lib/modprobe.d /usr/lib/modprobe.d; do
  echo "## $d"; ls -la "$d" 2>/dev/null
done
for f in /etc/modprobe.d/* /etc/modules-load.d/* /etc/modules /lib/modules/* /usr/lib/modules/*; do
  [ -f "$f" ] || continue
  echo "## FILE $f"; cat "$f" 2>/dev/null
done
echo "-- grep blacklist/video across config --"
grep -rn -i -e blacklist -e trilin -e linlon -e mali -e drm -e fb -e video -e nomodeset /etc/modprobe.d /etc/modules-load.d /etc/modules 2>/dev/null

echo; echo "===== S3 boot + config ====="
echo "-- /boot --"; ls -la /boot/ 2>/dev/null
echo "-- /boot/config-* --"; ls -la /boot/config-* 2>/dev/null
echo "-- /lib/modules --"; ls -la /lib/modules/ 2>/dev/null
KR=$(uname -r)
for cfg in "/boot/config-$KR" "/lib/modules/$KR/config" "/lib/modules/$KR/build/.config"; do
  echo "## CFG $cfg"
  if [ -f "$cfg" ]; then
    grep -i -e CONFIG_DRM -e CONFIG_FB -e CONFIG_MALI -e LINLON -e TRILIN -e DPTX -e CIX -e CONFIG_VIDEO -e NOMODESET "$cfg" 2>/dev/null | head -80
  else echo "ABSENT"; fi
done
echo "-- diff of the two configs (if both) --"
if [ -f "/boot/config-$KR" ] && [ -f "/lib/modules/$KR/config" ]; then
  diff "/boot/config-$KR" "/lib/modules/$KR/config" 2>/dev/null | head -40
fi

echo; echo "===== S4 journal ====="
echo "-- list-boots --"; journalctl --list-boots --no-pager 2>&1 | head -20
echo "-- persistent dir --"; ls -la /var/log/journal 2>/dev/null || echo "no /var/log/journal (volatile/none)"
for b in 0 1 2; do
  echo "-- journalctl -b -$b (crash/video grep) --"
  journalctl -b "-$b" --no-pager 2>&1 | grep -i -e "unable to handle" -e "internal error" -e oops -e "kernel panic" -e "call trace" -e linlon -e trilin -e "mali" -e smmu -e "dptx" -e "BUG:" | head -30
done
echo "-- dmesg crash/video grep --"
dmesg 2>/dev/null | grep -i -e "unable to handle" -e "internal error" -e oops -e "kernel panic" -e "call trace" -e linlon -e trilin -e mali -e smmu -e dptx -e "BUG:" | head -40

echo; echo "===== S5 display services/binaries ====="
echo "-- unit-files --"; systemctl list-unit-files --no-pager 2>&1 | grep -i -e plymouth -e gdm -e lightdm -e sddm -e weston -e cage -e display -e getty | head -30
echo "-- ps --"; ps aux 2>/dev/null | grep -i -e plymouth -e "[X]org" -e weston -e cage -e "[m]ali" | head
echo "-- /usr/bin binaries --"; ls /usr/bin/ 2>/dev/null | grep -i -e weston -e cage -e Xorg -e modetest -e fbset -e drm | head
echo "-- command -v --"; command -v modetest fbset weston cage Xorg 2>/dev/null

echo; echo "===== S6 card/driver map ====="
for c in /sys/class/drm/card[0-9]; do
  [ -e "$c" ] || continue
  echo "== $c =="
  echo "  driver: $(basename "$(readlink -f "$c/device/driver" 2>/dev/null)" 2>/dev/null)"
  echo "  firmware_node: $(basename "$(readlink -f "$c/device/firmware_node" 2>/dev/null)" 2>/dev/null)"
  echo "  uevent: $(tr '\n' ' ' < "$c/uevent" 2>/dev/null)"
done
echo "-- connectors --"
for conn in /sys/class/drm/card*-*/status; do echo "  $conn = $(cat "$conn" 2>/dev/null)"; done
echo "-- enabled --"
for conn in /sys/class/drm/card*-*/enabled; do echo "  $conn = $(cat "$conn" 2>/dev/null)"; done
echo "-- graphics/fb --"; ls -la /sys/class/graphics/ 2>/dev/null
for fb in /sys/class/graphics/fb[0-9]; do
  [ -e "$fb" ] || continue
  echo "== $fb =="; tr '\n' ' ' < "$fb/uevent" 2>/dev/null; echo
  echo "  device: $(readlink -f "$fb/device" 2>/dev/null)"
  echo "  driver: $(basename "$(readlink -f "$fb/device/driver" 2>/dev/null)" 2>/dev/null)"
done
echo "-- /proc/fb --"; cat /proc/fb 2>/dev/null

echo; echo "===== S7 cma/mem ====="
grep -i cma /proc/meminfo 2>/dev/null
echo "-- dmesg cma/alloc --"; dmesg 2>/dev/null | grep -i -e cma -e "allocation failed" -e enomem -e "out of memory" | tail -20

echo; echo "===== S8 module params + lsmod ====="
for m in trilin_dpsub linlon_dp mali drm drm_kms_helper; do
  echo "== /sys/module/$m =="
  if [ -d "/sys/module/$m" ]; then
    for p in /sys/module/$m/parameters/*; do [ -e "$p" ] && echo "  $(basename "$p")=$(cat "$p" 2>/dev/null)"; done
  else echo "  (absent)"; fi
done
echo "-- lsmod relevant --"; lsmod 2>/dev/null | grep -i -e trilin -e linlon -e mali -e drm -e cix -e fb -e dpsub
echo "-- lsmod count --"; lsmod 2>/dev/null | wc -l

echo; echo "===== S9 hung/modetest ====="
ps aux 2>/dev/null | grep -i -e modetest -e "[mali]" -e plymouth -e fbset
echo "-- dmesg blocked/hung --"; dmesg 2>/dev/null | grep -i -e blocked -e hung -e "task" | tail -10

echo; echo "===== SB dmesg video state ====="
dmesg 2>/dev/null | grep -i -e dptx -e trilin -e linlon -e "dp-" -e edid -e "type-c" -e typec -e usbdp -e cix -e mali -e drm -e fb0 -e console | head -70

echo; echo "===== SC module files on disk ====="
find "/lib/modules/$(uname -r)" \( -iname "*linlon*" -o -iname "*trilin*" -o -iname "*dptx*" -o -iname "*mali*" -o -iname "*cix*" -o -iname "*usbdp*" \) 2>/dev/null | head -50
echo "-- dp-ish modules --"
find "/lib/modules/$(uname -r)" -iname "*dp*" 2>/dev/null | grep -i -e dptx -e linlon -e trilin -e usbdp -e dp/ | head -40

echo; echo "===== SD bootloader/kernel selection ====="
ls -la /boot/ 2>/dev/null
echo "-- grub.cfg entries --"; grep -i -e menuentry -e "linux " -e initrd /boot/grub/grub.cfg 2>/dev/null | head -40
echo "-- /etc/default/grub --"; cat /etc/default/grub 2>/dev/null
echo "-- extlinux/ubold? --"; ls -la /boot/extlinux /boot/loader 2>/dev/null
echo "===== END ====="