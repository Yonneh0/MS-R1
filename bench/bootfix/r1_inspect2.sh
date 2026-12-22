#!/bin/bash
cd /root/msr1/llama.cpp || exit 1
echo "=== 6d44fea7 diff on src/llama-ext.h ==="
git show 6d44fea7 -- src/llama-ext.h
echo "=== does parent of 6d44fea7 have llama_uses_kv_rows in llama-ext.h? ==="
git show 6d44fea7^:src/llama-ext.h | grep -n "kv_rows" || echo "NOT IN PARENT"
echo "=== usages of llama_uses_kv_rows in working tree ==="
grep -rn "llama_uses_kv_rows" src/ tools/ common/ examples/ include/ 2>/dev/null | head -30
echo "=== usages in 6d44fea7 tree ==="
git grep -n "llama_uses_kv_rows" 6d44fea7 -- | head -30
echo "=== full conflict region with line numbers ==="
sed -n '25,55p' src/llama-ext.h
