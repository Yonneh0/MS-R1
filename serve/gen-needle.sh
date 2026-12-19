#!/bin/bash
# =============================================================================
# gen-needle.sh — deterministic ~32K-token needle-in-haystack harness for the
# Qwen4-35B-A3B serving gate on MS-R1. Protocol notes: gate-needle.txt.
#
# Emits into OUT_DIR (arg 1, default "."), used by gate-qwen4.sh soak:
#   needle_prompt.txt   intro + N unique filler sentences + embedded fact
#                       line (~90% mark) + closing question
#   needle_prompt.json  JSON body for llama-server POST /completion
#   needle_fact.txt     the codeword the model answer must contain
#
# Determinism: no RNG, no clock, no locale dependence — byte-identical output
# on every run. Every filler sentence carries a unique zero-padded index
# (FILLER-000123), so dropped/duplicated/garbled tokens are visible by
# inspection; the fact line is unique and grep-able.
#
# Usage: bash gen-needle.sh [outdir]      NEEDLE_SENTENCES=N to rescale
# =============================================================================
set -u

case "${1:-}" in
  -h|--help)
    echo "usage: gen-needle.sh [outdir]   (env NEEDLE_SENTENCES=N, default 1600)"
    exit 0
    ;;
esac

SENTENCES="${NEEDLE_SENTENCES:-1600}"   # ~20 tokens/sentence => ~32K tokens
OUT_DIR="${1:-.}"
FACT_ID="ZK91-Q4X7-MR1-8842"
FACT_LINE="RECORD-NEEDLE: the calibration codeword for gate-trial MS-R1 is ${FACT_ID}. This line must survive intact."
QUESTION="QUESTION: What is the calibration codeword for gate-trial MS-R1? Answer with the codeword only."

mkdir -p "$OUT_DIR" || { printf 'ERROR: cannot create %s\n' "$OUT_DIR" >&2; exit 2; }
TXT="$OUT_DIR/needle_prompt.txt"
JSON="$OUT_DIR/needle_prompt.json"
FACTF="$OUT_DIR/needle_fact.txt"
NFACT=$(( SENTENCES * 9 / 10 + 1 ))

awk -v NS="$SENTENCES" -v NF="$NFACT" -v FACT="$FACT_LINE" -v Q="$QUESTION" '
  BEGIN {
    na = split("agile amber brisk cobalt crimson dusty eager faint gentle glossy hollow icy jaded keen lustrous mellow nimble odd polar quiet rapid saline tawny umber vivid wry zesty", A)
    nn = split("anchor beacon cinder delta ember fathom gale harbor inlet jetty keel lantern mooring nectar orbit pier quill rudder sail tether uplink vale watch yarrow", N)
    nv = split("drifts glides hums idles jolts kindles lingers moors notes orbits pads rests rolls settles sways trails unites veers wends yawns", V)
    nd = split("always briefly carefully daily eagerly firmly gently hourly instantly justly kindly lazily mainly nearly openly patiently quietly rarely slowly truly", D)
    np = split("harbor meadow plateau ravine sound terrace valley wharf", P)
    printf "You are given a long document. Read it, then answer the question at the end using only information from the document.\n\n"
    for (i = 1; i <= NS; i++) {
      if (i == NF) printf "%s\n\n", FACT
      printf "FILLER-%06d: the %s %s %s %s over the %s while a %s %s %s %s.\n", \
        i, A[i % na + 1], N[(i * 3) % nn + 1], V[(i * 5) % nv + 1], D[(i * 7) % nd + 1], \
        P[(i * 11) % np + 1], A[(i * 13) % na + 1], N[(i * 17) % nn + 1], V[(i * 19) % nv + 1], D[(i * 23) % nd + 1]
    }
    printf "%s\n", Q
  }
' /dev/null > "$TXT"

# JSON body: escape backslash/quote, turn newlines into \n, keep it one line
{
  printf '{"prompt":"'
  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/$/\\n/' "$TXT" | tr -d '\n'
  printf '","n_predict":64,"temperature":0,"top_k":1}\n'
} > "$JSON"

printf '%s\n' "$FACT_ID" > "$FACTF"

# ---- self-check: fact present exactly once, every filler id unique ---------
n_fact=$(grep -cF "$FACT_ID" "$TXT")
n_ids=$(grep -o 'FILLER-[0-9]\{6\}' "$TXT" | sort -u | wc -l)
words=$(wc -w < "$TXT")
est=$(( words * 13 / 10 ))
status=OK
[ "$n_fact" -eq 1 ] || status=FAIL
[ "$n_ids" -eq "$SENTENCES" ] || status=FAIL

printf 'gen-needle: %d filler sentences, %d words (~%d tokens est.)\n' "$SENTENCES" "$words" "$est"
printf 'gen-needle: fact_occurrences=%d unique_filler_ids=%d SELFTEST=%s\n' "$n_fact" "$n_ids" "$status"
printf 'gen-needle: files -> %s/{needle_prompt.txt,needle_prompt.json,needle_fact.txt}\n' "$OUT_DIR"
cat <<EOF

Verify one-liner (run on the board while the gate server is up):
  curl -sS -m 2400 -H 'Content-Type: application/json' --data-binary @$JSON http://127.0.0.1:8080/completion | grep -qF '$FACT_ID' && echo NEEDLE_OK || echo NEEDLE_CORRUPT
EOF

[ "$status" = OK ] || exit 1
exit 0