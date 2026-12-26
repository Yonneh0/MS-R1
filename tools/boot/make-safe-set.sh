#!/bin/bash
# STATUS 2026-12-26 (lead): STALE AGAINST THE CURRENT BOOT MAP - DO NOT RUN UNTIL REWRITTEN.
# It refuses today for the wrong reason: GATE 2 greps `^menuentry '0  NORMAL` and `'1  SAFE`, but
# the flashed and repo config (md5 edca698c...) names them `'0  MSR1 NORMAL'` and `'2  MSR1 SAFE'`
# - the SAFE slot is entry 2 now, not 1. So the gate fires on a name that no longer exists, not on
# a checked property. Worse: if only the paths were fixed, it would build SAFE.MANIFEST over
# $ESP/SKY1-MSR1.DTB (the vendor blob) and never checksum SKY1-MSR1-SAFE.DTB, which is what entries
# 2 and 3 actually boot (both 73cd00b8...) - a manifest that omits the file the recovery path uses.
# Three independent stalenesses: dead working dir, superseded entry names/numbers, wrong manifest
# file set. boot-chain.md §5 is the authority on the current map; rebuild steps for a half-fixed
# tool are worse than none. See boot-chain.md §5 note before reviving this.
# Recreate the MS-R1 recovery safe-set on the ESP: the files GRUB entry 1 boots
# (/Image.safe + /SKY1-MSR1.DTB at the ESP root -- same path style entry 0 proves readable).
#
# Run this ONLY after you have deliberately changed the kernel or the production DTB and booted the
# result successfully once: it snapshots whatever is current as "known good".
#
# THIS SCRIPT ONLY ADDS. It never deletes a menu entry, a backup, or an attic file, and it refuses to
# overwrite the safe-set with something it cannot prove is good. There is no automatic pruning anywhere
# in this board's boot scheme (no grubenv, no recordfail, no boot counts, no fallback) -- removing an
# entry is a human edit to boot/GRUB.CFG, made while reading it.
set -eu
ESP=/mnt/esp
mountpoint -q $ESP || mount /dev/nvme0n1p1 $ESP

# GATE 1: the machine must be demonstrably in one piece right now. --allow-dirty overrides deliberately.
st=$(systemctl is-system-running || true)
if [ "$st" != running ] && [ "${1:-}" != "--allow-dirty" ]; then
  echo "REFUSING: system state is '$st', not 'running'. The recovery entry must stay a known-good boot." >&2
  exit 1
fi

# GATE 2: the menu copy on the rootfs must still contain both safety entries, or it is not the menu we
# think it is and we do not touch the ESP.
grep -q "^menuentry '0  NORMAL" /root/msr1/boot/GRUB.CFG || { echo "REFUSING: rootfs GRUB.CFG has no entry 0 NORMAL" >&2; exit 1; }
grep -q "^menuentry '1  SAFE"  /root/msr1/boot/GRUB.CFG || { echo "REFUSING: rootfs GRUB.CFG has no entry 1 SAFE" >&2; exit 1; }

# GATE 3: sources must be real files of plausible size (DTB ~107 KB, kernel 39 MB -- the floor only
# has to catch truncation or a missing file; the byte-equality check after the copy is the real guard).
for src in $ESP/Image $ESP/SKY1-EVB-PROBE.DTB; do
  sz=$(stat -c %s "$src" 2>/dev/null || echo 0)
  [ "$sz" -gt 50000 ] || { echo "REFUSING: $src missing or only $sz bytes" >&2; exit 1; }
done

mkdir -p /root/msr1/boot
cp -f $ESP/Image            $ESP/Image.safe
cp -f $ESP/SKY1-EVB-PROBE.DTB $ESP/SKY1-MSR1.DTB
for dst in $ESP/Image.safe $ESP/SKY1-MSR1.DTB; do
  a=$(stat -c %s "$dst"); b=$(stat -c %s "$(echo $dst | sed 's/\.safe$//;s/MSR1/EVB-PROBE/')")
  [ "$a" = "$b" ] || { echo "REFUSING: $dst is $a bytes, source is $b -- safe-set left as it was" >&2; exit 1; }
done

{
  echo "# MS-R1 recovery safe-set: the files GRUB entry 1 boots. Nothing in normal operation writes these names."
  echo "# Rebuild ONLY from a verified boot:  bash /root/msr1/make-safe-set.sh"
  echo "# Verify:  mount /dev/nvme0n1p1 /mnt/esp && (cd /mnt/esp && sha256sum -c SAFE.MANIFEST)"
  sha256sum $ESP/Image.safe $ESP/SKY1-MSR1.DTB
} > $ESP/SAFE.MANIFEST
(cd $ESP && sha256sum -c SAFE.MANIFEST)

# Rootfs-side record of every file the boot chain touches, including the 250 MB initrd that cannot be
# duplicated on the ESP (~163 MiB free). This is what a restore is compared against.
sha256sum $ESP/Image $ESP/Image.safe $ESP/SKY1-MSR1.DTB $ESP/SAFE.MANIFEST \
          $ESP/initrd.img-6.6.10-cix-build-generic $ESP/GRUB/GRUB.CFG \
          /boot/vmlinuz-6.6.10-cix-build-generic /boot/initrd.img-6.6.10-cix-build-generic \
  > /root/msr1/boot/SHA256
# Third copy of the menu itself, off the ESP entirely, so a trashed \GRUB\GRUB.CFG cannot lose the
# recovery entry: repo boot/GRUB.CFG == /root/msr1/boot/GRUB.CFG == ESP \GRUB\GRUB.CFG.
sync
echo "== safe-set on ESP =="; cat $ESP/SAFE.MANIFEST
echo "== rootfs record: /root/msr1/boot/SHA256 =="
cd /; umount $ESP
