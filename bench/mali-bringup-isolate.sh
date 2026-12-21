#!/bin/sh
# Controlled Mali bring-up, one variable per boot. Run detached on the board so no SSH call blocks:
#   nohup sh /root/msr1/bringup-isolate.sh > /root/msr1/bringup.log 2>&1 &
# then read:   tail -40 /root/msr1/bringup.log
# Rationale: a probe that hangs leaves an unkillable D-state insmod, so every step must log BEFORE it
# acts, and nothing here may block on the probe finishing. See
# evidence/mali/kbase-probe-deadlock-20261221.txt
# NEVER rmmod mali_kbase / tzgt_shim / linlon_dp (docs/platform/mali-kbase.md §8c).
set -u
VAR="${1:?usage: bringup-isolate.sh step1|step2|step3}"
SHIM=/root/msr1/mali-tzgt-shim/tzgt_shim.ko
KBASE=/root/mali-mod/mali_kbase.ko
log() { echo "[$(date -u +%T)] $*"; }

zone_report() {
  local t d
  t=$(grep -l tzgt /sys/class/thermal/thermal_zone*/type 2>/dev/null | head -1)
  [ -n "$t" ] || { log "zone=NONE"; return; }
  d=$(dirname "$t")
  log "zone=$d temp=$(cat $d/temp 2>/dev/null) crit=$(cat $d/trip_point_0_temp 2>/dev/null) pass=$(cat $d/trip_point_1_temp 2>/dev/null) mode=$(cat $d/mode 2>/dev/null)"
  log "cooling=$(grep -l tzgt /sys/class/thermal/cooling_device*/type 2>/dev/null | tr '\n' ' ')"
}

hangwatch() { # hangwatch <outfile> - fire 45 s later: a wedged insmod blocks this script
  local out=$1
  ( sleep 45
    { echo "=== hangwatch $(date -u) insmod still present: $(pgrep -a -x insmod || echo none)"
      echo "--- every D-state task"
      for d in /proc/[0-9]*/task/[0-9]*; do
        st=$(awk '/^State:/{print $2}' $d/status 2>/dev/null)
        [ "$st" = "D" ] || continue
        echo "-- $d comm=$(cat $d/comm 2>/dev/null)"
        cat $d/stack 2>/dev/null | sed 's/^/   /'
      done
      echo "--- kallsyms bound for the frame in question"
      grep -w '__thermal_cooling_device_register.part.0\|__thermal_cooling_device_register' /proc/kallsyms 2>/dev/null
      echo "--- debug symbols present?"
      ls -l /usr/lib/debug/lib/modules/$(uname -r)/ 2>&1 | head -5
      echo "--- sysrq blocked-task dump"
      echo w > /proc/sysrq-trigger 2>/dev/null
      sleep 2
      dmesg | tail -80
    } > "$out" 2>&1
  ) &
  echo "hangwatch armed (writes $out in 45 s)"
}

# boot: one experiment boot. $2 = extra insmod args for the shim, e.g.
#   sh bringup-isolate.sh boot ''                       # v2.5 default (defer on)
#   sh bringup-isolate.sh boot 'defer_actuation=N'      # reproduce the inline shape
#   sh bringup-isolate.sh boot 'no_cdev=1'              # zone only, no cooling device
if [ "$VAR" = boot ]; then
  # one shift only: VAR already holds "boot", a second shift ate the shim args and silently ran
  # the module defaults (measured 21:42:09: `boot "defer_actuation=N"` logged `shim args: []`).
  shift || true
  log "shim args: [$*]"
  insmod "$SHIM" $* || { log "shim insmod failed rc=$?"; exit 1; }
  log "shim srcversion=$(cat /sys/module/tzgt_shim/srcversion) defer=$(cat /sys/module/tzgt_shim/parameters/defer_actuation 2>/dev/null) no_cdev=$(cat /sys/module/tzgt_shim/parameters/no_cdev 2>/dev/null)"
  zone_report
  log "monitor=$(systemctl is-active msr1-gpu-thermal-monitor.service) (want inactive)"
  log "before kbase: /dev/mali0=$(ls /dev/mali0 2>/dev/null || echo absent) - if this is the last line for >30s the probe is hung"
  hangwatch /root/msr1/hangdump.txt
  insmod "$KBASE"; log "insmod kbase exit=$?"
  log "after: /dev/mali0=$(ls /dev/mali0 2>/dev/null || echo absent) mali_kbase_in_lsmod=$(lsmod | grep -c '^mali_kbase')"
  dmesg | grep -a 'mali\|tzgt_shim' | tail -6 | log
  for p in $(pgrep -x insmod) $(pgrep -f 'kworker'); do
    s=$(cat /proc/$p/stack 2>/dev/null | grep -c 'cooling_device_register')
    [ "$s" != "0" ] && log "HUNG: pid $p $(cat /proc/$p/comm) state=$(awk '/^State/{print $2}' /proc/$p/status)"
  done
  exit 0
fi

# step0 (idempotent, do first, then reboot once): stop the units from racing us.
if [ "$VAR" = step0 ]; then
  systemctl disable msr1-mali-enable.service msr1-gpu-thermal-monitor.service 2>&1 | log
  # mask cannot be used here: those units are real files, not symlinks (mask fails "already exists")
  log "disabled both msr1-* units; reboot before step1"
  exit 0
fi

# step1: shim only, verify the tzgt zone exists.
if [ "$VAR" = step1 ]; then
  lsmod | grep -q '^tzgt_shim' || { log "insmod shim md5=$(md5sum $SHIM | cut -c1-8)"; insmod "$SHIM"; }
  log "shim srcversion=$(cat /sys/module/tzgt_shim/srcversion 2>/dev/null || echo MISSING)"
  zone_report
  log "monitor state=$(systemctl is-active msr1-gpu-thermal-monitor.service)"
  exit 0
fi

# step2: kbase with the monitor NOT polling the zone. This is the isolation boot: if it still
# hangs at of_devfreq_cooling_register_power, the monitor is exonerated and the module/build is
# the variable.
if [ "$VAR" = step2 ]; then
  log "monitor=$(systemctl is-active msr1-gpu-thermal-monitor.service) (must be inactive; if active, stop it and note it)"
  log "before kbase: /dev/mali0=$(ls /dev/mali0 2>/dev/null || echo absent)"
  log "insmod kbase - if this line is the last one for >30s, the probe is hung"
  insmod "$KBASE"
  log "insmod returned exit=$?"
  log "after: /dev/mali0=$(ls /dev/mali0 2>/dev/null || echo absent) lsmod=$(lsmod | grep -c mali_kbase)"
  log "probe tail:"; dmesg | grep -a 'mali' | tail -4 | log
  for p in $(pgrep -f 'kworker'); do s=$(cat /proc/$p/stack 2>/dev/null | grep -c 'cooling_device_register'); [ "$s" != "0" ] && log "HUNG: pid $p $(cat /proc/$p/comm) state=$(awk '/^State/{print $2}' /proc/$p/status) in cooling_device_register"; done
  exit 0
fi

# step3: only after step2 succeeds - start the monitor, then re-check. This is the variable flip.
if [ "$VAR" = step3 ]; then
  log "starting monitor"; systemctl start msr1-gpu-thermal-monitor.service
  log "monitor=$(systemctl is-active msr1-gpu-thermal-monitor.service) /dev/mali0=$(ls /dev/mali0 2>/dev/null || echo absent)"
  exit 0
fi
echo "unknown step"; exit 2
