#!/bin/bash
echo "===== date/uptime ====="
date; uptime
echo
echo "===== TYPEC class tree ====="
for d in /sys/class/typec/*; do
  echo "--- $d"
  for f in "$d"/*; do
    base=$(basename "$f")
    case "$base" in power|subsystem|device) continue;; esac
    if [ -d "$f" ]; then echo "  $base/ -> $(readlink -f "$f" | sed 's|.*/devices/||')";
    else printf "  %s = %s\n" "$base" "$(tr -d '\000\n' < "$f" 2>/dev/null)"; fi
  done
done
echo
echo "===== TYPEC partner ====="
for d in /sys/class/typec/*partner; do
  [ -e "$d" ] || continue
  echo "--- $d"
  for f in "$d"/*; do
    base=$(basename "$f")
    case "$base" in power|subsystem|device) continue;; esac
    if [ -d "$f" ]; then echo "  $base/ -> $(readlink -f "$f" | sed 's|.*/devices/||')";
    else printf "  %s = %s\n" "$base" "$(tr -d '\000\n' < "$f" 2>/dev/null)"; fi
  done
done
echo
echo "===== TYPEC_MUX class ====="
for d in /sys/class/typec_mux/*; do
  [ -e "$d" ] || continue
  echo "--- $d"
  for f in "$d"/*; do
    base=$(basename "$f"); case "$base" in power|subsystem|device) continue;; esac
    if [ -d "$f" ]; then echo "  $base/ -> $(readlink -f "$f" | sed 's|.*/devices/||')";
    else printf "  %s = %s\n" "$base" "$(tr -d '\000\n' < "$f" 2>/dev/null)"; fi
  done
done
echo
echo "===== USB_ROLE class ====="
for d in /sys/class/usb_role/*; do
  [ -e "$d" ] || continue
  echo "--- $(basename $d): role=$(tr -d '\000\n' < "$d/role" 2>/dev/null) dev=$(readlink -f "$d/device" 2>/dev/null | sed 's|.*/devices/||')"
done
echo
echo "===== USB root hub buses ====="
for u in /sys/bus/usb/devices/usb*; do
  printf "%s bus=%s prod=%s  ctrl=%s\n" "$(basename $u)" "$(cat $u/busnum 2>/dev/null)" "$(tr -d '\000' < $u/product 2>/dev/null)" "$(readlink -f $u/device 2>/dev/null | sed 's|.*/devices/platform/||' | cut -c1-90)"
done
echo
echo "===== lsusb -t ====="
lsusb -t 2>&1
echo
echo "===== all usb devices (name + speed + status) ====="
for d in /sys/bus/usb/devices/*; do
  bn=$(basename "$d")
  [ -n "$(cat $d/busnum 2>/dev/null)" ] || continue
  printf "%-16s bus=%s dev=%s spd=%s st=%s man=%s prod=%s\n" "$bn" "$(cat $d/busnum 2>/dev/null)" "$(cat $d/devnum 2>/dev/null)" "$(cat $d/speed 2>/dev/null)" "$(cat $d/usb_device/state 2>/dev/null)" "$(tr -d '\000' < $d/manufacturer 2>/dev/null)" "$(tr -d '\000' < $d/product 2>/dev/null)"
done
echo
echo "===== usb ports (all, with connect_type / role) ====="
for p in /sys/bus/usb/devices/*-port*; do
  [ -e "$p" ] || continue
  echo "-- $(basename $p): connect_type=$(tr -d '\n' < $p/connect_type 2>/dev/null) status=$(tr -d '\n' < $p/status 2>/dev/null) vbus=$(tr -d '\n' < $p/vbus 2>/dev/null) overcurrent=$(tr -d '\n' < $p/over_current 2>/dev/null)"
done
echo
echo "===== DRM connectors (status/enabled/modes) ====="
for c in /sys/class/drm/card*-*/; do
  n=$(basename "$c"); s=$(cat "$c/status" 2>/dev/null)
  [ -n "$s" ] || continue
  printf "%-28s status=%-9s enabled=%-14s dpms=%-8s modes=%s\n" "$n" "$s" "$(tr '\n' ',' < $c/enabled 2>/dev/null)" "$(tr '\n' ',' < $c/dpms 2>/dev/null)" "$(cat $c/modes 2>/dev/null | head -2 | tr '\n' '|')"
done
echo
echo "===== DRM cards + drivers ====="
ls -l /dev/dri/ 2>&1
for c in /sys/class/drm/card[0-9]; do
  [ -e "$c" ] || continue
  echo "$(basename $c) driver=$(basename $(readlink -f $c/device/driver 2>/dev/null) 2>/dev/null) dev=$(readlink -f $c/device 2>/dev/null | sed 's|.*/devices/platform/||' | cut -c1-90)"
done
echo
echo "===== /dev/fb* ====="
ls /dev/fb* 2>&1; ls /sys/class/graphics/ 2>&1
echo
echo "===== platform devices of interest ====="
for pfx in CIXH2033 CIXH2031 CIXH2030 CIXH200D CIXHNF CIXH; do
  for d in /sys/bus/platform/devices/${pfx}*; do
    [ -e "$d" ] || continue
    drv=$(basename $(readlink -f "$d/driver" 2>/dev/null) 2>/dev/null)
    printf "%-28s driver=%s\n" "$(basename $d)" "${drv:-<none>}"
  done
done | sort -u
echo
echo "===== i2c drivers (PD) ====="
for d in /sys/bus/i2c/drivers/*; do
  case "$(basename $d)" in *rts*|*RTS*|*CIXH200D*) echo "-- $(basename $d)"; for dev in "$d"/*; do [ -e "$dev/driver" ] && echo "     $(basename $dev) uevent=$(grep -h ^MODALIAS= $dev/uevent 2>/dev/null)"; done;; esac
done
echo
echo "===== fwnode/typec connector devices ====="
ls -l /sys/bus/platform/devices/usb_conn* /sys/devices/platform/*/usb* 2>/dev/null | head -20
find /sys/devices -maxdepth 6 -name 'connector*' -o -maxdepth 6 -name 'usb*-port' 2>/dev/null | head -20
