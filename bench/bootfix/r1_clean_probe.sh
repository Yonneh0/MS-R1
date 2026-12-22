#!/bin/bash
cd /root/msr1/llama.cpp || exit 1
echo "=== pre-clean status ==="
git status --porcelain | head -8
echo "=== abort cherry-pick ==="
git cherry-pick --abort 2>&1; echo "abort-exit=$?"
echo "=== post-clean status ==="
git status --porcelain | head -8; echo "(empty above = clean)"
git log --oneline -1
echo "=== bq: what is it ==="
file /root/msr1/bq 2>/dev/null; ls -la /root/msr1/ | grep -E "^....* .*bq| lad| spec" 
echo "=== bq head ==="
head -60 /root/msr1/bq 2>/dev/null || echo "bq not a plain file"
echo "=== lad-arm.sh ==="
cat /root/msr1/lad-arm.sh 2>/dev/null | head -80
