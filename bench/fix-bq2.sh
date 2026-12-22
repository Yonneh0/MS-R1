#!/bin/bash
# fix-bq2.sh — bq exit-awareness: crashed runs must never report "valid". Then invalidate the five known bogus runs.
set -e
python3 - <<'EOF'
p="/root/msr1/bq"; s=open(p).read()
old='st=valid; [ -s "$dir/monitor.log" ] && st=suspect'
assert old in s, "pattern not found"
s=s.replace(old,'st=valid; [ "$rc" -ne 0 ] && st=failed; [ -s "$dir/monitor.log" ] && st=suspect')
open(p,"w").write(s); print("bq exit-aware patch OK")
EOF
bash -n /root/msr1/bq && echo bq-syntax-ok
for r in 20261219T132609Z-lad-m1-dflash 20261219T132621Z-lad-m1-mtp; do
  /root/msr1/bq invalidate "$r" "crashed during model load; valid-flag pre-exit-check hole (CORRECTIONS H9)" || true
done
for r in 20261219T131621Z-spec-plain 20261219T131643Z-spec-mtp 20261219T131705Z-spec-dflash; do
  /root/msr1/bq invalidate "$r" "hollow captured log (rc only; real output outside bq stdout) - superseded by re-runs (CORRECTIONS H9)" || true
done
echo BQ2-DONE
