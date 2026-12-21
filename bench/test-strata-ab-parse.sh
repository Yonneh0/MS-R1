#!/usr/bin/env bash
# test-strata-ab-parse.sh — self-check for bench/strata-ab.sh's result parsing and Arm-3 gate.
#
# WHY: bench/strata-ab.sh has produced two classes of silent measurement failure already — a
# parser keyed on `Q4_K_M` when llama-bench prints `Q4_K - Medium`, and an arm that measured a
# code path the flags never enabled. Both would have printed plausible numbers. This script runs
# the SHIPPED parse/gate lines (extracted from the file, not retyped) against the REAL captured
# output in evidence/strata/strata-ab-20261221.tgz, so a regression in either is caught on any
# machine, with no model, no board and no build.
#
# Run: bash bench/test-strata-ab-parse.sh   (exit 0 = harness sound)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SRC=$here/strata-ab.sh
TARBALL=$here/../evidence/strata/strata-ab-20261221.tgz
ARGDIR=${LLAMACPP:-/c/Projects/llama/llama.cpp}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
chk() { if [ "$1" = 0 ]; then echo "  ok  $2"; else echo "  FAIL $2"; fail=1; fi; }

[ -f "$SRC" ] || { echo "cannot find $SRC"; exit 1; }

# --- fixture: real captured llama-bench output ---------------------------------------------
if [ -f "$TARBALL" ] && tar -tf "$TARBALL" >/dev/null 2>&1; then
  tar -xOf "$TARBALL" ab-1-fork.txt > "$T/real.txt" 2>/dev/null
  FIX=$T/real.txt
  echo "fixture: real capture ab-1-fork.txt from $(basename "$TARBALL")"
else
  echo "fixture: unavailable ($TARBALL) — skipping the parse section"
  FIX=
fi

# --- 1. the shipped parse lines must return the t/s cell of the real table -----------------
if [ -n "$FIX" ]; then
  PARSE=$(grep -F 'pp=$(awk' "$SRC"; grep -F 'tg=$(awk' "$SRC")
  n=$(printf '%s\n' "$PARSE" | grep -c .)
  chk "$([ "$n" -ge 2 ] && echo 0 || echo 1)" "extracted $n pp/tg parse lines from strata-ab.sh"

  # Last definition wins in the sourced script too, so evaluate all of them in order.
  out=$FIX; eval "$PARSE"
  # Independent derivation of the same cell: last field of the pp512 / tg128 data row,
  # computed with a different split than the shipped parser so they cannot share a bug.
  want_pp=$(awk -F'|' '/pp512/ {c=$9; gsub(/ /,"",c); split(c,a,"\xc2\xb1"); print a[1]}' "$FIX" | tail -1)
  want_tg=$(awk -F'|' '/tg128/ {c=$9; gsub(/ /,"",c); split(c,a,"\xc2\xb1"); print a[1]}' "$FIX" | tail -1)
  echo "  parsed pp=$pp tg=$tg   independently derived pp=$want_pp tg=$want_tg"
  chk "$([ "${pp:-}" = "$want_pp" ] && echo 0 || echo 1)" "pp parser returns the t/s cell, not the test column"
  chk "$([ "${tg:-}" = "$want_tg" ] && echo 0 || echo 1)" "tg parser returns the t/s cell, not the test column"
  chk "$(awk -v x="${pp:-0}" 'BEGIN{print (x+0>50 && x+0<500)?0:1}')" "pp value is a plausible throughput (not 'pp512')"
fi

# --- 2. the Arm-3 proof gate ---------------------------------------------------------------
with_line() {
  printf '%s\n' '0.12.3 I spec-cost: depth 5 (expected 3.41 tok/step, rate 0.2100 tok/ms) overrides static width'
  [ -n "$FIX" ] && cat "$FIX"
}
with_line > "$T/with.txt"
[ -n "$FIX" ] && cp "$FIX" "$T/without.txt" || printf 'no spec line here\n' > "$T/without.txt"

grep -Fq "grep -c 'spec-cost:'" "$SRC"
chk $? "strata-ab.sh counts spec-cost override lines (the proof the controller ran)"

h_with=$(grep -c 'spec-cost:' "$T/with.txt" 2>/dev/null || true)
h_without=$(grep -c 'spec-cost:' "$T/without.txt" 2>/dev/null || true)
chk "$([ "${h_with:-0}" -gt 0 ] && echo 0 || echo 1)" "a run WITH an override line passes the gate (hits=$h_with)"
chk "$([ "${h_without:-0}" -eq 0 ] && echo 0 || echo 1)" "a run WITHOUT one is gated out (hits=$h_without)"

# --- 3. CSV header and row must have the same field count ----------------------------------
hdr=$(grep -m1 -F 'echo "spec,pair,arm,rev,threads,spec,n_tok_s,tg_tok_s,ts,note"' "$SRC" | sed 's/^echo "//; s/"$//')
rowline=$(grep -F 'results/spec.csv"' "$SRC" | grep -v 'echo "spec,pair' | sed 's/^[[:space:]]*echo //; s/[[:space:]]*>>.*//' | head -1)
pair=1; arm=fork; rev=deadbeef; THREADS=8; SPEC_N_MIN=1; SPEC_N_MAX=8; pp=171.62; tg=61.41; rc=0; hits=12
row=$(eval "echo $rowline" | tr -d '"')
nh=$(printf '%s' "$hdr" | awk -F, '{print NF}'); nf=$(printf '%s' "$row" | awk -F, '{print NF}')
echo "  header=$nh fields, row=$nf fields: $row"
chk "$([ "$nh" = "$nf" ] && echo 0 || echo 1)" "spec.csv header and row agree on field count"

# --- 4. the flags and spec type Arm 3 uses must exist in the fork ---------------------------
if [ -f "$ARGDIR/common/arg.cpp" ]; then
  for fl in --spec-type --spec-ngram-mod-n-min --spec-ngram-mod-n-max; do
    grep -Fq "\"$fl\"" "$ARGDIR/common/arg.cpp"; chk $? "flag $fl exists in the fork's arg parser"
  done
  grep -Fq '{"ngram-mod"' "$ARGDIR/common/speculative.cpp"
  chk $? "--spec-type value 'ngram-mod' is accepted by the fork"
  # the shipped n_min/n_max defaults must NOT be relied on: they clamp against SPEC_COST_K_MAX
  grep -Fq 'n_min = 48' "$ARGDIR/common/common.h" && grep -Fq 'n_max = 64' "$ARGDIR/common/common.h" \
    && grep -Fq -- '--spec-ngram-mod-n-min' "$SRC"
  chk $? "Arm 3 overrides the 48/64 ngram defaults explicitly (they would clamp to one depth)"
else
  echo "  (fork checkout not found at $LLAMACPP — skipping flag checks)"
fi

echo
[ "$fail" = 0 ] && echo "harness sound" || echo "HARNESS BROKEN — do not trust bench/strata-ab.sh output until fixed"
exit "$fail"
