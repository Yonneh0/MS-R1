#!/bin/bash
# ladder-minicpm.sh — canary-first ladder: prove spec-decode machinery on MiniCPM5 (seconds to load), BEFORE any Qwen4 spec claims.
set -u
mkdir -p /root/b60/lad
exec >> /root/b60/ladder.out 2>&1
M1=/root/b60/models/MiniCPM5-1B-Q4_K_M.gguf
M2=/root/b60/models/MiniCPM5-2B-Q4_K_M.gguf
DR=/root/b60/models/dflash2-f16.gguf
echo "LADDER start $(date -u)"
/root/b60/bq run lad-m1-plain  -- /root/b60/lad-arm.sh m1-plain  "$M1"; echo "RC-m1-plain=$?"
/root/b60/bq run lad-m1-dflash -- /root/b60/lad-arm.sh m1-dflash "$M1" -md "$DR" --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-m1-dflash=$?"
/root/b60/bq run lad-m1-mtp    -- /root/b60/lad-arm.sh m1-mtp    "$M1" --spec-type draft-mtp --spec-draft-n-max 3; echo "RC-m1-mtp=$?"
/root/b60/bq run lad-m2-dflash -- /root/b60/lad-arm.sh m2-dflash "$M2" -md "$DR" --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-m2-dflash=$?"
diff /root/b60/lad/m1-plain.out /root/b60/lad/m1-dflash.out > /root/b60/lad/id-m1-dflash.diff 2>&1
echo "DIFF-m1-dflash=$(wc -c < /root/b60/lad/id-m1-dflash.diff) bytes"
echo "LADDER-DONE $(date -u)"
