#!/bin/sh
echo PCI-TREE:
lspci -t 2>/dev/null | head -30
echo NVME-PATH:
readlink -f /sys/block/nvme0n1/device 2>/dev/null
cat /sys/block/nvme0n1/device/../uevent 2>/dev/null | grep PCI_SLOT
echo RC-ACPI:
ls /sys/devices/platform/ 2>/dev/null | grep -iE 'pci|pcie'
echo DT-PCIES:
ls -d /proc/device-tree/pci* 2>/dev/null
dmesg | grep -iE 'pci.*host|CIXH2020|root bus|PCIe: Sky|sky1-pcie' | head -12
