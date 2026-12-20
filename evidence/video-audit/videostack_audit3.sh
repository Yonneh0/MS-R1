#!/bin/sh
# READ-ONLY probe 3: crash signature (pstore), current DP/fb state, params, repair diffs.
echo "===== P3A pstore/ramoops crash record ====="
ls -la /var/lib/systemd/pstore/ 2>/dev/null
for f in /var/lib/systemd/pstore/* /sys/fs/pstore/*; do
  [ -f "$f" ] || continue
  echo "## $f (size $(wc -c < "$f" 2>/dev/null))"; head -c 4000 "$f" 2>/dev/null; echo; echo "## [tail]"; tail -c 2500 "$f" 2>/dev/null; echo
done
echo "-- (end P3A) --"

echo; echo "===== P3B dmesg video/dp/mali/dptx/fbcon/edid state (current boot) ====="
dmesg 2>/dev/null | grep -i -e trilin -e dptx -e linlon -e mali -e "CIXH5000" -e "CIXH502F" -e edid -e "dp-" -e connector -e fbcon -e "frame buffer" -e fb0 -e fb1 -e vga -e efi -vga -e "link training" -e aux -e drm | head -80
echo "-- (end P3B) --"

echo; echo "===== P3C fb / console / fbcon ownership ====="
echo "-- /proc/fb --"; cat /proc/fb 2>/dev/null
echo "-- /sys/class/graphics --"; ls -la /sys/class/graphics/ 2>/dev/null
for fb in /sys/class/graphics/fb[0-9]; do
  [ -e "$fb" ] || continue
  echo "== $fb =="
  echo "  dev: $(readlink -f "$fb/device" 2>/dev/null)"
  echo "  bits_per_pixel=$(cat "$fb/bits_per_pixel" 2>/dev/null) virtual_size=$(cat "$fb/virtual_size" 2>/dev/null) stride=$(cat "$fb/stride" 2>/dev/null)"
done
echo "-- fbcon --"; ls -la /sys/class/graphics/fbcon/ 2>/dev/null; for f in /sys/class/graphics/fbcon/*; do [ -f "$f" ] && echo "  $(basename "$f")=$(cat "$f" 2>/dev/null)"; done 2>/dev/null
echo "-- console active --"; cat /proc/consoles 2>/dev/null; echo "tty:", cat /sys/class/tty/console/* 2>/dev/null | head
echo "-- (end P3C) --"

echo; echo "===== P3D module params + modinfo ====="
for m in trilin_dpsub linlon_dp mali drm drm_kms_helper; do
  echo "== /sys/module/$m/parameters =="
  if [ -d "/sys/module/$m/parameters" ]; then for p in /sys/module/$m/parameters/*; do [ -e "$p" ] && echo "  $(basename "$p")=$(cat "$p" 2>/dev/null)"; done; else echo "  (no params dir)"; fi
done
echo "-- modinfo parm/filename --"
for k in linlon-dp trilin-dpsub mali-dp mali_kbase; do echo "## $k"; modinfo "$k" 2>/dev/null | grep -i -e "^filename" -e "^version" -e "^parm" -e "^description" -e "^vermagic" | head -12; done
echo "-- is mali-dp loaded? --"; lsmod 2>/dev/null | grep -i -e mali -e trilin -e linlon -e drm
echo "-- (end P3D) --"

echo; echo "===== P3E restart-display + cix display tooling ====="
echo "-- /usr/bin/restart-display --"; cat /usr/bin/restart-display 2>/dev/null | head -60
echo "-- cix display binaries --"; ls -la /usr/bin/*display* /usr/share/cix/bin/*display* /usr/local/bin/*display* 2>/dev/null | head
echo "-- (end P3E) --"

echo; echo "===== P3F Dec18 repair diffs (power/fan/r1-power) ====="
echo "-- diff /etc/msr1/power.conf vs .bak --"; diff /etc/msr1/power.conf.bak-20261218-192933 /etc/msr1/power.conf 2>/dev/null | head -40; echo "(exit $?)"
echo "-- diff cix-fan-policy.sh vs .bak --"; diff /usr/local/sbin/cix-fan-policy.sh.bak-20261218-192933 /usr/local/sbin/cix-fan-policy.sh 2>/dev/null | head -30; echo "(exit $?)"
echo "-- diff r1-power.sh vs .bak --"; diff /usr/local/sbin/r1-power.sh.bak-20261218-192933 /usr/local/sbin/r1-power.sh 2>/dev/null | head -30; echo "(exit $?)"
echo "-- diff fstab vs .bak --"; diff /etc/fstab.bak-20261218-141854 /etc/fstab 2>/dev/null | head -30; echo "(exit $?)"
echo "-- (end P3F) --"

echo; echo "===== P3G reboot/crash history ====="
echo "-- last -x (reboot/shutdown/runlevel) --"; last -x 2>/dev/null | grep -i -e reboot -e shutdown -e crash -e boot | head -30
echo "-- last reboot --"; last reboot 2>/dev/null | head -15
echo "-- who -b --"; who -b 2>/dev/null
echo "-- (end P3G) --"
echo "===== P3 END ====="