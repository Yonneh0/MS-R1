#!/bin/sh
set -e
cd /root
tar xzf /tmp/clpeak-src.tgz
cd clpeak-master
mkdir -p build
cd build
cmake .. > /tmp/clpeak-cmake.log 2>&1 || { echo CMAKE-FAIL; tail -20 /tmp/clpeak-cmake.log; exit 1; }
make -j4 > /tmp/clpeak-make.log 2>&1 || { echo MAKE-FAIL; tail -30 /tmp/clpeak-make.log; exit 1; }
cp clpeak /usr/local/bin/clpeak
/usr/local/bin/clpeak --help | head -6
echo INSTALL-VERIFIED
