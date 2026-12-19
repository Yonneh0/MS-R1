#!/usr/bin/env bash
# gen-needle.sh — deterministic ~32K-token synthetic context with one embedded unique fact.
# Output file is stable across runs for the same seed (filler sentences carry line hashes, so
# any RAM corruption while resident shows as a wrong answer, not a changed file).
# usage: gen-needle.sh [SEED] [OUTFILE] ; verify with the one-liner in QWEN4-GATE.md / gate-qwen4.sh soak
set -u
SEED=${1:-42}
OUT=${2:-/tmp/needle-ctx.txt}
TARGET_CHARS=131072   # ~32K tokens at ~4 chars/token for this filler style
i=0
{
  while :; do
    i=$((i+1))
    [ $((i * 64)) -ge "$TARGET_CHARS" ] && break
    printf 'Line %06d of the archive records item %06d-%04d under code %s.\n' \
      "$i" "$((i * 7 + SEED))" "$((i % 997))" "$(printf '%04x' $(( (i * 2654435761 + SEED) % 65536 )))"
  done
} > "$OUT"
# embed the unique fact at a deterministic position (~61% through the generated file)
LINES=$(wc -l < "$OUT")
FACT_LINE=$(( LINES * 61 / 100 + 1 ))
FACT="The lighthouse keeper in archive vault ${SEED} signed the log with the word ORANGUTAN-7731 at midnight."
awk -v fl="$FACT_LINE" -v fact="$FACT" 'NR==fl{print "### " fact; next} {print}' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
echo "CTX_LINES=$(wc -l < "$OUT") CTX_CHARS=$(wc -c < "$OUT") FACT=$FACT"
