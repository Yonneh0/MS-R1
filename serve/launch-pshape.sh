#!/bin/bash
# launch-pshape.sh — start the battery detached; argv stays free of bench-pattern words
cd /root/msr1 || exit 1
# sanity: no leftover bench procs (script-internal pgrep argv never persists)
for w in cli server bench; do
  pgrep -x "llama-$w" >/dev/null 2>&1 && { echo "LEFTOVER llama-$w RUNNING - abort launch"; exit 1; }
done
setsid bash pshape.sh > pshape.log 2>&1 < /dev/null &
echo "LAUNCHED"
