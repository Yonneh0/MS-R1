#!/bin/bash
# spec-chain.sh — plain identity baseline, then MTP, then DFlash2; each bq-guarded.
set -u
cd /root/msr1
echo "SPEC-CHAIN start $(date -u)"
/root/msr1/bq run spec-plain -- /root/msr1/spec-arm.sh plain; echo "RC-plain=$?"
/root/msr1/bq run spec-mtp -- /root/msr1/spec-arm.sh mtp --spec-type draft-mtp --spec-draft-n-max 3; echo "RC-mtp=$?"
/root/msr1/bq run spec-dflash -- /root/msr1/spec-arm.sh dflash -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-dflash=$?"
echo "== identity diffs (empty=identical) =="
diff /root/msr1/spec/plain.out /root/msr1/spec/mtp.out > /root/msr1/spec/id-mtp.diff 2>&1; echo "DIFF-mtp=$(wc -c < /root/msr1/spec/id-mtp.diff) bytes"
diff /root/msr1/spec/plain.out /root/msr1/spec/dflash.out > /root/msr1/spec/id-dflash.diff 2>&1; echo "DIFF-dflash=$(wc -c < /root/msr1/spec/id-dflash.diff) bytes"
echo "SPEC-CHAIN-DONE $(date -u)"
