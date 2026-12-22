#!/bin/bash
echo "=== bq rest of script (run subcommand) ==="
sed -n '60,220p' /root/msr1/bq
echo "=== spec-arm.sh ==="
cat /root/msr1/spec-arm.sh
echo "=== models present ==="
ls -la /root/msr1/models/ | grep -iE 'qwen4|dflash' 
echo "=== opencl-audit.sh head ==="
head -50 /root/msr1/opencl-audit.sh
echo "=== benchruns dir ==="
ls /root/benchruns 2>/dev/null | head -10
echo "=== sample .out with Prompt/Generation line ==="
grep -rl "Prompt:" /root/benchruns 2>/dev/null | head -3
