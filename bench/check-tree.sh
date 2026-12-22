#!/bin/bash
# check-tree.sh — ancestry verification for hunt-1 critical SHAs + flag presence, then dflash n-max 3 rerun.
cd /root/msr1/llama.cpp || exit 9
echo "HEAD: $(git log --oneline -1)"
git fetch origin --quiet 2>&1 | tail -1
for c in d521ac5 6d44fea f35cbcac; do
  if git cat-file -t "$c" >/dev/null 2>&1; then
    if git merge-base --is-ancestor "$c" HEAD 2>/dev/null; then echo "$c ANCESTOR-YES"; else echo "$c present-but-NOT-in-tree"; fi
  else echo "$c OBJECT-ABSENT"; fi
done
B=/root/msr1/build-b1/bin/llama-cli
echo "ple-flag=$($B --help 2>&1 | grep -c -- '--ple ')"
echo "attn_input-strings=$(strings /root/msr1/build-b1/bin/llama-server | grep -c attn_input)"
echo "TREE-CHECK-DONE"
/root/msr1/bq run spec-dflash-n3 -- /root/msr1/spec-arm.sh dflash-n3 -md /root/msr1/models/dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 3
echo "RC-n3=$?"
grep -e Generation /root/msr1/spec/dflash-n3.out
