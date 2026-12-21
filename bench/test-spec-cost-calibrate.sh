#!/usr/bin/env bash
# test-spec-cost-calibrate.sh — exercise bench/spec-cost-calibrate.sh's refusal paths offline.
#
# WHY: this script's output is the calibration the depth controller runs on. A wrong anchor does not
# crash anything — it just makes every later depth decision describe a machine that does not exist.
# So the properties that matter are the HALTs, not the happy path, and "bash -n" cannot see any of
# them (the same class of false confidence that hid two defects in bench/strata-ab.sh).
#
# HOW: every input is an env override, so the test supplies a mock llama-bench whose stdout is the
# REAL captured table from evidence/strata/strata-ab-20261221.tgz (a hand-written table is what
# hid a field-index bug before), plus a mock g++ that emits a mock timer. No model, no board, no
# compiler. Run: bash bench/test-spec-cost-calibrate.sh   (exit 0 = all refusals behave)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SUT=$here/spec-cost-calibrate.sh
TARBALL=$here/../evidence/strata/strata-ab-20261221.tgz
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; skip=0
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; fail=1; }
miss() { echo "  SKIP $1"; skip=$((skip+1)); }

[ -f "$SUT" ] || { echo "no $SUT"; exit 1; }
command -v awk >/dev/null && command -v sed >/dev/null || { echo "need awk+sed"; exit 1; }

# real captured llama-bench output as the mock's stdout
tar -xOf "$TARBALL" ab-1-fork.txt > "$T/real-table.txt" 2>/dev/null || { echo "fixture unavailable"; exit 1; }
grep -q 'tg128' "$T/real-table.txt" || { echo "fixture has no tg row"; exit 1; }

mkdir -p "$T/bin" "$T/src/common"
printf '%s\n' '#!/usr/bin/env bash' 'cat "$FAKE_TABLE"' > "$T/bin/llama-bench"
chmod +x "$T/bin/llama-bench"
: > "$T/src/common/ngram-mod.cpp"
printf '%s\n' 'mock cpp' > "$T/draft.cpp"
printf 'not a gguf, no experts here' > "$T/dense.gguf"
printf 'ffn_up_exp.0.weight ffn_down_exp.3.weight\n' > "$T/moe.gguf"

# --- preflight: this test drives the SUT with MOCK EXECUTABLES (llama-bench, g++). If this shell
# cannot exec a shebang script by name — which is the case under Git Bash on NTFS — every case
# would collapse into the SUT's first "llama-bench missing" refusal and the assertions would then
# "pass" for entirely the wrong reason. Say so instead of printing green.
printf '#!/usr/bin/env bash\necho ok\n' > "$T/bin/probe"
chmod +x "$T/bin/probe" 2>/dev/null
if ! "$T/bin/probe" >/dev/null 2>&1; then
  echo "SKIPPED: this shell cannot exec a shebang script by name, so the mock llama-bench/g++"
  echo "         cannot run and every case would report the SUT's first refusal regardless of"
  echo "         what was being tested. The calibrator's refusal paths are UNVERIFIED here."
  echo "         Run this on a Linux shell (it is part of the board bring-up checklist)."
  exit 0
fi

# --- the environment variable the SUT reads ------------------------------------------------
base_env() {
  ROOT=$T/root BIN=$T/bin SRC=$T/src MODEL=$T/dense.gguf OUT=$T/spec-cost.env \
  LOG=$T/sut.log DRAFT_CPP=$T/draft.cpp THREADS=8
}

run_case() { # run_case <name> <expected_rc> [extra env assignments...]
  local name=$1 want=$2; shift 2
  rm -rf "$T/root" "$T/spec-cost.env"
  # mock g++: last arg before -o is the output path; emit a timer that prints given values
  printf '%s\n' '#!/usr/bin/env bash' \
    'out=""; prev=""' \
    'for a in "$@"; do [ "$prev" = "-o" ] && out="$a"; prev="$a"; done' \
    '{ echo "LLAMA_SPEC_COST_DRAFT_MS=$FAKE_DRAFT_MS"; echo "DRAFT_US_PER_TOKEN=$FAKE_DRAFT_US"; } > "$out"' \
    'chmod +x "$out"' > "$T/bin/g++"
  chmod +x "$T/bin/g++"
  local rc
  rc=$(env FAKE_TABLE=$T/real-table.txt FAKE_DRAFT_MS=${FAKE_DRAFT_MS:-0.0000466} FAKE_DRAFT_US=0.0466 \
        PATH="$T/bin:$PATH" $(base_env) "$@" bash "$SUT" >/dev/null 2>&1; echo $?)
  [ "$rc" = "$want" ] && ok "$name (rc=$rc)" || bad "$name: rc=$rc want $want — log: $(tail -2 "$T/sut.log" 2>/dev/null | tr '\n' ' ')"
}

echo "--- refusals (the properties that matter)"
run_case "no llama-bench binary"                2  BIN=$T/nonexistent
run_case "no model file"                        3  MODEL=$T/absent.gguf
run_case "no timer source"                      4  DRAFT_CPP=$T/absent.cpp
run_case "no fork sources"                      5  SRC=$T/absent-src
run_case "tg throughput unparsable"            10  FAKE_TABLE=$T/notable.txt
FAKE_DRAFT_MS=0.0 run_case "timer measured zero cost" 9
FAKE_DRAFT_MS=abc run_case "timer output not a number" 8

echo "--- the MoE guard: this is 'structurally absent, not assumed' or it is nothing"
if command -v strings >/dev/null 2>&1; then
  run_case "expert tensors in model -> halt"    6  MODEL=$T/moe.gguf
  grep -q 'HALT' "$T/sut.log" 2>/dev/null && ok "guard explains itself in the log" || bad "guard halted silently"
else
  miss "strings(1) absent here — the MoE guard cannot run at all on this machine"
fi

echo "--- happy path derives DENSE_MS = 1000 / tg_tps from the real table"
rm -rf "$T/root" "$T/spec-cost.env"
env FAKE_TABLE=$T/real-table.txt FAKE_DRAFT_MS=0.0000466 FAKE_DRAFT_US=0.0466 PATH="$T/bin:$PATH" \
    $(base_env) bash "$SUT" >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] && ok "happy path exits 0" || bad "happy path rc=$rc (want 0) — log: $(tail -3 "$T/sut.log" 2>/dev/null | tr '\n' ' ')"
if [ -s "$T/spec-cost.env" ]; then
  dense=$(sed -n 's/^LLAMA_SPEC_COST_DENSE_MS=//p' "$T/spec-cost.env")
  # tg128 in the capture is 61.41 t/s -> 16.283993 ms
  want=$(awk 'BEGIN { printf "%.6f", 1000.0/61.41 }')
  echo "       DENSE_MS=$dense  expected=$want (1000/61.41 from the captured tg row)"
  [ "$dense" = "$want" ] && ok "DENSE_MS derived from the measured throughput" || bad "DENSE_MS wrong"
  [ "$(sed -n 's/^LLAMA_SPEC_COST_CPU_ALL_MISS_MS=//p' "$T/spec-cost.env")" = "0" ] \
    && ok "CPU_ALL_MISS_MS written as 0 for a dense model" || bad "CPU_ALL_MISS_MS wrong"
  grep -q 'ngram' "$T/spec-cost.env" && ok "env file records the drafter it measured" || bad "no provenance line"
  grep -qi 'k_max whenever acceptance' "$T/sut.log" \
    && ok "warns that lookup drafting leaves the controller nothing to choose" || bad "missing the degeneracy warning"
else
  bad "no env file written on the happy path"
fi

echo
echo "checks: $((fail==0 ? 1 : 0)) failures, $skip skipped"
[ "$fail" = 0 ] && echo "calibrator refusals sound" || echo "CALIBRATOR BROKEN"
exit "$fail"
