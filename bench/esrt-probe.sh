#!/bin/sh
echo ESRT-ENTRIES:
find /sys/firmware/efi/esrt -name firmware_version | while read f; do
  echo "== $f"
  cat "$f"
  d=$(dirname "$f")
  echo "guid: $(cat $d/guid 2>/dev/null) class: $(cat $d/resource_class 2>/dev/null) size: $(cat $d/image_size 2>/dev/null)"
done
echo EFI-VERSION-LINES:
dmesg | grep -iE 'UEFI v|efi: Firmware|SMBIOS' | head -5
echo BIOS-STRINGS-IN-RUNNING-FW-VISIBLE-VIA-MEMMAP-PROBE:
dmidecode -t 0 -x | head -12
