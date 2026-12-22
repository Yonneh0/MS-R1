#!/bin/bash
# ladder-minicpm.sh — canary-first ladder: prove spec-decode machinery on MiniCPM5 (seconds to load), BEFORE any Qwen4 spec claims.
set -u
mkdir -p /root/msr1/lad
exec >> /root/msr1/ladder.out 2>&1
# Model paths were under the retired /root/b60 -> /root/msr1 root. The serve standard puts
# models in /srv/models/<family>/ (docs/services.md), so these are overridable rather than
# fixed; the defaults below are the historical layout, not a claim that the files exist.
M1="${M1:-/root/msr1/models/MiniCPM5-1B-Q4_K_M.gguf}"
M2="${M2:-/root/msr1/models/MiniCPM5-2B-Q4_K_M.gguf}"
DR="${DR:-/root/msr1/models/dflash2-f16.gguf}"
echo "LADDER start $(date -u)"
/root/msr1/bq run lad-m1-plain  -- /root/msr1/lad-arm.sh m1-plain  "$M1"; echo "RC-m1-plain=$?"
/root/msr1/bq run lad-m1-dflash -- /root/msr1/lad-arm.sh m1-dflash "$M1" -md "$DR" --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-m1-dflash=$?"
/root/msr1/bq run lad-m1-mtp    -- /root/msr1/lad-arm.sh m1-mtp    "$M1" --spec-type draft-mtp --spec-draft-n-max 3; echo "RC-m1-mtp=$?"
/root/msr1/bq run lad-m2-dflash -- /root/msr1/lad-arm.sh m2-dflash "$M2" -md "$DR" --spec-type draft-dflash2 --spec-draft-n-max 7; echo "RC-m2-dflash=$?"
diff /root/msr1/lad/m1-plain.out /root/msr1/lad/m1-dflash.out > /root/msr1/lad/id-m1-dflash.diff 2>&1
echo "DIFF-m1-dflash=$(wc -c < /root/msr1/lad/id-m1-dflash.diff) bytes"
echo "LADDER-DONE $(date -u)"
