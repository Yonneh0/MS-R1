#!/bin/bash
# spec-chain.sh — plain identity baseline, then MTP, then DFlash2; each bq-guarded.
set -u
cd /root/b60
echo "SPEC-CHAIN start $(date -u)"
/root/b60/bq run spec-plain -- /root/b60/spec-arm.sh plain; echo "RC-plain=$?"
/root/b60/bq run spec-mtp -- /root/b60/spec-arm.sh mtp --spec-type draft-mtp --spec-draft-n-max 3; echo "RC-mtp=$?"
/root/b60/bq run spec-dflash -- /root/b60/spec-arm.sh dflash -md /root/b60/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-dflash=$?"
echo "== identity diffs (empty=identical) =="
diff /root/b60/spec/plain.out /root/b60/spec/mtp.out > /root/b60/spec/id-mtp.diff 2>&1; echo "DIFF-mtp=$(wc -c < /root/b60/spec/id-mtp.diff) bytes"
diff /root/b60/spec/plain.out /root/b60/spec/dflash.out > /root/b60/spec/id-dflash.diff 2>&1; echo "DIFF-dflash=$(wc -c < /root/b60/spec/id-dflash.diff) bytes"
echo "SPEC-CHAIN-DONE $(date -u)"
