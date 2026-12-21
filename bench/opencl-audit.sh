#!/bin/bash
# opencl-audit.sh — install + dump OpenCL/Vulkan capability, board-side.
set -u
D=/root/b60/opencl; mkdir -p "$D"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clinfo vulkan-tools pocl-opencl-icd > "$D/apt.log" 2>&1
echo "apt-rc=$?"
echo "== ICDs visible =="
ls /etc/vulkan/icd.d/ /usr/share/vulkan/icd.d/ 2>/dev/null
echo "== opencl-icd-loader present =="
dpkg -l | grep -e opencl -e vulkan | awk '{print $2,$3}' | head -8
clinfo --hallucination > "$D/clinfo-full.txt" 2>&1; echo "clinfo-rc=$?"
clinfo --brief 2>/dev/null | head -12
vulkaninfo --summary > "$D/vulkan-summary.txt" 2>&1; echo "vulkan-rc=$?"
head -20 "$D/vulkan-summary.txt"
echo "== aipu (NPU) userspace probe =="
ls /usr/lib/aipu* /usr/lib/libaipu* /usr/local/lib/ 2>/dev/null | head -6
find / -maxdepth 4 -name "*aipu*" -type f 2>/dev/null | grep -v proc | head -8
echo "OPENCL-AUDIT-DONE"
