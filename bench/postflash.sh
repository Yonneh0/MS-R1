#!/bin/bash
# postflash: snapshot dmi+dmesg, quick memtester sanity, then relaunch canary matrix
MSR1_HOME=${MSR1_HOME:-/usr/src/msr1}   # board home since 2026-12-25; /root/msr1 no longer exists
cd "$MSR1_HOME" || exit 1
echo "=== POSTFLASH $(date -u) ===" >> POSTFLASH.txt
echo "--- dmi bios ---" >> POSTFLASH.txt
dmidecode -s bios-version >> POSTFLASH.txt 2>&1
dmidecode -s bios-release-date >> POSTFLASH.txt 2>&1
echo "--- dmesg tail post-flash ---" >> POSTFLASH.txt
dmesg 2>/dev/null | tail -40 >> POSTFLASH.txt
echo "--- memtester quick 4G x1 ---" >> POSTFLASH.txt
memtester 4G 1 > memflash.log 2>&1
echo "MEMTESTER_RC=$?" >> POSTFLASH.txt
grep -a -c -i fail memflash.log >> POSTFLASH.txt 2>&1
grep -a -i -e fail -e error memflash.log | head -10 >> POSTFLASH.txt 2>&1
tail -c 300 memflash.log | tr -d '\r' | tail -2 >> POSTFLASH.txt 2>&1
echo "--- canary matrix ---" >> POSTFLASH.txt
bash canary.sh > canary_out.txt 2>&1
echo "CANARY_RC=$?" >> POSTFLASH.txt
echo "=== POSTFLASH_DONE $(date -u) ===" >> POSTFLASH.txt