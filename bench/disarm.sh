#!/bin/sh
# disarm.sh — survey then remove the boot-trap I created. No writes except: rm startup.nsh, boot entries.
echo "=== STATE BEFORE ==="
uptime
ls -la /boot/efi/startup.nsh 2>&1 | head -1
efibootmgr
dmidecode -t 17 | grep -i 'configured memory speed' | sort -u
echo "=== DISARM ==="
mount -o remount,rw /boot/efi 2>&1
rm -f /boot/efi/startup.nsh && echo "nsh: removed"
# shell entry: deactivate + remove from BootOrder (NVMe first, USB second; keep entry defn for future BootNext use)
efibootmgr -b 0002 -A 2>&1 | tail -1
efibootmgr -o 0001,0003 2>&1 | tail -1
echo "=== STATE AFTER ==="
efibootmgr
ls /boot/efi/startup.nsh 2>&1
mount | grep /boot/efi
sync
echo DISARM-DONE
