# Upstream issue draft — nvdriver/nvdriver (for lead to file; no gh/auth on the bench board)

**Title:** arm64 builds cannot pass `check_kernel_module.py`: Rust objects reference `memcpy`/`memmove`/`memset` (unavoidable with `-C target-feature=-neon,-fp-armv8`)

## Environment

- Kernel: 6.6.10-cix-build-generic (aarch64, arm-smmu-v3, no BTI, `CONFIG_ARM64_PTR_AUTH_KERNEL=y`)
- rustc: 1.100.x via rustup, target `aarch64-unknown-none` (per `rust-toolchain.toml` channel 1.100.0)
- Build: `ARCH=arm64 KERNEL_OUTPUT=<kernel-tree> make modules` from master `e4159100d7148f62c53b6d48fc6e8174446b7f57`
- Result: `nvidia_rs.ko` builds and MODPOST-links cleanly; `check_kernel_module.py` fails 1/18 checks.

## Failing check

`no_Rust_object_calls_to_memcpy_memset_memmove: false` — detail lists
`["memcpy", "memmove", "memset"]`. All other checks pass (largest_stack 880 ≤ 1024,
no NEON/FP registers, no x18 clobber under SCS, no unsupported GOT relocations,
protocol exports present, no unresolved private/Rust-runtime symbols).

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

The three undefined references bind at modpost to the kernel's OWN exported
`memcpy`/`memmove`/`memset` (CRC-versioned in Module.symvers). They are not a
libc leak and not shim-internal definitions — they are the standard kernel
string functions every in-tree arm64 module and upstream kernel-Rust use.

## Why this is structural on arm64, not a defect in a build

`utils.mk` compiles the kernel crate with `-C target-feature=-neon,-fp-armv8`
(no NEON/FP in kernel mode — correct for a kernel module). With NEON disabled,
LLVM's aarch64 backend cannot inline block copies and emits external calls to
`memcpy`/`memmove`/`memset`. On x86_64-unknown-none the same source inlines
(every x86 field report shows `0 memcpy/memset/memmove`), so the gate has never
exercised the arm64 case. The CLAUDE.md/AGENTS.md rule ("the Rust object makes
no calls to memcpy, memset or memmove") is written against that x86 reality.

## Proposed fix (either)

1. Carve-out in `tools/check_kernel_module.py` keyed on the build arch
   (`ARCH=arm64` / `aarch64-unknown-none`): tolerate `memcpy`/`memmove`/`memset`
   references ONLY when they resolve (per Module.symvers) to kernel-exported
   symbols — i.e. keep failing on any libc or private definition.
2. Or ship aarch64 copy routines in the C shim (internal `nv_rs_*` symbols the
   Rust object calls instead), keeping the current strict rule intact.

## Notes

- Build log + full gate JSON available on request (bench board, not public).
- No Rust-core patching was done to force-inline copies (judged the wrong hill
  at bring-up); this is reported as an upstream gap for ARM64 PCIe boards
  (RK3588 / Ampere Altra / Apple Silicon Linux class, per README).