#!/bin/sh
# mali-audit.sh — READ-ONLY verification that mali_kbase cannot load on this box.
#
# Answer two questions in one run: (1) is the module actually neutralized, layer by
# layer; (2) is the Q3 crash precondition (tzgt-binding firmware) still present.
# Nothing here writes anything. Exit 0 = neutralized, 1 = not neutralized, 2 = caution.
#
#   run:  sh /root/msr1/mali-audit.sh      (or: scp bench/mali-audit.sh r1:/tmp/ && sh /tmp/mali-audit.sh)
# Full analysis: docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md

# self-heal CRLF if copied from Windows
if grep -q $'\r' "$0" 2>/dev/null; then
  tr -d '\r' < "$0" > /tmp/ma.sh && exec sh /tmp/ma.sh "$@"
fi

[ "$(id -u)" = 0 ] || echo "NOTE: not root — some layers may read as absent" >&2

K=$(uname -r)
MOD=mali_kbase
CONF=/etc/modprobe.d/blacklist-mali-v100.conf
KO_PATH="/lib/modules/$K/extra/$MOD.ko"
RC=0
warn() { echo "  [ ] $*"; RC=2; }
bad()  { echo "  [XX] $*"; RC=1; }
ok()   { echo "  [OK] $*"; }

echo "=== mali_kbase audit @ $(hostname)  $(date -u +%FT%TZ) ==="
echo "kernel: $(uname -r)"
echo "firmware: $(dmidecode -s bios-version 2>/dev/null) $(dmidecode -s bios-release-date 2>/dev/null)  product=$(dmidecode -s system-product-name 2>/dev/null)"
echo "   (version string identifies nothing; judge Q3-generation by the RELEASE DATE — Q3 = 11/17/2026)"
echo

echo "--- L0 current load state ---"
if lsmod | grep -q "^${MOD}"; then
  bad "$MOD IS LOADED — the crash path is armed; the box may already be doomed this boot"
elif grep -q "^${MOD} " /proc/modules 2>/dev/null; then
  bad "$MOD present in /proc/modules"
else
  ok "not loaded (lsmod + /proc/modules clean)"
fi
dmesg 2>/dev/null | grep -qi 'mali' && warn "dmesg has mali lines this boot" || ok "zero mali lines in dmesg this boot"
if ls -d /sys/bus/platform/devices/*CIXH5000* >/dev/null 2>&1; then
  # NOTE: `readlink -f` happily canonicalizes a path that does not exist — test the
  # symlink's existence, or an unbound device reads as "bound" (a false alarm here).
  drv=""
  for d in /sys/bus/platform/devices/*CIXH5000*; do
    [ -e "$d/driver" ] && drv=$(readlink "$d/driver" 2>/dev/null)
  done
  [ -n "$drv" ] && bad "CIXH5000:00 bound to $drv" || ok "CIXH5000:00 enumerated, NO driver bound"
else
  ok "no CIXH5000 platform device (GPU node absent from firmware)"
fi

echo "--- L1/L2 modprobe config (persistent) ---"
if [ -f "$CONF" ]; then ok "conf file present: $CONF"; else warn "no $CONF (rules may live in another file — checked below)"; fi
modprobe --showconfig 2>/dev/null | grep -q "^blacklist ${MOD}\$" && ok "effective: blacklist $MOD" || bad "effective config has NO blacklist for $MOD"
if modprobe --showconfig 2>/dev/null | grep -q "^install ${MOD} "; then
  ok "effective: install $MOD <cmd>  (this is what stops an EXPLICIT 'modprobe $MOD'; blacklist alone does not)"
  modprobe -n -v "$MOD" 2>&1 | sed 's/^/         dry-run -> /'
else
  bad "no install override — an explicit 'modprobe $MOD' would load it if the file exists"
fi
grep -rn -i "$MOD\|mali" /etc/modprobe.d/ 2>/dev/null | sed 's/^/         /' | head -5

echo "--- L3 module file presence ---"
found=$(find /lib/modules -iname "${MOD}.ko*" 2>/dev/null)
if [ -n "$found" ]; then
  bad "module file EXISTS: $found"
  echo "         -> blacklist/install are the only thing between this and a boot crash"
else
  ok "no ${MOD}.ko anywhere under /lib/modules (strongest layer; also defeats the vendor insmod-by-find)"
fi
modinfo -n "$MOD" >/dev/null 2>&1 && warn "modinfo still resolves $MOD: $(modinfo -n $MOD 2>&1)" || ok "modinfo cannot resolve $MOD"

echo "--- L4 autoload target (udev modalias) ---"
n=$(grep -a 'CIXH5000' "/lib/modules/$K/modules.alias" 2>/dev/null | wc -l)
[ "${n:-0}" -gt 0 ] && bad "modules.alias still maps CIXH5000 -> autoload ($(grep -a 'CIXH5000' /lib/modules/$K/modules.alias | head -1))" \
                    || ok "modules.alias has no CIXH5000 entry (autoload cannot name a module to load)"
grep -a -i "^.*${MOD}" "/lib/modules/$K/modules.dep" 2>/dev/null | sed 's/^/  [!] dep line: /'
for m in extra/aipu.ko extra/memory_group_manager.ko extra/protected_memory_allocator.ko; do
  echo "         dep check $m: $(grep -a "^$m:" "/lib/modules/$K/modules.dep" 2>/dev/null | cut -d: -f2-)"
done

echo "--- L5 force-load paths ---"
hits=$(grep -rn -i 'mali' /etc/modules-load.d/ /usr/lib/modules-load.d/ /lib/modules-load.d/ /run/modules-load.d/ /etc/modules 2>/dev/null)
[ -n "$hits" ] && bad "force-load entry would BYPASS the blacklist: $hits" || ok "no modules-load.d / /etc/modules mali entries"

echo "--- L6 kernel cmdline (rootfs-revert-proof layer) ---"
if grep -q 'module_blacklist=' /proc/cmdline 2>/dev/null; then
  grep -o 'module_blacklist=[^ ]*' /proc/cmdline | sed 's/^/  [OK] running cmdline: /'
else
  warn "running cmdline has NO module_blacklist=$MOD (survives a rootfs re-image; see mali-recover.sh)"
fi
# Scope to CONFIG text only: /boot/efi/Image is the kernel binary and contains the
# literal string "module_blacklist" (a built-in kernel parameter), so an unscoped
# grep reports a false "[OK] on ESP: /boot/efi/IMAGE".
espgrub=$(grep -rl -i --include='*.CFG' --include='*.cfg' --include='*.conf' --include='*.txt' 'module_blacklist' /boot/efi 2>/dev/null | head -3)
[ -n "$espgrub" ] && echo "         [OK] on ESP: $espgrub" || echo "         [ ] not set on the ESP either"

echo "--- package provenance / restore paths ---"
# `dpkg -S` prints "local diversion ..." noise once a diversion exists, so resolve the
# owner straight from the package file lists instead.
pkg=$(grep -l "^${KO_PATH}\$" /var/lib/dpkg/info/*.list 2>/dev/null | head -1 | sed 's|.*/||; s|\.list$||')
if [ -n "$pkg" ]; then
  echo "         owning package: $pkg  (a reinstall/upgrade can put the .ko back)"
  apt-mark showhold 2>/dev/null | grep -qx "$pkg" && ok "$pkg is held" || bad "$pkg is NOT held (apt-mark hold $pkg)"
  grep -q "$KO_PATH" /var/lib/dpkg/diversions 2>/dev/null && ok "dpkg-divert in force (restored copies land at the diverted name)" \
    || bad "no dpkg-divert for $KO_PATH — a reinstall restores it to the canonical path"
else
  echo "         (no dpkg owner for the canonical path)"
fi
echo "         dpkg -V: $(dpkg -V "$pkg" 2>/dev/null | grep -i "$MOD" | head -1)  <- expected while the file is gone; do NOT 'repair' it"
if ls /var/cache/apt/archives/ 2>/dev/null | grep -qi "${pkg:-nomalice}"; then
  warn "a cached .deb of $pkg exists on this box"
else
  echo "         no cached $pkg .deb on disk"
fi

echo "--- vendor insmod-by-find loader (blacklist does NOT cover insmod) ---"
v=/usr/share/cix/bin/gpu/check_gpu_driver.sh
if [ -f "$v" ]; then
  grep -q "insmod" "$v" && grep -q "${MOD}.ko" "$v" && warn "$v insmods \$find(${MOD}.ko) — protected only while the file is absent" || ok "$v present, no insmod of $MOD"
  sched=$(grep -rl 'check_gpu_driver' /etc/systemd /usr/lib/systemd /etc/cron* 2>/dev/null | head -2)
  [ -n "$sched" ] && bad "it is SCHEDULED by: $sched" || ok "not scheduled by any unit/timer/cron (manual path only)"
else
  ok "vendor GPU check script not present"
fi

echo "--- crash precondition (Q3 tzgt binding) ---"
z=$(for t in /sys/class/thermal/thermal_zone*/type; do [ -e "$t" ] && cat "$t"; done 2>/dev/null | tr '\n' ' ')
echo "         thermal zones registered: ${z:-none}"
echo "         (the ACPI driver prints 'Thermal Zone [TZGT]' at boot yet registers every"
echo "          AML zone with type acpitz — so a get_zone_by_name(\"tzgt\") still gets -ENODEV)"
journalctl -b 0 -k --no-pager 2>/dev/null | grep -i 'Thermal Zone \[' | head -6 | sed 's/^/              /'
if echo "$z" | grep -qw tzgt; then
  ok "a tzgt-named zone EXISTS (the −517 trigger would be satisfied)"
else
  echo "         [i] no zone named 'tzgt' — if the module loads, the by-name lookup gets -ENODEV"
  echo "             -> exactly the −517 -> IPA-fail -> NULL-deref path. Do not test this."
fi
for t in /sys/firmware/acpi/tables/DSDT; do
  [ -f "$t" ] && strings "$t" 2>/dev/null | grep -qi 'TZGT' && warn "DSDT declares TZGT (Q3-generation) — precondition present" || echo "         [i] no TZGT in DSDT (pre-Q3 firmware; kbase takes the benign default-temp branch)"
done

echo "--- witnesses ---"
ps_=$(ls /sys/fs/pstore/ 2>/dev/null | wc -l)
echo "         pstore records: $ps_"
[ "${ps_:-0}" -gt 0 ] && (ls -la /sys/fs/pstore/ | tail -n +2 | head -5 | sed 's/^/              /'; warn "pstore has records — check for a recent kbase Oops")
# Strict kbase-side canaries ONLY. A bare 'tzgt' match is NOT a canary: the ACPI thermal
# driver banners 'Thermal Zone [TZGT] (25 C)' on every healthy Q3 boot (measured), and the
# original `grep | head -1 >/dev/null && bad` tested head's exit status, so it always fired.
can=$(journalctl -b 0 -k --no-pager 2>/dev/null | grep -i -E "getting thermal zone '${MOD}|recalculation of power model|IPA initialization failed|kbase_get_real_power|Continuing without devfreq")
if [ -n "$can" ]; then
  bad "crash canaries present in this boot's kernel log:"
  echo "$can" | head -5 | sed 's/^/         /'
else
  ok "no kbase crash canaries in this boot"
fi

echo
echo "=== VERDICT: $([ "$RC" = 0 ] && echo 'NEUTRALIZED' || { [ "$RC" = 1 ] && echo 'NOT NEUTRALIZED — do not reboot blindly' || echo 'NEUTRALIZED WITH GAPS (see [ ] items)'; }) ==="
echo "remediation, in order: (1) confirm conf in /etc/modprobe.d has BOTH the blacklist and the install"
echo "rule; (2) keep the .ko out of the tree; (3) apt-mark hold + dpkg-divert the path; (4) add"
echo "module_blacklist=$MOD to the ESP boot entry (mali-recover.sh does this, ESP survives a rootfs revert)."
exit $RC
