#!/bin/bash
# r1-build.sh — gated build of r1-master into build-b5. Waits for QUIET board (battery + needle verdict done, no llama procs, load1<3), then builds -j6. b1/b2 untouched.
set -u
set -o pipefail        # `rc=$?` after a pipe must reflect cmake, not tail (audit 2026-12-20)
exec >> /root/msr1/build-b5.log 2>&1
echo "BUILD5 gate-wait start $(date -u)"
i=0
while [ $i -lt 240 ]; do
  p=$(pgrep -c -x llama-cli; pgrep -c -x llama-server) ; tot=$(( ${p//[!0-9]/} + 0 ))
  p1=$(pgrep -c llama-cli || true); p2=$(pgrep -c llama-server || true); p3=$(pgrep -c llama-bench || true)
  l=$(awk '{print int($1)}' /proc/loadavg)
  if [ "${p1:-0}" -eq 0 ] && [ "${p2:-0}" -eq 0 ] && [ "${p3:-0}" -eq 0 ] && [ "$l" -lt 3 ] \
     && grep -aq PSHAPE-DONE /root/msr1/pshape.out 2>/dev/null \
     && [ -s /root/msr1/needle/verdict.txt ]; then break; fi
  sleep 30; i=$((i+1))
done
if [ $i -ge 240 ]; then
  echo "BUILD5 gate TIMEOUT after $i polls (240x30s = 2h) — board never went quiet; NOT building $(date -u)"
  exit 3
fi
echo "BUILD5 gate passed polls=$i $(date -u)"
cd /root/msr1/llama.cpp
git rev-parse --abbrev-ref HEAD | grep -qx r1-master || { echo "HALT: not on r1-master"; exit 88; }
# b5 recipe per UPSTREAM-DELTA-2026-12 §staged-script drift (GAP-ANALYSIS F3 / Orion-O6 verbatim): GGML_NATIVE=off + explicit ARM_ARCH, never native detection. UNRUN pending a board window (bench/README.md contention rule) — staged only, do not execute until the board is free.
cmake -B /root/msr1/build-b5 -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=off -DGGML_CPU_ARM_ARCH=armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+memtag+sb+ssbs+predres+pauth -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ 2>&1 | tail -3
cmake --build /root/msr1/build-b5 -j 6 --target llama-cli llama-server 2>&1 | tail -5
rc=$?
echo "BUILD5 cmake-exit=$rc $(date -u)"
[ $rc -eq 0 ] && ls -la /root/msr1/build-b5/bin/ && echo BUILD5-SMOKING
if [ $rc -eq 0 ]; then
  timeout 120 /root/msr1/build-b5/bin/llama-cli -m /root/msr1/models/MiniCPM5-1B-Q4_K_M.gguf -p hello -n 8 -ngl 0 -t 4 </dev/null >/root/msr1/build-b5-smoke.txt 2>&1
  echo "BUILD5 smoke-exit=$?"
fi
echo "BUILD5-DONE $(date -u)"
