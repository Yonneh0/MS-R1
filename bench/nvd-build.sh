#!/bin/sh
export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
export RUSTUP_UPDATE_ROOT=https://mirrors.ustc.edu.cn/rust-static/rustup
. /root/.cargo/env
cd /root/nvdriver
echo === ADD BARE ARM64 TARGET ===
rustup target add aarch64-unknown-none 2>&1 | tail -2
echo === PREFLIGHT ===
python3 tools/install_preflight.py 2>&1 | grep -aE '"(running_kernel|kernel_build|secure_boot|pci|module_|rust)"|error|warn' | head -12 || echo PREFLIGHT-ADVISORY-FAIL-CONTINUE
echo === BUILD MODULES ARCH ARM64 ===
ARCH=arm64 make modules 2>&1 | tail -30
echo === GATE ===
ls -la kernel-open/*.ko 2>/dev/null || echo NO-KO
echo BUILD-SCRIPT-END
