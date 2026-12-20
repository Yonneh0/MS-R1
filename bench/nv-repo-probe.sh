#!/bin/sh
export DEBIAN_FRONTEND=noninteractive
echo === FULL UPDATE ===
apt-get update 2>&1 | tail -6
echo === CUDA 12 SEARCH ===
apt-cache search 'cuda-toolkit-12' 2>/dev/null
echo === TOOLKIT-12-9 POLICY ===
apt-cache policy cuda-toolkit-12-9 cuda-toolkit-12-9-2 2>/dev/null
echo === DRIVER METAPACKAGES ===
apt-cache search 'nvidia-driver' 2>/dev/null | grep -aviE 'glx|docs|lib' | head -8
apt-cache policy nvidia-driver nvidia-driver-580 nvidia-driver-570 2>/dev/null | grep -aE '^[a-z]|Candidate'
echo === REPO LIST FOR NVIDIA SOURCE ===
grep -a '^deb ' /etc/apt/sources.list.d/*.list /etc/apt/sources.list 2>/dev/null | grep -ai nvidia
echo === WHICH FILES INDEX IT ===
ls /var/lib/apt/lists/ | grep -ai nvidia | head -4
