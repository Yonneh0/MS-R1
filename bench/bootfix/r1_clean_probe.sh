#!/bin/bash
cd /root/b60/llama.cpp || exit 1
echo "=== pre-clean status ==="
git status --porcelain | head -8
echo "=== abort cherry-pick ==="
git cherry-pick --abort 2>&1; echo "abort-exit=$?"
echo "=== post-clean status ==="
git status --porcelain | head -8; echo "(empty above = clean)"
git log --oneline -1
echo "=== bq: what is it ==="
file /root/b60/bq 2>/dev/null; ls -la /root/b60/ | grep -E "^....* .*bq| lad| spec" 
echo "=== bq head ==="
head -60 /root/b60/bq 2>/dev/null || echo "bq not a plain file"
echo "=== lad-arm.sh ==="
cat /root/b60/lad-arm.sh 2>/dev/null | head -80
