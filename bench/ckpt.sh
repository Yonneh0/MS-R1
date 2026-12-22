#!/bin/bash
# impl10 pre-reboot checkpoint: stamp STATE10.txt with board clock, kill temp logger
cd /root/msr1 || exit 1
T=$(date -u +%H:%M)
sed -i "1s|^.*|STATE ${T} UTC (impl10 checkpoint before reboot)|" STATE10.txt
for p in $(pgrep -f templog.sh); do kill "$p" 2>/dev/null; done
sleep 1
echo "=== templog check ==="
if pgrep -af templog.sh; then echo STILL_RUNNING; else echo NO_TEMPLOG_RUNNING; fi
echo "=== canary check ==="
if pgrep -af canary.sh; then echo CANARY_RUNNING; else echo NO_CANARY; fi
echo "=== STATE10 head ==="
head -2 STATE10.txt
echo CKPT_DONE