#!/bin/bash
# canary matrix: B1=KleidiAI-OFF B2=KleidiAI-ON x {full12, big8} x {1B, 2B}
cd /root/msr1 || exit 1
M1=models/MiniCPM5-1B-Q4_K_M.gguf
M2=models/MiniCPM5-2B-Q4_K_M.gguf
for BIN in build-b1 build-b2; do
  for M in $M1 $M2; do
    echo "### $BIN $(basename $M) full12"
    ./$BIN/bin/llama-bench -m $M -p 512,2048 -n 32,128 -t 12 2>&1 | grep -E '^\|.*(pp|tg)|model|size' | head -8
    echo "### $BIN $(basename $M) big8"
    taskset -c 0,1,6-11 ./$BIN/bin/llama-bench -m $M -p 512,2048 -n 32,128 -t 8 2>&1 | grep -E '^\|.*(pp|tg)|model|size' | head -8
  done
done
echo CANARY_DONE