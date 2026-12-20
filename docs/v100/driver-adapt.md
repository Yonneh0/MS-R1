# DRIVER-ADAPT — NVIDIA 580 kernel driver for V100 on MS-R1 (Lane A working log)

Owner: nvdriver (Lane A). Board: MS-R1 / 192.168.1.209, kernel `6.6.10-cix-build-generic`,
Debian 12, gcc 12.2.0, aarch64, 12 cores. GPU: Tesla V100S PCIe 32 GB on PCIe dock
(`0000:c1:00.0`, `10de:1df0` GV100GL, model string "Tesla PG500-216", rev a1), Gen3 x4 via 2-port OCuLink splitter (expected,
not a defect — lead 2026-12-20). BAR1 32 GiB @ `0x1800000000`, host window
`0x1800000000-0x27ffffffff` already in firmware; `[disabled]` decode bit flips on driver bind.

## 0. What `/root/nvdriver` on the board actually is (established 2026-12-20)

Not a clone of NVIDIA's tree and **not a git repo** (no `.git`). It is the
**`nvdriver` project** (`nvidia_rs.ko`): an open-source `#![no_std]` Rust kernel
driver for NVIDIA GPUs. Key facts from README +
`docs/FIELD-REPORT-v100-sxm2.md` + `HANDOFF.md`:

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

**Verdict (superseded 2026-12-20):** was assessed as viable *fallback* — proven on
V100-SXM2-32GB (`10de:1db5`), a DIFFERENT variant from ours (`10de:1df0` V100S-PCIe),
on kernel 7.0, not this vendor 6.6.10. Stock-580 path was then ruled out by the
operator (RM rejects the CIX root complex); nvdriver became the primary path.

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

### 3.1 FIRST insmod attempt: "Can't find an IRQ" — root-caused to wrong kernel headers

- 18:05 UTC: `insmod nvidia.ko` → probe of `0000:c1:00.0` failed, error -1:
  `NVRM: Can't find an IRQ for your NVIDIA card!` Board stayed healthy; no AER events.
- The gating check (nv-pci.c:332): `(pci_dev->irq == 0 && !pci_find_capability(MSIX))
  && nv_treat_missing_irq_as_error()` → errors on bare metal.
- Mystery: sysfs `/sys/bus/pci/devices/0000:c1:00.0/irq` reads **138** before AND after
  the probe, yet an instrumented rebuild (debug printk in nv-pci.c) shows the probe sees
  **irq=0**, `dev_name()` empty, `msix=0`, `msi=104` (=0x68, the real MSI cap offset).
- **Root cause: `/root/csrc` is NOT the source the running kernel was built from.**
  `diff` of its `include/` vs the headers package: **1,969 files differ**. Its
  `include/linux/pci.h` has a different `struct pci_dev` layout (extra
  `sysfs_lock`/`sysfs_files_created` members, `l1ss` field in a different position,
  IMS APIs present that the running kernel lacks). A module compiled against csrc's
  headers reads `pci_dev->irq` (and the embedded `struct device`) at wrong offsets →
  sees 0/empty even though the kernel's own view is irq=138.
- Corollary: `pci_find_capability(MSIX)` returning 0 is kernel-internal and correct;
  lspci's chain walk shows no MSI-X capability on this card (only single-vector MSI
  @0x68) — unusual for GV100, possibly strap/OTP or adapter-related; note, don't chase
  yet (MSI alone may suffice). The layout mismatch, not the cap walk, caused the probe
  failure.
- **Fix: build against the headers-package tree** (`/usr/src/linux-headers-...`, the
  tree shipped with the running kernel), not csrc. That tree lacked only
  `include/generated/autoconf.h`; generated it via the full csrc Kconfig + the running
  kernel's `.config` (`/proc/config.gz`, verified == headers-tree `.config`) and
  transplanted it into `/root/nvdriver/kbuild` (copy of the headers tree). Verified
  transform rules against a known-good autoconf/auto.conf pair (generated set ⊆ true
  set). kernel.release + utsrelease.h in the kbuild tree already read
  `6.6.10-cix-build-generic` (matches running vermagic exactly).
- Rebuild in progress (build5.log, log of the csrc-based build was build3/4).

### 3.2 Interrupt facts measured (kept for the record)

- Endpoint `c1:00.0`: `Interrupt: pin A routed to IRQ 138`; kernel irq_desc 138 exists
  (`/sys/kernel/irq/138`) but has no action in `/proc/interrupts` (nobody requested it —
  normal until a driver binds).
- Root port `c0:00.0`: IRQ 139 = ITS-MSI (PME/AER), enabled by pcieport at boot.
- GICv3 SPI virqs on this box are sparse (9–155); INTx 138 is a mapped GIC SPI.
- Device config space read flakily once (chain truncated at 0x78, 261 nonzero bytes) —
  re-reads fine; treat as read-path noise, not device state change (BARs/link/BAR decode
  all stable across reads). If config reads degrade during RM init, that is a link/signal
  finding, report immediately.

### 3.3 Hardware facts noted (lead's items 1-3 acknowledged)

- Link: `LnkSta: Speed 8GT/s, Width x4 (downgraded)` vs `LnkCap x16` — the known
  2-port-OCuLink-splitter topology. Not a driver issue; not chased.
- BARs after failed probe: Region 0 `0x61000000` 16M, Region 1 `0x1800000000` **32G**
  (decode-enable bit now set by pci_enable_device; `[disabled]` flag gone), Region 3
  `0x2000000000` 32M. Will re-capture after successful bind per lead's request.
- No `nvidia-drm` load planned (linlon_dp conflict); `nvidia-persistenced` deferred to
  the end; production posture note (HBM2 ECC + persistenced per volta-capability.md)
  goes in the doc once smi is up.

### 3.4 First successful bind + the REAL blocker: RmInitAdapter (0x24:0x72:1603)

With the headers-tree build (correct struct layout), nvidia.ko binds: probe sees
`irq=138`, module loads, GPU registers (`/proc/driver/nvidia/gpus/0000:c1:00.0`:
Model "Tesla PG500-216", UUID assigned, Device Minor 0, GPU Excluded: No).

RM init is DEFERRED to first open. On first open (any client):
```
NVRM: Chipset not recognized (vendor ID 0x1f6c, device ID 0x0001)
NVRM: The NVIDIA GPU driver for AArch64 has not been qualified on this platform ...
~440 ms later:
NVRM: GPU 0000:c1:00.0: RmInitAdapter failed! (0x24:0x72:1603)
NVRM: GPU 0000:c1:00.0: rm_init_adapter failed, device minor number 0
```
Deterministic: 4 attempts (2252s, 2260s, 2284s, 2455s), identical code every time.
`NVreg_ResmanDebugLevel=2147483647` produced no additional dmesg output.

Diagnostics dead-ends (vendor-kernel quirks, NOT GPU-specific):
- sysfs `resource0` reads return EIO for ALL devices (healthy NVMe included).
- `/dev/mem` reads return EFAULT ("Bad address") for all device MMIO.
- So user-context MMIO probing is unavailable; kernel-driver MMIO works (NVMe fine).
- No SMMU/IOMMU fault messages around the init window; AER clean; link stable.

Prior art on the board (`/root/nvdriver/docs/FIELD-REPORT-rtx-a4500-ga102gl.md:122`):
"`RmInitAdapter failed! (0x62:0x65:2205)`. A clean reboot recovered the card
immediately." — same failure class = GPU left in wedged state; recovery = power cycle.

ARM-specific angle found in the RM blob: `rm_is_chipset_io_coherent` /
`nvos_is_chipset_io_coherent` — RM checks chipset IO coherency (matters for GPU
DMA on ARM). CIX CP8180 coherency status unknown to RM (see "Chipset not recognized").

### 3.5 Userspace version skew (lead's Step 1/2) — provenance established

- `/usr/lib/aarch64-linux-gnu/libcuda.so.580.178.04` + `libnvidia-ml.so.580.178.04`
  + `/usr/bin/nvidia-smi` (580.178.04, aarch64) exist, timestamps Dec 20 03:58-04:00.
- `/var/log/nvidia-installer.log` (03:58): a `.run` install with `--no-kernel-modules`
  that FAILED at the libglvnd install-checker ("Internal error") after copying libs.
- NOT package-managed: dpkg shows only `nvidia-driver-pinning-580` (stub) + nvtop.
- 580.178.04 **aarch64 .run exists** (contrary to driver-plan §2's expectation that
  not every 580.x has an aarch64 build): HEAD 200, 314,757,575 B; downloaded,
  SHA256 `ef59ec5d24850e12d6f7550ec1f7cf84db53a84ce9c63eb3ba55ef5ed0c4f049`.
- 580.159.03 aarch64 .run SHA256 (sidecar pin per driver-plan §2):
  `545445863f84183f4d4769bd35cc00dde269d97f7923d6dff2031b7b52a907d8`.
- The nvdriver project ALSO staged on this board: `/lib/firmware/nvidia-rs/580.178.04/`
  (gv100.fw) — their proven stack = nvidia_rs.ko + stock 580.178.04 userspace,
  field-proven on V100-SXM2-32GB (`10de:1db5`, kernel 7.0/x86 hosts). NOTE: that is a
  DIFFERENT variant from ours (`10de:1df0` V100S-PCIe, model string "Tesla PG500-216");
  same GV100 silicon and 32 GB HBM2 class, not the same part.

Decision paused pending lead: version-skew fix direction (downgrade userspace to
159.03 vs build 178.04 modules vs pivot to nvdriver stack) interacts with the
RmInitAdapter blocker. Default plan (announced to lead): build 580.178.04 modules
(zero-risk, informative) while holding the userspace decision.

### 3.6 Board oddity noted

Something on the board ran `/usr/bin/nvidia-smi` (580.178.04) three times
(10:11-10:17 board time) against my loaded module — version-mismatch rejections,
harmless. Likely Lane B or the operator testing. Shared-box caution.

### 3.7 CONCLUSION: stock NVIDIA 580 driver cannot drive this board
(closes task-1's "580 modules" deliverable in substance — lead owns the plan-doc rewrite)

Evidence chain (all measured 2026-12-20):
1. Stock 580.159.03 aarch64 proprietary modules built clean against the running vendor
   kernel (correct vermagic `6.6.10-cix-build-generic SMP preempt mod_unload modversions
   aarch64`, zero errors/warnings) after fixing the build environment: headers tree
   missing `autoconf.h`, vendor host tools shipped x86-64, `/root/csrc` proved to be a
   DIFFERENT source drop than the running kernel (1,969 include-file diffs; its
   `struct pci_dev` layout mismatch caused a false `irq==0` probe failure until the
   build was re-based on the headers-package tree — §3.1).
2. `nvidia.ko` loads, binds `0000:c1:00.0` (probe sees irq=138), GPU registers
   (`/proc/driver/nvidia/gpus/0000:c1:00.0`: Model Tesla PG500-216, UUID, minor 0).
3. RM init (deferred to first open) fails deterministically, 4/4 attempts:
   `NVRM: GPU 0000:c1:00.0: RmInitAdapter failed! (0x24:0x72:1603)`, preceded ~440 ms
   by `NVRM: Chipset not recognized (vendor ID 0x1f6c, device ID 0x0001)` — RM's
   platform table does not know the CIX CP8180 root complex. The latency profile fits
   a timeout inside host-level init, not a card fault.
 4. Operator ruling (via lead, 2026-12-20): **stock NVIDIA drivers do not work on this
    board.** The supported path is the nvdriver project (github.com/nvdriver/nvdriver,
    `nvidia_rs.ko`) — an open driver whose feature set includes not carrying NVIDIA's
    platform/restriction gates.

The built stock trees are retained as diagnostic artifacts:
`/root/nvdriver/nv580/` (580.159.03) and `/root/nvdriver/nv580-178/` (580.178.04,
built but superseded by the ruling before load). Neither is loaded; nothing from
either tree is installed system-wide.

### 3.8 nvdriver pivot — state at gate report (2026-12-20 ~18:35 board time)

Facts established for the build (reported to lead; awaiting go on Rust install):
- `/root/nvdriver` = nvdriver project tree, NOT a git repo (no `.git`; both
  `git remote -v` and `git log` fatal). Files dated Dec 20 03:36-03:40, pre-dating
  this session. Exact commit unverifiable; README cites PRs #1974/#1976 (newer than
  the field report's cbaa0fe).
- Firmware ALREADY STAGED + hash-verified: `/lib/firmware/nvidia-rs/580.178.04/gv100.fw`
  sha256 `681b0cee99790916693178bafef281d648113f6f653abb5a50ac9e43f803aecc` matches
  FIELD-REPORT-v100-sxm2.md exactly.
- Userspace 580.178.04 installed (matches nvdriver's proven pairing).
- No rustc/rustup/cargo on board; kernel has NO CONFIG_RUST — but nvdriver's build
  does not need it (out-of-tree bare-metal rustc: `--target=aarch64-unknown-none`,
  `--edition=2024`, `-Z branch-protection=pac-ret` auto from CONFIG_ARM64_PTR_AUTH_KERNEL=y,
  BTI auto-skipped, RUSTC_BOOTSTRAP=1, C-shim via kbuild). Toolchain plan: rustup +
  pinned 1.100.0 under `/root/nvdriver/.rustup` + `/root/nvdriver/.cargo` (no system
  footprint). static.rust-lang.org + sh.rustup.rs reachable (HTTP 200).
- No prebuilt .ko/.deb in tree; build required.
- No boot-reload leftovers from the failed .run (modules-load.d/modprobe.d clean,
  no nvidia .ko in /lib/modules).
- Device released: rmmod nvidia done, my /dev nodes removed, lsmod clean.
- Kernel-build readiness for their `make -C $(KERNEL_OUTPUT) M=kernel-open modules`:
  `/root/nvdriver/kbuild` prepared (autoconf.h transplanted, aarch64 genksyms/modpost/
  fixdep); no objtool/BTF/sig/CFI gates in vendor config.
- Field-report caveats carried forward: first-start flakiness (retry), no clock writes
  during model load, stale-BAR-rebind quirk (rmmod+modprobe clears), power.draw N/A,
  300 W self-enforced, PMU/VOLT paths = DO NOT TOUCH without explicit approval
  (dellgpu GHES incident history).

### 3.9 nvdriver build — inputs, toolchain, DMA preflight (2026-12-20 ~18:45 board time)

**Build input = named commit, per lead:**
- Clone: `github.com/nvdriver/nvdriver` → `/root/nvdriver/checkout` (the lead-suggested
  path `/root/nvdriver/src` collides with the mystery tree's own `src/` Rust dir —
  deviation noted). Mystery tree kept as reference only.
- HEAD: `e4159100d7148f62c53b6d48fc6e8174446b7f57` (master).
- Delta from field-report revision `cbaa0fe` ("gsp: proactive multi-gen
  Turing-Blackwell parity (Wave 7C)"): **1891 commits**. master chosen for the ARM64
  non-coherent DMA work; the two trees are NOT blended.

**Toolchain (build prerequisite record):**
- rustup at `/root/nvdriver/.rustup` + `/root/nvdriver/.cargo` (zero system footprint).
- Default toolchain rustc reports `1.100.1 (20ddd0171 2026-11-25)`; repo pins
  `rust-toolchain.toml` channel `1.100.0` (installed:
  `1.100.0-aarch64-unknown-linux-gnu`).
- Targets installed: `aarch64-unknown-none` (the kernel target),
  `x86_64-unknown-none`, `aarch64-unknown-linux-gnu`.
- Build flags per utils.mk (ARM64 branch): `--edition=2024 --crate-type=lib
  --target=aarch64-unknown-none --emit=obj -C opt-level=2 -C panic=abort
  -C relocation-model=static -C code-model=small -C target-feature=-neon
  -C force-frame-pointers=yes -C overflow-checks=yes -C debuginfo=1`;
  `-Z branch-protection=pac-ret` auto-enabled (CONFIG_ARM64_PTR_AUTH_KERNEL=y),
  BTI auto-skipped (CONFIG_ARM64_BTI_KERNEL unset); RUSTC_BOOTSTRAP=1.

**DMA/SMMU preflight (before first load, per lead):**
- GPU `0000:c1:00.0` sits in iommu group 1, **type DMA** (translated, NOT identity).
- Two ARM SMMU-v3-class controllers: `smmu3.0x000000000b010000`,
  `smmu3.0x000000000b1b0000`; ias/oas 40-bit; cmdline carries
  `arm-smmu-v3.disable_bypass=0` (bypass permitted by CIX policy).
- Board's SMMU actively serves display/NIC/WiFi/AIPU; the GPU group was created at
  stock-module bind time (`nvidia ...: Adding to iommu group 1`, t=1701 s).
- Read for the nvdriver story: its ARM64 path does explicit non-coherent DMA cache
  sync (`dma_sync_single_for_cpu/device`) — designed exactly for translated,
  non-snooping PCIe DMA like this board's. The stock RM's chipset-coherency check
  (`rm_is_chipset_io_coherent`, §3.4) is the mirror image of the same hardware fact.

**Kernel-rebuild reserve policy (operator/lead, 2026-12-20):** kernel upgrade is
authorized but NOT needed today (nvdriver needs no CONFIG_RUST). Triggers: a named
kernel symbol/config the vendor kernel genuinely lacks, or an SMMU/DMA posture
requiring a config change. Non-negotiables if exercised: (1) Mali lockdown preserved
exactly (blacklist + install mali_kbase /bin/false + deleted .ko + package hold +
dpkg-divert; prove via System.map/lsmod that mali_kbase cannot bind — a kernel that
loads it is a bricked bench visit); (2) rebuild on CIX vendor source, never a
mainline bump (pci-sky1.c, phy-cix-pcie.c, CRU, pinctrl, SMMU quirks,
cix-build-generic config; running config as baseline diff); (3) never remove the
booting kernel — explicit GRUB fallback, verify before delete; (4) nvdriver DKMS is
a trap here — manual insmod only until the operator asks for persistence.

**Out-of-tree module prerequisite on this kernel (costs a day if undiscovered):**
the vendor headers tree (`/lib/modules/6.6.10-cix-build-generic/build`) is missing
`include/generated/autoconf.h` and ships **x86-64 host tools** (genksyms, modpost,
fixdep). Working recipe (used for both the stock-580 and nvdriver builds):
copy the tree to a scratch dir, transplant `autoconf.h` generated from the running
config (`/proc/config.gz`), replace host tools with natively-built aarch64
binaries from a full-source build of the SAME kernel (`/root/csrc` — but note its
headers are NOT the running kernel's headers; §3.1), then build with
`KERNEL_OUTPUT=<scratch tree>`. This applies to ANY out-of-tree module here, not
just nvdriver.

**Upstream parameter facts recorded (lead, 2026-12-20):**
- `install.sh` traps (do not run): installs pinned `volta-forever` on GV100 for
  CUDA 13 (our toolkit is CUDA 12.9 → `SKIP_VOLTA_FOREVER=1` if ever used) and
  writes `/etc/modprobe.d/nvdriver.conf` + udev rules = boot persistence we deferred.
  Manual equivalents if needed: `options nvidia_rs pci_target=* runtime_engines=1`,
  `BIND_DEV_NODES=1` publishes device nodes.
- `uvm_pma_window=0` is the default fail-closed on GV100/pre-GSP: if
  `nvidia_rs_uvm_bridge` is ever loaded and UVM allocations fail, that flag is why.
- Clocks — CORRECTED per operator (2026-12-20): our card is V100S-PCIe (`10de:1df0`);
  **1107 MHz HBM is its RATED spec**, not an unlock. nvdriver's `v100_hbm_ndiv=0`
  (877.5 MHz) is a family-wide safety default aimed at low-power SXM2 parts — a ~26%
  derate on this card. Upstream #76's hang/NaN report is against a NON-S
  V100-PCIE-32GB (clocks above spec there) — does not automatically indict 1107 on
  the S. Divider arithmetic: GPC MHz = ndiv×7.5 (184→1380 = measured max SM);
  HBM MHz = ndiv×13.5 (82→1107 = rated). CONSEQUENCE: bring-up keeps driver
  defaults (working driver first, no v100_* overrides), but benching at defaults is
  NOT a stock-equivalent baseline and must be labeled as such; the card-at-spec
  measurement happens post-bring-up with operator sign-off. Whether nvidia_rs can
  hold 1380 MHz GPC at all is a separate post-NVML question (above 1290 needs PMU
  VOLT V/F, which their field report says answers NV_ERR_NOT_SUPPORTED — if
  unreachable it is a driver delta, distinguished by the `GV100 P0 GPC NDIV request
  capped` dmesg line). No clock moves without operator approval.
- `v100_pmu_volt=1` default (VBIOS-driven auto V/F, leave it); `v100_p0_volt_uv`
  NOT set; expect `v100_p0_gpc_ndiv=511` → P0 capped 1290 MHz with
  `GV100 P0 GPC NDIV request capped` in dmesg — capture that line (it is the
  driver's default open-loop cap, not dock slowness; stock's 1530 MHz is not the
  baseline here).
- Gates: `check_kernel_module.py` runs as part of `make modules` (must pass before
  load). `tools/validate_all.sh` (36-step unit/oracle/QEMU suite) SKIPPED per lead
  — not blocking bring-up.

### 3.10 nvidia_rs.ko BUILD RESULT (2026-12-20 ~18:55 board time)

**Built:** `/root/nvdriver/checkout/kernel-open/nvidia_rs.ko` — 18.7 MB, from
`e4159100d7148f62c53b6d48fc6e8174446b7f57` (master), vermagic EXACT
(`6.6.10-cix-build-generic SMP preempt mod_unload modversions aarch64`),
MODPOST clean. Also built: `nvidia_rs_modeset.ko`, `nvidia_rs_peermem.ko`
(not loaded at bring-up). Compiler note: kernel was built with Arm GNU
Toolchain 12.3.1; we build with Debian gcc 12.2.0 — kbuild warns, ABI-compatible.

**Reproduce:**
```sh
cd /root/nvdriver/checkout
RUSTUP_HOME=/root/nvdriver/.rustup CARGO_HOME=/root/nvdriver/.cargo \
PATH=/root/nvdriver/.cargo/bin:$PATH \
ARCH=arm64 KERNEL_OUTPUT=/root/nvdriver/kbuild make modules
```

**Local deviations (both recorded in-tree):**
1. `/root/nvdriver/kbuild/include/linux/pci.h`: transplanted the
   `pci_dev_is_disconnected()` inline from the CIX csrc tree (pci.h:2475) — the
   headers-package snapshot lacks it; `sriov_reveal.c` needs it. (Build-tree fix,
   same class as the autoconf.h transplant.)
2. `checkout/kernel-open/Kbuild`: excluded `nvidia_rs_drm.o` — the RUNNING kernel
   does not export `drm_gem_prime_handle_to_fd`/`drm_gem_prime_fd_to_handle`
   (verified absent in `/proc/kallsyms`; the csrc source drop HAS them — another
   csrc≠running-kernel divergence). NVIDIA-GPU DRM/KMS is not needed for headless
   compute; board display is driven by CIX linlondp. Comment in Kbuild explains.

**Hygiene gate (`check_kernel_module.py`): 17/18 pass, 1 FAIL — pending lead ruling.**
- FAIL: `no_Rust_object_calls_to_memcpy_memset_memmove` — on aarch64 without NEON
  (their kernel-mode flags `-C target-feature=-neon,-fp-armv8`), LLVM emits
  external calls to `memcpy`/`memmove`/`memset`; x86_64 inlines them (hence every
  x86 field report shows 0). The references resolve at load to the KERNEL's own
  exported `memcpy`/`memmove`/`memset` (MODPOST passed; nothing custom, nothing
  libc). CLAUDE.md/AGENTS.md state the rule absolutely; no ARM64 carve-out exists
  in the code. Assessed as an upstream gap for ARM64 builds, not a defect in the
  module. Recommendation sent to lead: proceed + record deviation.
- PASS (notable): `largest_stack` 880 (≤1024), no NEON/FP registers, no x18
  clobber under SCS, no unsupported GOT relocations, protocol exports present,
  no unresolved private/Rust-runtime symbols. IBT gate n/a (kernel lacks BTI;
  `functions_without_endbr`/`data_relocation_targets_without_endbr` informational).
- `tools/validate_all.sh` (36-step) skipped per lead.

### 3.11 Memcpy-gate evidence (lead-mandated, pre-load) — all three agree

Command outputs, board r1, 2026-12-20:

```
$ nm -u nvidia_rs.ko | grep -Ew 'memcpy|memmove|memset'
                 U memcpy
                 U memmove
                 U memset

$ grep -wE "memcpy|memmove|memset" /proc/kallsyms
ffffaf6f0aedfa70 W memcpy
ffffaf6f0aedfa70 W memmove
ffffaf6f0aedfcc0 W memset

$ grep -Ew 'memcpy|memmove|memset' /root/nvdriver/kbuild/Module.symvers
0x4829a47e  memcpy   vmlinux  EXPORT_SYMBOL
0x5a9f1d63  memmove  vmlinux  EXPORT_SYMBOL
0xdcb764ad  memset   vmlinux  EXPORT_SYMBOL
```

Reading: the module's three undefined copy symbols bind at modpost to the
kernel's OWN exported `memcpy`/`memmove`/`memset` (CRC-versioned in
Module.symvers — the binding is real, not incidental). On arm64 these appear
as weak (`W`) symbols in kallsyms (arch alias form) — a stricter `T|t` grep
misses them; the loose word-grep above is the correct probe. No libc, no
shim-internal definitions involved. Lead verdict: correct behaviour, not a
leak; GO recorded with this evidence. Upstream issue: drafted (no gh/auth on
board) — handed to lead for filing; see §3.12.

### 3.12 Staged bring-up ladder result (GPU_BRINGUP_GUIDE §5) — STOP at stage 8

Each stage: `rmmod` + `insmod nvidia_rs.ko pci_target=0000:c1:00.0
driver_version=580.178.04 bringup=N runtime_engines=0` + first-open trigger
(15 s timeout; errno 95 EOPNOTSUPP accepted per guide; any other errno = STOP).

| Stage | Result |
|---|---|
| 0 (software gate) | CLEAN — errno 95, zero new dmesg beyond probe lines |
| 1 (MC enable) | CLEAN — note `4d430001 00000000` |
| 2 (timer init) | CLEAN — notes `4d430001`, `544d0001` |
| 3 (pre-stage reset) | CLEAN — `4d430004 1fecdff1` status readback recorded |
| 4 (BAR2 setup) | CLEAN — `4232xxxx` series |
| 5 (NVDEC HS Falcon) | CLEAN |
| 6 (PFIFO load/unload) | CLEAN — `4649xxxx` series, `46490001 00060000` |
| 7 (PGRAPH InitLocked/StateLoad/Unload) | CLEAN — `42320006 00000000` |
| **8 (OBJACR Load/Unload SEC2/PMU)** | **FAIL — open errno 5 (EIO)** |
| 9, runtime_engines=1 | not reached |

Stage-8 failure sequence (dmesg verbatim preserved on board): `4143xxxx`
register traces → **4.0 s poll stall** → register `0x41430030` reads
**`0x00000065`** → more traces (`41430034 1fec9ff1`, `41430001 ffff0004`)
→ EIO. No oops, no SMMU fault, no AER; PCI stable (Mem+ BusMaster-, 8GT/s x4).

**Root-cause hypothesis (tested — see §3.15 for the result):** the project's own
**#160 "SXM2 0x65"** issue class. FIELD-REPORT-v100-sxm2.md:179: *"`nvlink=0`
and `enable_resizable_bar=0` are from the #160 workaround set; on a single GPU
without NVLink peers they are the conservative choice."* Their working config ran
on V100-SXM2-32GB (`10de:1db5`) — a DIFFERENT variant from ours (`10de:1df0`
V100S-PCIe). My ladder runs used module DEFAULTS — modinfo confirms
`enable_resizable_bar` defaults to **1** (BAR1 ReBAR resize at probe) and `nvlink`
defaults to **1** (GV100 NVLink 2.0 MINION+AN0 discovery). Our card is a single
GPU on a third-party dock with no NVLink peers. Hypothesis: the 0x65-after-4 s
stall belongs to the #160 family and the workaround pair fixes it. **Result:
DISPROVEN for this instance — see §3.15.**

**Proposed retry (pending lead GO):** `rmmod` (refcnt was 1 after the failed
open — if busy, STOP and report, never force) then
`insmod ... bringup=8 runtime_engines=0 nvlink=0 enable_resizable_bar=0`
(stock clocks otherwise: no v100_hbm_ndiv / v100_p0_gpc_ndiv / v100_p0_volt_uv).

### 3.15 Stage-8 retry with #160 pair: IDENTICAL FAILURE; 0x65 decoded as NV_ERR_TIMEOUT

Recovery first: `rmmod` refused (refcnt 1, no userspace holders). sysfs unbind —
first attempt with value `1` failed `ENODEV` (wrong value: `drivers/base/bus.c:242`
`unbind_store` looks the device up BY NAME; the write never reached teardown).
Corrected write `echo 0000:c1:00.0 > .../driver/unbind` (20 s guard): detach OK,
**refcnt 1→0** — the leaked reference was tied to bind state; detach released it.
`rmmod` then clean. (So: a failed stage-8 open IS recoverable via unbind; the
leak is "reference held until detach", not permanent — but it does mean rmmod
alone can never clear it.)

Retry: `insmod ... bringup=8 runtime_engines=0 nvlink=0 enable_resizable_bar=0`
→ **identical failure**: `41430024 007fdf79` → `41430025 007fdf78` → **4.0007 s
stall** → `41430030 00000065` → same terminal sequence (`41430034 1fec9ff1`,
`41430001 ffff0004`, …) → open errno 5 (EIO). Module re-stuck (refcnt 1).
**The #160 workaround pair changes nothing for this instance.**

Decode: **0x65 = NV_ERR_TIMEOUT** in their source (`gpu/fake_gsp.rs:31`
`NV_ERR_TIMEOUT = NvStatus(0x65)`; also `gr_golden.rs:80`, `falcon_ls_start.rs:94`,
`gr_load_sequence.rs:27`; `acr_unload.rs:696` explicitly handles 0x65 in the ACR
path). NOT_SUPPORTED is **0x56** — a different value. So stage 8 = the ACR/OBJACR
load handshake on SEC2/PMU TIMED OUT (4 s poll window; firmware never completed).
Deterministic across two parameter sets → systematic mismatch or missing
prerequisite, not random bad state.

Assessment: their validated vehicle is `10de:1db5` (V100-SXM2); ours is
`10de:1df0` (V100S-PCIe) — same GV100 silicon, different variant; the #160
workarounds were derived from the SXM2 cases and do not cover this instance.
Candidate causes (prials order): (1) ACR image/selection mismatch for the 1df0
variant (`acr_image.rs`/`acr_load.rs` pick the image per chip); (2) SEC2/PMU
power/rail prerequisite unmet on the dock; (3) residual card state (least likely
given determinism; only hardware-side variable untested).

Options sent to lead: (a) operator power-cycle + one stage-8 retry; (b) offline
source diagnosis of the ACR path (no board risk); (c) both in parallel (lead's
likely pick); (d) upstream report — new data: ACR timeout on 1df0 unaffected by
#160 set, plus the stuck-refcount defect (second upstream issue drafted).

**BAR1-resizable answer (provisional):** with default `enable_resizable_bar=1`,
BAR1 came up at 32G @ `0x1800000000` (ReBAR aperture) — yes, resizable by
default; #160's SXM2 workaround disables it. Final confirmation via
`nvidia-smi -q` once engines are up.

**SMMU observation (boot-time, pre-existing):** `iommu
smmu3.0x000000000b1b0000: IOMMU driver was not able to establish FW requested
direct mapping` (t=2.6 s, second SMMU controller). GPU's iommu group (1, DMA
type) created fine. Noted for the record.

### 3.13 CORRECTION: card identity and clock baseline (operator, via lead)

`10de:1df0` = **Tesla V100S PCIe 32 GB** (not a generic V100/SXM2 part):
- **1107 MHz HBM is the RATED memory clock** — spec, not an unlock. nvdriver's
  `v100_hbm_ndiv=0` → 877.5 MHz is a family-wide safety default aimed at the
  low-power SXM2 parts: a **~26% derate on this card**.
- Measured max SM **1380 MHz**; nvdriver's default open-loop GPC cap is 1290 MHz.
  Their "tuned" column is largely our factory baseline; their defaults understate
  this card on both axes.
- Issue #76's hang/NaN report at 1053/1107 MHz is against a **non-S**
  V100-PCIE-32GB (clocks genuinely above spec there) — does not automatically
  indict 1107 on a V100S.
- Divider arithmetic (verified against both published points): GPC MHz =
  ndiv × 7.5 → **184 = 1380**; HBM MHz = ndiv × 13.5 → **82 = 1107**.
- Consequences: bring-up keeps driver defaults (no v100_* overrides — working
  driver first); **benching at defaults is NOT a stock-equivalent baseline** and
  must be labeled as such; whether nvidia_rs can hold 1380 MHz GPC at all is a
  post-NVML experiment (above 1290 needs PMU VOLT V/F, which their field report
  says answers NV_ERR_NOT_SUPPORTED — if unreachable it is a DRIVER delta, and
  the `GV100 P0 GPC NDIV request capped` dmesg line distinguishes it from a dock
  problem). No clock moves without operator sign-off.

### 3.14 Stuck-module state after stage-8 failure (pending lead decision)

`rmmod nvidia_rs` → "Module in use". refcnt = 1 with **no userspace holders**
(fuser clean; /proc/*/fd scan clean; initstate=live) — the failed stage-8 open
left a kernel-internal reference (error-path artifact of the partial ACR load).
Board otherwise healthy: no oops, no SMMU fault, no AER, PCI stable
(Mem+ BusMaster-, 8GT/s x4).

Recovery options presented to lead: (a) sysfs driver **unbind** (their
GPU_BRINGUP_GUIDE's documented stop request; software detach only — no FLR, no
bus reset, no reboot), (b) board reboot (operator window), (c) leave stuck.
Recommended (a), fallback (b). After recovery: retry stage 8 with the #160
workaround set (`nvlink=0 enable_resizable_bar=0` — NOT clock overrides), then
9, then runtime_engines=1, then nvidia-smi.

### 3.16 P1–P4 diagnosis results (lead decision: (c), both parallel) + BAR1 answer

(Section order note: §3.13/§3.14 were inserted after §3.15 chronologically;
content is complete, numbering preserved to keep cross-references stable.)

**Board state:** module cleared via BDF unbind (refcnt 1→0, rmmod OK, device
unbound, zero nvidia modules) — read-only phase, per lead.

**BAR1 under `enable_resizable_bar=0` (the number feeding the second-V100 plan):
32G @ `0x1800000000`, identical before AND after** (pre-snapshot vs
`bar-after-rebar0.txt`). Disabling ReBAR costs nothing on this card. Caveat:
cannot yet distinguish "32G native" from "set by an earlier rebar=1 probe and
persisting" — power-cycle + fresh rebar=0 probe settles it (post-cycle
checklist item; lead concurs, wants it stated precisely, either outcome fine).

**P1 — silicon stepping:**
- PCI identity: `10de:1df0`, **rev a1** (`lspci -n`).
- Driver's GV100 identification value: **`PMC_BOOT_0 = 0x140000a1`**
  (`nvlink_gv100.rs:1257`, used to identify GV100 for UPHY/PLL ops). Note the
  constant itself encodes `a1` — lead's point: if the comparison were exact
  (not masked), a revision mismatch would fail IDENTIFICATION and break far
  earlier than stage 8; stages 0–7 clean weakens the pure-identification form
  and pushes toward revision-sensitive CONTENT inside the firmware.
- Our card's actual boot_0 value: **NOT recorded anywhere** — no dmesg line
  ever logged it (full-history grep; stock driver never got far enough to print
  GPU info on this board). Capture planned via throwaway load (lead directive);
  mechanism pending (driver does not log it; /dev/mem + sysfs resource reads are
  dead on this kernel — see §3.4).
- ACR path keying: **no chip_id / chip_rev / boot_0 keying found** in
  `acr_load.rs`, `acr_image.rs`, `falcon_ls_start.rs` — ACR image prep is
  generic. Per-chip ACR files exist for OTHER chips (`gv11b_acr.rs`,
  `gp106_acr.rs`); GV100 goes through `acr_load.rs` ("chip HAL 0x23").
  Selection is family-level, no visible revision branch → if SEC2/PMU ACR
  ucode is stepping-sensitive, the sensitivity lives in firmware content, not
  code keying.

**P2 — ACR-off / degraded path: NONE FOUND (so far).** 92 module params, zero
acr/skip/disable/fallback matches; bring-up ladder cumulative (no skip stage).
HAL gating search ongoing.

**P3 — firmware variant correctness:**
- Container format (`tools/extract_gv100_firmware.py` docstring): magic
  `NVRSFW01`, version, record count, sha256 of SOURCE kernel object, then 64-byte
  records keyed by **descriptor/bundle/tag addresses in the project's analysis
  database** — NOT by chip id/revision. Family-level pack (GV100), extracted
  from 580.178.04. No per-revision selection mechanism → the pack either covers
  our stepping's needs or it doesn't. (Lead directive: parse the actual
  `/lib/firmware/nvidia-rs/580.178.04/gv100.fw` header + records directly —
  result appended below when done.)
- Their own bootstrap analysis (`reports/gpu-acr-bootstrap.txt`): ACR bootloader
  match PROVEN (decoded tag23 SHA256 `f21f1cfb…` == `/lib/firmware/nvidia/gv100/
  acr/bl.bin` bytes 512..1280) — but their words: *"This proves matching
  bootloader bytes only. Main ACR load image differs and its compatibility is
  NOT established by this match."*
- Board carries stock ACR firmware too: `/lib/firmware/nvidia/gv100/acr/` has
  `bl.bin`, `ucode_load.bin`, `ucode_unload.bin` (nvdriver uses its own
  container; noted for completeness).

**P4 — reports/ ground truth on ACR + 0x65:**
- Chip HAL 0x23 (decimal 35) selects the SEC2 path: `+248=028470` (bootloader
  size / HWCFG-derived IMEM capacity logic), `+250=028502` (follows SEC2+3a0),
  `+2e8=028579`. Original HS runner call `016741`: `(GPU, round256(image),
  0x100, 1, 2, 1, 0)`, descriptor usage `a0=82`, backing allocation + CPU
  map/copy/unmap.
- **0x65 = TIMEOUT is a recognized terminal status in their ACR code** —
  `acr_unload.rs:696`: *"a status other than zero and 0x65 does not end the
  wait and is returned once the Falcon halts"*; on `status == TIMEOUT` the
  unload path calls `pmu_slot_508()` and breaks. The LOAD path
  (`acr_load.rs:~787-830`) polls falcon IRQSTAT/REG_DC with a timeout and
  treats TIMEOUT as failure (→ our EIO). **Asymmetry: unload special-cases
  0x65; load fails on it.** Real-RM semantics treat 0x65 distinctly, not as a
  generic error.

**Synthesis:** deterministic 4 s SEC2/PMU ACR handshake timeout on `1df0` rev a1,
unaffected by the #160 pair; family-level firmware pack with no revision
discrimination; their own docs flag the main ACR load image's compatibility as
unestablished. Leading hypothesis: the GV100-family ACR image/sequence does not
complete on this later GV100 stepping (V100S-class). Upstream questions stand
(issue B): is the ACR image stepping-sensitive, and is there a supported no-ACR
/degraded bring-up path for pre-GSP Volta?

### 3.17 Firmware pack parsed + PMC_BOOT_0/42 captured (lead directives)

**gv100.fw parsed directly** (`/lib/firmware/nvidia-rs/580.178.04/gv100.fw`,
472,613 B, sha256 `681b0cee…` confirmed): magic `NVRSFW01`, version 1, **85
records**, source-object sha256 `5269a23f…`. Record fields: descriptor /
bundle / tag / decoded_size / stored_bytes / flags / offset / reserved / sha256.
Records are keyed by **descriptor+bundle+tag addresses in the project's analysis
database ONLY — no chip-id, no revision, no instance field anywhere in the
format**. Confirms: the pack is family-level (GV100) with zero revision
discrimination; record sizes range 4 B to ~18 KB (the multi-KB records are the
image candidates; descriptor→content mapping lives in their analysis DB, not
the file). "Does the pack cover 1df0 rev a1?" is therefore not a selection
question — the pack is either right for our stepping's content or it isn't.

**PMC_BOOT_0 / PMC_BOOT_42 captured** (throwaway read-only module `bootid`,
ioremap BAR0 of 0000:c1:00.0, read +0x0 and +0xa00 per `chip_arch.rs` decode
map; module built against `/root/nvdriver/kbuild`, loaded, read, unloaded —
board left clean):

```
bootid: 10de:1df0 rev a1  PMC_BOOT_0=0x140000a1  PMC_BOOT_42=0x140a1000
        arch=0x140  impl=0x0  chip=0x140  major=0xa  minor=1  minext=0
```

Reading:
- **PMC_BOOT_0 = 0x140000a1 — EXACT match** with the driver's GV100
  identification constant (`nvlink_gv100.rs:1257`). Chip identification
  passes; the stage-8 failure is NOT an identification mismatch. (The `a1`
  suffix is the constant chip-type identity byte — GB203 reads 0x1b3000a1,
  GB206 0x1b6000a1 — not the stepping.)
- **PMC_BOOT_42 = 0x140a1000** → arch 0x140 (GV100), impl 0, chip 0x140,
  **major_rev 0xa, minor_rev 1, minor_ext_rev 0** — stepping **A1.0**,
  consistent with PCI rev a1. First time this card's stepping has been
  recorded anywhere (lead: "we have never recorded the stepping").
- Implication: with identification exact and the pack revision-blind, the
  remaining variant question is whether the SEC2/PMU ACR image content in the
  580.178.04-derived pack matches an A1.0 GV100's expectations — exactly
  issue B's upstream question. The field report's card (1db5) stepping was
  never recorded either; if upstream can state it, the comparison settles
  whether "later stepping" is even the delta.

### 3.18 Bonus read: reports/ corpus map (pointer note; deep reads deferred)

`checkout/reports/` = 1,929 files of RE records. Relevant for our open items:
- **ACR**: `gpu-acr-firmware.txt` (580.178.04 GV100 ACR payload preparation;
  source object sha256 `5269a23f…` — matches our gv100.fw container header's
  src hash exactly, confirming provenance); ACR+128 bootstrap `016931`,
  tagged bundle `011430c8` (matches our container's record bundles);
  "Production image is tag26, metadata 1a, debug 24/19, fallback 23/18";
  bootstrap entry gated on preflight/region setup + `ACR398 != 0`.
  `gpu-acr-decoded-installed-comparison.json`: chunk-match analysis of decoded
  records vs installed stock files (bundle 0x11430c8 tag 0x24 ↔
  `/lib/firmware/nvidia/gv100/acr/ucode_load.bin`, partial 256-byte chunk
  matches recorded).
- **BAR1/P2P (second-V100 plan)**: `gv100-dynamic-bar1-rea/` (GV100 dynamic
  BAR1 RE), `gpu-bar1-setup-original.json`, `vmm-p2p-parity-rust.json` /
  `vmm-p2p-parity-stock.json` — pull these when the multi-GPU/BAR1 questions
  become active.
- Stage-7 experiment preflight finding (recorded in lead message): stock
  major-195 nodes are opt-in via `compat_chardev_major=1` (rmapi_node.c:1241,
  default 0) — required for stock nvidia-smi/NVML to see the device.

  Connection to record: this is the module-parameter face of `install.sh`'s
  `BIND_DEV_NODES=1` (which writes the udev rules for the same stock nodes).
  Without it, engines can be fully up and `nvidia-smi -L` still reports no
  devices — a false negative of our own making. Any future stage experiment
  that intends to validate NVML MUST pass `compat_chardev_major=1`.

### 3.19 RESUME CHECKLIST — board unreachable since ~19:0x local (10:46Z-ish
last good contact); execute IN ORDER when it returns. No probing / no power
actions until lead clears (lead runs a bounded liveness watch + asking the
operator; first-seen timestamp must stay clean).

0. **First contact — characterize, don't act:** `uptime` (detects an unseen
   reboot — if uptime is small, the board restarted on its own or was
   cycled; record boot time + `last -x | head` + `journalctl -b -1 -p err`
   tail for the previous boot's error summary), `lsmod | grep -iE "nvidia|
   mali"`, `lspci -nn -s c1:00.0` + `ls /sys/bus/pci/devices/0000:c1:00.0/
   driver` (expect: unbound), `dmesg | tail -20` (anything since last
   contact?). Report all of this to lead BEFORE any experiment.
1. **Confirm clean state:** zero nvidia modules, device unbound, no stuck
   refcounts, no pending work. If anything is loaded/stuck: BDF-unbind
   recovery path (value = BDF), then re-verify.
2. **Stage-7 experiment** (lead GO already given; one attempt):
   ```
   insmod nvidia_rs.ko pci_target=0000:c1:00.0 driver_version=580.178.04 \
       bringup=7 runtime_engines=1 compat_chardev_major=1
   ```
   then first-open per guide, full dmesg capture, `nvidia-smi -L`,
   `ls -l /dev/nvidia*`. If EIO + stuck refcnt: BDF-unbind recovery, record,
   stop (do NOT auto-escalate to cold cycle — lead's ladder: cold cycle only
   if stage 7 fails *through* stage 8, i.e. runtime overrides the bound).
3. **NVML capture set** (only if NVML comes up; then STOP — no benching,
   lead releases Lane B): `nvidia-smi -L`; `-q -d SUPPORTED_CLOCKS` (the
   1107 arbiter); `-q -d CLOCK,POWER,ECC,PERFORMANCE`; BAR1 from `-q`
   beside the `lspci -vvv` line; engine-running report from the driver.
4. **Cold-boot rebar=0 BAR1 probe** (only within a cold cycle, per lead's
   ladder): fresh power-on → `enable_resizable_bar=0 bringup=0` → read BAR1
   → settles native-vs-persisted 32G. Flashing stays last, only per
   `firmware/FLASH-SPEC.md` + `FlashUpdate/README.md`, announced before
   touching anything.
5. **Ghost-rmmod hunt** (read-only; the ~10:21 `rmmod nvidia-nvlink` came
   from `bash -c rmmod nvidia && …` — neither lane nor operator ran it):
   grep `/usr/share/cix/`, `/etc/systemd/`, `/lib/systemd/system/`, cron
   dirs (`/etc/cron*`, `systemctl list-timers --all`) for `rmmod`,
   `modprobe`, `nvidia`, `mali`. **Key question:** can any of them load
   `mali_kbase` via a path NOT covered by the blacklist +
   `install … /bin/false` + divert layer? (FACTS.md already documents
   `/usr/share/cix/bin/gpu/check_gpu_driver.sh` doing unscheduled
   `insmod $(find /lib/modules -name mali_kbase.ko)`.) Report all findings,
   benign or not — a board that edits its own GPU module state is a
   variable in every experiment.

Prepared but not yet fired (board-blocked): the `0x4143xxxx` engine-owner
decode (see §3.20 interim frame) and the issue-B additions (bootstrap
concession quote, no-discrimination format fact, ACR-disable knob request,
"what PMC_BOOT_42 was your 1db5" question).

### 3.20 Interim frame for the 0x41430030 decode (board-blocked; from
material already extracted this session — NOT a final answer)

- The polled falcon runs the ACR HS image; chip HAL 0x23 (GV100) routes it
  through the SEC2 path per `acr_load.rs` header + `gpu-acr-bootstrap.txt`
  ("028502 follows actual GPU2308 SEC2+3a0"). Poll registers: falcon
  `IRQSTAT` (bit 3 pending) / `REG_DC` (bits 12-14 state==5, or 0x7000
  clear), timeout `BIND_CHECK_LINE=0x2a5` (`acr_load.rs:787-830`).
- **Counter-evidence to a pure "SEC2-on-Volta" headline:** the field
  report's 1db5 card is ALSO GV100 (Volta) and ran the full stack with
  `runtime_engines=1` (modinfo: stages through Level 9) — if the SEC2 wait
  were unconditional and unsatisfiable on GV100, 1db5 would have hit the
  same timeout. So either (a) the wait is conditional (gates: preflight/
  region setup, `ACR398 != 0`, mode1 selection per the bootstrap doc —
  "conditional, not proof current production has reached it") and 1db5 took
  a different branch, (b) GV100 has a SEC2-equivalent that completes and
  the Turing-only premise is wrong, or (c) the poll target is not SEC2
  proper (PMU-adjacent; note `pmu_slot_508()` on the unload timeout path).
  The decode must answer: which engine/window owns 0x4143xxxx; is the SEC2
  poll gated; which gate differs between 1db5 and our 1df0/A1.0 path.
- Unload-side `0x65` handling (special-cased, `pmu_slot_508()` + break)
  shows 0x65 was ANTICIPATED as a possible ACR-wait outcome; the load-side
  timeout branch text was truncated mid-read (`// Read …`) — whether load
  anticipates 0x65 and how it responds is one of the decode's open items.
- NOTE: no local copy of the nvdriver source exists (checked) — the full
  decode requires the board's `/root/nvdriver/checkout` at e4159100.

### 3.21 DECODE RESULT (board back; source at e4159100) — SEC2 confirmed, headline dead

**What owns `0x4143xxxx`: the SEC2 Falcon register window.** Evidence:
- `acr_load.rs`: `pub const SEC2_BASE: u32 = 0x8_7000; pub const SEC2_BASE2:
  u32 = 0x8_7600;` + "Engine descriptor at Falcon+5ec of the SEC2 Falcon
  (_nv055607rm)" + `pub struct Sec2State` (:581). The falcon accessors
  (`flcn` = `nvdec_hs_run`) read `falcon.base + offset`; the runtime base on
  our card presents as the 0x4143xxxx window in the bringup notes (bases are
  hardware-reported — `nvdec_hs_run.rs:55`).
- The module doc states the ACR/BAR2 load path is implemented **"for a GV100
  as the physical trace shows them"** — GV100-specific, trace-derived,
  intended. Chip HAL 0x23 (GV100) routes here; `1db5` is also GV100 and
  passed this path. **The "SEC2-on-Volta" headline is dead**: SEC2 is real
  on GV100 in their design, not a Turing-era leftover.

**What the 4-second poll waits on:** SEC2 falcon completion — request mode:
`IRQSTAT` bit 3 pending AND `REG_DC` state == 5; non-request: `REG_DC`
0x7000 bits clear; timeout `BIND_CHECK_LINE = 0x2a5` (`acr_load.rs:787-830`).

**Load vs unload asymmetry (answers "did they anticipate this?"):** on
timeout the LOAD path reads IRQSTAT/REG_DC (the `41430030/34` notes) and
returns the timeout status as-is → caller fails (EIO). **No 0x65
special-case on the load side.** The UNLOAD side (`acr_unload.rs:696-706`)
does special-case 0x65: "a status other than zero and 0x65 does not end the
wait"; on TIMEOUT it calls `pmu_slot_508()` and breaks. So 0x65 was
anticipated as a possible ACR-wait outcome — but only the unload half handles
it gracefully; the load half treats it as terminal.

**Consequences:**
- The remaining question is NOT "is SEC2 supposed to be here" (yes, by
  design + trace) but "why does the SEC2 falcon never complete on this
  card": (a) ACR image content vs our stepping (A1.0; pack is
  revision-blind), (b) falcon not running — thermal/protection/clock state
  (the cold+cooled retry failing identically weakens pure-thermal but does
  not exclude latched/damaged state), (c) board/dock path differences.
- The bootstrap-entry gates (preflight/region setup, `ACR398 != 0`, mode1
  selection per their RE doc — "conditional, not proof current production has
  reached it") live in the firmware/bootstrap layer, not plainly in this
  source; whether our card reaches a different mode than 1db5's is an
  upstream/firmware question, not answerable from the checkout alone.
- Issue B stays HELD per lead (no filing until the thermal/stepping picture
  settles); Part 3 content parked for later.

### 3.22 Experiment results (cold board, restored cooling) + status updates

- **Step 0 remainder:** `journalctl -b -1 -p err` — no crash trail (bluetooth
  UUID noise, device/network wait timeouts, and the operator's stock-driver
  insmods at 18:05-18:17 with `NVDBG: dev=0000:c1:00.0 irq=138`). Deliberate
  power-off confirmed by logs.
- **Stage-8 retry, driver defaults, cold + cooled card:** **FAILED
  IDENTICALLY** — open errno 5 (EIO), same terminal sequence (4143002e/10-15
  setup, 41430034 `1fec9ff1`, 41430033 `00000007`). Stuck refcnt=1 again →
  BDF-unbind → rmmod OK. Full trace:
  `/root/nvdriver/dl/stage8-cold-retry-full.txt`. **Thermal hypothesis: not
  confirmed by cold boot + restored fan.** (Caveat: fanless operation may
  have caused lasting damage, or protection state may survive cold boot;
  not excludable, but the simple "it was hot" story does not hold.)
- **Stage-7 experiment (branch B, per lead):** `bringup=7 runtime_engines=1
  compat_chardev_major=1` — insmod OK ("runtime engines armed for first
  open"), stock 195 nodes registered (`/dev/nvidiactl` 195:255,
  `/dev/nvidia0` 195:0), direct-node open → errno 95 (documented clean,
  stages 0-7 reproduced), refcnt 0 (no leak on the clean path). **BUT:**
  session-node open (`/dev/nvidia-rs-rmapi-gpu0`) → **errno 95 too**, and
  `nvidia-smi -L` → **"No devices found."** The runtime refuses to serve a
  session on a partial bring-up (≤7); the rt0 thread does engine work
  (PFIFO/BAR2 notes) but no session establishes. **NVML cannot come up
  without passing stage 8** — combined with P2 (no ACR-off/skip path), there
  is no configuration in which the runtime works on this card today.
  Trace: `/root/nvdriver/dl/stage7-experiment-full.txt`.
- **rebar=0 cold probe: SETTLED by lead's cold-boot read** — `Region 1:
  Memory at 1800000000 [disabled] [size=32G]` with nothing bound, cold boot:
  **32G BAR1 is firmware/VBIOS-assigned at boot, not inherited from an
  earlier rebar=1 probe.** Crossed off.
- **Cooling-confidence standing item:** every GPU result published from this
  board must state cooling confidence; the V100 fan was found DISCONNECTED
  for an unknown duration (now reconnected, working). Retroactive question
  over earlier numbers AND over the old "M.2 disappears when the V100 is
  present" symptom (fanless card dragging the dock 12V rail = possible
  brown-out, not slot failure). Re-test M.2 presence with V100 loaded and
  running once we have stable GPU.

### 3.23 Trace diff — stage-8 failure vs healthy GV100 first-open (note-by-note)

Ground truth: `checkout/reports/hardware-first-open-b3-20261120T074603Z.json`
— a first-open on a WORKING GV100 system (`0000:b3:00.0`), stages marked
"completed: load, then unload". Ours: `0000:c1:00.0`, stage 8 (`bringup=8`,
OBJACR Load/Unload on SEC2/PMU), four reproductions (defaults; #160 pair;
cold+cooled; instrumented idle retry) — identical every time.

| note | ours (c1:00.0) | healthy (b3:00.0) | reading |
|---|---|---|---|
| 41430024 | `007fdf79` | `007fdf79` | identical — pre-divergence setup matches |
| 41430025 | `007fdf78` | `007fdf78` | identical |
| — | **[4.0 s poll stall]** | none | the wait |
| 41430030 | `00000065` | `00000000` | **DIVERGENCE**: 0x65 = NV_ERR_TIMEOUT vs clean |
| 41430010 | `08000000` | `080000c0` | ours lacks the c0 bits |
| 41430011 | `08000001` | `080000c1` | same pattern |
| 41430012 | `1ffffe02` | `07fde802` | ours zero-ish vs valid address |
| 41430013 | `00000003` | `07fdf403` | ours zero-ish vs valid address |
| 41430014 | `1ffffe04` | `1ffffe04` | identical |
| 41430015 | `00000005` | `00000005` | identical |
| 41430033 | `00000007` | **absent** | failure-path-only note |
| 41430034 | `1fec9ff1` | **absent** | failure-path-only note |
| 41430032 | `00000000` | `00000001` | tail status: ours 0, theirs 1 |
| 4143000d | `00100402` | `00100502` | tail: nibble differs (4 vs 5) |
| 41430001 | `ffff0004` | `00080000` | **terminal**: error marker vs success bit |
| 41430072/73/76 | `00000007`/`0`/`0` | `00000007`/`0`/`0` | identical |

Poll being waited on (`acr_load.rs:787-830`): SEC2-falcon completion —
request path needs `IRQSTAT` (falcon+0x08) bit 3 set AND `REG_DC`
(falcon+0xdc) state == 5; non-request path needs `REG_DC & 0x7000 == 0`;
timeout `BIND_CHECK_LINE = 0x2a5`; timeout branch reads both status
registers and returns the status as-is.

**Classification: "never started", not "started and rejected."** The
completion condition never becomes true; the pre-divergence notes are
byte-identical to a working system, so the sequence itself is not
mismatched. A falcon that had started and rejected the image would report
an error status from a running engine; what we see is a pure wait timeout
plus zero-ish state readbacks (0x10-0x13) and failure-path-only notes.
Class: clock / reset / power / host-side delivery / bootstrap-entry
gating. (Load/unload 0x65 asymmetry folded into issue B as an independent
defect: unload special-cases 0x65 via `pmu_slot_508()`; load returns it
terminal.)

**Open item feeding Experiment 1 (lead, IOMMU passthrough):** the boot log
carries `iommu smmu3.0x000000000b1b0000: IOMMU driver was not able to
establish FW requested direct mapping` (t=2.6 s, second SMMU controller),
and the GPU sits in iommu group 1, type **DMA** (translated). A fetch/
doorbell delivery failure is exactly the shape "never started" produces —
the passthrough retest targets this class.

### 3.24 Experiments 1 & 2 — IOMMU identity domain + relaxed ordering (both NEGATIVE)

**Experiment 1a — boot-parameter route (iommu.passthrough=1): not executed,
route abandoned by lead.** `startup.nsh` was composed on-board (LF-only,
md5 `5404fa1e…`, 0 CRs, EDK2 dialect per the proven E12 pattern: `fs0:` →
self-`rm` → `Image initrd=… <full working cmdline> + iommu.passthrough=1`).
`msr1-esp-stage` **refused it** ("refusing to place unknown boot file
'startup.nsh' (unversioned names are how the stock file gets clobbered)") —
the manifest layer working as designed. Staged instead via the sanctioned
`msr1-esp-rw`/`-ro` tools (runbook-sanctioned; E12 precedent), hash-verified;
`msr1-esp-check` flagged it as unmanifested. Lead then pivoted to option (e)
(runtime switch) and ruled **no boot-variable changes**; `startup.nsh` was
**removed from the ESP** (verified gone; `msr1-esp-check` OK again). Boot
vars untouched throughout. **Finding for the operator (per lead, not fixed
by us):** `BootOrder: 0000,0003,0001` — a UEFI Shell entry (Boot0003, no
active marker) sits in the order ahead of NVMe; drift since the E12 flash
(post-flash order was 0001,0000,0003). This breaks the claimed one-shot
safety of the BootNext path; goes to the operator as a finding.

**Experiment 1b — runtime identity-domain switch (option (e)): executed,
NEGATIVE (weaker-negative label applies).**
- Group 1 contents (enumerated before switching): **TWO devices** —
  `0000:c1:00.0` (GPU, unbound) AND `0000:c0:00.0` (CIX P1 CD8180 PCIe
  **root port**, class 0x060400, **bound to `pcieport`**). The lead's premise
  "no driver bound to any device in the group" was wrong for this group; per
  instruction the root port was NOT unbound (it is the GPU's PCIe path).
- `echo identity > /sys/kernel/iommu_groups/1/type` → **WRITE-RC=0,
  read-back = `identity`** (the kernel accepted it despite the bound root
  port). No SMMU transition messages in dmesg (quiet transition, or logged
  elsewhere).
- Temp immediately before attempt: **53 °C** (valid=1, not shadowed).
- **Stage 8 under identity domain: IDENTICAL FAILURE** — open errno 5 (EIO);
  terminal sequence byte-identical to the DMA-domain runs (41430034
  `1fec9ff1`, 41430033 `00000007`, 41430032 `00000000`, 41430072
  `00000007`, 4143000d `00100402`, 41430073 `00000000`, 41430001 `ffff0004`,
  41430076 `00000000`). Trace:
  `/root/nvdriver/dl/stage8-identity-domain.txt`. refcnt stuck at 1 →
  BDF-unbind → rmmod OK.
- **Restore (mandatory, done):** `echo DMA > …/type` → read-back **DMA**;
  board back to documented state (0 modules, device unbound).
- **Honest label (per lead's caveat):** this is a **weaker negative** than a
  boot-parameter run. The runtime write changes the default domain for
  devices attached after it; the boot parameter would also affect early boot,
  other consumers, and possibly the MSI path. "Translated DMA delivery
  prevents SEC2 start" is **weakened but not formally dead**. The stronger
  boot-parameter test is currently unreachable (boot-var state unsafe + no
  NVRAM changes + GRUB route dropped). If a stronger negative is ever wanted:
  USB-boot experiment (runbook Rung 0b alternative) or operator resolution of
  the boot-var drift.

**Experiment 2 — `enable_pcie_relaxed_ordering=1` (conservative value per
lead; normal DMA baseline, one variable at a time): NEGATIVE.** Parameter
accepted (insmod OK); stage 8 → open errno 5; **41430030 `00000065` captured
directly this run** + same terminal sequence (41430034 `1fec9ff1`, 41430033
`00000007`, 41430001 `ffff0004`). Trace:
`/root/nvdriver/dl/stage8-relaxed-ordering.txt`. Cleanup: unbind → rmmod OK.
(Negative results recorded per lead: no nosnoop knob exists; `force_pcie_gen`
available for later as a delivery-noise test, not queued.)

**Synthesis:** the stage-8 failure is now robust against: parameter set
(defaults vs #160 pair), thermal state (cold boot + restored fan), IOMMU
translation (identity domain — weaker negative), and PCIe relaxed ordering.
Remaining explanation candidates: ACR image content vs A1.0 stepping;
bootstrap-mode/gating differences (1db5 vs our platform); board/dock path;
host-side delivery outside these knobs. **Issue B's questions (stepping
sensitivity, 1db5's PMC_BOOT_42, bootstrap gates) are now the primary line**;
the um780 host-vs-card differential (Experiment 3) remains the decisive test
and stays the operator's call.

**Board state after experiments:** clean — 0 nvidia modules, device unbound,
IOMMU group 1 = DMA (restored + read back), ESP clean (startup.nsh removed,
check OK), GRUB.CFG untouched, boot vars untouched, no BootNext armed.

### 3.25 Patch ladder on `msr1-acr-optional` — barriers, timeout, tolerance, skip

Branch `msr1-acr-optional` off `e4159100` (upstream state intact; every
deviation a reviewable diff). Five commits, each built and verified (final
tree md5-matches the built .ko):

- `64783759` **aarch64 MMIO ordering barriers** around the falcon start
  sequence, gated `acr_mmio_barriers` (default 0 = stock).
- `7376bb21` **falcon boot-wait timeout override** `acr_boot_timeout_us`
  (default 0 = stock ~4 s) + elapsed-time note `414300f0`.
- `d9a3239f` ACR-timeout tolerance (load-step level; superseded by below).
- `1e7bcf8d` **tolerance moved to the stage verdict** `STAGE_TOLERATED`
  (`0x00080003`); `load_step` keeps the true timeout status so
  `sec2_unconfirmed` can stop a half-booted SEC2.
- `2c0b989a` **`acr_skip_load` variant** — do not attempt the OBJACR load at
  all (no SEC2 start, no poll); verdict `STAGE_SKIPPED` (`0x00080002`).

**Barrier audit (Priority 0) — a genuine aarch64 defect, kept in the fork:**
the Rust MMIO path has **no ordering primitives at all** — plain `readl`/
`writel` under a mutex (`pci_adapter.c` `nv_rs_pci_bar2_access` /
`nv_rs_pci_read32`), no `dmb`/`dsb`/fence; the only C-side barriers are in
`dma_adapter.c` (coherent-DMA publish). The ACR path places image/descriptor
data via **BAR2 copies** (`Bar2Services::bar2_copy_*`) while falcon control
(CPUCTL/BOOTVEC/IMEM/DMEM) goes through **BAR0-family registers** — a
cross-BAR data→start sequence with **zero ordering guarantees**. x86 TSO/UC
hides this; aarch64 Device-nGnRE gives no cross-peripheral ordering, so the
start write can be observed before the image data lands. Patched (gated) at
both transitions (`dsb sy` on aarch64). **Mention in issue B** — upstream will
care regardless of whether it is our root cause.

**Ladder results (`bringup=9 runtime_engines=1 compat_chardev_major=1`):**
- **60 s window exhausted** (`acr_boot_timeout_us=60000000`): elapsed note
  `414300f0 = 0xeac4 = 60,100 ms` — **SEC2 does not complete *given a full
  minute*.** This kills the "slow part" theory outright (a much stronger claim
  than the original 4 s window) and rules out "needs more time".
- **Barriers: no effect** on the timeout (the ordering gap is real but is not
  the sole blocker).
- **Tolerance (verdict-level):** `41430001 = 0x00080003 STAGE_TOLERATED`,
  `run()` returns Ok past the ACR stage — **but the open still fails: errno 95
  (EOPNOTSUPP)** on the direct node and the session node (`rmapi-gpu0`);
  `rmapi-ctl`/`uvm`/`nvidiactl` open OK; `nvidia-smi -L` → no devices.
- **Skip:** `41430001 = 0x00080002 STAGE_SKIPPED` (ACR not attempted) —
  **identical outcome**: errno 95, no session, no NVML.
- **Downstream cause located:** after the ACR stage, bring-up reaches **PMU
  bring-up, which reports `504d0001 = 0xffff0003 = STAGE_NOT_RUN`** ("a lower
  level did not complete"; `pmu_bringup.rs:179`). PMU bring-up depends on ACR/
  SEC2 having actually loaded; tolerated/skipped ACR leaves it unrun, and the
  open fails EOPNOTSUPP.

**Conclusion:** the session/open path **requires ACR (and PMU) to actually
complete**. Tolerating or skipping ACR does not unblock it — both leave PMU
NOT_RUN and the open at errno 95. **Neither is a working base.** The ACR
strategy is not the lever; **making SEC2/ACR genuinely complete is** — which
redirects everything to the real fix: finding the missing prerequisite step in
the RE-derived bring-up sequence (the open-gpu-kernel-modules diff, cloning on
the board). The stage-7 session-node errno 95 and this one are the same
blocker: it appears whenever ACR has not truly completed.

**Correctness gate:** moot for now — no session came up under any ACR strategy,
so there is no ACR-less configuration to validate yet.

**Board state:** clean after each run (unbind → rmmod; 0 modules, device
unbound). Notes per run captured under `/tmp/test-{tolerate,skip}.out` and
`/tmp/ladder-notes.txt`.

### 3.26 Priority-2 pivot: open-tree diff abandoned; VBIOS blocked; stock-vs-pack mismatch

Operator stop-check redefined the priority-2 plan. Outcomes:

**Open-gpu-kernel-modules branch — ABANDONED (recorded per lead).** The clone
landed as **620.85.02** — a *newer* branch than our R580 ceiling, and the wrong
one for this card: NVIDIA's open kernel modules cover **Turing and later only**
(GSP is not supported on Volta), so the tree contains **no GV100/Volta ACR/SEC2/
PMU bring-up** (SEC2 arch coverage starts at `turing/`; no `volta`/`gv100`). Per
the R580 ceiling, 620-era sources are actively misleading for GV100 (sm_70 dropped
after R580). **Do not extrapolate a Volta sequence from Turing code; do not let
620-era register definitions leak into issue B.** The branch is dead; noted here so
it is not retried.

**VBIOS dump — BLOCKED by hardware.** The V100S exposes **no Expansion ROM BAR**:
`setpci 0x30.l = 0x00000000` (ROM BAR unprogrammed) and `lspci -vv` shows Regions
0/1/3 but no Expansion ROM; `/sys/bus/pci/devices/0000:c1:00.0/rom` does not exist.
The "dump the card's VBIOS" primary lead cannot proceed via the standard ROM-BAR
path on this platform. (The ROM may live in a flash not mapped as a ROM BAR, or the
OCuLink/sky1 platform does not expose it.)

**Stock driver ships GV100 firmware in /lib/firmware.** `/lib/firmware/nvidia/gv100/`
contains `sec2/{image,desc,sig}.bin` (image.bin = 91136 B,
sha256 1ff237d5…), `acr/{bl,ucode_load,ucode_unload,unload_bl}.bin`, `gr/*`
(fecs/gpccs/sw_*), `nvdec/scrubber.bin`. So the /lib/firmware path is real for GV100
— this weakens a pure "images come only from VBIOS FWS" reading for this generation.

**nvdriver pack ≠ stock GV100 images (the sharp result, with a caveat).** The
nvdriver's `/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw` (NVRSFW01 container,
**85 records**) was parsed and every record's stored bytes hashed. **Zero SHA-256
matches and zero size matches** against the stock `/lib/firmware/nvidia/gv100/` set
(stock sec2/image.bin=91136 B and acr/ucode_load=18688 B are absent from the pack's
size set; pack records run 111757/105341/89890/… B with descriptors 0x115xxxx–0x116xxxx,
tags 0x23/0x24/0x26/0x12/0x00). `acr_load.rs` sources its images from this pack
(`firmware_pack::Pack` + `firmware_unpack::Workspace` + `firmware_signature`, and a
`vbios_slot_238` hook), i.e. **the nvdriver loads non-stock ACR/SEC2 images**.

*Caveat:* the pack is **unpacked and signature-verified at load** (`firmware_unpack`),
so the stored bytes are not necessarily the final on-device image; a raw-byte mismatch
does not by itself prove the *logical* images differ. The comparison is therefore
suggestive, not conclusive.

**Decisive test (next):** make the driver load the **stock** `/lib/firmware/nvidia/gv100/`
SEC2/ACR images instead of the pack and re-run. If the ACR completes → the pack was the
wrong image source (root cause + concrete fix). If it still times out → the images are
fine and the sequence is the culprit. A quicker precursor: `reports/gpu-acr-load-validation.json`
(referenced at acr_load.rs:32) may already document the image comparison.

### 3.27 Stock-image redirect: provenance, mapping table, interception points

Lead GO on the stock-image test, with rigor conditions. Progress + findings:

**Provenance gate — PASSED.** Stock GV100 images come from
**`firmware-misc-nonfree 20250808-89-g9a0e2b1b`** (the standard Debian firmware package
the stock driver loads via `/lib/firmware`), with the driver pinned
**`nvidia-driver-pinning-580 580-5`**; files dated 2025-10-10. GV100-family, correct
source class — not a newer-branch artifact. R580 ceiling intact.

**Mapping table (pack record ↔ role ↔ stock file)**, from the code + the RE team's own
reports (`reports/gpu-acr-packed-inventory.json`, `gpu-acr-decoded-installed-comparison.json`):

| bundle | role | tags | decoded size | stock counterpart |
|---|---|---|---|---|
| `BUNDLE_HS = 0x11430c8` (acr_load.rs:74) | HS/ucode image | 0x24, 0x26 | 18176 B | `acr/ucode_load.bin` (18688 B) |
| ″ | metadata | 0x19/0x1a (36 B), 0x3d/0x39 (16 B), 0x3b/0x3a (4 B) | — | — |
| `BUNDLE_BOOT_LOADER = 0x11401d8` (:76) | boot loader | 0x12 (meta), 0x23 (code) | — | `acr/bl.bin` / `unload_bl.bin` |
| `BUNDLE_IMAGE = 0x1141350` (acr_unload.rs:63) | unload image | 0x24/0x26 | 6144 B | — |

Records are fetched by **(bundle, tag)** via `flcn::tagged()` (nvdec_hs_run.rs:783);
the HS image is prepared by **`prepare_image()`** (acr_load.rs:644) →
`flcn::prepare_tagged(pack, BUNDLE_HS, …)` (nvdec_hs_run.rs:924). **These are the
redirect interception points.**

**The pack≠stock divergence is already on the RE team's record.**
`gpu-acr-decoded-installed-comparison.json` compared decoded-pack vs installed-stock
across **120 candidate pairs**: BUNDLE_HS 0x24/0x26 ↔ `acr/ucode_load.bin` share
**only a 512-byte region (offsets 14848–15360)**; `decoded_in_installed=-1`,
`installed_in_decoded=-1` (neither contains the other). Their statement: *"Matching
chunks do not prove full compatibility or signature validity; no match does not prove
absent transformed content."* So the pack's ucode image and the stock file are
**related-but-not-identical builds** — the "right family, wrong variant" shape, and
the divergence was known. Decoded pack ucode = 18176 B vs stock = 18688 B (512 B apart).

**`vbios_slot_238` answered:** not image sourcing — used only with
`SCRATCH_PMU_REQUEST`/`SCRATCH_PMU_STATE` (acr_load.rs:1419/1440), a **PMU
scratch-handoff** register access. It does not indicate card-specific image sourcing.

**Redirect plan + the crux constraint.** Implement as a **loader redirect** (not a
container rebuild, per lead): parameter-gated (default = pack, like the other five
commits), intercepting `prepare_image`/`flcn::tagged` for the HS/ucode roles to source
the stock files via `nv_rs_firmware_request()` → `request_firmware()`. **Crux:** stock
≠ pack (only the 512 B region matches; sizes 18688 vs 18176), so signature/size
verification will likely reject the stock bytes — per lead, capture the *exact* failing
check + step rather than bypassing. A rejection would mean the images are bound to the
container's signature scheme (→ pack-rebuild-with-correct-content is the only route).
This is a careful change to the core load path, not a one-liner.

### 3.28 Byte-diff profile — pack ucode vs stock (decisive: genuinely different builds)

Positional byte-diff of the pack's decoded HS/ucode image (BUNDLE_HS 0x24, 18176 B) against
the stock `acr/ucode_load.bin` payload (`stock[512:]`, 18176 B — same length under the
container's "minus the 512-byte header" rule):

- **11,802 of 18,176 bytes differ = 64.93%.**
- First diff at offset 21, last at 15919; **54 contiguous diff runs** (largest 827 B @ 8405,
  then 769 B @ 2650, 703 B @ 439, 667 B @ 6814…); **13 of 18 per-KB blocks** contain diffs.
- Divergence is **scattered across the whole image, not confined to a signature/authentication
  block** → genuinely different builds, not a same-image/signature delta. (The earlier "shared
  512-byte region" at stock 14848–15360 was an all-zero block — a chunk-heuristic false friend.)

### 3.29 Pack provenance — the images are the driver's own embedded firmware; redirect dropped

`tools/extract_gv100_firmware.py` docstring (verbatim): *"Extract the packed GV100 firmware
payloads from the user's **580.178.04** driver. The original driver carries its signed GPU
firmware as packed descriptors in the kernel object's read-only data. This tool copies the
selected descriptors' stored bytes, unchanged, into one container file that nvidia_rs loads with
request_firmware… the payloads stay packed exactly as stored."* `reports/gv100-firmware-pack.json`:
`source_sha256 = 5269a23f…`, scope = *"copied unchanged from the original kernel object's
read-only data."*

Source-level confirmation the **Debian path is never requested**: `grep -rn "nvidia/gv100\|gv100/acr\|gv100/sec2"`
over `src/nvidia/` + `kernel-open/nvidia/` returns **zero hits**; the driver requests only
`nvidia-rs/580.178.04/<family>.fw` (legacy_hal.rs:178-184), operator fallback "extract with
tools/extract_gv100_firmware.py, copy target/firmware/nvidia-rs to /lib/firmware."

**The chain (four lines):** (1) the 580.178.04 driver carries its firmware embedded in the kernel
object's `.rodata`; (2) the pack (`gv100.fw`) is that embedded firmware extracted verbatim;
(3) nvidia_rs loads only the pack, never `/lib/firmware/nvidia/gv100/`; (4) the Debian files
(firmware-misc-nonfree, 65% divergent) are a separate package's images that no 580.178.04
configuration loads. → The pack's images **are** the stock images; the image-source branch is
closed; swapping in Debian files would test images the stock driver never used. **Redirect
dropped** (lead ruling — "not an experiment, it's noise").

### 3.30 Stock→pack size mapping (the "missing companion" check) — no gap found

Mapped every stock `/lib/firmware/nvidia/gv100/` file to a pack record by decoded size (±512
header rule). The hypothesized "image present, desc/sig companion missing" did **not** occur —
it is the inverse:

- `sec2/image.bin` (91136 B, payload 90624): **no pack record decodes to 90624** (checked all
  27 distinct decoded sizes + the [90000,92000] range).
- `sec2/desc.bin` (656) → pack 0x1140490/0x12; `sec2/sig.bin` (192) → pack 0x1140490/0x27
  (the companions are present).
- But pack bundle 0x1140490 is **complete + self-consistent**: image (0x23: 204544 decoded /
  89890 stored) + desc (656) + sig (192). The pack's sig (`eac56ee8…`) ≠ Debian's (`571ee9c0…`)
  → the pack carries its **own** desc+sig+image, not Debian companions on a foreign image.
- Matched: `acr/ucode_load`→BUNDLE_HS 0x24/0x26, `acr/bl`+`unload_bl`→BUNDLE_BOOT_LOADER 0x23,
  `nvdec/scrubber`→0x1146eb0/0x23. Unmatched (non-SEC2-critical): `acr/ucode_unload` (5888),
  all `gr/*` engine images.

→ The 204544-vs-90624 SEC2 image gap is **two different sources** (embedded vs
firmware-misc-nonfree), not an inconsistent bundle. No missing-companion root cause.

### 3.31 Healthy-trace provenance — the axis is host architecture; SKU question closed

Where the working GV100 first-open was captured (`reports/hardware-first-open-b3-20261120T074603Z.json`),
quoted fields:

- `original_version` = "NVIDIA UNIX **x86_64** Kernel Module 580.178.04" — the only arch token
  anywhere in the file.
- `kernel` = `5.15.0-203-generic` (Ubuntu x86); `pci` = `0000:b3:00.0`.
- Chip: inventory `088000: 1db510de` → device **1DB5 = Tesla V100**; stepping A1.0
  (`000000: 140000a1` PMC_BOOT_0, `000a00: 140a1000` PMC_BOOT_42, `088008: 030200a1`).

Our board (r1): `uname -m` = **aarch64**; kernel `6.6.10-cix-build-generic` (CIX); GPU
`10de:1df0` = **Tesla V100S** rev a1; platform CIXTEK **SKY1 EDK**, ACPI + IORT, `arm-smmu-v3`
active (cmdline already carries `arm-smmu-v3.disable_bypass=0`). PMC_BOOT_0/42 + stepping
**match the healthy trace exactly**.

**2026-12-20 verification of the `088000: 1db510de` line (lead request):** it is a **genuine
read, not a mis-transcription**. The report itself carries `inventory 088000 1db510de` (four
occurrences), and its PCI enumeration names `0000:b3:00.0` **"Tesla V100-SXM2-32GB"** (the
`device.name` field, twice) — independent confirmation that the healthy machine's card really
reports device `1db5`. `0x88000` is the GPU's PCI config-space mirror (`PCFG_BASE`,
`src/nvidia/src/gpu/registers.rs:5`; `NV_PBUS_PCI_NV_0` in `ga10x_gsp.rs`), and the value decodes
little-endian to vendor `0x10de` / device `0x1db5`. Our board's identical inventory path reads
`088000 1df010de` (2026-12-20, matching its lspci), and `088008 030200a1` is identical on both
machines. So: the two machines carry physically different cards — V100-SXM2-32GB (SXM2) vs V100S
PCIe 32 GB — on the same die and stepping; "1DB5 = Tesla V100" above should read V100-SXM2. The
section's conclusion ("1DB5 vs 1DF0 is not the lever") is unchanged. `[MEASURED]` + report quote
`[SOURCE]`

**Isolation of the axis (keep close to verbatim):** *identical `PMC_BOOT_0` and `PMC_BOOT_42`,
identical A1.0 stepping, same driver version — and the working run is x86_64 on an Ubuntu PC
while ours is aarch64 behind `arm-smmu-v3` with an IORT.* The SKU-variant question is
**formally closed**: 1DB5 (V100) vs 1DF0 (V100S) is **not** the lever — same die, same stepping,
identical PMC_BOOT. The difference is the **host**: x86_64 PC vs aarch64 ARM board with an
SMMU/IORT in the DMA+MSI path. The hunt belongs on our side of the wire.

**Next lever (lead ruling):** do **not** run `arm-smmu-v3.disable=1` — root NVMe is in IOMMU
group 0 behind the same SMMU, so it would yank the DMA driver from the boot device *and* take
the ITS out from under MSI (two uncontrolled variables + a possible physical visit). Run
**`iommu.passthrough=1`** in a GRUB experiment entry instead (SMMU driver stays + installs
bypass; NVMe on identity DMA = normal supported operation; ITS untouched). Verify
`iommu: Default domain type: Identity` in dmesg + group-1 `iommu_group/type` before touching
the GPU; if the vendor kernel ignores the parameter, report **"not executed,"** not "tested, no
effect." Decision tree: if passthrough-at-boot changes nothing → the remaining candidate is
specifically **MSI/ITS translation**, not DMA domain; only then is `disable=1` worth its blast
radius (and only after confirming someone can physically reach the box).

### 3.32 Three-beat reset test (lead-chosen option a): DISPROVEN, verified negative

**Hypothesis under test:** the stock SEC2 bring-up runs a *reset-and-reconfigure loop* — three
ENGINE_RESET pulses with traced config writes between them — and our single pulse is the
divergence. If three beats fix it, the honest claim is "the engine needs the full
reset-and-reconfigure cycle, not a single pulse."

**Patch (slot_c8, `acr_load.rs`):** replaced the single pulse with the verbatim segment-61
loop — beat1 pulse + configA (`0x40=0` ×2, `0x84=0x140000a1`, `0x14=0xffffffff`) + `0x10c`
settle poll; beat2 pulse + configB (`0x40=0`) + poll; beat3 pulse + configA + poll. Existing
read-back logging kept (Sec2C8Trace + bind_trace + 4143 tail). Only `0x87000–0x87fff` touched.

**Build/run verification:** source patched 21:40:29 → `rust-core.o` 21:41:38 →
`nvidia_rs.ko` 21:41:39 (md5 `72785069bd2324a5bc912976649f4ca1`); conformance shows only the
pre-existing memcpy/memmove/memset failure. Bus reset + insmod
`pci_target=0000:c1:00.0 hardware_inventory=1 bringup=8 runtime_engines=0` + first-open of
`/dev/nvidia-rs-0000:c1:00.0`.

**Result — byte-identical to every prior run, NO bus hang:**
- open errno 5 (EIO) after ~4 s stall
- `41430030=00000065` (NV_ERR_TIMEOUT), `41430023=0` (SEC2 CPUCTL never set)
- bind_trace `1a2a=0, 1a2b=008e003f, 1a2c=0, 1a2d=0, 1a2e=0, 1a2f=0` — dc_field never advanced
- slot_c8 trace `1a26=0` (after_deassert), `1a28=1` (scrub ok); full 4143 terminal sequence intact

**Verdict:** the "engine needs the full reset-and-reconfigure cycle" hypothesis is **disproven
for this instance**. Three traced beats with traced config values change nothing — SEC2 still
never starts. The most concrete known divergence is eliminated. Per lead's rule the run was not
repeated. Board clean after (unbind + rmmod, no dev nodes, no stuck refcount).

**Remaining candidates (lead to choose):** (a) value-level diff of the `0x87184` IMEM stream /
`0x871c4` command stream vs stock (164 words, 36 trailing zeros; `0x87180=0x100fe00`,
`0x87188=0xfd`); (b) ACR/WPR cold-boot read (needs physical power cycle); (c) something outside
the reset beat entirely.

### 3.33 Start-write instrumentation — the write lands; the falcon leaves halt and never runs

**Task (lead; bring-up §4 open item 1):** does `CPUCTL_STARTCPU` reach the SEC2 block, or does the
block swallow it? The failure note (`41430023 = 0`) and the vendor's long poll of the same register
look incompatible unless the write never lands, the note samples a different offset, or the block
clears the bit for an upstream reason.

**Patch.** `acr_load.rs` `launch()` keeps the pre-write `CPUCTL` value and the selected offset and,
immediately after the write (post-`mmio_barrier`), emits nvrs-diag `1A30..1A39`: pre-write CPUCTL,
absolute offset written, value written, read-backs of `0x87100` and `0x87130`, `0x87000` (SLCG),
`0x87040`, `0x87048`, `0x87004`, and a flag for "written offset reads 0". The core crate is
`#![forbid(unsafe_code)]`, so the note crosses the crate boundary as a defaulted `diag_note` hook on
`flcn::Io` / `acr_load_bar2::Io`, implemented in the kernel crate by `nv_rs_diag_note` (the same
FFI as `1A20..1A2F`). The capture side of `1A24..1A2F` (`Sec2State.c8`, `.bind_trace`) had been
lost from the tree — it did not compile; rebuilt in the same patch (`slot_c8` read-backs,
`bind_wait` first-iteration/timeout capture).

**Build/run.** `make modules KERNEL_SOURCES=/root/nvdriver/kbuild` → `.ko` md5
`4979ab651cd62b9da882f951d27205d0` (conformance: only the pre-existing memcpy/memmove/memset
failure, unchanged from §3.32). One run, 2026-12-20, 85-record pack in use; marker
`MARKER-STARTWRITE-1`; open → EIO after ~4 s; unbind + rmmod clean.

**Measurements.**
- `1A20/1A22` = `0x1fecdff1` / bit 14 set — PMC gate does not skip (unchanged).
- `1A30` = `0x10`: pre-write `CPUCTL` = halted; `CPUCTL_ALIAS_EN` (bit 6) clear → the direct
  `0x87100` path, alias not selected.
- `1A31` = `0x87100`, `1A32` = `0x2`: `2` written to `0x87100`.
- `1A33` = `0x0`, `1A34` = `0x0`: immediate read-backs of `0x87100` and `0x87130` = 0.
- `1A35..1A38` = `0x0`, `0xfe`, `0x5`, `0x0`: SLCG `0x87000` = 0; `0x87040` (MAILBOX0) = `0xfe`
  (our write, intact); `0x87048` (ITFEN) = 5 (bind's bit 0 intact); `0x87004` = 0.
- `1A39` = `1`: the written offset reads 0 — see the trace comparison; this is the running state,
  not a swallowed write.
- `1A2A..1A2F`: first IRQSTAT = 0, REG_DC = `0x008ed03d` (dc_field **5**), timeout 0/0/0. REG_DC
  is a live status and varies between runs (previous run: `0x008e003f`, field 0); dc_field 5
  satisfies one of the two bind-completion conditions while IRQSTAT bit 3 stayed 0. `bind_wait`
  returned quickly (the start-write notes land ~100 ms after load entry — the bind wait did not
  consume the 4 s); the 4 s is `wait_halt_for`.
- 4143 tail byte-identical to every prior run: `41430030=0x65`, `41430023=0`, `41430020=0xfe`,
  `41430034=0x1fec9ff1`, `41430033=0x7`, `41430001=ffff0004`, elapsed `0x1005`.

**Vendor-trace comparison** (`reports/original-mmiotrace-b3-first/b3-bar0.txt`): lines
141315–141317 are `R 087100 0x10` / `W 087100 0x2` / `R 087100 0x0` — the same triplet as
`1A30` / `1A31+1A32` / `1A33`. The working board then reads `0x87100` as `0x0` for ~17 ms (the
trace holds 5,926 reads of that offset), re-reads `0x10` (halted, ACR image complete), writes
`0x87004 = 0`, and moves on to PMU completion. `0x0` is the falcon's normal value *while
running*. The trace never touches `0x87000` — 0 hits in 185,956 lines — so SLCG = 0 here is the
block default, not a divergence, and #1803 stays in the later (LS) stage.

**Verdict.**
- "The write never reaches the block": **eliminated**. The HALTED bit transitions `0x10 → 0x0`
  across the write; the identical post-write read-back appears in the known-good trace;
  neighbouring writes in the same window (MAILBOX0, ITFEN) read back intact.
- "The note samples a different offset than the write targets": **eliminated**. Write offset =
  note offset = `0x87100`; ALIAS_EN clear; the alias window reads 0 and was never selected.
- "The block resets the bit because something upstream prevents the CPU from running":
  **survives, refined**. The bit is not swallowed — the falcon leaves halt exactly as on the
  working board — but it never re-halts: `CPUCTL` stays `0x0` for 4 s+ (working board: `0x10`
  after ~17 ms), `REG_DC` never advances, `IRQSTAT` stays 0. The start handshake works; execution
  does not.

**Where this leaves the investigation.** The question is no longer "what image did we hand it" vs
"did the write land" — the write lands, and the read-back-0 note is explained. The divergence is
downstream of the start write: between "STARTCPU latched, HALTED cleared" and "the CPU fetches and
executes". Not yet separated by a run: SEC2 clock after the start latch, an internal held reset, a
secure/non-secure state gate, or a CPU that starts and spins on the fetch path (a spinning CPU is
indistinguishable from a non-fetching one by `CPUCTL` alone; a fetch-path failure with a good
image would look identical — the pack-*content* hypothesis stays closed per §3.29–3.30 and the
bring-up doc §3). Board clean after the run (unbind + rmmod, no dev nodes, no stuck refcount).
