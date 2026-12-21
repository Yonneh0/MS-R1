#!/usr/bin/env bash
# strata-ab.sh — first real measurement of the Strata backport on the MS-R1 (arm64).
#
# WHY: `docs/llama-cpp/strata-portability.md` and bench/perf-window-run-sheet.md both state,
# correctly, that NOTHING in the strata backport has ever been benchmarked on this box. This
# script exists to change that sentence into numbers, and it is deliberately honest about what
# it is and is not:
#
#   IT IS   : a paired, interleaved llama-bench A/B of base `8c0c0a61a` vs
#             `feat/strata-backport` (tip 249fd1f82), built with the SAME recipe
#             (bench/r1-build.sh b5: GGML_NATIVE=off + explicit ARM_ARCH — never native
#             detection), on the only model resident on this board (MiniCPM5-1B-Q4_K_M).
#   IT IS NOT: the full run-sheet protocol. No bq wrapper, no greedy-text identity sub-gate,
#             3 pairs instead of >=5. Treat any number it prints as protocol-lite until the
#             run-sheet gates are run.
#
# WHAT ARMS 1-2 COULD NOT MEASURE (kept, because the null is still a result): plain pp/tg with
# no drafter never enters the speculative path, so the cost-model controller — the substantive
# part of this backport — was not executing during those runs. They measure the pool-placement
# work (R1/R7) and nothing else. Arm 3 is the arm that can measure the controller, and it
# refuses to report unless it can show the controller overrode the draft width.
#
# Arm 3 needs a calibration file: run bench/spec-cost-calibrate.sh first. It will not be
# invented here — Strata's published numbers are x86-with-GPU-tier numbers and would describe a
# different machine (docs/llama-cpp/strata-portability.md §0, R2).
set -u
ROOT=${ROOT:-/root/msr1/strata-ab}
FORK_URL=${FORK_URL:-https://github.com/Yonneh0/llamap.cpp}
BRANCH=${BRANCH:-feat/strata-backport}
BASE_SHA=${BASE_SHA:-8c0c0a61a}
MODEL=${MODEL:-/root/models/MiniCPM5-1B-Q4_K_M.gguf}
THREADS=${THREADS:-8}
# A720 cores only (CPU 0,1,6-11) — the placement arm's manual pin, per docs/hardware/R1.md clocks.
A720_RANGE=${A720_RANGE:-0-1,6-11}
RECIPE=(-DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=off
        -DGGML_CPU_ARM_ARCH=armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+memtag+sb+ssbs+predres+pauth
        -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++)
PAIRS=${PAIRS:-3}
LOG=$ROOT/strata-ab.log
mkdir -p "$ROOT/results"
exec >>"$LOG" 2>&1
echo "=== strata-ab start $(date -u +%FT%TZ) host=$(uname -n) kernel=$(uname -r)"

[ -s "$MODEL" ] || { echo "HALT: model $MODEL missing"; exit 2; }

# --- sources ------------------------------------------------------------------
cd "$ROOT" || exit 2
if [ ! -d fork/.git ]; then
  echo "clone $BRANCH $(date -u)"
  git clone --single-branch --branch "$BRANCH" "$FORK_URL" fork || { echo "HALT: clone failed"; exit 3; }
fi
git -C fork fetch --depth=1 origin "$BASE_SHA" 2>/dev/null || true
FORK_REV=$(git -C fork rev-parse HEAD)
# Resolve the base as a commit that is actually present. fetch-by-SHA is not
# guaranteed by every server, so verify instead of assuming FETCH_HEAD exists.
BASE_REV=$(git -C fork rev-parse --verify "${BASE_SHA}^{commit}" 2>/dev/null) \
  || { echo "HALT: base $BASE_SHA is not present in the clone (git -C fork log --oneline | tail)"; exit 4; }
if [ ! -d "$ROOT/base/.git" ] && [ ! -f "$ROOT/base/.git" ]; then
  git -C fork worktree add --detach "$ROOT/base" "$BASE_REV" \
    || { echo "HALT: cannot create base worktree at $BASE_REV"; exit 4; }
fi
BASE_REV=$(git -C base rev-parse HEAD)
echo "base=$BASE_REV"
echo "fork=$FORK_REV"
[ "$BASE_REV" = "$FORK_REV" ] && { echo "HALT: arms are the same commit"; exit 5; }

# --- build (identical recipe both arms; only the source differs) --------------
build() { # build <name>   (source is $ROOT/<name>)
  local name=$1
  local src="$ROOT/$1"
  local bdir="$ROOT/build-$name"
  if [ -x "$bdir/bin/llama-bench" ]; then echo "$name: build present, skipping"; return 0; fi
  echo "$name: configure+build $(date -u)"
  cmake -B "$bdir" -S "$src" "${RECIPE[@]}" 2>&1 | tail -2 || return 6
  cmake --build "$bdir" -j 6 --target llama-bench llama-cli 2>&1 | tail -3 || return 7
  [ -x "$bdir/bin/llama-bench" ] || return 8
  echo "$name: built $(date -u)"
}
build base || { echo "HALT: base build failed rc=$?"; exit 9; }
build fork || { echo "HALT: fork build failed rc=$?"; exit 10; }

# --- smoke: both binaries must actually load the model ------------------------
for n in base fork; do
  timeout 300 "$ROOT/build-$n/bin/llama-bench" -m "$MODEL" -ngl 0 -t 1 -p 8 -n 8 -r 1 -fa 0 \
    > "$ROOT/results/smoke-$n.txt" 2>&1 || { echo "HALT: smoke $n failed"; exit 11; }
  echo "smoke $n ok"
done

# --- interleaved A/B ----------------------------------------------------------
# CSV: pair,arm,threads,cpu_range,pp512,tg128,note
echo "pair,arm,rev,threads,cpu_range,pp_tok_s,tg_tok_s,ts" > "$ROOT/results/ab.csv"
run_arm() { # run_arm <pair> <arm> <rev> <-t N> [extra...]
  local pair=$1 arm=$2 rev=$3; shift 3
  local out="$ROOT/results/ab-$pair-$arm.txt"
  # PREFIX pins the CPU set for the placement arm; llama.cpp has no --cpu-range,
  # so affinity is taskset, applied identically to both arms.
  timeout 1800 ${PREFIX:-} "$ROOT/build-$arm/bin/llama-bench" -m "$MODEL" -ngl 0 -fa 1 \
    -p 512 -n 128 -r 2 "$@" > "$out" 2>&1
  local rc=$?
  # llama-bench markdown table: | model | size | params | backend | threads | fa | test | t/s |
  # The model cell prints "Q4_K - Medium", not "Q4_K_M", so key on the test column.
  local pp tg
  pp=$(awk -F'|' '/pp512/ {gsub(/ /,"",$9); split($9,a,"±"); print a[1]}' "$out" | tail -1)
  tg=$(awk -F'|' '/tg128/ {gsub(/ /,"",$9); split($9,a,"±"); print a[1]}' "$out" | tail -1)
  echo "$pair,$arm,$rev,${THREADS},\"${A720_RANGE}\",${pp:-NA},${tg:-NA},$(date -u +%FT%TZ),rc=$rc" >> "$ROOT/results/ab.csv"
  echo "pair $pair arm $arm pp=${pp:-NA} tg=${tg:-NA}"
}
for p in $(seq 1 "$PAIRS"); do
  echo "--- pair $p $(date -u)"
  # Arm 1: plain, auto placement (both arms identical flags) — the primary A/B.
  run_arm "$p" base "$BASE_REV" -t "$THREADS"
  run_arm "$p" fork "$FORK_REV" -t "$THREADS"
done
# Arm 2: placement arm — the same run pinned to the A720 cores only (taskset), which is
# what the R1/R7 pool policy is supposed to derive automatically. Reported separately;
# never mixed into Arm 1. If fork ≠ base here, the auto policy is doing something; if
# they match, report the placement-arm negative the run sheet pre-registered.
for p in 1 2; do
  PREFIX="taskset -c $A720_RANGE" run_arm "P$p" base "$BASE_REV" -t "$THREADS"
  PREFIX="taskset -c $A720_RANGE" run_arm "P$p" fork "$FORK_REV" -t "$THREADS"
done

# --- Arm 3: speculative — the only arm that can see the controller -----------------------
# ngram-mod drafts without needing a second model, which is what makes this measurable with the
# one GGUF on this board. n_min/n_max are set explicitly because the shipped defaults are 48/64
# and the controller clamps its window to [1, SPEC_COST_K_MAX=16] — leaving them at default
# would pin every round to one depth and silently reduce the search to a no-op.
# GATE: a run with no "spec-cost:" line did not exercise the controller. That is reported as a
# gate failure and never written as a throughput pair.
CAL=${CAL:-$ROOT/spec-cost.env}
SPEC_N_MIN=${SPEC_N_MIN:-1}
SPEC_N_MAX=${SPEC_N_MAX:-8}
run_spec() { # run_spec <pair> <arm> <rev>
  local pair=$1 arm=$2 rev=$3
  local out="$ROOT/results/spec-$pair-$arm.txt"
  # shellcheck disable=SC2046
  timeout 1800 env $(grep -v '^#' "$CAL" | tr '\n' ' ') \
    "$ROOT/build-$arm/bin/llama-bench" -m "$MODEL" -ngl 0 -fa 1 -t "$THREADS" \
    -p 512 -n 128 -r 2 \
    --spec-type ngram-mod --spec-ngram-mod-n-min "$SPEC_N_MIN" --spec-ngram-mod-n-max "$SPEC_N_MAX" \
    > "$out" 2>&1
  local rc=$?
  local hits; hits=$(grep -c 'spec-cost:' "$out" 2>/dev/null || true)
  local pp tg
  pp=$(awk -F'|' '/pp512/ {gsub(/ /,"",$9); split($9,a,"±"); print a[1]}' "$out" | tail -1)
  tg=$(awk -F'|' '/tg128/ {gsub(/ /,"",$9); split($9,a,"±"); print a[1]}' "$out" | tail -1)
  if [ "${hits:-0}" -eq 0 ]; then
    echo "GATE FAIL pair $pair arm $arm: no 'spec-cost:' override line in $out (rc=$rc)."
    echo "           The controller did not run — this arm measured nothing. Not recorded as a pair."
    return 12
  fi
  echo "spec-$pair,$arm,$rev,${THREADS},ngram-mod ${SPEC_N_MIN}-${SPEC_N_MAX},${pp:-NA},${tg:-NA},$(date -u +%FT%TZ),rc=$rc,override_lines=$hits" >> "$ROOT/results/spec.csv"
  echo "spec pair $pair arm $arm pp=${pp:-NA} tg=${tg:-NA} overrides=$hits"
}

if [ ! -s "$CAL" ]; then
  echo "Arm 3 SKIPPED: no calibration at $CAL — run bench/spec-cost-calibrate.sh."
  echo "  (Skipping beats guessing: an uncalibrated controller returns passthrough, so a run"
  echo "   without it would be an A/B of identical behaviour wearing a speculative flag.)"
elif ! "$ROOT/build-fork/bin/llama-bench" --help 2>&1 | grep -q -- '--spec-type'; then
  echo "Arm 3 SKIPPED: this llama-bench has no --spec-type; the spec path is unreachable."
else
  echo "arm 3 calibration: $(grep -v '^#' "$CAL" | tr '\n' ' ')"
  echo "spec,pair,arm,rev,threads,spec,n_tok_s,tg_tok_s,ts,note" > "$ROOT/results/spec.csv"
  for p in 1 2 3; do
    echo "--- spec pair $p $(date -u)"
    run_spec "$p" base "$BASE_REV" || true
    run_spec "$p" fork "$FORK_REV" || true
  done
fi

echo "=== strata-ab DONE $(date -u +%FT%TZ)"
echo "RESULTS (placement/plain):"; cat "$ROOT/results/ab.csv"
[ -s "$ROOT/results/spec.csv" ] && { echo "RESULTS (speculative):"; cat "$ROOT/results/spec.csv"; }
