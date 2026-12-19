#!/bin/sh
F=/var/lib/apt/lists/developer.download.nvidia.com_compute_cuda_repos_debian12_sbsa_Packages
echo === DRIVER AND TOOLKIT FAMILIES ===
grep '^Package:' $F | awk '{print $2}' | grep -E '^(nvidia-kernel-source|nvidia-dkms|cuda-toolkit-12|cuda-toolkit-13|cuda-drivers|nvidia-driver)' | sort -u
echo === 580 ANYWHERE ===
grep '^Package:' $F | awk '{print $2}' | grep -c '580' || echo ZERO-580-PACKAGES
echo === CUDA 12 ANYWHERE ===
grep '^Package:' $F | awk '{print $2}' | grep -c 'cuda-toolkit-12' || echo ZERO-CUDA12-PACKAGES
echo === KERNEL SOURCES FOR DKMS ===
grep '^Package:' $F | awk '{print $2}' | grep -E 'kernel-(open|proprietary)-source' | sort -u | head -10
