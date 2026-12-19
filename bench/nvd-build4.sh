#!/bin/sh
set -e
K=/usr/src/linux-headers-6.6.10-cix-build-generic
rm -rf /root/ksrc
cp -a $K /root/ksrc
cd /root/ksrc
echo === BUILD CONF NATIVELY ===
make scripts/kconfig/conf 2>&1 | tail -3
file scripts/kconfig/conf | head -1
echo === OLDDEFCONFIG ===
yes "" | make olddefconfig 2>&1 | tail -3
ls -la include/config/auto.conf include/generated/autoconf.h
echo === MODULES_PREPARE ===
make modules_prepare 2>&1 | tail -4
file scripts/genksyms/genksyms | head -1
file scripts/mod/modpost | head -1
echo === NVDriver MODULES ===
cd /root/nvdriver
ARCH=arm64 make modules KERNEL_SOURCES=/root/ksrc 2>&1 | grep -avE '^  (CC|LD|GEN|AR|OBJCOPY|AS|CC [M])' | tail -12
echo === GATE ===
ls -la kernel-open/*.ko 2>/dev/null || echo NO-KO
echo BUILD4-END
