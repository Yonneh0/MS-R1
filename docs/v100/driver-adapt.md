# DRIVER-ADAPT — NVIDIA 580 kernel driver for V100 on MS-R1 (Lane A working log)

Owner: nvdriver (Lane A). Board: MS-R1 / 192.168.1.209, kernel `6.6.10-cix-build-generic`,
Debian 12, gcc 12.2.0, aarch64, 12 cores. GPU: Tesla V100 SXM2 32 GB on PCIe dock
(`0000:c1:00.0`, `10de:1df0` GV100GL, rev a1), Gen3 x4 via 2-port OCuLink splitter (expected,
not a defect — lead 2026-12-20). BAR1 32 GiB @ `0x1800000000`, host window
`0x1800000000-0x27ffffffff` already in firmware; `[disabled]` decode bit flips on driver bind.

## 0. What `/root/nvdriver` on the board actually is (established 2026-12-20)

Not a clone of NVIDIA's tree and **not a git repo** (no `.git`). It is the
**`nvdriver` project** (`nvidia_rs.ko`): a clean-room `#![no_std]` Rust rewrite of the
NVIDIA kernel driver. Key facts from README + `docs/FIELD-REPORT-v100-sxm2.md` + `HANDOFF.md`:

- Covers pre-GSP GPUs (Maxwell/Pascal/**Volta**) and GSP GPUs (Turing+). V100-specific
  features: VBIOS-driven PMU VOLT scaling, power-cap governor, P8 idle, HBM2 clock unlock.
- Ships `nvidia_rs.ko` + companions and `CONFIG_MODVERSIONS` bridges for stock
  `nvidia-uvm.ko` / `nvidia-modeset.ko` / `nvidia-drm.ko`.
- Field report (2026-12-01): **V100-SXM2-32GB working, boot-persistent** on
  Ubuntu 26.04 / kernel 7.0.0-44 / gcc 15.2, built from `master cbaa0fe` with
  `make modules` + `uvm-bridge` + `modeset-bridge`, gv100 firmware extracted via
  `tools/extract_gv100_firmware.py` → `/lib/firmware/nvidia-rs/580.178.04/`,
  stock 580.178.04 userspace unmodified.
- `HANDOFF.md` documents GHES fatal-error incidents on `dellgpu` (4× V100-SXM2) during
  GV100 PMU `VOLT_SET_VOLTAGE` with stock 580.196.07 ucode — caution: voltage/PMU paths
  on GV100 have burned hardware before. Avoid touching PMU/voltage features.
- `/root/donor-x86_64-580.178.04.run` on the board = x86_64 donor for that project.

**Verdict:** viable *fallback* (proven on the exact GPU model, but kernel 7.0, not this
vendor 6.6.10). Primary path per `docs/v100/driver-plan.md`: proprietary 580.x .run modules.

## 1. Environment checks (2026-12-20, all measured)

- `us.download.nvidia.com` reachable from board; 580.159.03 aarch64 .run =
  314,175,977 B (matches pin), ~7.5 MB/s → full download ~45 s. **No mirror needed.**
- Kernel build tree `/lib/modules/6.6.10-cix-build-generic/build` →
  `/usr/src/linux-headers-6.6.10-cix-build-generic`: Makefile/.config/Module.symvers
  present, but `include/generated/autoconf.h` **missing** (headers pkg incomplete).
- `CONFIG_ARM64_4K_PAGES=y`, `CONFIG_MODULES=y`, `CONFIG_MODVERSIONS=y`,
  `CONFIG_PCI=y`; `pcie_aspm=off` on cmdline. No secure-boot enforcement (no mokutil,
  lockdown fs empty, nothing in dmesg).
- GPU enumerated, no driver bound, no `/dev/nvidia*`, no nvidia modules loaded.
- **Ground-truth vermagic** (from `modinfo mac80211.ko`):
  `6.6.10-cix-build-generic SMP preempt mod_unload modversions aarch64`.
  Running kernel built 2025-10-11 on `wuh-build01.cixtech.com` with
  `aarch64-none-linux-gnu-gcc (Arm GNU Toolchain 12.3.Rel1) 12.3.1` + GNU ld 2.40.
- Board compilers: Debian `gcc 12.2.0`, `aarch64-linux-gnu-gcc-12`. The vendor's exact
  Arm toolchain is NOT on the board. NVIDIA 580 Makefile has no hard CC-mismatch gate;
  its `cc_version_check` sanity check passed with Debian gcc 12.2 (see build log).
- `/root/csrc` = full vendor 6.6.10-cix source tree (has Kconfig, was used by someone
  earlier; its `.config` had been regenerated with Debian gcc — wrong for the running
  kernel). `/proc/config.gz` == headers-tree `.config` == running kernel config
  (verified identical). No localversion* files anywhere; `-generic` suffix of the
  kernelrelease came from the vendor build env, not the tree.
- `/root/ksrc` = second headers-style tree (same shape as headers pkg).

## 2. Build log (append-only)

- 17:55 UTC: downloaded `NVIDIA-Linux-aarch64-580.159.03.run` → `/root/nvdriver/dl/`
  (314,175,977 B, exact size match).
- 17:57 UTC: `--extract-only --target /root/nvdriver/nv580` OK. `kernel/` = proprietary
  sources (nvidia, nvidia-uvm, nvidia-modeset, nvidia-drm, nvidia-peermem), `kernel-open/`
  also present (NOT usable for Volta).
- 17:59 UTC: build attempt 1 vs headers tree → FAIL: `include/generated/autoconf.h`
  missing. Headers tree also ships **x86-64 host tools** (conf, genksyms, dtc, …) that
  cannot run on aarch64 (error 126).
- 18:00 UTC: copied headers tree → `/root/nvdriver/kbuild`; rebuilt `scripts/kconfig/conf`
  natively (flex/bison present); `olddefconfig` then failed: headers tree has no Kconfig.
- 18:01 UTC: found full source at `/root/csrc`. Copied → `/root/nvdriver/csrc-build`
  (2.5 GB); replaced its x86 host tools; installed `/proc/config.gz`-derived `.config`
  (== running kernel config); `make olddefconfig` OK (rebuilt conf natively).
  Note: syncconfig recomputes compiler-derived symbols (`CONFIG_CC_VERSION_TEXT`,
  `CONFIG_GCC_VERSION`, `CONFIG_GCC_ASM_GOTO_OUTPUT_WORKAROUND`) to the *building*
  compiler (Debian gcc 12.2) — that is correct for our build; other config preserved.
- 18:02 UTC: build attempt 2 vs csrc-build → FAIL at NVIDIA `module_symvers_sanity_check`:
  csrc has no `Module.symvers`. Copied headers-tree `Module.symvers` (the running
  kernel's exported-symbol CRC table, 19,963 lines) into csrc-build.
- 18:03 UTC: build attempt 3 (`make -j12 modules SYSSRC=/root/nvdriver/csrc-build`,
  log `/root/nvdriver/dl/build3.log`): sanity checks passed (incl. cc_version_check),
  compiling nvidia/ objects. Result: see §3.

## 3. Findings / deviations / decisions

(to be filled as work proceeds)