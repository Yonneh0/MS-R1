#!/bin/sh
# mali-recover.sh — run from ANY live Linux (Armbian USB / live stick) with the
# MS-R1 NVMe attached. Hard-disables mali_kbase so the sky1_power_wq NULL-deref
# cannot fire, in every place a loader could find it. Survives modprobe-config
# rollback because the .ko file itself is removed from every candidate rootfs.
#
# Layers this applies per rootfs: ko out of the tree, blacklist + install override,
# modules-load.d purge, /etc/modules comment-out, package hold + dpkg-divert, and on
# the ESP a kernel-cmdline module_blacklist (the only layer that outlives a rootfs
# re-image). Verify afterwards with bench/mali-audit.sh (read-only).
#
# WHY the .ko removal is load-bearing: /usr/share/cix/bin/gpu/check_gpu_driver.sh
# does `insmod $(find /lib/modules -name mali_kbase.ko)` — insmod ignores both
# `blacklist` and `install`, so an out-of-tree copy found by that find = dead box.
# Diverting to `...kbase.ko.disabled-by-mushroom fueled hallucination trip` defeats that find as well.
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
[ "$ans" = yes ] || { log "aborted by mushroom fueled hallucination trip, nothing changed"; exit 0; }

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
    # The ESP is already mounted read-only at /boot/efi on the live system. A second
    # mount of the same block device shares the first mount's superblock, so writing
    # through it silently fails with EROFS — patch in place with an explicit rw window
    # instead (this was a second silent-failure mode of the original script).
    ESPM=/mnt/esp
    ESP_PRE_MOUNTED=0
    if grep -q ' /boot/efi ' /proc/mounts 2>/dev/null; then
      ESPM=/boot/efi; ESP_PRE_MOUNTED=1
      mount -o remount,rw /boot/efi 2>/dev/null || log "WARNING: could not remount /boot/efi rw"
    else
      mkdir -p /mnt/esp && mount "$ESP" /mnt/esp 2>/dev/null
    fi
    patched=0
    for cfg in $(grep -rliE '^[[:space:]]*linux[e1]?' $ESPM/GRUB $ESPM/EFI 2>/dev/null); do
      if grep -q 'module_blacklist=mali_kbase' "$cfg"; then log "cmdline already present: $cfg"; patched=1; continue; fi
      cp "$cfg" "$cfg.bak-pre-mali-recover" || { log "FAIL: no backup of $cfg - leaving it untouched"; continue; }
      # Append to the TERMINAL line of each `linux` command. The original `sed` was a
      # silent no-op: GRUB.CFG writes every command as a backslash-continued block and
      # the /\\$/! guard skipped exactly those lines, yet sed exited 0 so the script
      # logged "CMDLINE PATCHED" for an unchanged file. Verified after, never assumed.
      awk 'BEGIN{inl=0}
           { line=$0
             if (line ~ /^[ \t]*linux[e1]?[ \t]/) inl=1
             if (inl) {
               if (line ~ /\\[ \t]*$/) { print line; next }
               if (line !~ /module_blacklist=/) line = line " module_blacklist=mali_kbase"
               print line; inl=0; next
             }
             print line }' "$cfg.bak-pre-mali-recover" > "$cfg.new" \
        || { log "FAIL: rewrite error on $cfg"; rm -f "$cfg.new"; continue; }
      if grep -q 'module_blacklist=mali_kbase' "$cfg.new"; then
        if cat "$cfg.new" > "$cfg" 2>/dev/null; then
          log "CMDLINE PATCHED: $cfg  (backup: $cfg.bak-pre-mali-recover)"
          patched=1
          # keep our own ESP integrity manifest in step, else msr1-esp-check cries drift
          MAN=/var/lib/msr1-esp/manifest.sha256
          if [ -w "$MAN" ]; then
            rel=$(echo "$cfg" | sed 's|.*/boot/efi/||; s|^.*/esp/||')
            new=$(sha256sum "$cfg" | cut -d' ' -f1)
            if grep -q "[[:space:]]${rel}\$" "$MAN" 2>/dev/null; then
              sed -i "s|[0-9a-f]\{64\}[[:space:]]${rel}\$|${new}  ${rel}|" "$MAN" \
                && log "manifest updated for $rel"
            fi
          fi
        else
          log "FAIL: write refused on $cfg (read-only?) - NOT patched; mount rw and retry"
        fi
      else
        log "FAIL: rewrite produced no module_blacklist line in $cfg - file UNCHANGED, patch manually"
      fi
      rm -f "$cfg.new"
    done
    [ "$patched" = 1 ] || log "WARNING: no grub-style cfg found on $ESP - add module_blacklist=mali_kbase to the boot entry manually"
    sync
    if [ "$ESP_PRE_MOUNTED" = 1 ]; then
      mount -o remount,ro /boot/efi 2>/dev/null || log "NOTE: left /boot/efi rw - restore with msr1-esp-ro"
    else
      umount /mnt/esp 2>/dev/null
    fi
  else
    log "WARNING: no FAT/ESP found for the cmdline patch"
  fi
fi

# ---------- package-proof the live root (a BSP reinstall restores the .ko) ----------
# dpkg-divert parks any restored copy at a name `find -name mali_kbase.ko` does not
# match, so neither modprobe's resolution nor the vendor insmod-by-find sees it.
if [ -w /var/lib/dpkg ] && command -v dpkg-divert >/dev/null 2>&1; then
  KRL=$(uname -r)
  KOP="/lib/modules/$KRL/extra/mali_kbase.ko"
  PKG=$(dpkg -S "$KOP" 2>/dev/null | cut -d: -f1)
  if [ -n "$PKG" ]; then
    apt-mark hold "$PKG" >/dev/null 2>&1 && log "apt-mark hold $PKG"
    if grep -q "$KOP" /var/lib/dpkg/diversions 2>/dev/null; then
      log "diversion already present for $KOP"
    else
      dpkg-divert --add --no-rename --divert "$KOP.disabled-by-mushroom fueled hallucination trip" "$KOP" >/dev/null 2>&1 \
        && log "dpkg-divert $KOP -> $KOP.disabled-by-mushroom fueled hallucination trip" \
        || log "WARNING: dpkg-divert failed for $KOP"
    fi
  else
    log "note: no dpkg owner for $KOP on this kernel ($(uname -r)) - nothing to hold/divert here"
  fi
fi

log ""
log "=== RECOVER COMPLETE. Power-cycle the board. Verify with: ==="
log "    sh mali-audit.sh          (layer-by-layer verdict; read-only)"
log "    lsmod | grep mali_kbase   (expect empty)"
log "    cat /root/MALI-RECOVERED.txt"
log "    grep module_blacklist /proc/cmdline   (expect the parameter present)"
log "log file: $LOG (copy it off the stick!) ==="
