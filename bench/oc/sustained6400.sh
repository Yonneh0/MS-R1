#!/bin/bash
# STATUS 2026-12-26 (lead): SUPERSEDED - see mem6400.sh. `cd /root/b60` is dead; the 6400 question
# is settled in firmware/MEM-6400.md. Recipe kept for provenance.
# 6400-phase sustained 12-min combined load: stress-ng vm (usual params) + memtester 2G alongside
cd /root/b60 || exit 1
echo "SUSTAINED_START $(date -u)" > sustained.log
stress-ng --vm 4 --vm-bytes 2G -t 720s --metrics-brief > sustained_stress.log 2>&1 &
SPID=$!
memtester 2G 2 > sustained_mem.log 2>&1 &
MPID=$!
echo "stress_ng_pid=$SPID memtester_pid=$MPID" >> sustained.log
wait $SPID; echo "STRESS_RC=$?" >> sustained.log
wait $MPID; echo "MEMTEST_RC=$?" >> sustained.log
echo "SUSTAINED_END $(date -u)" >> sustained.log