#!/bin/bash
echo "=== spec-dflash (Qwen4-35B + dflash2, exit 0) stdout.log tail ==="
tail -25 /root/benchruns/20261219T131705Z-spec-dflash/stdout.log
echo "=== spec dir listing ==="
ls -la /root/msr1/spec/ | head -15
echo "=== timing lines in spec .err/.out files ==="
grep -a -h -e "per second" -e "eval time" -e "accept" /root/msr1/spec/*.err /root/msr1/spec/*.out 2>/dev/null | head -12
echo "=== lad dir listing ==="
ls -la /root/msr1/lad/ 2>/dev/null | head -10
echo "=== lad-m1-plain stdout tail ==="
tail -12 /root/benchruns/20261219T132556Z-lad-m1-plain/stdout.log
