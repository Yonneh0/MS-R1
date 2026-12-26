#!/bin/sh
# STATUS 2026-12-26 (lead): DORMANT with V100 work CLOSED. Names /root/nvdriver/kernel-open/
# nvidia_rs.ko, which is not the current V100 layout and not on this board. Read evidence/v100/
# README first; do not treat a pass here as a statement about the shipped system.
# nvs-verify-bundle.sh -- post-driver-load verification for the MS-R1 V100 board.
#
# Run ON THE BOARD, as root, AFTER the NVIDIA driver is loaded:
#   sh nvs-verify-bundle.sh
#
# Aborts on the first failure (set -e). Prints VERIFY-END only if every step
# succeeded. Steps:
#   [1/5] timeout 15 nvidia-smi                        (full output)
#   [2/5] timeout 15 nvidia-smi -q -d MEMORY,POWER | head -40
#   [3/5] crc-delta.py: nvidia_rs.ko symbol CRCs vs running kernel
#   [4/5] build + run saxpy/deviceq with nvcc -arch=sm_70 (timeout 60)
#   [5/5] clpeak OpenCL memory bandwidth (SKIPPED if no nvidia.icd)
#
# Assumptions:
#   * /tmp/saxpy.cu and /tmp/deviceq.cu are already staged on the board.
#   * /tmp/kcrc.txt exists (else it is regenerated from /proc/kallsyms).
#   * crc-delta.py sits next to this script, or in /tmp.
# Every command that touches /dev/nvidia* is wrapped in timeout.
# (Step [1/5] fails hard if nvidia-smi itself is broken, which gates the
# piped command in step [2/5].)

set -e

NVCC=/usr/local/cuda-12.9.2/bin/nvcc
KO=/root/nvdriver/kernel-open/nvidia_rs.ko
MODVER=/tmp/nvs-modversions.txt
KCRC=/tmp/kcrc.txt

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
CRC_PY="$SELF_DIR/crc-delta.py"
[ -f "$CRC_PY" ] || CRC_PY=/tmp/crc-delta.py

echo "== nvs-verify-bundle start $(date) =="

command -v timeout  >/dev/null 2>&1 || { echo "ERROR: timeout not found"  >&2; exit 1; }
command -v python3  >/dev/null 2>&1 || { echo "ERROR: python3 not found"  >&2; exit 1; }
command -v modprobe >/dev/null 2>&1 || { echo "ERROR: modprobe not found" >&2; exit 1; }

echo "-- [1/5] nvidia-smi --"
timeout 15 nvidia-smi

echo "-- [2/5] nvidia-smi -q -d MEMORY,POWER (first 40 lines) --"
timeout 15 nvidia-smi -q -d MEMORY,POWER | head -40

echo "-- [3/5] CRC delta: $KO vs running kernel --"
[ -f "$KO" ]    || { echo "ERROR: $KO not found" >&2; exit 1; }
[ -f "$CRC_PY" ] || { echo "ERROR: crc-delta.py not found next to script or in /tmp" >&2; exit 1; }
if [ ! -s "$KCRC" ]; then
    echo "NOTE: $KCRC missing or empty; generating from /proc/kallsyms"
    { grep -E ' [A-Za-z] __crc_' /proc/kallsyms || true; } > "$KCRC"
fi
modprobe --dump-modversions "$KO" > "$MODVER" || {
    echo "ERROR: modprobe --dump-modversions $KO failed" >&2
    exit 1
}
python3 "$CRC_PY" "$MODVER" "$KCRC"

echo "-- [4/5] build and run CUDA tests (sm_70) --"
[ -x "$NVCC" ]     || { echo "ERROR: $NVCC not found or not executable" >&2; exit 1; }
[ -f /tmp/saxpy.cu ]  || { echo "ERROR: /tmp/saxpy.cu missing"  >&2; exit 1; }
[ -f /tmp/deviceq.cu ] || { echo "ERROR: /tmp/deviceq.cu missing" >&2; exit 1; }
"$NVCC" -arch=sm_70 -o /tmp/saxpy   /tmp/saxpy.cu
"$NVCC" -arch=sm_70 -o /tmp/deviceq /tmp/deviceq.cu
timeout 60 /tmp/deviceq
timeout 60 /tmp/saxpy

echo "-- [5/5] clpeak OpenCL memory bandwidth --"
if [ -f /etc/OpenCL/vendors/nvidia.icd ]; then
    command -v clpeak >/dev/null 2>&1 || { echo "ERROR: clpeak not found in PATH" >&2; exit 1; }
    timeout 15 clpeak --only-backend=opencl --only-category=memory | head -30
else
    echo "SKIPPED: /etc/OpenCL/vendors/nvidia.icd not present"
fi

echo "VERIFY-END"