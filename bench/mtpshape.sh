#!/bin/bash
# mtpshape.sh — complete the matrix: MTP x {code,json}, board-idle-guarded.
set -u
CODE="Write a C function named parse_rfc3339 that parses an RFC 3339 timestamp string into UTC epoch milliseconds. Include full validation of ranges, timezone offsets and leap seconds. Be rigorous and idiomatic."
JSON="Emit a JSON configuration object for a reverse proxy: nested sections listeners, backends with health checks, timeouts, TLS settings, rate limits, logging. Valid JSON only, deeply nested, no prose."
echo "MTPSHAPE start $(date -u)"
i=0
while [ $i -lt 30 ]; do
  n=$(pgrep -c llama-server || true); c=$(pgrep -c llama-cli || true); b=$(pgrep -c llama-bench || true)
  [ "${n:-0}" -eq 0 ] && [ "${c:-0}" -eq 0 ] && [ "${b:-0}" -eq 0 ] && break
  sleep 20; i=$((i+1))
done
echo "idle after $i polls"
/root/msr1/bq run psh-code-mtp3 -- /root/msr1/pshape-run.sh code-mtp3 "$CODE" --spec-type draft-mtp --spec-draft-n-max 3
/root/msr1/bq run psh-json-mtp3 -- /root/msr1/pshape-run.sh json-mtp3 "$JSON" --spec-type draft-mtp --spec-draft-n-max 3
grep -e Generation /root/msr1/psh/code-mtp3.out /root/msr1/psh/json-mtp3.out
echo "MTPSHAPE-DONE $(date -u)"
