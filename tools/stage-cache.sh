#!/bin/bash
# stage-cache.sh - the ONLY sanctioned writer to the ESP cache slot (SKY1-MSR1-CACHE.DTB).
# Added 2026-12-24 after the boot-lottery investigation: every ESP write must pass a real
# fsck.fat gate and must END with a CLEAN umount (dirty-bit spew came from hard reboots with
# ESP mounted). This script never reboots. SAFE files are unreachable by code here.
set -eu
BLOB=${1:?usage: stage-cache.sh <dtb-file>}
ESP=/dev/nvme0n1p1
DST=/mnt/esp
[ -f "$BLOB" ] || { echo "ABORT: blob missing: $BLOB"; exit 1; }
dtc -I dtb -O dts "$BLOB" >/dev/null 2>&1 || { echo "ABORT: blob is not a decodable DTB"; exit 1; }
STAMP=$(dtc -I dtb -O dts "$BLOB" 2>/dev/null | grep -am1 msr1-dtb-id | sed 's/.*"\(.*\)".*/\1/' || true)
[ -n "$STAMP" ] || { echo "ABORT: blob has no msr1-dtb-id stamp - every staged tree must be identifiable at boot"; exit 1; }
echo "blob: $BLOB stamp=$STAMP"
# unmount EVERY mountpoint of the ESP (incl. console /e), or refuse
for mp in $(findmnt -n -o TARGET -S $ESP || true); do
  umount "$mp" || { echo "ABORT: ESP busy on $mp - close that session first"; exit 1; }
done
fsck.fat -a "$ESP" >/dev/null
if fsck.fat -n "$ESP" 2>&1 | grep -qi 'dirty\|corrupt\|error'; then
  echo "ABORT: fsck gate not clean:"; fsck.fat -n "$ESP" 2>&1 | head -6; exit 1
fi
echo "fsck gate: CLEAN"
mount "$ESP" "$DST"
cleanup(){ for mp in $(findmnt -n -o TARGET -S $ESP || true); do umount "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true; done; }
trap cleanup EXIT
rm -f "$DST/SKY1-MSR1-CACHE.DTB"
cp "$BLOB" "$DST/SKY1-MSR1-CACHE.DTB"
sync; sync
A=$(md5sum "$DST/SKY1-MSR1-CACHE.DTB" | awk '{print $1}')
B=$(md5sum "$BLOB" | awk '{print $1}')
[ "$A" = "$B" ] || { echo "ABORT: md5 mismatch ESP=$A SRC=$B"; exit 1; }
(cd "$DST" && sha256sum -c SAFE.MANIFEST 2>&1 | grep -v '^#')
cleanup; trap - EXIT
for i in 1 2 3; do mountpoint -q "$DST" || break; sleep 2; done
mountpoint -q "$DST" && { echo "WARN: ESP left mounted - DO NOT reboot until unmounted"; exit 2; }
fsck.fat -n "$ESP" 2>&1 | tail -1
echo "STAGED-OK stamp=$STAMP md5=$B (fresh clusters, fsck-verified, clean umount)"
