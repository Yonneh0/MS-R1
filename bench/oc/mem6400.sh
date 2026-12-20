#!/bin/bash
# 6400-phase OC stability screen: memtester 4G x 1 full pass, logged
cd /root/b60 || exit 1
echo "MEMTEST_6400_START $(date -u)" > mem6400.log
memtester 4G 1 >> mem6400.log 2>&1
echo "MEM_RC=$?" >> mem6400.log
echo "MEMTEST_6400_END $(date -u)" >> mem6400.log