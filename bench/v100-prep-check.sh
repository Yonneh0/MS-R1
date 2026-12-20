#!/bin/sh
echo === IDENTITY ===
uname -a; cat /etc/os-release | head -3; uptime
echo === CARD + BAR STATE ===
lspci -vv -s c1:00.0 2>/dev/null | grep -E 'Region|LnkCap|LnkSta|Flags|3D controller|Node|IOMMU'
echo === IOMMU GROUP ===
ls /sys/bus/pci/devices/0000:c1:00.0/iommu_group/devices/ 2>/dev/null || echo "no iommu group file"
echo === KERNEL HEADERS + TOOLCHAIN ===
ls -d /lib/modules/$(uname -r)/build 2>/dev/null && echo HEADERS-OK || echo HEADERS-MISSING
which gcc make; gcc --version 2>/dev/null | head -1
echo === DKMS ===
which dkms && dkms status || echo "dkms not installed"
echo === EXISTING NVIDIA STATE ===
ls /dev/nvidia* 2>/dev/null || echo "no /dev/nvidia*"
lsmod | grep -iE 'nvidia' || echo "no nvidia modules loaded"
apt list --installed 2>/dev/null | grep -iE 'nvidia|cuda' | head -5 || true
echo === APT SOURCES + ARCH ===
dpkg --print-architecture; grep -rh ^deb /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | head -8
echo === REPO AVAILABILITY (no install yet) ===
apt-cache policy nvidia-driver-580 2>/dev/null | head -4; apt-cache policy nvidia-driver 2>/dev/null | head -4
echo === DISK SPACE ===
df -h / | tail -1
