#!/bin/bash
# spec-chain2.sh — gated + self-logging spec chain. Waits for quiet load, survives bq refusals, never exits before measurement.
set -u
mkdir -p /root/msr1/spec
exec >> /root/msr1/spec-chain2.out 2>&1
echo "CHAIN2 start $(date -u)"
i=0
while [ $i -lt 90 ]; do
  l=$(awk '{print int($1)}' /proc/loadavg); p=$(pgrep -c llama-bench || true); c=$(pgrep -c llama-cli || true)
  [ "$l" -lt 3 ] && [ "${p:-0}" -eq 0 ] && [ "${c:-0}" -eq 0 ] && break
  sleep 20; i=$((i+1))
done
echo "CHAIN2 gate: load1=$l bench=$p cli=$c polls=$i $(date -u)"
/root/msr1/bq run spec-plain -- /root/msr1/spec-arm.sh plain; echo "RC-plain=$?"
/root/msr1/bq run spec-mtp -- /root/msr1/spec-arm.sh mtp --spec-type draft-mtp --spec-draft-n-max 3; echo "RC-mtp=$?"
/root/msr1/bq run spec-dflash -- /root/msr1/spec-arm.sh dflash -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-dflash=$?"
diff /root/msr1/spec/plain.out /root/msr1/spec/mtp.out > /root/msr1/spec/id-mtp.diff 2>&1; echo "DIFF-mtp=$(wc -c < /root/msr1/spec/id-mtp.diff) bytes"
diff /root/msr1/spec/plain.out /root/msr1/spec/dflash.out > /root/msr1/spec/id-dflash.diff 2>&1; echo "DIFF-dflash=$(wc -c < /root/msr1/spec/id-dflash.diff) bytes"
echo "CHAIN2-DONE $(date -u)"
