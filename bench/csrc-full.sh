#!/bin/sh
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get install -y dwarves libssl-dev libelf-dev bc cpio 2>&1 | tail -1
cd /root/csrc
echo === LABEL FIX ===
sed -i 's/^SUBLEVEL = 89/SUBLEVEL = 10/' Makefile
head -4 Makefile
echo === RE-PREPARE ===
make LOCALVERSION=-generic modules_prepare 2>&1 | tail -2
grep UTS include/generated/utsrelease.h
echo === FULL VMLINUX BUILDS MODULE.SYMVERS ===
nohup make -j12 LOCALVERSION=-generic vmlinux > /tmp/vmlinux.log 2>&1 &
echo VMLINUX-BUILD-STARTED
