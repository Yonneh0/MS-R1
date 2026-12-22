#!/bin/bash
set -e
cd /root/msr1/llama.cpp

echo "=== HEAD original region (for reference) ==="
git show HEAD:src/llama-ext.h | sed -n '33,44p'

# Remove conflict markers, keeping BOTH sides (ours: llama_uses_kv_rows decl; theirs: new decl added below)
sed -i -e '/^<<<<<<< /d' -e '/^=======$/d' -e '/^>>>>>>> /d' src/llama-ext.h

echo "=== remaining markers (must be empty) ==="
grep -n '<<<<<<<\|=======\|>>>>>>>' src/llama-ext.h || echo "NONE"

echo "=== resolved region ==="
sed -n '30,52p' src/llama-ext.h

git add src/llama-ext.h
GIT_EDITOR=true git cherry-pick --continue
echo "=== continue exit: $? ==="
git log --oneline -2
git status --porcelain | head -5
echo "=== verify both decls present ==="
grep -n "llama_uses_kv_rows\|llama_set_embeddings_layer_inp_attn" src/llama-ext.h
