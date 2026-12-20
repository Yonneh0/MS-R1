#!/bin/sh
# clpeak + clinfo install on R1 (operator task, executed 2026-12-20)
export DEBIAN_FRONTEND=noninteractive
echo === APT PART ===
apt-get install -y clinfo ocl-icd-opencl-dev cmake build-essential git libboost-program-options-dev 2>&1 | tail -3
which clinfo; clinfo --version 2>/dev/null || clinfo 2>/dev/null | head -2
echo === CLPEAK BUILD ===
cd /root
[ -d clpeak ] || git clone --depth 1 https://github.com/krrish3/clpeak.git
cd clpeak && mkdir -p build && cd build
cmake .. 2>&1 | tail -3
make -j4 2>&1 | tail -4
cp clpeak /usr/local/bin/clpeak
echo === VERIFY ===
/usr/local/bin/clpeak --help 2>&1 | head -8
echo === CLINFO RUN (platform enumeration) ===
clinfo 2>&1 | grep -aE 'Number of platforms|Platform Vendor|Device Name|PLATFORM' | head -12
echo === DONE ===
