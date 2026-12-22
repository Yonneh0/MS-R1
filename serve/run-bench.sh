#!/usr/bin/env bash
cd /root/msr1/serve
bash gate-qwen4.sh bench
GATE_DIR=/root/msr1/gate-b2 LLAMA_BENCH=/root/msr1/build-b2/bin/llama-bench bash gate-qwen4.sh bench
echo BENCH-PHASE-DONE
