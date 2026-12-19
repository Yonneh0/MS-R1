#!/bin/sh
set -e
# STAGE: firmware extraction + 580.178.04 aarch64 userspace (module bring-up is a later, separate step)
echo === EXTRACT X86 DONOR ===
mkdir -p /root/donorwork
cd /root/donorwork
rm -rf NVIDIA-Linux-x86_64-580.178.04
sh /root/donor-x86_64-580.178.04.run --extract-only 2>&1 | tail -1
find /root/donorwork -name nv-kernel.o_binary 2>/dev/null
echo === GV100 FIRMWARE PACK ===
RMOBJ=$(find /root/donorwork -path '*/kernel/nvidia/nv-kernel.o_binary' | head -1)
echo "RM-OBJ: $RMOBJ"
mkdir -p /lib/firmware/nvidia-rs/580.178.04
cd /root/nvdriver
python3 tools/extract_gv100_firmware.py --rm-object "$RMOBJ" --family gv100 --out /lib/firmware/nvidia-rs/580.178.04/gv100.fw 2>&1 | tail -6
ls -la /lib/firmware/nvidia-rs/580.178.04/
echo === USERSPACE 580.178.04 AARCH64 ===
sh /root/userspace-aarch64-580.178.04.run --silent --no-kernel-modules --no-xconfigs 2>&1 | tail -4
which nvidia-smi
timeout 10 nvidia-smi --version 2>&1 | head -3 || true
echo === KO CHECK ===
ls -la /root/nvdriver/kernel-open/*.ko 2>/dev/null || echo NO-KO-YET
echo INSTALL-STAGE-END
