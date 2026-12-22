#!/bin/bash
# spec-launch2.sh — wait for a QUIET board (no bench/cli procs AND load1<3) then run spec-chain. Logged.
echo "LAUNCH2 start $(date -u)"
i=0
while [ $i -lt 120 ]; do
  p=$(pgrep -c -f 'llama-(bench|cli|server|perplexity)' 2>/dev/null || echo 0)
  l=$(awk '{print int($1)}' /proc/loadavg)
  if [ "$p" -le 1 ] && [ "$l" -lt 3 ]; then break; fi
  sleep 20; i=$((i+1))
done
echo "LAUNCH2 gate passed: procs=$p load1=$l after ${i} polls $(date -u)"
sleep 10
cd /root/msr1 && ./spec-chain.sh > /root/msr1/spec-chain.out 2>&1
echo "LAUNCH2 chain-exit=$? $(date -u)" >> /root/msr1/spec-chain.out
