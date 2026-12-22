#!/bin/bash
# relaunch temp logger + canary matrix, fully detached (survives ssh disconnect)
cd /root/msr1 || exit 1
cp -f canary_out.txt canary_out_partial1.txt 2>/dev/null
setsid --fork bash templog.sh </dev/null >templog2.txt 2>&1
setsid --fork bash canary.sh </dev/null >canary_out.txt 2>&1
sleep 1
echo "TEMPLOG_PID=$(pgrep -f 'bash templog.sh' | head -1)"
echo "CANARY_PID=$(pgrep -f 'bash canary.sh' | head -1)"
echo RESUME_LAUNCHED