#!/bin/bash
echo "=== llama-cli draft/spec flags ==="
/root/msr1/build-b1/bin/llama-cli --help 2>&1 | grep -iE "draft|spec" | head -20
echo "=== prior dflash cmds in registry ==="
grep -h "dflash" /root/benchruns/registry.jsonl 2>/dev/null | head -4 | sed 's/.*"cmd":"//; s/","pre.*//'
echo "=== sample timing lines from a dflash run ==="
grep -a -e "tokens per second" -e "accept" /root/benchruns/20261219T132609Z-lad-m1-dflash/stdout.log 2>/dev/null | head -8
echo "=== sample timing lines from a plain run ==="
grep -a -e "tokens per second" /root/benchruns/20261219T132633Z-lad-m2-plain/stdout.log 2>/dev/null | head -4
echo "=== mem / current procs ==="
free -g | head -2
pgrep -x llama-cli; pgrep -x llama-server; echo "procs-checked"
echo "=== bq status ==="
/root/msr1/bq status
echo "=== opencl-audit tail ==="
tail -5 /root/msr1/opencl-audit.sh
