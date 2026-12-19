#!/bin/sh
# fixorder-and-check.sh — run after operator exits the parked shell. NO writes beyond efivar boot order cleanup.
echo "=== WHO AM I ==="
uptime; dmidecode -s bios-version; dmidecode -s bios-release-date
echo "=== NVRAM STATE ==="
/usr/bin/efibootmgr
echo "=== REMOVE SHELL/SETUP FROM ORDER, NVMe FIRST ==="
/usr/bin/efibootmgr -o 0001
/usr/bin/efibootmgr
echo "=== BOOTNEXT MUST BE ABSENT ==="
/usr/bin/efibootmgr | grep -i bootnext || echo "BootNext: (absent) OK"
echo "=== ESP NSH GONE? ==="
mount -o remount,rw /boot/efi
ls -la /boot/efi/startup.nsh 2>&1
ls -la /boot/efi/EFI/UPD/ | head -12
echo "=== LAST DEATH (why boot -1 died) ==="
journalctl -b -1 --no-pager 2>/dev/null | tail -8
echo FIXORDER-DONE
