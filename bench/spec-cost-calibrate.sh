#!/usr/bin/env bash
# spec-cost-calibrate.sh — measure the LLAMA_SPEC_COST_* anchors for THIS board, model and drafter.
#
# WHY: the Strata depth controller will not answer until it is calibrated (uncalibrated is a
# deliberate passthrough, k = -1). The first A/B of this backport therefore measured nothing at
# all — and the fix is not to invent anchors. Strata's own numbers were measured on x86 desktops
# with GPU-attached tiers (docs/llama-cpp/strata-portability.md §0, R2); reusing them here would
# produce a number that describes a different machine. Everything this script writes is a
# measurement, with the command that produced it recorded in the file.
#
# Model of a round, for a DENSE model drafted by ngram_mod:
#     step_ms(k) = DENSE_MS + k * DRAFT_MS          (cpu_moe = 0 structurally, sync = 0)
# so the decision is DENSE_MS vs DRAFT_MS and nothing else.
#
# Refuses rather than guesses:
#   * no llama-bench / no model / no timer source          -> HALT
#   * model turns out to have expert tensors               -> HALT (no all-experts-miss measure yet)
#   * tg throughput does not parse                         -> HALT
# Outputs $OUT (default /root/msr1/strata-ab/spec-cost.env), which bench/strata-ab.sh's spec arm
# sources. Re-run it after any change to model, thread count, drafter, or governor settings.
set -u
ROOT=${ROOT:-/root/msr1/strata-ab}
BIN=${BIN:-$ROOT/build-fork/bin}
SRC=${SRC:-$ROOT/fork}
MODEL=${MODEL:-/root/models/MiniCPM5-1B-Q4_K_M.gguf}
THREADS=${THREADS:-8}
NGRAM_N=${NGRAM_N:-24}          # = ngram_mod's n_match, the lookup length it is built with
NGRAM_SIZE=${NGRAM_SIZE:-4194304}  # = the hard-coded 4*1024*1024 table in the impl constructor
TG_TOKENS=${TG_TOKENS:-512}
TG_REPEATS=${TG_REPEATS:-5}
DRAFT_CPP=${DRAFT_CPP:-/root/msr1/bench/ngram-draft-cost.cpp}
OUT=${OUT:-$ROOT/spec-cost.env}
LOG=${LOG:-$ROOT/spec-cost-calibrate.log}

mkdir -p "$ROOT"
exec >>"$LOG" 2>&1
echo "=== spec-cost-calibrate start $(date -u +%FT%TZ) host=$(uname -n) kernel=$(uname -r)"

[ -x "$BIN/llama-bench" ] || { echo "HALT: $BIN/llama-bench missing (build an arm first)"; exit 2; }
[ -s "$MODEL" ]            || { echo "HALT: model $MODEL missing"; exit 3; }
[ -s "$DRAFT_CPP" ]        || { echo "HALT: $DRAFT_CPP missing (upload bench/ngram-draft-cost.cpp)"; exit 4; }
[ -s "$SRC/common/ngram-mod.cpp" ] || { echo "HALT: $SRC/common/ngram-mod.cpp missing"; exit 5; }

# --- is the MoE term really zero? ---------------------------------------------------------
# A dense model has no expert tensors, so cpu_all_miss_ms is structurally 0 rather than 0 by
# assumption. Expert tensors are named ffn_{up,down,gate}_exp.<i>.weight in GGUF, which survives
# in the metadata section; if any appear we STOP, because the MoE floor term would then need its
# own measurement (bench/moe-floor.sh, not written).
N_EXPERT=$(strings -n 8 "$MODEL" 2>/dev/null | grep -cE 'ffn_(up|down|gate)_exp[.]' || true)
echo "expert-tensor names found in $MODEL: ${N_EXPERT:-0}"
if [ "${N_EXPERT:-0}" != "0" ]; then
  echo "HALT: this model has expert tensors; the all-experts-miss term is not measured by this script."
  echo "      Do not set CPU_ALL_MISS_MS=0 for it — measure the floor instead."
  exit 6
fi

# --- DRAFT_MS: ngram lookup cost, standalone, on this core pool ---------------------------
g++ -O2 -std=c++17 -I "$SRC/common" "$DRAFT_CPP" "$SRC/common/ngram-mod.cpp" \
    -o "$ROOT/ngram-draft-cost" || { echo "HALT: draft-cost timer failed to compile"; exit 7; }
DC=$("$ROOT/ngram-draft-cost" "$NGRAM_N" "$NGRAM_SIZE" 3)
echo "$DC"
DRAFT_MS=$(printf '%s\n' "$DC" | sed -n 's/^LLAMA_SPEC_COST_DRAFT_MS=//p' | tail -1)
DRAFT_US=$(printf '%s\n' "$DC" | sed -n 's/^DRAFT_US_PER_TOKEN=//p' | tail -1)
case "$DRAFT_MS" in
  ''|*[!0-9.]*) echo "HALT: no DRAFT_MS parsed from the timer"; exit 8 ;;
esac
if [ "$(awk -v x="$DRAFT_MS" 'BEGIN { print (x > 0) ? 1 : 0 }')" != "1" ]; then
  echo "HALT: DRAFT_MS not > 0 ($DRAFT_MS) — the timer measured nothing"
  exit 9
fi

# --- DENSE_MS: one plain decode step, no speculation --------------------------------------
TGOUT=$ROOT/results/calibrate-tg.txt
mkdir -p "$ROOT/results"
timeout 1800 "$BIN/llama-bench" -m "$MODEL" -ngl 0 -fa 1 -t "$THREADS" \
    -p 0 -n "$TG_TOKENS" -r "$TG_REPEATS" --spec-type none > "$TGOUT" 2>&1
echo "tg run rc=$?"
TG_TPS=$(awk -F'|' '/tg/ {gsub(/ /,"",$9); split($9,a,"±"); if (a[1] != "") v=a[1]} END {print v}' "$TGOUT")
case "$TG_TPS" in
  ''|*[!0-9.]*) echo "HALT: could not parse tg t/s from $TGOUT"; tail -20 "$TGOUT"; exit 10 ;;
esac
DENSE_MS=$(awk -v t="$TG_TPS" 'BEGIN { if (t <= 0) { print "bad"; exit } printf "%.6f", 1000.0 / t }')
[ "$DENSE_MS" = "bad" ] && { echo "HALT: tg t/s <= 0"; exit 11; }

# --- is the cost model even a decision here? ---------------------------------------------
# The controller compares rates: E[tokens](k) / (DENSE + k*DRAFT). If DRAFT is ~0 relative to
# DENSE the denominator is flat in k, E[tokens] only grows, and the best depth is ALWAYS k_max
# — a model with nothing to choose. Measured on X1 an ngram lookup is ~4.7e-5 ms against a
# ~16 ms decode step, four orders of magnitude down. That is a property of lookup drafting,
# not of the controller: with ngram_mod the only free variable is acceptance, which the
# adaptive width already estimates. A discriminating measurement needs a drafter that costs
# real time — draft-simple, i.e. a second (draft) GGUF. Reported, not silently benchmarked.
RATIO=$(awk -v d="$DENSE_MS" -v r="$DRAFT_MS" 'BEGIN { printf "%.1f", d / r }')
echo "DENSE_MS/DRAFT_MS = $RATIO"
if [ "$(awk -v x="$RATIO" 'BEGIN { print (x > 1000) ? 1 : 0 }')" = "1" ]; then
  echo "NOTE: drafting is ~${RATIO}x cheaper than a decode step. The controller will answer"
  echo "      k_max whenever acceptance is non-zero and 0 when it is not; this A/B is therefore"
  echo "      a check that it does not regress, not a demonstration that it chooses well."
  echo "      For a discriminating arm, calibrate draft-simple with a draft model."
fi

# --- write the calibration ---------------------------------------------------------------
{
  echo "# spec-cost.env — measured on $(uname -n) $(date -u +%FT%TZ), kernel $(uname -r)"
  echo "# model=$MODEL threads=$THREADS drafter=ngram_mod(n=$NGRAM_N,size=$NGRAM_SIZE)"
  echo "# DENSE_MS  = 1000 / tg_tps, tg${TG_TOKENS} x${TG_REPEATS}, --spec-type none  (=> $TG_TPS t/s)"
  echo "#             one plain decode step. Flat ratios, so step_ms(0) is this number."
  echo "# CPU_ALL_MISS_MS = 0 because no expert tensors were found in the model"
  echo "#             (structurally absent, not assumed: $N_EXPERT matches)."
  echo "# DRAFT_MS  = ngram lookup only, best of 3, $DRAFT_US us/lookup."
  echo "#             LOWER BOUND: excludes batch assembly and sampler bookkeeping, so the"
  echo "#             controller is biased slightly toward drafting deeper than optimal."
  echo "# SYNC_MS, EXTRA_USE_COST left unset (structurally 0 here). MIN_GAIN/EMA default to 0.05."
  echo "LLAMA_SPEC_COST_DENSE_MS=$DENSE_MS"
  echo "LLAMA_SPEC_COST_CPU_ALL_MISS_MS=0"
  echo "LLAMA_SPEC_COST_DRAFT_MS=$DRAFT_MS"
} > "$OUT"

echo "wrote $OUT:"
cat "$OUT"
echo "=== spec-cost-calibrate DONE $(date -u +%FT%TZ)"
