#!/bin/bash
# post-read-phase checks: temp peak, dmi decode, BIOS version, dmi entries
cd /root/msr1 || exit 1
echo "=== TEMP PEAK across all templog files ==="
cat templog.txt templog2.txt 2>/dev/null | awk '$1+0>1000 {if($1+0>m)m=$1+0} END{if(m>0)print m/1000 " C peak"; else print "no temp data"}'
echo "=== templog line counts ==="
wc -l templog.txt templog2.txt 2>/dev/null
echo "=== DMI BIOS version/date ==="
dmidecode -s bios-version 2>&1
dmidecode -s bios-release-date 2>&1
echo "=== /sys/firmware/dmi/entries (type 0 = BIOS) ==="
ls /sys/firmware/dmi/entries/ 2>/dev/null | grep -e '^0-' | head
for d in /sys/firmware/dmi/entries/0-0 /sys/firmware/dmi/entries/0-1; do
  if [ -f "$d/raw" ]; then echo "raw $d:"; od -A x -t x1z "$d/raw" 2>/dev/null | head -4; fi
done
echo "=== dmidecode type 0 short ==="
dmidecode -t 0 2>/dev/null | grep -e Version -e Release -e 'BIOS Revision' | head
echo FLASHCHECK_DONE