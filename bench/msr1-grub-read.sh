#!/bin/sh
# msr1-grub-read.sh -- read the live boot policy off the ESP, read-only, always unmounted.
# /boot/efi is NOT mounted by default on this box (docs/hardware/R1.md), and leaving it
# mounted rw is exactly how GRUB.CFG gets half-written. So: mount ro, print, umount on
# every exit path. Nothing here edits anything -- the pair to this script is a human with
# a backup and `grub-script-check`, not a sed one-liner.
#
# Deploy: scp bench/msr1-grub-read.sh root@10.255.0.2:/tmp/g.sh && ssh root@10.255.0.2 sh /tmp/g.sh
ESP=/dev/nvme0n1p1
M=/mnt/esp-$$
mkdir -p "$M"
trap 'umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null' EXIT INT TERM
mount -o ro "$ESP" "$M" || { echo "MOUNT FAILED"; exit 1; }
echo "=== PARTUUIDs (blkid) ==="
blkid "$ESP"
echo "=== GRUB.CFG: default / timeout / entries / dtb ==="
grep -n -e '^set default' -e '^set timeout' -e 'menuentry' -e 'devicetree' -e 'linux' -e 'initrd' "$M/GRUB/GRUB.CFG"
echo "=== line count ==="
wc -l "$M/GRUB/GRUB.CFG"
echo "=== ESP backups present ==="
ls -l "$M/GRUB/" | grep -i bak
echo "=== DTB inventory ==="
ls "$M" | grep -ci '\.dtb$'
ls "$M" | grep -i nicfix
echo "=== root PARTUUID from the running kernel ==="
cat /proc/cmdline | tr ' ' '\n' | grep -e '^root=' -e 'devicetree'
echo "GRUB-READ-DONE"
