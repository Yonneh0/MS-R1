#!/bin/sh
# forensics2.sh — per-boot NULL-deref timeline + arm the FIXED deadman
echo "=== BOOT LIST ==="
journalctl --list-boots --no-pager
echo "=== PER-BOOT: NULL-deref / Oops presence (boot offset, first ts, count) ==="
for b in -6 -5 -4 -3 -2 -1 0; do
  j=$(journalctl -b $b --no-pager 2>/dev/null | grep -cE 'Unable to handle kernel|Internal error|Oops')
  if [ "$j" -gt 0 ]; then
    ts=$(journalctl -b $b --no-pager 2>/dev/null | grep -E 'Unable to handle kernel|Internal error|Oops' | head -1 | cut -c1-50)
    echo "boot $b: $j hits; first: $ts"
  else
    echo "boot $b: 0 hits"
  fi
done
echo "=== BOOT -3 (earliest crash-era candidate) last 12 lines ==="
journalctl -b -3 --no-pager 2>/dev/null | tail -12
echo "=== tzgt error per boot ==="
for b in -3 -2 -1 0; do echo -n "boot $b: "; journalctl -b $b --no-pager 2>/dev/null | grep -c "tzgt"; done
echo "=== ARM FIXED DEADMAN ==="
mount -o remount,rw /boot/efi
printf 'echo -off\nrm startup.nsh\nEFI\\UPD\\FU.efi -mem EFI\\UPD\\mem6400.bin\nreset\n' > /boot/efi/startup.nsh
sync
efibootmgr -b 0002 -a
efibootmgr -n 0002
efibootmgr | grep -E 'BootNext|Boot0002'
sync
echo ARMED-V2
sync
reboot
