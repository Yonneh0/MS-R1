#!/bin/sh
set -e
echo === EXTRACT ===
cd /root
rm -rf /root/csrc
tar xzf /tmp/cix-linux-6689.tar.gz -C /root
mv /root/cix_opensource__linux-* /root/csrc
head -5 /root/csrc/Makefile
grep -E 'CONFIG_LOCALVERSION|CONFIG_MODVERSIONS|CONFIG_SMP=|CONFIG_CC_VERSION' /root/csrc/defconfig 2>/dev/null | head -3 || true
echo === CONFIG FROM RUNNING KERNEL ===
cp /boot/config-6.6.10-cix-build-generic /root/csrc/.config
cd /root/csrc
sed -i 's/CONFIG_LOCALVERSION_AUTO=y/# CONFIG_LOCALVERSION_AUTO is not set/' .config
make olddefconfig 2>&1 | tail -3
grep -E '^CONFIG_MODVERSIONS=' .config
echo === MODULES_PREPARE ===
make LOCALVERSION=-cix-build-generic modules_prepare 2>&1 | tail -5
file scripts/genksyms/genksyms scripts/mod/modpost | head -2
grep -a UTS_RELEASE include/generated/utsrelease.h
ls include/generated/autoconf.h
echo CSRC-PREP-END
