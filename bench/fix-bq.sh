#!/bin/bash
set -e
python3 - <<'EOF'
p="/root/msr1/bq"; s=open(p).read()
old='f="$(( LOAD_FACTOR * 200 / 100 ))"'
assert old in s, "pattern not found"
s=s.replace(old,'f="$LOAD_FACTOR"').replace("n*(f/100)*2","n*f*2")
open(p,"w").write(s); print("bq patched")
EOF
bash -n /root/msr1/bq && echo bq-syntax-ok
