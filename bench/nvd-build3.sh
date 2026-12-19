#!/bin/sh
set -e
export DEBIAN_FRONTEND=noninteractive
export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
export RUSTUP_UPDATE_ROOT=https://mirrors.ustc.edu.cn/rust-static/rustup
. /root/.cargo/env
K=/usr/src/linux-headers-6.6.10-cix-build-generic
echo === REPAIR HEADERS ===
apt-get install -y --reinstall linux-headers-6.6.10-cix-build-generic 2>&1 | tail -2
ls -la $K/include/generated/autoconf.h
echo === TOOLS FOR GENKSYMS ===
apt-get install -y flex bison 2>&1 | tail -1
echo === COPY TREE AND BUILD GENKSYMS NATIVELY ===
rm -rf /root/ksrc
cp -a $K /root/ksrc
cd /root/ksrc/scripts/genksyms
make 2>&1 | tail -4
file genksyms
echo === MODULES AGAINST COPY ===
cd /root/nvdriver
make clean >/dev/null 2>&1 || true
ARCH=arm64 make modules KERNEL_SOURCES=/root/ksrc 2>&1 | grep -avE '^  (CC|LD|GEN|AR|OBJCOPY|AS|CC [M])' | tail -15
echo === GATE ===
ls -la kernel-open/*.ko 2>/dev/null || echo NO-KO
echo BUILD3-END
