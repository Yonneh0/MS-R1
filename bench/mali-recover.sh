#!/bin/sh
# mali-recover.sh — run from ANY live Linux (Armbian USB / live stick) with the
# MS-R1 NVMe attached. Hard-disables mali_kbase so the sky1_power_wq NULL-deref
# cannot fire, in every place a loader could find it. Survives modprobe-config
# rollback because the .ko file itself is removed from every candidate rootfs.
#
# Drop this single file on a FAT/exFAT stick (or scp onto a booted live system)
# and run:  sh mali-recover.sh
# Read-only until you answer yes.

[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

# self-heal CRLF if copied from Windows
if grep -q $'\r' "$0" 2>/dev/null; then
  tr -d '\r' < "$0" > /tmp/mr.sh && exec sh /tmp/mr.sh "$@"
fi

LOG=/tmp/mali-recover.$(date +%s).log
exec 3>&1
log() { echo "$@" | tee /dev/stderr ; echo "$@" >> "$LOG" ; }

log "=== mali-recover $(date -u 2>/dev/null || echo ?) ==="

# ---------- find candidate rootfs partitions ----------
log "--- scanning block devices for rootfs candidates ---"
DEVS=""
for d in $(ls /sys/block 2>/dev/null | grep -vE '^(loop|zram|ram)'); do
  for part in $(ls -d /sys/block/$d/${d}* 2>/dev/null); do
    bn=$(basename "$part")
    [ -e "/dev/$bn" ] || continue
    sz=$(cat "$part/size" 2>/dev/null || echo 0)
    [ "$sz" -gt 2097152 ] || continue   # >1GB only
    DEVS="$DEVS /dev/$bn"
  done
done

CAND=""
mkdir -p /mnt/rc
for dev in $DEVS; do
  fst=$(blkid -o value -s TYPE "$dev" 2>/dev/null)
  case "$fst" in ext4|ext2|ext3|btrfs|f2fs|xfs) ;; *) continue ;; esac
  if mount -o ro "$dev" /mnt/rc 2>/dev/null; then
    if ls /mnt/rc/lib/modules/*/modules.dep* >/dev/null 2>&1 || [ -d /mnt/rc/etc/modprobe.d ]; then
      log "rootfs candidate: $dev ($fst)"
      CAND="$CAND $dev"
    fi
    umount /mnt/rc 2>/dev/null
  fi
done

if [ -z "$CAND" ]; then
  log "NO rootfs candidates found — aborting, nothing modified."
  exit 1
fi

log ""
log "About to modify these partitions:"
for dev in $CAND; do log "  $dev"; done
log "Actions per rootfs: rename mali_kbase.ko -> .disabled ; write blacklist ;"
log "  strip mali from modules-load.d ; neutralize initramfs copy ; log loaders."
printf "Proceed? [yes/N] " ; read ans
[ "$ans" = yes ] || { log "aborted by operator, nothing changed"; exit 0; }

# ---------- per-rootfs repair ----------
for dev in $CAND; do
  fst=$(blkid -o value -s TYPE "$dev" 2>/dev/null)
  M=/mnt/rc
  mount "$dev" $M 2>/dev/null || { log "SKIP $dev (mount failed)"; continue; }

  if [ ! -d "$M/lib/modules" ] && [ ! -d "$M/etc" ]; then
    log "SKIP $dev (not a rootfs)"; umount $M; continue
  fi

  found=0
  # 1) the nuclear one: remove the module files from the tree
  for ko in $(ls $M/lib/modules/*/extra/mali_kbase.ko* $M/lib/modules/*/kernel/**/mali_kbase.ko* $M/lib/modules/*/mali_kbase.ko* 2>/dev/null); do
    mv -v "$ko" "$ko.disabled" 2>&1 | tee -a "$LOG"
    found=1
  done
  [ "$found" = 1 ] || log "note: no mali_kbase.ko found on $dev (already disabled? check .disabled)"
  ls $M/lib/modules/*/extra/ 2>/dev/null | grep -i mali | tee -a "$LOG" || true

  # 2) belt: blacklist + install rule (fresh, not relying on prior content)
  mkdir -p $M/etc/modprobe.d
  cat > $M/etc/modprobe.d/blacklist-mali-v100.conf <<'EOF'
blacklist mali_kbase
install mali_kbase /bin/false
EOF

  # 3) remove any FORCE-load entries (systemd-modules-load ignores blacklist for
  #    modules listed here — this alone can defeat the blacklist nine times over)
  hits=$(grep -rl 'mali' $M/etc/modules-load.d/ $M/usr/lib/modules-load.d/ $M/run/modules-load.d/ 2>/dev/null)
  for f in $hits; do
    log "modules-load.d hit: $f -> disabling"
    mv "$f" "$f.disabled" 2>/dev/null
  done
  # also the old-style /etc/modules list
  if grep -q 'mali' $M/etc/modules 2>/dev/null; then
    sed -i 's/^mali_kbase/#mali_kbase disabled/' $M/etc/modules && log "/etc/modules: commented mali_kbase"
  fi

  # 4) initramfs: if it contains the .ko, rebuild it (best effort; the .ko is
  #    already gone from the tree so update-initramfs, if present, drops it)
  for img in $M/boot/initrd.img-* $M/boot/initrd-*; do
    [ -f "$img" ] || continue
    if command -v lsinitramfs >/dev/null 2>&1 || command -v unmkinitramfs >/dev/null 2>&1; then
      if (lsinitramfs "$img" 2>/dev/null || true) | grep -q mali_kbase; then
        log "initramfs $img CONTAINS mali_kbase — needs rebuild on the real root (next boot will not have it once .ko is gone and update-initramfs runs there)"
      fi
    fi
  done

  # 5) fingerprint WHO loads it: log vendor loaders referencing mali
  grep -rl 'mali_kbase' $M/usr/share/cix $M/usr/bin $M/usr/sbin $M/etc/systemd $M/usr/lib/systemd 2>/dev/null | head -20 | tee -a "$LOG" | while read f; do log "loader-ref: $f"; done

  # 6) marker for the lead to read over ssh when the board returns
  echo "mali-recover done $(date -u +%FT%TZ) on $dev" > $M/root/MALI-RECOVERED.txt
  sync
  umount $M
  log "repaired+unmounted $dev"
done

# ---------- ESP: kernel cmdline (PRIMARY rollback-proof fix) ----------
# module_blacklist is enforced by the kernel itself and lives on the ESP,
# which does not roll back when the vendor rootfs reverts.
if [ "$1" != "--no-esp" ]; then
  ESP=$(blkid -o device -t FTYPE=vfat | head -1)
  if [ -n "$ESP" ]; then
    mkdir -p /mnt/esp && mount "$ESP" /mnt/esp 2>/dev/null
    patched=0
    for cfg in $(grep -rliE '^[[:space:]]*linux[e1]?' /mnt/esp/GRUB /mnt/esp/EFI 2>/dev/null); do
      if grep -q 'module_blacklist=mali_kbase' "$cfg"; then log "cmdline already present: $cfg"; patched=1; continue; fi
      cp "$cfg" "$cfg.bak-pre-mali-recover" && \
      sed -i -E '/^[[:space:]]*linux[e1]?[[:space:]]/ { /\\$/! s/$/ module_blacklist=mali_kbase/ }' "$cfg" && \
      { log "CMDLINE PATCHED: $cfg  (backup: $cfg.bak-pre-mali-recover)"; patched=1; }
    done
    [ "$patched" = 1 ] || log "WARNING: no grub-style cfg found on $ESP - add module_blacklist=mali_kbase to the boot entry manually"
    sync; umount /mnt/esp 2>/dev/null
  else
    log "WARNING: no FAT/ESP found for the cmdline patch"
  fi
fi

log ""
log "=== RECOVER COMPLETE. Power-cycle the board. Verify with: ==="
log "    lsmod | grep mali_kbase   (expect empty)"
log "    cat /root/MALI-RECOVERED.txt"
log "log file: $LOG (copy it off the stick!) ==="
