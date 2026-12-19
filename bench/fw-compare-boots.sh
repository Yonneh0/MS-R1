#!/bin/sh
echo "=== BOOT -1 (pre-flash, factory-era, 01:41) ==="
journalctl -b -1 2>/dev/null | grep -aiE 'SMBIOS [0-9.]+ present|DMI: |Beta|W43M|BIOS [0-9]' | head -8
echo "=== BOOT -2 ==="
journalctl -b -2 2>/dev/null | grep -aiE 'SMBIOS [0-9.]+ present|DMI: |Beta|W43M' | head -5
echo "=== BOOT -3 ==="
journalctl -b -3 2>/dev/null | grep -aiE 'SMBIOS [0-9.]+ present|DMI: |Beta|W43M' | head -5
echo "=== BOOT 0 (post-flash, 02:25) ==="
journalctl -b 0 2>/dev/null | grep -aiE 'SMBIOS [0-9.]+ present|DMI: |Beta|W43M|BIOS [0-9]' | head -8
echo "=== ANY beta marker anywhere in current boot ==="
journalctl -b 0 2>/dev/null | grep -aic beta
