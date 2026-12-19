#!/bin/sh
# nvdriver build prep on R1: rustup via USTC mirror, crates mirror, extract repo
set -e
export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
export RUSTUP_UPDATE_ROOT=https://mirrors.ustc.edu.cn/rust-static/rustup
echo === RUSTUP-INIT ===
if [ ! -x /root/.cargo/bin/rustc ]; then
  curl -sSf -o /tmp/rustup-init https://mirrors.ustc.edu.cn/rust-static/rustup/dist/aarch64-unknown-linux-gnu/rustup-init
  chmod +x /tmp/rustup-init
  /tmp/rustup-init -y --no-modify-path 2>&1 | tail -2
fi
. /root/.cargo/env
echo === CRATES MIRROR ===
mkdir -p /root/.cargo
printf '[source.crates-io]\nreplace-with = "ustc"\n\n[source.ustc]\nregistry = "sparse+https://mirrors.ustc.edu.cn/crates.io-index/"\n' > /root/.cargo/config.toml
echo === EXTRACT REPO ===
cd /root
rm -rf /root/nvdriver
tar xzf /tmp/nvdriver-src.tgz -C /root
ls /root/nvdriver/Makefile /root/nvdriver/dkms.conf
echo === TOOLCHAIN PIN ===
cd /root/nvdriver
rustc --version 2>&1 | tail -2
rustup target list --installed 2>/dev/null | grep -a none
echo === GCC ===
gcc --version | head -1
echo PREP-DONE
