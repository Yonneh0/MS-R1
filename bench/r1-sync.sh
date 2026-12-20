#!/bin/bash
# r1-sync.sh — keep board llama.cpp on LATEST master + our build-fix commit on top (operator standing rule, 2026-12-19).
# Run on board. Never destroys current branch: works on branch r1-master. Reports drift; cherry-pick conflicts halt loudly.
set -u
set -o pipefail        # pipeline status must reflect git, not tail (audit 2026-12-20)
cd /root/b60/llama.cpp || exit 9
git config user.email agent@r1 2>/dev/null; git config user.name "R1 agent" 2>/dev/null
BEFORE=$(git rev-parse origin/master 2>/dev/null)
fetch_out=$(timeout 300 git fetch origin master 2>&1 | tail -1); fetch_rc=$?
if [ $fetch_rc -ne 0 ]; then
  echo "R1-SYNC-FAIL: fetch rc=$fetch_rc (${fetch_out:-no output}) — stale-ref guard: NOT proceeding"
  exit 78
fi
AFTER=$(git rev-parse origin/master)
if [ -z "$AFTER" ]; then
  echo "R1-SYNC-FAIL: no origin/master ref after fetch — NOT proceeding"
  exit 78
fi
echo "master: ${BEFORE:-none} -> $AFTER"
CUR=$(git rev-parse --abbrev-ref HEAD)
echo "current-branch=$CUR head=$(git log --oneline -1)"
if ! git checkout -B r1-master "$AFTER" 2>&1 | tail -1; then
  echo "R1-SYNC-FAIL: checkout r1-master failed — NOT proceeding"
  exit 78
fi
git cherry-pick bfc82f02 2>&1 | tail -3
if [ -n "$(git status --porcelain)" ]; then
  echo "CONFLICT-HALT: cherry-pick bfc82f02 onto $AFTER conflicted — resolve manually or drop obsolete fix; NOT building."
  git status --porcelain | head -8
  exit 77
fi
echo "R1-SYNC-OK r1-master=$(git log --oneline -1)"
