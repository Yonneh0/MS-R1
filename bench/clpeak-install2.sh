#!/bin/sh
export DEBIAN_FRONTEND=noninteractive
cd /root
echo === CLONE ===
[ -d clpeak ] || git clone --depth 1 https://github.com/kripken/clpeak.git
ls clpeak/CMakeLists.txt || { echo "clone failed, trying tarball"; wget -q -O /tmp/clpeak.tgz https://codeload.github.com/kripken/clpeak/tar.gz/refs/heads/master && tar xzf /tmp/clpeak.tgz && mv clpeak-master clpeak; }
echo === BUILD ===
cd /root/clpeak && mkdir -p build && cd build
cmake .. > /tmp/clpeak-cmake.log 2>&1 && make -j4 > /tmp/clpeak-make.log 2>&1
if [ -x ./clpeak ]; then cp clpeak /usr/local/bin/clpeak; echo BUILT-AND-INSTALLED; else echo BUILD-FAIL; tail -15 /tmp/clpeak-cmake.log /tmp/clpeak-make.log; fi
echo === VERIFY ===
/usr/local/bin/clpeak --help 2>&1 | head -6
echo === CLINFO PLATFORMS ===
clinfo 2>&1 | head -14
echo === DONE ===
