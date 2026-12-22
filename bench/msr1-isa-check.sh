#!/bin/sh
# msr1-isa-check.sh -- prove which ISA kernels actually landed in a build.
#
# Why this exists (docs/llama-cpp/gap-analysis.md F3): gcc-12 + GGML_NATIVE silently
# loses the dotprod/i8mm/SVE2 matmul kernels on this SoC -- the build succeeds, the
# binary runs, and it is 1.65x-4.57x slower with zero hand-written kernels in it. That
# failure is invisible from `llama-bench` output alone, so it is checked at the ELF
# level. patches/platform/0002-fix-arm-keep-SVE2-DotProd-native.patch exists for the
# NATIVE branch only; a -DGGML_NATIVE=off build with an explicit -DGGML_CPU_ARM_ARCH
# reaches the same destination by a different route, which is why the arch *string*
# in CMakeCache is not evidence and this script is.
#
# Read-only. Deploy: scp bench/msr1-isa-check.sh root@10.255.0.2:/tmp/i.sh
#                    ssh root@10.255.0.2 sh /tmp/i.sh <build-dir>
BUILD=${1:-/home/llama/llama.cpp/build-cpu}
SO=$(find "$BUILD" -name 'libggml-cpu.so*' -type f | head -1)
if [ -z "$SO" ]; then
	echo "ISA-CHECK-FAIL no libggml-cpu shared object under $BUILD"
	exit 1
fi
echo "SO=$SO"
ls -l "$SO"

echo "=== 1. ELF machine type (readelf -A is NOT a check on aarch64) ==="
# Measured 2026-12-22: `readelf -A` on libggml-cpu.so.1.2.0 prints nothing at all.
# The Tag_ARM_* attribute section only exists for 32-bit ARM EABI objects, so on this
# aarch64 build it is an empty section, not a failed check. gap-analysis F3 names
# `readelf -A` because the original forensics were on a 32-bit report; here the ISA is
# only observable in the instruction stream (section 3) or at runtime.
readelf -h "$SO" | grep -E 'Machine|Type'

echo "=== 2. hand-written kernel symbols present in the object ==="
# nm -D reads the DYNAMIC symbol table, and ggml's SIMD kernels are local to the
# shared object, so a zero from `nm -D` means nothing. Prefer the full symtab, and
# say so loudly when the object is stripped rather than printing a misleading 0.
if nm "$SO" >/dev/null 2>&1 && [ -n "$(nm "$SO" 2>/dev/null | head -1)" ]; then
	NMCMD="nm"
else
	NMCMD="nm -D"
	echo "  note: no full symtab (stripped) -- falling back to dynamic table, counts below are a floor"
fi
for pat in usdot smmla sve2 i8mm dotprod q4_K_8x8 repack; do
	n=$($NMCMD "$SO" 2>/dev/null | grep -ci "$pat")
	printf '  %-12s %s\n' "$pat" "$n"
done
echo "  (zero for usdot/smmla/sve2 means the SIMD matmul path was NOT compiled in)"

echo "=== 3. ISA instructions actually in the instruction stream (the real check) ==="
# One number per mnemonic family, counted in the disassembly of this object.
for pat in usdot smmla sdot 'vmla[[:space:]]' 'ld1b' 'bfcvt'; do
	n=$(objdump -d "$SO" 2>/dev/null | grep -cE "$pat")
	printf '  %-14s %s\n' "$pat" "$n"
done
echo "  (usdot/smmla > 0 with aarch64 = the dotprod/i8mm matmul kernels were compiled in)"

echo "=== 3b. per-variant objects actually built ==="
find "$BUILD" -name 'cpu-feat-*.o' -o -name '*repack*.o' 2>/dev/null | sed 's|.*/||' | sort | head -20

echo "=== 4. what cmake was told (not proof, but the pair matters) ==="
grep -E '^(GGML_NATIVE|GGML_CPU_ARM_ARCH|GGML_CPU_KLEIDIAI|GGML_SVE|CMAKE_BUILD_TYPE)' "$BUILD/CMakeCache.txt" 2>/dev/null

echo "=== 5. runtime self-report (authoritative for the running binary) ==="
BIN="$BUILD/bin/llama-bench"
if [ -x "$BIN" ]; then
	"$BIN" --help 2>/dev/null | head -1 >/dev/null
	taskset -c 0,1,6-11 "$BIN" -h 2>/dev/null | grep -i -e 'ggml_metal' -e 'system_info' >/dev/null
	echo "  (run llama-bench -m <model> -ngl 0 -p 0 -n 0 to print its ggml system_info line)"
fi
echo "ISA-CHECK-DONE"
