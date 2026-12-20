# check_kernel_module.py fails arm64 builds: Rust objects reference memcpy/memmove/memset that bind to the kernel's own exports

*Target repo: nvdriver/nvdriver. Build log + gate JSON available on request.*

## Summary

Building master `e4159100d7148f62c53b6d48fc6e8174446b7f57` for an aarch64 kernel
(`ARCH=arm64`, rustc 1.100.x via rustup, target `aarch64-unknown-none` per
`rust-toolchain.toml` channel 1.100.0) produces an `nvidia_rs.ko` that builds and
MODPOST-links cleanly, but fails 1 of 18 `check_kernel_module.py` checks:

```
no_Rust_object_calls_to_memcpy_memset_memmove: false
detail: ["memcpy", "memmove", "memset"]
```

The three undefined references bind at modpost to the kernel's **own exported**
`memcpy`/`memmove`/`memset`. They are not a libc leak and not shim-internal definitions —
they are the standard kernel string functions every in-tree arm64 module and upstream
kernel-Rust use.

## Evidence

```
$ nm -u nvidia_rs.ko | grep -Ew 'memcpy|memmove|memset'
                 U memcpy
                 U memmove
                 U memset

$ grep -wE "memcpy|memmove|memset" /proc/kallsyms
ffffaf6f0aedfa70 W memcpy
ffffaf6f0aedfa70 W memmove
ffffaf6f0aedfcc0 W memset

$ grep -Ew 'memcpy|memmove|memset' <kernel-tree>/Module.symvers
0x4829a47e  memcpy   vmlinux  EXPORT_SYMBOL
0x5a9f1d63  memmove  vmlinux  EXPORT_SYMBOL
0xdcb764ad  memset   vmlinux  EXPORT_SYMBOL
```

All other checks pass: largest_stack 880 ≤ 1024, no NEON/FP registers, no x18 clobber
under SCS, no unsupported GOT relocations, protocol exports present, no unresolved
private/Rust-runtime symbols.

## Why this is structural on arm64, not a build defect

`utils.mk` compiles the kernel crate with `-C target-feature=-neon,-fp-armv8` (no NEON/FP
in kernel mode — correct for a kernel module). With NEON disabled, LLVM's aarch64 backend
cannot inline block copies and emits external calls to `memcpy`/`memmove`/`memset`. On
x86_64-unknown-none the same source inlines the copies (the x86 field reports show zero
such references), so the gate has never exercised the arm64 case. (Counting note: all 19
`docs/FIELD-REPORT-*.md` files searched case-insensitively for `memcpy`/`memmove`/`memset`;
every build-validation result reports zero such references; the only other hits are
GPU-memory ops like `cuMemsetD8`, not symbol references.) The CLAUDE.md/AGENTS.md rule
("the Rust object makes no calls to memcpy, memset or memmove") is written against that
x86 reality.

This is a property of the build architecture, not of any particular GPU or host: any
aarch64 build of this tree hits it. (Our build host: aarch64 CIX CP8180 SoC, kernel
6.6.10-cix-build-generic; target GPU `10de:1df0` — the card is irrelevant to this
failure.)

## The question

Is this check intended to reject arm64 kernel modules whose only external references are
the kernel's own exported `memcpy`/`memmove`/`memset`? If not, what is the sanctioned
form — an arch-keyed exemption that still fails on any libc or private definition
(resolving per `Module.symvers`), or aarch64 copy routines shipped in the C shim (internal
`nv_rs_*` symbols the Rust object calls instead)?

## Repro

1. Build for an aarch64 kernel per the environment above (`ARCH=arm64 KERNEL_OUTPUT=<tree> make modules`).
2. `nm -u nvidia_rs.ko | grep -Ew 'memcpy|memmove|memset'` → the three undefined references.
3. `grep -Ew 'memcpy|memmove|memset' <kernel-tree>/Module.symvers` → the three CRC-versioned `EXPORT_SYMBOL` entries they bind to.
4. Run `check_kernel_module.py` → 17/18 pass; the memcpy/memset/memmove check fails with the three names listed.