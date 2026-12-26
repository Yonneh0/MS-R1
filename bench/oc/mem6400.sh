#!/bin/bash
# STATUS 2026-12-26 (lead): SUPERSEDED by the result it produced. `cd /root/b60` is dead, and the
# 6400 MT/s profile question it existed to answer is settled and documented in firmware/MEM-6400.md
# (board runs 6400; FACTS §4). Kept as the recipe that got there, not as a thing to run on a board
# whose memory configuration is already fixed.
# 6400-phase OC stability screen: memtester 4G x 1 full pass, logged
cd /root/b60 || exit 1
echo "MEMTEST_6400_START $(date -u)" > mem6400.log
memtester 4G 1 >> mem6400.log 2>&1
echo "MEM_RC=$?" >> mem6400.log
echo "MEMTEST_6400_END $(date -u)" >> mem6400.log