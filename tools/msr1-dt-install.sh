#!/bin/bash
# Mount-aware DTB install for MS-R1. Fails loudly if ESP is not mounted.
set -u
if ! mountpoint -q /mnt/esp; then
  # stray file written to rootfs by a previous unmounted install?
  if [ -f /mnt/esp/SKY1-EVB-NICFIX.DTB ]; then
    echo "WARNING: removing rootfs stray /mnt/esp/SKY1-EVB-NICFIX.DTB"
    rm -f /mnt/esp/SKY1-EVB-NICFIX.DTB
  fi
  mount /dev/nvme0n1p1 /mnt/esp || { echo MOUNT-FAIL; exit 1; }
fi
[ -f /mnt/esp/SKY1-EVB-NICFIX.DTB ] || { echo ESP-DTB-MISSING; ls -la /mnt/esp; exit 1; }
SRC=/root/msr1/dtb-work/audio-fix5/NICFIX.dtb
[ -f "$SRC" ] || { echo SRC-MISSING; exit 1; }
TS=$(date -u +%Y%m%dT%H%M%SZ)
cp /mnt/esp/SKY1-EVB-NICFIX.DTB /root/msr1/dtb-work/audio-fix5/NICFIX.preaudio5-$TS.dtb
cp /mnt/esp/SKY1-EVB-NICFIX.DTB /mnt/esp/SKY1-EVB-NICFIX.DTB.bak-preaudio5-$TS
cp "$SRC" /mnt/esp/SKY1-EVB-NICFIX.DTB
sync
A=$(md5sum "$SRC" | cut -d' ' -f1)
B=$(md5sum /mnt/esp/SKY1-EVB-NICFIX.DTB | cut -d' ' -f1)
echo "SRC=$A ESP=$B"
[ "$A" = "$B" ] || { echo INSTALL-MISMATCH; exit 1; }
echo INSTALL-OK-$TS
