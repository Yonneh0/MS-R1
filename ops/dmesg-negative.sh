#!/bin/bash
# R1 negative-dmesg worklist generator — READ-ONLY, writes nothing on the board.
#
#   bash bench/dmesg-negative.sh > logs/neg-$(date -u +%Y%m%dT%H%M%SZ).txt 2>&1
#   Get-Content ops/dmesg-negative.sh -Raw | ssh -i ~/.ssh/id_ai root@10.255.0.2 bash -s
#
# Two things make this comparable between boots, which is the whole point:
#   1. this kernel decorates lines, and a line can carry MORE THAN ONE stamp in a
#      fixed order, e.g.
#        [    0.191297] [pid:1,cpu2,swapper/0]sky1-pcie a010000.pcie: no wlan-en ...
#        [ 1427.281602] [2026:12:22 17:18:12][pid:2743,cpu8,insmod]msr1_symtest: ...
#      so the strip has to remove kernel-time, then wall-clock, then pid/task, in
#      that order; anything left starting with "[" means the strip is wrong (§G).
#   2. some faults are periodic (a port retry every ~4 s), so a raw count grows
#      with uptime. Every total here is also reported per minute of uptime.

UP=$(awk '{printf "%d", $1}' /proc/uptime)
[ "$UP" -gt 0 ] || UP=1

strip() {
  dmesg -l emerg,alert,crit,err,warn 2>/dev/null \
  | sed -E 's/^\[[ ]*[0-9]+\.[0-9]+\][ ]*//' \
  | sed -E 's/^\[[0-9]{4}:[0-9]{2}:[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\][ ]*//' \
  | sed -E 's/^\[pid:[0-9]+,[^]]*\]//; s/<[0-9]>//g; s/\x1b\[[0-9;]*m//g'
}

echo "=== A. counts by level (this boot; uptime ${UP}s) ==="
for l in emerg alert crit err warn notice info dbg; do
  printf "%-7s %s\n" "$l" "$(dmesg -l "$l" 2>/dev/null | wc -l)"
done
NEG=$(dmesg -l emerg,alert,crit,err,warn 2>/dev/null | wc -l)
echo "TOTAL_NEGATIVE=$NEG   RATE_PER_MIN=$(awk -v n="$NEG" -v u="$UP" 'BEGIN{printf "%.1f", n*60/u}')"

echo
echo "=== B. every negative line, boot order, full text ==="
dmesg -l emerg,alert,crit,err,warn 2>/dev/null

echo
echo "=== C. distinct fault signatures (normalised numbers, count first) ==="
strip \
| sed -E 's/0x[0-9a-fA-F]+/0xADDR/g; s/-?[0-9]{2,}/N/g' \
| awk '{ key=$0; if (length(key)>100) key=substr(key,1,100); c[key]++ } END { for (k in c) printf "%4d  %s\n", c[k], k }' \
| sort -rn

echo
echo "=== D. per-driver rollup (text before the first colon, after stripping pid/task) ==="
strip \
| awk -F: '{ k=$1; if (k=="") k="(no driver tag)"; if (length(k)>70) k=substr(k,1,70); c[k]++ } END { for (x in c) printf "%4d  %s\n", c[x], x }' \
| sort -rn

echo
echo "=== E. top 8 signatures with their rate (periodic faults show here) ==="
strip \
| sed -E 's/0x[0-9a-fA-F]+/0xADDR/g; s/-?[0-9]{2,}/N/g' \
| awk '{ key=$0; if (length(key)>90) key=substr(key,1,90); c[key]++ } END { for (k in c) printf "%4d  %s\n", c[k], k }' \
| sort -rn | head -8 \
| awk -v u="$UP" '{ n=$1; $1=""; printf "%4d  (%5.2f/min) %s\n", n, n*60/u, $0 }'

echo
echo "=== F. pstore / ramoops (previous boots) ==="
ls -la /sys/fs/pstore/ 2>&1
for f in /sys/fs/pstore/*; do
  [ -f "$f" ] || continue
  echo "--- $f ($(wc -c <"$f") bytes) ---"
done

echo
echo "=== G. strip self-check (must be 0; >0 means a stamp format is not handled) ==="
echo "lines still starting with '[' after strip: $(strip | grep -c '^\[')"

echo "=== NEGATIVE-DONE ==="
