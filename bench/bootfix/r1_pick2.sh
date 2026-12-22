#!/bin/bash
cd /root/msr1/llama.cpp || exit 1
echo "=== is d521ac5 an ancestor of HEAD? ==="
git merge-base --is-ancestor d521ac5 HEAD && echo "YES-ancestor" || echo "NOT-ancestor"
echo "=== does HEAD tree already contain top-k-mask.cu? ==="
git ls-tree HEAD ggml/src/ggml-cuda/ | grep -i "top-k" || echo "no top-k-mask in HEAD tree"
echo "=== cherry-pick d521ac5 ==="
git cherry-pick d521ac5 2>&1
echo "PICK2_EXIT=$?"
echo "=== status ==="
git status --porcelain | head -20
