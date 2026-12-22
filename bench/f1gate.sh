#!/usr/bin/env bash
# f1gate.sh - prints serialization gate state for F1 bench
if [ -f /root/msr1/needle/verdict.txt ]; then echo "VERDICT=YES"; else echo "VERDICT=NO"; fi
echo "LLAMA_CLI=$(pgrep -c llama-cli 2>/dev/null || echo 0)"
echo "LLAMA_SERVER=$(pgrep -c llama-server 2>/dev/null || echo 0)"
echo "LLAMA_BENCH=$(pgrep -c llama-bench 2>/dev/null || echo 0)"
echo "BUILD5TAIL=$(tail -1 /root/msr1/build-b5.log 2>/dev/null)"
echo "UTC=$(date -u +%FT%TZ)"