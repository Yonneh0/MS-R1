#!/bin/sh
export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
export RUSTUP_UPDATE_ROOT=https://mirrors.ustc.edu.cn/rust-static/rustup
. /root/.cargo/env
K=/usr/src/linux-headers-6.6.10-cix-build-generic
echo === ARCH OF BUNDLED HOST TOOLS ===
file $K/scripts/genksyms/genksyms $K/scripts/mod/modpost 2>/dev/null | head -4
echo === REBUILD HOST TOOLS ===
make -C $K scripts 2>&1 | tail -3
file $K/scripts/genksyms/genksyms $K/scripts/mod/modpost 2>/dev/null | head -4
echo === RETRY MODULES ===
cd /root/nvdriver
ARCH=arm64 make modules 2>&1 | grep -avE '^  (CC|LD|GEN|AR|OBJCOPY)' | tail -20
echo === GATE ===
ls -la kernel-open/*.ko 2>/dev/null || echo NO-KO
echo BUILD2-END
