#!/bin/sh
set -e
D=/tmp/NVIDIA-Linux-aarch64-580.178.04
echo === TREE SANITY ===
file $D/nvidia-smi | grep -o 'ARM aarch64'
ls $D/*.so.580.178.04 2>/dev/null | wc -l
echo === BINARIES ===
install -m755 $D/nvidia-smi /usr/bin/nvidia-smi
install -m755 $D/nvidia-modprobe /usr/bin/nvidia-modprobe
[ -f $D/nvidia-persistenced ] && install -m755 $D/nvidia-persistenced /usr/bin/nvidia-persistenced
[ -f $D/nvidia-settings ] && echo has-settings || true
echo === LIBS ===
L=/usr/lib/aarch64-linux-gnu
for f in $D/*.so.580.178.04; do
  install -m644 "$f" "$L/"
  base=$(basename "$f" .580.178.04)
  ln -sf "$(basename $f)" "$L/$base.1"
done
ldconfig
echo === OPENCL ICD ===
mkdir -p /etc/OpenCL/vendors
if ls $L/libnvidia-opencl.so.1 >/dev/null 2>&1; then echo libnvidia-opencl.so.1 > /etc/OpenCL/vendors/nvidia.icd; echo ICD-WRITTEN; else echo NO-OPENCL-LIB; fi
echo === VERIFY ===
timeout 10 nvidia-smi --version 2>&1 | head -2
ldconfig -p | grep -cE 'libcuda.so.1|libnvidia-ml.so.1'
echo USERSPACE-MANUAL-END
