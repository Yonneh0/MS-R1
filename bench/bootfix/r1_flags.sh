#!/bin/bash
echo "=== build-b1 cmake flags ==="
grep -E '^(CMAKE_BUILD_TYPE|CMAKE_C_COMPILER|CMAKE_CXX_COMPILER|CMAKE_INSTALL_PREFIX|CMAKE_C_FLAGS|CMAKE_CXX_FLAGS|CMAKE_EXE_LINKER|CMAKE_SHARED|BUILD_SHARED|GGML_|LLAMA_)' /root/msr1/build-b1/CMakeCache.txt | head -50
echo "=== /root/msr1 contents ==="
ls /root/msr1/
echo "=== build-b4 exists? ==="
ls -d /root/msr1/build-b4 2>/dev/null || echo "no build-b4"
echo "=== cmake version + cpu ==="
cmake --version | head -1
nproc
