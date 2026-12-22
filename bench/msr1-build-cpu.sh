#!/bin/sh
# msr1-build-cpu.sh -- build the llama.cpp engine for R1's CPU serve lane, AS THE llama USER.
# Deployed copy: /usr/local/sbin/msr1-build-cpu.sh (0755 root; world-readable so uid 999
# can execute it from its own home). Invoke it detached as:
#   systemd-run --unit=msr1-build-cpu --uid=999 --gid=996 /usr/local/sbin/msr1-build-cpu.sh
# (systemd-run is used instead of "su -c" because the llama account is nologin by design --
#  docs/services.md: useradd -r -m -d /home/<backend> -s /usr/sbin/nologin.)
#
# WHY THIS SCRIPT EXISTS AT ALL
# bench/r1-build.sh is the earlier driver for this board. It is not usable here: it gates on
# /root/msr1/pshape.out and /root/msr1/needle/verdict.txt -- those two ARTIFACTS are absent on R1
# under either root, which is a different claim from "the root does not exist": the former board
# root /root/b60 is gone (it was named after the R9 host's Arc Pro B60 cards), while the live
# /root/msr1/ exists and carries bench/ and logs/ only (measured 2026-12-22 05:14 UTC).
# It hard-refuses anything but branch
# r1-master, and its own comment says the recipe was "UNRUN pending a board window ... staged
# only". So this is the first real run of the recipe, and its first output is evidence.
#
# ARCH STRING -- measured, not inherited
# r1-build.sh passed +memtag+predres+pauth. /proc/cpuinfo on this SoC (grep Features,
# 2026-12-22 05:28 UTC) reports: sve sve2 svei8mm svebf16 i8mm asimddp(dotprod) bf16 fphp
# asimdhp asimdfhm fp16fml-class crypto(aes sha1 sha2 sha3 sha512 sm3 sm4) atomics(lse)
# rcpc/lrcpc uscat ssbs sb dit flagm flagm2 paca pacg bti afp wfxt. There is NO "mte"
# feature, so +memtag was dropped: it asks gcc to allow memory-tagging instructions this
# silicon cannot execute. +pauth was dropped because ARMv9.0-a already requires FEAT_PAuth.
# +predres was dropped because it is not reported here and is not a gcc-12 accepted token
# on this toolchain; if it is wanted, prove it with a probe first, do not inherit it.
# GGML_NATIVE=off is kept from the prior recipe deliberately (upstream native detection
# mis-reads this big.LITTLE part); the arch list is the contract instead.
set -e

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
REPO=${REPO:-/home/llama/llama.cpp}
BUILD=${BUILD:-$REPO/build-cpu}
WANT=${WANT:-ea4b00cafa9ab52efa2a626dfe2973fd054908d7}
ARCH=${ARCH:-armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+sb+ssbs}
JOBS=${JOBS:-10}
LOG=${LOG:-/home/llama/logs/build-cpu.log}

mkdir -p "$(dirname "$LOG")"
exec 3>>"$LOG"
say() { printf '%s build-cpu %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >&3; printf '%s\n' "$*"; }

cd "$REPO"

# The tree arrived as a git bundle from X1 (no WAN on this box). Cloning a bundle leaves HEAD
# on a missing ref -- "warning: remote HEAD refers to nonexistent ref, unable to checkout" --
# so the branch has to be materialised before anything else. This also fixes the ownership:
# everything below runs as uid 999, which owns the repo, so root's "dubious ownership"
# refusal never comes into play and no safe.directory exception is needed.
git checkout feat/strata-backport 2>&3 || git checkout -b feat/strata-backport origin/feat/strata-backport 2>&3
git reset --hard "$WANT" 2>&3
head_now=$(git rev-parse HEAD)
[ "$head_now" = "$WANT" ] || { say "HALT HEAD=$head_now WANT=$WANT"; exit 88; }
say "HEAD ok $head_now ($(git rev-parse --abbrev-ref HEAD)) as uid=$(id -u) jobs=$JOBS arch=$ARCH"

# NO WAN, STATED AS CMAKE FLAGS, NOT AS TRUST.
# First run of this script (2026-12-22 05:32 UTC) reached the internet on its own, which
# this box must not do:
#   -- UI: downloading from b13150: https://huggingface.co/buckets/ggml-org/llama-ui/resolve/b13150/dist.tar.gz
#   -- UI: download dist.tar.gz.sha256 from b13150 failed: "HTTP response code said error"
#   -- UI: HF download succeeded, stamp updated (ggml-org/llama-ui|b13150, resolved: latest)
# The culprit is LLAMA_USE_PREBUILT_UI, which defaults ON and fetches the chat-UI bundle
# into <build>/ui/ even with LLAMA_UI_HUGGING_FACE=OFF. That is a web-fetched asset baked
# into a serving binary, resolved to "latest", so it is both a policy breach and an
# unpinned dependency. It is disabled explicitly here; do not remove the flags to "match
# upstream defaults". The build tree that had been fetched into was wiped and rebuilt.
#
# LLAMA_CURL=OFF: this is a CPU serve box with no reason for the engine to pull URLs, and
# libcurl's dev package is not guaranteed here. Make it an explicit contract, not a
# configure-time surprise.
cmake -B "$BUILD" -S "$REPO" \
  -DCMAKE_BUILD_TYPE=Release \
  -DGGML_NATIVE=off \
  -DGGML_CPU_ARM_ARCH="$ARCH" \
  -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ \
  -DLLAMA_CURL=OFF \
  -DLLAMA_USE_PREBUILT_UI=OFF \
  -DLLAMA_BUILD_UI=OFF 2>&3
say "configure-exit=$?"

cmake --build "$BUILD" -j "$JOBS" --target llama-server llama-cli llama-bench 2>&3
rc=$?
say "build-exit=$rc"
[ $rc -eq 0 ] || exit $rc

ls -l "$BUILD/bin/llama-server" "$BUILD/bin/llama-cli" "$BUILD/bin/llama-bench" 2>&3
# The flag surface moves between builds (docs/services.md gotcha: --mlock/--no-mmap became
# -lm/--load-mode). Dump it so the door is written from this binary, not from memory.
"$BUILD/bin/llama-server" --help >"$BUILD/llama-server-help.txt" 2>&1 || true
say "help-dump=$BUILD/llama-server-help.txt lines=$(wc -l <"$BUILD/llama-server-help.txt")"
say "BUILD-CPU-DONE"
