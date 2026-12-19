#!/bin/sh
dmesg | grep -a 'sky1-pcie' | grep -aiE 'probe|PHY|lane|width|link|bus |regulator|rcsu' | head -40
echo ACPI-PCI-DEVICES:
ls /sys/bus/platform/devices/ 2>/dev/null | grep -i CIXH2020
echo ACPI-HID-MATCH:
for d in /sys/bus/platform/devices/CIXH2020*; do echo "$d driver=$(basename $(readlink -f $d/driver 2>/dev/null) 2>/dev/null)"; done
