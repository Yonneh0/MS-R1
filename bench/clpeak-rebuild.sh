#!/bin/sh
set -e
cd /root/clpeak-master/build
cmake -DCLPEAK_ENABLE_CUDA=OFF -DCLPEAK_ENABLE_CL=ON .. > /tmp/clpeak-cmake2.log 2>&1
make -j4 > /tmp/clpeak-make2.log 2>&1
cp clpeak /usr/local/bin/clpeak
echo === CLPEAK ===
/usr/local/bin/clpeak --help 2>&1 | head -10
echo === CLINFO FULL ===
clinfo 2>&1 | head -25
