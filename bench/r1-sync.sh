#!/bin/bash
# r1-sync.sh — keep board llama.cpp on LATEST master + our build-fix commit on top (operator standing rule, 2026-12-19).
# Run on board. Never destroys current branch: works on branch r1-master. Reports drift; cherry-pick conflicts halt loudly.
set -u
cd /root/b60/llama.cpp || exit 9
git config user.email agent@r1 2>/dev/null; git config user.name "R1 agent" 2>/dev/null
BEFORE=$(git rev-parse origin/master 2>/dev/null)
timeout 300 git fetch origin master 2>&1 | tail -1
AFTER=$(git rev-parse origin/master)
echo "master: ${BEFORE:-none} -> $AFTER"
CUR=$(git rev-parse --abbrev-ref HEAD)
echo "current-branch=$CUR head=$(git log --oneline -1)"
git checkout -B r1-master "$AFTER" 2>&1 | tail -1
git cherry-pick bfc82f02 2>&1 | tail -3
if [ -n "$(git status --porcelain)" ]; then
  echo "CONFLICT-HALT: cherry-pick bfc82f02 onto $AFTER conflicted — resolve manually or drop obsolete fix; NOT building."
  git status --porcelain | head -8
  exit 77
fi
echo "R1-SYNC-OK r1-master=$(git log --oneline -1)"
