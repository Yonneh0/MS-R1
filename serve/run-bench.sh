#!/usr/bin/env bash
cd /root/b60/serve
bash gate-qwen4.sh bench
GATE_DIR=/root/b60/gate-b2 LLAMA_BENCH=/root/b60/build-b2/bin/llama-bench bash gate-qwen4.sh bench
echo BENCH-PHASE-DONE
