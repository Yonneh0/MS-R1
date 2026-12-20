#!/bin/sh
# V100 driver + CUDA install — R1 Debian12 sbsa. Log to /tmp/nv-install.log
set -x
export DEBIAN_FRONTEND=noninteractive
apt-get update 2>&1 | tail -3
echo === AVAIL ===
apt-cache policy nvidia-driver-580 nvidia-dkms-580 cuda-toolkit-12-9 2>/dev/null | grep -E '^[a-z]|Candidate'
echo === INSTALL DRIVER ===
apt-get install -y nvidia-driver-580 2>&1 | tail -6
echo === DKMS STATUS ===
dkms status
echo === INSTALL CUDA TOOLKIT 12.9 ===
apt-get install -y cuda-toolkit-12-9 2>&1 | tail -4
echo === TOOLKIT VERSION ===
dpkg -l | grep -E 'cuda-toolkit-12-9|cuda-driver' | awk '{print $2,$3}'
echo === MODPROBE TRY ===
modprobe nvidia 2>&1; ls /dev/nvidia* 2>/dev/null || echo "no /dev/nvidia yet"
echo === NVIDIA-SMI ===
nvidia-smi 2>&1 | head -15
echo === DONE ===
