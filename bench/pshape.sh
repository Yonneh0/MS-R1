#!/bin/bash
# pshape.sh — dflash2 acceptance vs PROMPT SHAPE: {code,json} × {plain,df-n7,df-n3} = 6 arms, each <=110 s, bq-wrapped.
set -u
exec >> /root/b60/pshape.out 2>&1
echo "PSHAPE start $(date -u)"
CODE="Write a C function named parse_rfc3339 that parses an RFC 3339 timestamp string into UTC epoch milliseconds. Include full validation of ranges, timezone offsets and leap seconds. Be rigorous and idiomatic."
JSON="Emit a JSON configuration object for a reverse proxy: nested sections listeners, backends with health checks, timeouts, TLS settings, rate limits, logging. Valid JSON only, deeply nested, no prose."
DF=/root/b60/models/dflash2-f16.gguf
/root/b60/bq run psh-code-plain -- /root/b60/pshape-run.sh code-plain "$CODE"
/root/b60/bq run psh-code-df7  -- /root/b60/pshape-run.sh code-df7  "$CODE" -md "$DF" --spec-type draft-dflash2 --spec-draft-n-max 7
/root/b60/bq run psh-code-df3  -- /root/b60/pshape-run.sh code-df3  "$CODE" -md "$DF" --spec-type draft-dflash2 --spec-draft-n-max 3
/root/b60/bq run psh-json-plain -- /root/b60/pshape-run.sh json-plain "$JSON"
/root/b60/bq run psh-json-df7  -- /root/b60/pshape-run.sh json-df7  "$JSON" -md "$DF" --spec-type draft-dflash2 --spec-draft-n-max 7
/root/b60/bq run psh-json-df3  -- /root/b60/pshape-run.sh json-df3  "$JSON" -md "$DF" --spec-type draft-dflash2 --spec-draft-n-max 3
echo "PSHAPE-DONE $(date -u)"
