#!/bin/bash
# Watch PCIe links while load is applied to them.
#
# Why this exists: a single idle read proves nothing about signal quality. A marginal path shows up
# as (a) the negotiated link status changing mid-run - width or speed dropping - or (b) AER bits
# setting and staying set. Both are invisible in one snapshot, and CESta at idle is not evidence.
#
# Usage:  tools/pcie-watch.sh ["c0:00.0 c1:00.0"] [every_s] [secs]
#   DEVS is space-separated and quoted; defaults to the GPU root port and the GPU itself.
# Run it in the background while a benchmark runs, then read the log.
#
# Link Status is read as setpci CAP_EXP+0x12.w. In that register bits [3:0] are the current link
# speed (1=2.5GT/s, 2=5GT/s, 3=8GT/s, 4=16GT/s) and bits [9:4] the negotiated width, so 0x1043 is
# x4 at Gen3. Cross-checked against `lspci` LnkSta on devices of known width - GPU x4 Gen3, Wi-Fi
# x1 Gen2, NIC x1 Gen4. The low 6 bits are NOT the width; decoding them that way reports x3 gen0.
set -u
devs=${1:-"c0:00.0 c1:00.0"}
every=${2:-5}
secs=${3:-120}
log=/tmp/pcie-watch-$(date +%Y%m%dT%H%M%S).log
echo "watching: $devs   every ${every}s for ${secs}s   -> $log"
declare -A last
for ((t = 0; t < secs; t += every)); do
  stamp=$(date +%T)
  for d in $devs; do
    sta=$(setpci -s "$d" CAP_EXP+0x12.w 2>/dev/null) || sta=unreadable
    if [[ -z "$sta" ]]; then sta=gone; fi
    if [[ -n "${last[$d]:-}" && "${last[$d]}" != "$sta" ]]; then
      echo "$stamp CHANGE $d ${last[$d]} -> $sta" | tee -a "$log"
    fi
    last["$d"]="$sta"
    # AER lines are "UESta: DLP- SDES- ..." - a set flag is a name followed by '+'.
    flags=$(lspci -vvv -s "$d" 2>/dev/null | grep -E 'UESta:|CESta:' |
            grep -oE '[A-Za-z0-9_]+\+' | paste -sd, -)
    if [[ -n "$flags" ]]; then
      echo "$stamp AER_SET $d $flags" | tee -a "$log"
    fi
  done
  sleep "$every"
done
echo "--- final negotiated state (speed = low nibble, width = bits 9:4) ---"
for d in $devs; do
  v=${last[$d]:-none}
  if [[ "$v" =~ ^[0-9a-fA-F]+$ ]]; then
    printf '  %s  raw=%s  width=x%d  speed=gen%d\n' "$d" "$v" \
      "$(( (0x$v >> 4) & 0x3f ))" "$(( 0x$v & 0xf ))"
  else
    printf '  %s  %s\n' "$d" "$v"
  fi
done
echo "  changes and AER events: $([ -s "$log" ] && echo see "$log" || echo none - the log stayed empty)"
