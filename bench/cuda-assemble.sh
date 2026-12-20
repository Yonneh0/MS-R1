#!/bin/sh
set -e
C=/usr/local/cuda-12.9.2
echo === MERGE COMPONENT TREES ===
mkdir -p $C
cd /root/cuda-redist
for t in *.tar.xz; do
  tar xJf "$t" -C /tmp
  d=$(tar tJf "$t" | head -1 | cut -d/ -f1)
  cp -a /tmp/$d/. $C/
done
echo === FIXUP ===
ln -sfn $C /usr/local/cuda
echo /usr/local/cuda-12.9.2/lib64 > /etc/ld.so.conf.d/cuda-12-9-2.conf
ldconfig
ls $C/bin/nvcc $C/lib64/libcublas.so.12 2>/dev/null
$C/bin/nvcc --version | tail -2
echo CUDA-ASSEMBLE-END
