#!/usr/bin/env bash
# msr1-mali-enable.sh — arm-once Mali iGPU enablement for the MS-R1.
#
# WHY THIS EXISTS
#   The tzgt shim + vendor mali_kbase load clean (docs/platform/mali-kbase.md §8,
#   measured twice 2026-12-20), but that was only ever a hand-run window: nothing
#   made the result durable, and durability is dangerous here. The stock, unguarded
#   load panic-loops the board ~4 s into every boot, and over SSH a boot loop is
#   indistinguishable from a dead board (mali-kbase.md §2.2). So "load it at boot"
#   is exactly the posture that can brick a remote box.
#
# THE ARM-ONCE CONTRACT (this is the whole safety design)
#   The enable flag is consumed *before* anything is loaded. A panic during load
#   therefore leaves the box disarmed: the next boot does nothing and comes back
#   on its own. No panic can produce a boot loop.
#     arm:    msr1-mali-enable.sh arm            (then reboot)
#     status: msr1-mali-enable.sh status
#   Persistent enablement is a second, separate decision: create
#   /var/lib/msr1/mali-always and the companion rearm timer re-arms after the box
#   has proven itself up and healthy for REARM_UPTIME seconds. A panic before
#   that point leaves the next boot disarmed.
#
# LOAD ORDER (do not change): shim first, kbase second. Files stay OUT of
# /lib/modules — `insmod` by path bypasses the modprobe blacklist and the vendor
# check_gpu_driver.sh `find` trick alike, which is the documented safe pattern
# (mali-kbase.md §4.1).
#
# NEVER UNLOAD ANYTHING, not even on a failure path (mali-kbase.md §8c): `rmmod
# mali_kbase` reached a `_opp_table_kref_release` WARNING then a re-probe panic,
# and `rmmod tzgt_shim` removes the zone kbase may be mid-power-model-init on.
# A failed load leaves the modules as they are and the verdict says so.
# If `insmod mali_kbase` blocks (blocked behind the shim's own stuck act_lock holder, seen
# 2026-12-21), this service stays `activating` forever and the task is
# unkillable — reboot is the only recovery; the rest of the box keeps working.
# evidence/mali/kbase-probe-deadlock-20261221.txt
set -u

SHIM=/root/msr1/mali-tzgt-shim/tzgt_shim.ko
KBASE=/root/mali-mod/mali_kbase.ko
STATEDIR=/var/lib/msr1
ARM=$STATEDIR/mali-arm
ALWAYS=$STATEDIR/mali-always
RESULT=$STATEDIR/mali-state
REARM_UPTIME=${REARM_UPTIME:-180}

# Log to kmsg (survives into pstore console-ramoops) and to the journal.
say() { echo "msr1-mali-enable: $*" > /dev/kmsg 2>/dev/null; echo "$*" >&2; }

verdict() { # verdict <ok|fail> <reason>
  printf 'ts=%s state=%s reason=%s kernel=%s uptime=%s\n' \
    "$(date -u +%FT%TZ)" "$1" "$2" "$(uname -r)" "$(cut -d' ' -f1 /proc/uptime)" > "$RESULT"
  say "verdict: $1 ($2)"
}

resolve_gpu_zone() { # prints the zone whose device/path is the GPU zone, else nothing
  local z
  for z in /sys/class/thermal/thermal_zone*; do
    [ "$(cat "$z/device/path" 2>/dev/null)" = '\_SB_.TZGT' ] && { basename "$z"; return 0; }
  done
  return 1
}

load_mod() { # load_mod <path> <name> — already-loaded is success, not failure
  local path=$1 name=$2 rc
  if lsmod | grep -q "^$name "; then
    say "$name already loaded (another starter got here first) - continuing"
    return 0
  fi
  insmod "$path"; rc=$?
  if [ "$rc" -ne 0 ]; then
    # insmod reports a generic 1 for EEXIST; a concurrent loader is not a failure.
    if lsmod | grep -q "^$name "; then
      say "$name insmod rc=$rc but the module is present - treating as loaded"
      return 0
    fi
    say "$name insmod rc=$rc"
    return "$rc"
  fi
}

do_arm() {
  mkdir -p "$STATEDIR"
  date -u +%FT%TZ > "$ARM"
  say "armed for next boot (flag consumed before load; a panic cannot loop)"
  say "arm-once is one shot: after the boot it either works or the box is clean"
}

do_status() {
  echo "--- state"; cat "$RESULT" 2>/dev/null || echo "(no enable run recorded)"
  echo "--- armed: $([ -e "$ARM" ] && echo YES || echo no)   always: $([ -e "$ALWAYS" ] && echo YES || echo no)"
  echo "--- modules"; lsmod | grep -E 'mali_kbase|tzgt_shim' || echo "(neither module loaded)"
  echo "--- device"; ls -l /dev/mali0 2>&1
  echo "--- shim zone"; grep -l tzgt /sys/class/thermal/thermal_zone*/type 2>/dev/null || echo "(no tzgt-typed zone -> shim not loaded)"
  local gz; gz=$(resolve_gpu_zone) && echo "--- GPU zone: $gz = $(cat /sys/class/thermal/$gz/temp 2>/dev/null) m°C (trip $(cat /sys/class/thermal/$gz/trip_point_1_temp 2>/dev/null))"
  echo "--- power model"; cat /sys/module/mali_kbase/parameters/enable_sky1_power_model 2>/dev/null || echo "(module absent)"
}

do_enable() {
  [ -e "$ARM" ] || { say "disarmed — nothing to do"; return 0; }
  local armed_at; armed_at=$(cat "$ARM" 2>/dev/null)
  rm -f "$ARM"                       # CONSUME FIRST: the panic-safety guarantee
  say "armed at ${armed_at:-?}; flag consumed, proceeding"

  for f in "$SHIM" "$KBASE"; do
    [ -e "$f" ] || { verdict fail "missing $f"; return 1; }
  done
  md5=$(md5sum "$KBASE" | cut -d' ' -f1)
  [ "$md5" = 55d5669e3bfc29dc0d378c42ed8bd7e4 ] || say "NOTE: kbase md5 $md5 != factory anchor 55d5669e3bfc29dc0d378c42ed8bd7e4"

  # shim: registers the 'tzgt'-typed zone kbase's by-name lookup needs.
  load_mod "$SHIM" tzgt_shim || { verdict fail "shim insmod failed"; return 1; }
  local sz; sz=$(grep -l tzgt /sys/class/thermal/thermal_zone*/type 2>/dev/null | head -1)
  # Do NOT rmmod here: the module may have created the zone while our glob lost the
  # race, and removing it can strand kbase mid-init.
  if [ -z "$sz" ]; then verdict fail "shim loaded but no tzgt-typed zone"; return 1; fi
  say "shim up: $(basename "$(dirname "$sz")") reads $(cat "$(dirname "$sz")/temp" 2>/dev/null) m°C"

  # kbase: DEFAULT parameters. enable_sky1_power_model ships 0x01; a clean probe
  # with the vendor power model on is the whole point of the shim.
  load_mod "$KBASE" mali_kbase || { verdict fail "kbase insmod failed"; return 1; }
  sleep 2
  if ! dmesg | grep -q 'Probed as mali0'; then verdict fail "no 'Probed as mali0'"; return 1; fi
  for bad in "Error -19 getting thermal zone" "returned error -517" "IPA initialization failed"; do
    if dmesg | grep -qi "$bad"; then verdict fail "regression line present: $bad"; return 1; fi
  done
  [ -e /dev/mali0 ] || { verdict fail "no /dev/mali0"; return 1; }
  verdict ok "shim+default-params; $(cat /sys/module/mali_kbase/parameters/enable_sky1_power_model 2>/dev/null)"
  say "iGPU up: /dev/mali0, power model $(cat /sys/module/mali_kbase/parameters/enable_sky1_power_model 2>/dev/null)"
  return 0
}

do_rearm_check() { # called by the rearm timer, well after boot
  [ -e "$ALWAYS" ] || exit 0
  local up; up=$(cut -d' ' -f1 /proc/uptime | cut -d. -f1)
  [ "$up" -ge "$REARM_UPTIME" ] || exit 0
  [ -e /dev/mali0 ] || { say "always-mode: /dev/mali0 absent, NOT re-arming"; exit 1; }
  [ -e "$ARM" ] && exit 0
  date -u +%FT%TZ > "$ARM"
  say "always-mode: healthy at ${up}s, re-armed for next boot"
}

case "${1:-status}" in
  arm)          do_arm ;;
  disarm)       rm -f "$ARM"; say "disarmed" ;;
  always)       mkdir -p "$STATEDIR"; touch "$ALWAYS"; say "always-mode on (rearm timer will re-arm after ${REARM_UPTIME}s healthy)" ;;
  never)        rm -f "$ALWAYS" "$ARM"; say "always-mode off, disarmed" ;;
  status)       do_status ;;
  enable)       do_enable ;;
  rearm-check)  do_rearm_check ;;
  *) echo "usage: $0 {arm|disarm|always|never|status|enable|rearm-check}"; exit 2 ;;
esac
