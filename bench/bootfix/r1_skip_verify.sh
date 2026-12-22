#!/bin/bash
cd /root/msr1/llama.cpp || exit 1
echo "=== is 6d44fea7 an ancestor of HEAD(e010ee1)? ==="
git merge-base --is-ancestor 6d44fea7 HEAD && echo "YES-ancestor" || echo "NOT-ancestor"
echo "=== which commits touched the attn decl / kv_rows in base history ==="
git log --oneline -S llama_set_embeddings_layer_inp_attn HEAD -- src/llama-ext.h | head -5
git log --oneline -S llama_uses_kv_rows HEAD -- src/llama-ext.h | head -5
echo "=== recent base history ==="
git log --oneline -8 HEAD
echo "=== skip the empty pick ==="
git cherry-pick --skip
echo "skip-exit=$?"
git status --porcelain | head -5
git log --oneline -2
echo "=== d521ac5 summary ==="
git show --stat --oneline d521ac5 | head -40
