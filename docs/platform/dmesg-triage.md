# dmesg error/warning triage — MS-R1 (CIX CP8180 "Sky1", vendor `6.6.10-cix-build-generic`, DT boot `acpi=off`)

> **Purpose.** One entry per message class that appears in this board's `dmesg`, each with its
> **mechanism** (never "documented as benign"), a verdict, the exact fix if one exists, and the
> command that verifies it. This file replaces the "do not re-investigate" noise baseline that
> used to live in [`known-issues.md`](known-issues.md): re-investigation is welcome here, but
> against a cited mechanism, not against a label.
>
> **Status (2026-12-25).** Group **A (core platform): merged**, 8 classes, from
> `temp/audit/dmesg-triage-A.md` (419 lines, every claim `file:line@version` + URL).
> Group **B (SMMU / PCIe / storage / GPU timeouts): merged**, 7 classes, from
> `temp/audit/dmesg-triage-B.md` (271 lines, same citation discipline; the CIX-tree and mainline
> regions were diffed rather than assumed equal).
> Group **C (audio / display / net / USB)**: research running, its entry below is marked **PENDING**
> — it is *not* resolved, and nothing here should be read as if it were. Source log for all groups:
> `temp/dmesg-warnerr.txt` (88 lines ≈ 30 classes), captured from a healthy NORMAL boot.
>
> **What group B changed outside this file:** the GPT entry (B5) is a real on-disk defect with an
> offline-only repair, and two standing claims in `known-issues.md` about the V100's IOMMU position
> were falsified or re-scoped by B3/B4. Both are recorded there, not just here.
>
> **No live measurement in this file is newer than that log.** R1 went down during the research
> (see [`kernel-upgrade.md`](kernel-upgrade.md) §10.4), so anything needing the board is written as
> `NEEDS-R1: <command>` — an open verification item, never a blocker claim.

**Verdict legend** — `FIX-DT` device-tree edit · `FIX-VENDOR-PATCH` the defect is in CIX code we
carry · `FIX-OUR-MODULE` our own code · `FIX-CONFIG` Kconfig/sysctl ·
`ACCEPT-WITH-MECHANISM` correct behaviour, mechanism named, cost stated · `UNVERIFIED` mechanism or
caller not established — do **not** treat as benign · `OUT-OF-SCOPE` not ours.

---

## A1. `of_reserved_mem_lookup() returned NULL` — **RESOLVED: the dma-buf VPU heap asks for `vpu_private`, which our tree disables**

- **Instances:** 1, early boot, no device prefix (so a bare `pr_err`, not `dev_err`).
- **Narrowed from the archived captures (2026-12-25, no board needed).** The line appears in **five**
  independent captures — `evidence/boot-20261222/{diag-full,diag-live-1616Z,neg-live-1616Z,dmesg-full}`,
  `evidence/variantC-readback-20261225.txt:499`, `evidence/video-audit/audit3.out:249`,
  `evidence/pstore/dmesg-ramoops-dec20.txt:481`, `evidence/usbdp/dmesg-now.txt:483` — always once, always
  `pid:1`, comm `swapper/0` (i.e. PID 1 before it execs `/sbin/init`), always `CPU<n>` of whichever core
  ran init that day, and `pstore` shows the level as `<3>` = KERN_ERR. Two of the captures bracket it
  tightly inside the initcall sequence: `loop: module loaded` → **ours** → `megasas: 07.725…`
  (`variantC:497-500`, `ramoops:479-482`). So it is a **built-in** driver's initcall, not a module
  insertion and not a late probe — which also means it cannot be a DT-`late_initcall` consumer of the
  region we might have edited away, since c5 and c7 (different cache topology, same reserved-memory
  set) both produce it at the same slot.
- **Reading note for every other entry here:** every line in these captures carries a
  `[pid:<n>,cpu<n>,<comm>]` field between the timestamp and the message text — that is not mainline
  `printk` formatting, so the running build patches it (UNVERIFIED which patch does it; settle with
  `NEEDS-R1: grep -rn "pid:%d,cpu" /usr/src/linux-cix-6.6/kernel/printk/`). Practical effect: the
  field is on **all** messages, so it identifies nothing about the caller — but the *absence* of a
  `device-name:` prefix still does mean a bare `pr_*` rather than `dev_*`, which several entries here
  rely on.
- **The caller (settled 2026-12-25 by `dgd`, `temp/audit/dmesg-A1-caller.md`).** It is
  `drivers/dma-buf/heaps/vpu_heap.c:389`, `pr_err("of_reserved_mem_lookup() returned NULL\n")` inside
  `vpu_heap_create_single()`, which `vpu_heap_create()` calls once per name — first name
  `"vpu_private"` (`:437`) — and `module_init(vpu_heap_create)` (`:451`) puts it at device_initcall
  level 6. Read at `cixtech/cix_opensource__linux @ cix_p1_k6.6_master`, tip `9c2c8c53a` (2026-08-19).
  That published branch is **6.6.89** while we run **6.6.10** (source unpublished), so the board grep
  below is the definitive leg; everything else here is verified off published source, the shipped
  config, and the timing.
- **Why the lookup returns NULL — and it is not a missing region.** `vpu_private` *is* declared, in
  every tree we boot: `dtb/msr1-c7.dts:624-628` (8 MiB, `no-map`), same at `msr1-c5.dts:658-662` and in
  the factory `sky1-evb.dts:449-453` — with `status = "disabled"`. The early FDT pass skips unavailable
  reserved-memory nodes (vendor `drivers/of/fdt.c:588` `if (!of_fdt_device_is_available(...)) continue;`,
  helper at `:83-94`: available means status absent/`ok`/`okay`), so the name never enters
  `reserved_mem[]`, and the `of_reserved_mem_lookup()` basename `strcmp`
  (`drivers/of/of_reserved_mem.c:501-516`) cannot match. **A disabled-region miss, not an
  unknown-name miss** — which is why no amount of editing the region's size or address changes the line.
- **Why exactly one line, and why that name.** The sibling `drivers/dma-buf/heaps/dsp_heap.c:134`
  prints the *identical* string, but looks up `dsp_reserved_heap` (`:130-131`), which is enabled
  (`dtb/msr1-c7.dts:663-666` carries no `status`) → it succeeds and says nothing. Both heaps are built
  into the shipped build (`ref/kernel-config-6.6.10-cix-build-generic:6958-6959` =
  `CONFIG_DMABUF_HEAPS_DSP=y`, `CONFIG_DMABUF_HEAPS_VPU=y`; also `:1873` `DMA_SHARED_BUFFER=y`,
  `:2149` `OF_RESERVED_MEM=y`). `vpu_heap_create()` aborts on the **first** failed name (`-EINVAL` at
  `vpu_heap.c:390`, checked `:438-439`), so `vpu_protected` and `media_protected` are never attempted:
  one line, and it names `vpu_private`. (Behavioural note if anyone ever hits the sibling path:
  `dsp_heap` returns 0 on NULL — "success" with no heap registered — while `vpu_heap` returns
  `-EINVAL`.)
- **The initcall slot corroborates it independently.** `drivers/dma-buf/` links between
  `drivers/block/` and `drivers/scsi/` in `drivers/Makefile`, and both bracketing messages are
  level-6 `module_init` (`loop.c:2281`/`:2310` @v6.6; `megasas_init` `megaraid_sas_base.c:8991`,
  `module_init` `:9136` @vendor branch). Observed at 0.180662 s, between `loop` 0.180198 and
  `megasas` 0.187406 (`evidence/boot-20261222/dmesg-full.txt:492-494`).
- **What it costs.** The three VPU/media dma-buf heaps are not created, so
  `/dev/dma_heap/vpu_private`, `/dev/dma_heap/vpu_protected`, `/dev/dma_heap/media_protected` do not
  exist. Boot continues with no follow-on error in any capture. Whether anything on this board consumes
  those heap nodes is **UNVERIFIED** (would be the amvx VPU stack); the VPU device node carries its own
  `memory-region` phandle (`dtb/msr1-c7.dts:3729`), so it may not need the dma-heap surface at all.
- **Options, if we ever want the line gone rather than explained.** (1) Leave it: it is a correct
  complaint by a driver built for a use case this board disabled in the tree. (2) Enable the three
  regions — that carves **256 MiB** of `no-map` memory (8 + 24 + 224 MiB,
  `dtb/msr1-c7.dts:624-640`) out of RAM available to Linux for no proven benefit; do not do it to
  silence a log line. (3) Vendor patch to demote the message. Verdict: **ACCEPT-WITH-MECHANISM**.
- **6.18 does not inherit it** — `dgd` found no `dsp_heap`/`vpu_heap`/`DMABUF_HEAPS_DSP` patch anywhere
  in `patches-6.18/`, `-7.0`, `-7.3` of `cix-linux-main` (whole-repo tarball grep; UNVERIFIED by me,
  re-check when the 6.18 log is captured: the line should simply be absent).
- **Correction to the old note:** `known-issues.md` explained this as "an OF-only helper on an ACPI
  boot". Wrong on both counts — this board boots **DT** (`acpi=off`) and the line appears in the
  DT-boot log, so the ACPI explanation could not have applied.
- **Confirm on the board (one minute, read-only).** The published branch is 6.6.89 and we run 6.6.10,
  so these three are the last leg, not the research:
  1. `NEEDS-R1: grep -rn "of_reserved_mem_lookup() returned NULL" /usr/src/linux-cix-6.6/drivers 2>/dev/null`
     → expect exactly `heaps/vpu_heap.c` and `heaps/dsp_heap.c`.
  2. `NEEDS-R1: ls /dev/dma_heap/` → expect the `dsp` heap present and **no** `vpu_*` entries. That is
     the runtime proof that `vpu_heap`, not `dsp_heap`, printed the line.
  3. `NEEDS-R1: tr -d '\0' < /proc/device-tree/reserved-memory/vpu_private/status` → expect `disabled`.
  If (1) names a printer other than those two, this entry is wrong and gets re-opened.
- **Ruled out, do not re-chase:** upstream DPAA `dpaa_sys.c:51-55` (`dev_err`-prefixed, wrong SoC);
  `cix_dst` patch 0066:5387 (prints a different sentence, and is `core_initcall` level 1 — outside the
  observed window); `drivers/misc/cix` `scp_helper.c:142` (prints "unable to acquire memory-region");
  the `linlon-dp`/`ipbloq-HDA`/`dma350`/`sof` patch families use `of_reserved_mem_device_init()`, a
  different API that runs at probe time.
- **Sources:** `temp/audit/dmesg-A1-caller.md` (evidence table + coverage list) and
  `temp/audit/dmesg-triage-A.md` §1 for the capture inventory;
  `drivers/dma-buf/heaps/{vpu_heap,dsp_heap}.c`, `drivers/of/{fdt.c,of_reserved_mem.c}`,
  `drivers/Makefile`, `drivers/block/loop.c`, `drivers/scsi/megaraid/megaraid_sas_base.c` @
  `cixtech/cix_opensource__linux @ cix_p1_k6.6_master (9c2c8c53a)`; `drivers/of/of_reserved_mem.c` and
  `drivers/soc/fsl/qbman/dpaa_sys.c` @ `linux-6.6.y`.

## A2. `CPU features: SANITY CHECK: Unexpected variation in SYS_ID_AA64MMFR1_EL1` (+ `Unsupported CPU feature variation detected.`)

- **Instances:** 4 (CPU1–CPU4 = the A520 quad; boot CPU is an A720).
- **Mechanism, bit-exact:** `0x1001111011312122 ^ 0x1001111010312122 = 0x01000000` → bit 24 →
  field `ID_AA64MMFR1_EL1[27:24] = SpecSEI` (`arch/arm64/tools/sysreg@v6.6`: `0b0000 = NI`,
  `0b0001 = IMP`). Big cores report **NI**, little cores **IMP**. The entry is
  `ARM64_FTR_BITS(FTR_HIDDEN, FTR_STRICT, FTR_HIGHER_SAFE, ID_AA64MMFR1_EL1_SpecSEI_SHIFT, 4, 0)`
  (`arch/arm64/kernel/cpufeature.c:374`), so a mismatch on a `STRICT` field emits the per-cpu
  `SANITY CHECK` (`:1105`) plus the once-only `Unsupported CPU feature variation detected.`
  (`:1351-1352`) and calls `add_taint(TAINT_CPU_OUT_OF_SPEC)`.
- **Cost:** the sanitized register takes the **max** (SpecSEI=1 system-wide) but the field is
  `HIDDEN`, so it never reaches HWCAP, and nothing in `cpufeature.c` consumes `SpecSEI` — the only
  reference is that table entry. No behaviour change; the taint is the only durable effect (A4).
- **Does not contradict the repo's ISA claim.** SVE2 / SVE-i8mm / SVE-BF16 live in
  `ID_AA64ZFR0_EL1` and `ID_AA64ISAR0_EL1`, not in `MMFR1[27:24]`, and no ZFR0/ISAR0 sanity warning
  appears in the log. `FACTS.md:114-117` stands.
- **Verdict:** `ACCEPT-WITH-MECHANISM` — correct kernel behaviour on heterogeneous silicon. The only
  "fix" would be `FTR_STRICT` → `FTR_NONSTRICT` for that field, which is not ours to carry.
- **Verify:** `NEEDS-R1: dmesg | grep -c "SANITY CHECK"` → 4, and
  `NEEDS-R1: cat /proc/sys/kernel/tainted` includes the `TAINT_CPU_OUT_OF_SPEC` bit.
- **Sources:** `cpufeature.c:374,1105,1351-1352@linux-6.6.y`; `arch/arm64/tools/sysreg@v6.6`.

## A3. `pstore: backend 'ramoops' already in use: ignoring 'efi_pstore'`

- **Mechanism:** pstore keeps a single global backend; the first registrant wins and later ones get
  `-EBUSY` (`fs/pstore/platform.c:470-474`, assignment at the end of `pstore_register`). `ramoops`
  (our DT node `cix_ramoops@83d00000`) registers first; `efi_pstore`
  (`drivers/firmware/efi/efi-pstore.c`, `CONFIG_EFI_VARS_PSTORE` default y) is refused.
- **Cost:** only the EFI/NVRAM crash-log path is lost. All repo forensics use the DRAM backend, so
  this is the backend we want. Note separately that pstore has never actually captured a dump on
  this board for reasons unrelated to this line ([`boot-chain.md`](boot-chain.md) §5).
- **Verdict:** `ACCEPT-WITH-MECHANISM`; optional silence `FIX-CONFIG` `CONFIG_EFI_VARS_PSTORE=n`.
- **Verify:** `NEEDS-R1: cat /sys/module/pstore/parameters/backend` → `ramoops`.
- **Sources:** `fs/pstore/platform.c:470-474,495-501@linux-6.6.y`.

## A4. `msr1_scmi_cpufreq: loading out-of-tree module taints kernel.` (and siblings)

- **Mechanism:** `TAINT_OOT_MODULE` is set by module load when `MODULE_VERMAGIC`/tainting flags mark
  the module unsigned-and-out-of-tree; it changes no behaviour, it is a reporting flag.
- **Inventory (what is out-of-tree on this board):** ours — `msr1_clidr`, `msr1_dpforce`,
  `msr1_fan` (unbuilt), `msr1-scmi-cpufreq`, `msr1-scmi-perfctl`, `msr1-scmi-probe`; plus
  `drivers/msr1-pm-fan` (`cix_sysctl_drv`, built out-of-tree per
  [`cooling.md`](cooling.md):43) and `drivers/msr1-usbc-pd` (`rts5453.c`, build status
  **UNVERIFIED** — no Makefile in the repo copy). The board is *already* tainted by A2, and likely
  by vendor `mali_kbase` / `r8127`.
- **Verdict:** `ACCEPT-WITH-MECHANISM` for the flag. Removing it means in-tree placement or a
  signature policy, neither of which buys anything here.
- **Verify:** `NEEDS-R1: cat /proc/sys/kernel/tainted`; `NEEDS-R1: lsmod -k | grep msr1`.
- **Sources:** `temp/audit/dmesg-triage-A.md` §4; `kernel/params.c` (`add_taint` call sites).

## A5. `arm-scmi firmware:scmi-smc: Malformed reply - real_sz:8 calc_sz:4 (loop_num_ret:1)`

- **Premise correction:** despite the `firmware:scmi-smc` prefix this is **not** the SMC transport.
  It is `drivers/firmware/arm_scmi/base.c:224-226` inside
  `scmi_base_implementation_list_get()` — `BASE_DISCOVER_LIST_PROTOCOLS` (msg id 0x6), run chunk-wise
  at ~0.139 s.
- **Mechanism:** the firmware returns a count (`loop_num_ret`) followed by protocol IDs. The kernel
  computes `real_list_sz = t->rx.len - sizeof(u32)` (`:220`) and
  `calc_list_sz = ROUNDUP(loop_num_ret, 4)` (`:221-222`) — i.e. **1 byte per protocol ID** (copy loop
  `:237-238`). CIX firmware sends 8 bytes of list for a count of 1, so `real=8`, `calc=4`. Because
  `calc < real` the `-EPROTO` abort (`:231-233`) does **not** fire: it copies the one entry and
  continues (`:243`).
- **Cost:** one warning line. Discovery **completes** — all SCMI protocols came up (`scmi_dev.6/7/8/9`,
  12 perf domains) and our cpufreq works on top of them.
- **Not fixed by the CIX patches suggested earlier:** `2005-acpi-supply-the-cell-count…` and `2003`
  in `cix-linux-main` are ACPI-only (`CIXHA008` `#power-domain-cells`), and this boot is DT. No
  upstream relaxation of the size check was found.
- **Verdict:** `ACCEPT-WITH-MECHANISM` — a tolerated firmware/kernel wire-format mismatch, with the
  consequence named (discovery completes) rather than assumed.
- **Verify:** `NEEDS-R1: ls /sys/bus/scmi/devices/` (expect the protocol devices) and
  `NEEDS-R1: cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver`.
- **Sources:** `drivers/firmware/arm_scmi/base.c:22,79,183,203,220-226,231-238,243,402@linux-6.6.y`.

## A6. `systemd[1]: memfd_create() called without MFD_EXEC or MFD_NOEXEC_SEAL set`

- **Mechanism:** `mm/memfd.c:324-327` `pr_warn_once` when neither flag is passed; the kernel then
  completes the call using the namespace policy (`check_sysctl_memfd_noexec`, `:277-296`; scope enum
  in `include/linux/pid_namespace.h`: `EXEC=0`, `NOEXEC_SEAL=1`, `ENFORCED=2`, default `EXEC`).
  Caller is PID 1 (Debian 12 systemd 252.x); the exact call site is **UNVERIFIED** and does not
  change the verdict.
- **Cost:** informational. A kernel bump will **not** remove it — the warning exists to flag old
  userspace, so it is a userspace-side fix (`memfd_create()` with an explicit flag) or a policy
  change.
- **Verdict:** `ACCEPT-WITH-MECHANISM`; `FIX-CONFIG` is possible (`vm.memfd_noexec=1`) but changes
  security posture for the whole system, so it is an operator decision, not a log-hygiene edit.
- **Verify:** `NEEDS-R1: cat /proc/sys/vm/memfd_noexec`.
- **Sources:** `mm/memfd.c:277-296,324-327@linux-6.6.y`; `include/linux/pid_namespace.h@v6.6`.

## A7. `gpio gpiochip0..3: Static allocation of GPIO base is deprecated, use dynamic allocation.` ×4

- **Mechanism:** the **vendor** `drivers/gpio/gpio-cadence.c` sets `gc.base = cdns_gpio_base++`
  (`:67`, `:263-264`); upstream `gpio-cadence.c:201` sets `base = -1` (dynamic). Four warnings = the
  four `cdns,gpio-r1p02` nodes with `status = "okay"` (`@16004000`, `@4120000`, `@4130000`,
  `@4150000`; the other three are disabled) → `gpiochip0-3` at bases 0 / 32 / 64 / 96.
- **Cost:** cosmetic **today**, because every DT consumer binds by phandle and a repo-wide search
  found zero consumers of numbered `/sys/class/gpio/gpiochipN` or `gpio-N` paths. The static scheme
  is a latent flaw regardless: the counter is never reset, so a reprobe would walk the bases.
- **Verdict:** `ACCEPT-WITH-MECHANISM`, with an optional one-line `FIX-VENDOR-PATCH`:
  in `drivers/gpio/gpio-cadence.c` set `cgpio->gc.base = -1;` and drop the now-unused
  `cdns_gpio_base` (`:67`). Safe only while the no-consumers check holds — re-run it (below) first.
- **Verify:** `NEEDS-R1: ls /sys/class/gpio` (expect no `gpiochip*` exports beyond class dirs) and
  `grep -rn "gpiochip[0-9]\|/sys/class/gpio" ` over our tools/services → nothing.
- **Sources:** vendor `drivers/gpio/gpio-cadence.c:67,201,263-264`
  (`cixtech/cix_opensource__linux` `cix_p1_k6.6_master`); `drivers/gpio/gpiolib-of.c@linux-6.6.y`.

## A8. `debugfs: Directory '16003000.watchdog' with parent 'regmap' already present!`

- **Mechanism:** the vendor `sky1_wdt` creates **two** regmaps (`regmap_ctrl`, `regmap_fresh`) from
  one config with no `.name`, so both fall back to the device name `16003000.watchdog` under the
  global `regmap` debugfs root (`drivers/base/regmap/regmap-debugfs.c:606,694`; the name would come
  from `config->name`, `regmap.c:560-572`). The second creation hits an existing dentry and
  `fs/debugfs/inode.c:378-381` prints at `pr_err`. Note the second argument of
  `devm_regmap_init_mmio_clk()` is `clk_id`, **not** a name (`include/linux/regmap.h:1088`) — a
  common source of this bug.
- **Cost:** the second regmap simply has no debugfs directory. Nothing in this project consumes it.
  Expect the same line from the 6.18 port until fixed, because the port keeps vendor code verbatim.
- **Verdict:** `FIX-OUR-MODULE` (in `patches/msr1/sky1-wdt-618/`) / `FIX-VENDOR-PATCH` for the
  running 6.6 copy. **Exact fix:** split the single `regmap_config` into two, each with
  `.name = "ctrl"` / `.name = "fresh"` (or pass distinct configs), giving
  `16003000.watchdog-ctrl` and `16003000.watchdog-fresh`.
- **Verify:** after building, `NEEDS-R1: ls /sys/kernel/debug/regmap/ | grep 16003000` → two
  distinct directories, and the `already present` line is gone.
- **Sources:** `fs/debugfs/inode.c:378-381`, `drivers/base/regmap/regmap-debugfs.c:606,694`,
  `drivers/base/regmap/regmap.c:560-572`, `include/linux/regmap.h:1088` (all `@linux-6.6.y`).

---

## Taint after boot (cross-cutting)

Two independent sources, both mechanism-explained above: `TAINT_CPU_OUT_OF_SPEC` (A2, set by the
cpufeature sanity path) and `TAINT_OOT_MODULE` (A4). Any future claim of the form "the taint means
X" must name which bit.

## B1. `arm-smmu-v3 b1b0000.iommu: IDR0.COHACC overridden by FW configuration (false)` — **FIX-DT**

- **Instances:** 1 (SMMU probe). Only the mmhub SMMU `b1b0000` is enabled; the other two SMMU nodes
  are `status="disabled"` (`dtb/msr1-c7.dts:682,709`), so one instance is all there can be.
- **Mechanism:** mainline code, not vendor — `arm-smmu-v3.c:3530-3536@v6.6` warns when
  `!!(IDR0 & IDR0_COHACC) != coherent`, where `coherent` comes from
  `ARM_SMMU_FEAT_COHERENCY`. On a **DT** boot that flag is set *only* by
  `of_dma_is_coherent(dev->of_node)`, i.e. by a **`dma-coherent` property on the SMMU node**
  (`:3732-3752`; the ACPI path instead reads IORT `COHACC_OVERRIDE`). The text says `(false)` while
  the mismatch fired, so **hardware says coherent and our DT says it is not**.
- **Corroboration:** the firmware's own ACPI description agrees with the hardware — UEFI IORT sets
  `COHACC Override: 1` on *both* SMMUv3 nodes (`ref/acpi/iort.dsl`, nodes @0x48 and @0xDC, flags
  word `0x00000001`). Our node inherits the omission from the vendor dtsi
  (`ref/vendor-kernel/arch_arm64_boot_dts_cix_sky1.dtsi:707-717`). Binding text:
  `arm,smmu.yaml:183-189` — and note it applies to the SMMU's own table walks, not to upstream masters.
- **Cost — correct-but-pessimistic, so low priority:** `IOMMU_CAP_CACHE_COHERENCY` reports false
  (`:2018-2025`), io-pgtable gets `.coherent_walk = 0` (`:2224`, matters for SVA — no SVA users
  here), `ARM_SMMU_OPT_MSIPOLL` is not taken (`:3518-3522`; this SMMU uses SPIs, not MSI). No
  cache-maintenance correctness bug follows from the pessimistic setting: tables are
  `dmam_alloc_coherent` either way. Which in-kernel consumers act on that cap on *this* board is
  **UNVERIFIED**.
- **Fix:** add `dma-coherent;` to `iommu@0b1b0000` in the `c8` tree (`msr1-c7.dts:686`; likewise
  `iommu@0b0e0000` / `iommu@0b010000` if they are ever enabled). Gate: recompile + TEST slot, and
  the check is simply that the warning is gone — a wrong `dma-coherent` would not warn, it would
  corrupt, so this one ships only behind the c8 boot verification.
- **Sources:** `temp/audit/dmesg-triage-B.md` §1; `arm-smmu-v3.c@v6.6:3473,3518-3522,3530-3536,3719-3720`;
  `arm-smmu-v3.h:36`; CIX-tree copy `:3714-3721` (same code); v6.18 still warns (`:4374`).

## B2. `arm-smmu-v3 b1b0000.iommu: 2-level strtab only covers 25/32 bits of SID` — **ACCEPT-WITH-MECHANISM**

- **Mechanism, arithmetic:** `arm_smmu_init_strtab_2lvl()` (`arm-smmu-v3.c:3006-3042@v6.6`) sizes L1
  at `STRTAB_L1_SZ_SHIFT - (ilog2(STRTAB_L1_DESC_DWORDS)+3)` = 20-3 = **17 index bits**, capped by
  `sid_bits - STRTAB_SPLIT` = min(17, 32-8), so coverage is 17+8 = **25 bits** against
  `IDR1.SIDSIZE = 32`. No module param, DT property, `STALL` or `IDR0.SS` feeds it — only the
  hardware SID width and the compile-time 1 MiB L1 cap. A full 32-bit 2-level table would need
  2^24 L1 descriptors = 128 MiB; the cap is deliberate and unchanged in design through v6.18
  (`STRTAB_MAX_L1_ENTRIES = 1<<17`, `arm-smmu-v3.h:232@v6.18`, same warning text at `:3810-3823`).
- **The deciding question is whether any SID ≥ 2^25 exists here, and none does:** every enabled
  `iommus` cell on this SMMU maxes at **0x22** (DPU0-4 at `msr1-c7.dts:3093,3157,3221,3285,3349`,
  AEUs `:3411-3463`, NPU `:3696`, CBDs `:4344,4389`), and IORT agrees (`ref/acpi/iort.dsl` named
  components, max 0x22). PCIe SIDs would reach 0xffff, but see B3 — on this tree they are not
  translated at all. Deployed space ≤ 0xffff ≪ 2^25.
- **Why it is not an isolation hole:** an SID above the covered range gets **no STE**, i.e. a stream
  fault/reject — the gap fails closed, never into bypass.
- **Fix:** none, and it cannot be silenced short of a kernel patch (bare `dev_warn`, no gate). Do
  not re-open this; the number is a hardware declaration, not a configuration error.
- **Sources:** `temp/audit/dmesg-triage-B.md` §2.

## B3. `iommu smmu3.0x…b1b0000: IOMMU driver was not able to establish FW requested direct mapping.` — **ACCEPT-WITH-MECHANISM** (and it falsifies a standing claim)

- **Instances:** 1 (`dev_warn_once` per SMMU, on the *iommu device*, hence the odd
  `smmu3.0x000000000b1b0000` name — `iommu_device_sysfs_add(… "smmu3.%pa")`).
- **What "FW requested" actually is:** not `iommu.passthrough`, not `arm-smmu-v3.disable_bypass`,
  not a "default-id" property. It is the DT reserved-memory `iommu-addresses` on
  `dpu_gop@84800000` (`msr1-c7.dts:540-546`) whose phandles 0x12-0x16 are the five
  `armchina,linlon-d6` DPUs. Because the declared IOVA equals the node's physical `reg`,
  `iommu_resv_region_get_type()` types it **`IOMMU_RESV_DIRECT`**
  (`of_iommu.c:183-203`, the test is `start == phys->start && end == phys->end`). (`status="disabled"`
  on that node does *not* suppress it — `of_iommu_get_resv_regions()` never checks status.)
- **Why the "failure" is a first attempt, not a failure:** `iommu_create_device_direct_mappings()`
  runs *before attach*, and arm-smmu-v3 allocates `pgtbl_ops` only at `arm_smmu_domain_finalise()`
  (called from attach), so `arm_smmu_map_pages()` returns **`-ENODEV` on `!pgtbl_ops`**
  (`arm-smmu-v3.c:2605-2613`, CIX tree). Upstream knows: `iommu_setup_default_domain()` retries the
  direct mappings *after* the must-succeed attach (`iommu.c:3019-3025@v6.6`, "Hack around this
  defect by trying again after attaching") and the retry succeeds **silently**. So the device ends
  with an ordinary translated **DMA domain plus the identity map** for that region — neither bypass
  nor blocked. Had the retry also failed, the DPU probe would have failed with it; it does not.
- **The finding that matters more than the log line:** `known-issues.md` claimed the V100 "sits in
  iommu group 1, so its DMA is translated". On the current DTB that cannot be true — **all five
  PCIe hosts' `iommu-map` point at phandle 0x86 = `iommu@0b010000`, which is `status="disabled"`**
  (`msr1-c7.dts:703-711`; maps at `:2814,2869,2924,2995,3032`; vendor `sky1.dtsi:2308,2376,2445,2527,2576`
  same), and a device whose SMMU node is disabled gets **no `iommu_group` at all**
  (`of_iommu.c:29-32` → NO_IOMMU). If that reads back as expected, V100/NVMe/NICs/Wi-Fi DMA is
  **untranslated physical**, which is the opposite of what the address reasoning in
  `known-issues.md` assumed. `NEEDS-R1: readlink /sys/bus/pci/devices/0000:c1:00.0/iommu_group`
  plus `ls /sys/kernel/iommu_groups/` settles it; do not rely on either version of the claim until it does.
- **Fix:** none for the log line (moving the `dev_warn_once` after the retry would be an unowned
  local patch to `drivers/iommu/iommu.c`; not recommended). Doc fix applied to `known-issues.md`.
- **Sources:** `temp/audit/dmesg-triage-B.md` §3; `iommu.c@v6.6:1052-1116,2944-3042`;
  `of_iommu.c@v6.6:22-51,183-203,219-281`; CIX `arm-smmu-v3.c:2340,2354,2554,2605-2613`.

## B4. `pci 0000:c1:00.0: BAR 1: assigned to efifb but device is disabled!` — **ACCEPT-WITH-MECHANISM** (firmware-side; carries a doc consequence)

- **Mechanism:** the PCI class fixup `efifb_fixup_resources()` (registered for *any* display-class
  device, `efifb.c:683-684@CIX`) compares `screen_info.lfb_base` against each MEM BAR, and
  `record_efifb_bar_resource()` (`:635-654`) prints exactly this `dev_err` and sets
  `pci_dev_disabled = true` when the device's `PCI_COMMAND.MEMORY` bit is clear. `c1:00.0` is the
  **Tesla V100** and the only display-class device on the bus, so the match means **UEFI's GOP
  framebuffer pointer falls inside the V100's BAR1** — the 32 GiB prefetchable window at
  `0x18_0000_0000` that ACR work calls home. Firmware enumerated it but never enabled memory decoding.
- **Consequence chain:** `efifb_probe()` bails on `pci_dev_disabled` (`:368`), so **efifb does not
  bind on this configuration** — which is inconsistent with `README.md:40-42` and `FACTS.md:505`
  describing `/dev/fb0` as "EFI VGA at 1920×1080". Either those predate this DTB/V100 configuration
  or the fb0 came from a boot where MEM was set at fixup time; the log cannot settle which.
  `NEEDS-R1: ls /sys/class/graphics/; cat /sys/class/graphics/fb0/name 2>/dev/null` and
  `lspci -nn -s c1: -vv | grep -E "Control:|Region"`. Moot for a headless box whose real display
  path is the linlon DPU stack, but the claim must be corrected once read.
- **Fixes that do NOT work, so nobody re-tries them:** `video=efifb:off` (the fixup has no cmdline
  gate — the message still prints), `nomodeset` (DRM-only), removing a DT `simple-framebuffer`
  (this is the `screen_info`/EFI path, not a DT node). Forcing MEM-enable via a quirk would paper
  over a firmware GOP misconfiguration. The clean options are UEFI setup (stop registering the
  headless V100's BAR as the GOP framebuffer) or accepting the line.
- **Sources:** `temp/audit/dmesg-triage-B.md` §4; `efifb.c@v6.6:352,368,635-691`.

## B5. `GPT:partition_entry_array_crc32 values don't match: 0x6155aaa7 != 0xab54d286` — **FIX-USERSPACE** (the only true on-disk defect in groups A/B)

- **Critical reading of the message:** `compare_gpts()` (`block/partitions/efi.c:536-543@v6.6`)
  compares the CRC field **stored in the primary header** against the one **stored in the backup
  header** — it is *not* a computed-vs-stored check. Both tables were validated individually first
  (`compare_gpts` only runs if both headers passed `is_gpt_valid()`, `:581-667`), so this is **two
  internally-consistent GPTs describing different layouts**: the backup is stale.
- **Evidence of when:** the Dec-18 capture in `evidence/usbdp/gpt_ss.txt:2-5` shows the *same*
  backup value `0xab54d286` against primary `0xd7cb6317`, and that tool already said
  "Main and backup partition tables differ! / Backup partition table: ERROR". Primary moved
  `0xd7cb6317 → 0x6155aaa7` between Dec 18 and this log, backup never followed ⇒ rewritten at the
  **2026-12-22 rootfs re-flash** without syncing the backup. Disk is `/dev/nvme0n1` (Kingston
  954 G, ESP + rootfs `root=PARTUUID=9b09cd6c-…`); the only GPT disk, so the two instances (boot
  scan + `partprobe`) are both it.
- **Cost:** boot path is fine — the kernel uses the primary (`:641-648`). The **recovery path is
  wrong**: if the primary is ever damaged, the fallback reconstructs an older layout ⇒ wrong or
  unbootable partitions, i.e. data loss precisely when you are trying to recover. Latent, not active.
- **Fix — offline only, never a live write on the root NVMe:** (1) read-only identify —
  `sgdisk -v /dev/nvme0n1`, `lsblk`, `findmnt /`; (2) dump both regions before touching anything —
  `dd if=/dev/nvme0n1 of=msr1-gpt-primary.img bs=512 count=34` and the last 34 sectors via
  `skip=$(( $(blockdev --getsz /dev/nvme0n1) - 34 )`, plus `sgdisk -p > msr1-gpt-layout.txt`
  (a full-disk image is the only genuinely safe pre-state for a root disk); (3) boot a **rescue
  USB** so the disk is unmounted, `gdisk /dev/nvme0n1` then `w` — gdisk regenerates backup header
  *and* entry array from the primary. **Not `sgdisk -e`**: that relocates a *misplaced* secondary
  (clone-from-smaller-image case), ours is in place but stale. `parted` cannot rewrite the backup
  GPT, despite the kernel's hint; (4) verify `sgdisk -v` clean, same PARTUUID, reboot, `dmesg | grep GPT`;
  (5) abort rule — if the partitions do not look exactly as in step 1, restore the step-2 dumps and
  stop; never iterate on a live table.
- **Sources:** `temp/audit/dmesg-triage-B.md` §5; `efi.c@v6.6:430-439,536-543,560-561,581-667`.

## B6. `sky1-pcie …: local err0 int: LTSSTTRAN happend` + `ltssttran changed: DISABLE_LINK_6 -> DETECT_QUIET_ENTRY` — **FIX-VENDOR-PATCH** (log hygiene)

- **Correction to the standing description:** these are **populated slots, not empty ones**.
  `a0c0000.pcie` is the x2 Wi-Fi slot (mt7921e enumerates later) and `a0d0000.pcie` the x1 NIC slot
  (RTL8127s enumerate later). One pair per port, all timestamps < 1 s.
- **Mechanism:** vendor `pci-sky1.c` (`cix_p1_k6.6_master`): the local-error IRQ handler prints
  `dev_err` for every set bit of `I_LOCAL_ERR_STS_REG0` (`:526-527`), bit 31 =
  `LOCAL_ERR_LTSSTTRAN` (`:96`), which calls `sky1_pcie_ltssttran_clear()` (`:493-512`) printing one
  line per set bit of `LTSSM_TRANS_DEBUG_CTRL_STATUS`. *Which* transitions are reported is
  programmed by `sky1_pcie_enable_indicatbit_int()` (`:247-290`): a fixed set of seven LTSSM edges,
  including `DISABLE_LINK_6 → DETECT_QUIET_ENTRY`. **Successful training is not in that set**, so
  the one logged edge per port *is* the whole boot story — the port leaving link-disable and
  entering LTSSM Detect when the driver enables it during probe.
- **What a demotion would cost:** a healthy port logs this once at boot; a port flapping after boot
  would re-log it. So `dev_dbg` loses post-boot visibility while `dev_info_ratelimited` keeps it —
  choose the latter if the AER-storm family (`community-intel.md`) is still being watched. Delete in
  the same patch the two `dev_info(…, "line = %d sta = 0x%08x", __LINE__, …)` leftovers (`:523,:537`)
  and the `AXI_SLAVE_CTRL` prints (`:486,:490`).
- **Where the patch must land:** 6.6 `drivers/pci/controller/cadence/pci-sky1.c` **and**
  `patches-6.18/0031-add-cix-vendor-pci-driver.patch` (its `pci-sky1-cix.c` carries byte-identical
  code, patch lines 459-496, 2996-3012). Separately noted gap: the 6.18 **DT** driver
  (`00305-PCI-sky1-Add-PCIe-host-support…`) has **no local-error IRQ handling at all**, so on a 6.18
  DT boot these lines cannot appear — and local-error/AER-local reporting is simply missing there.
  That absence is its own item for the 6.18 bring-up, not a reason to consider this resolved.
- **Sources:** `temp/audit/dmesg-triage-B.md` §6.

## B7. `mali 15000000.gpu: … is capped from Xms to 4500ms` ×11, and `Clearing BASE_MEM_UNCACHED_GPU flag…` — **ACCEPT-WITH-MECHANISM** (with teeth)

- **Mechanism:** DDK `kbase_device_set_timeout_ms()` (`backend/gpu/mali_kbase_time.c:180-204`,
  r53p0-00eac0) clamps any timeout ≥ `MAX_TIMEOUT_MS` **on silicon** (`impl_tech ≤ SILICON`) to
  `MAX_TIMEOUT_MS = 4500`, a compile-time `#define` in `mali_kbase_config_defaults.h:330` sized to
  stay under the Android ANR horizon. **There is no module parameter for it.** Every DDK timeout is
  a generous cycle count (62 s reset, 120 s profiling/stop, 31 s suspend), so on real hardware *all
  of them* collapse to 4.5 s.
- **Real consequences, stated rather than waved through:** `CSF_GPU_RESET_TIMEOUT` 62 s→4.5 s means
  a genuinely slow CSF reset is declared failed and the GPU left in the failed state (this board has
  GPU-hang forensics history: `forensics/crash-2026-12-19.md`); `KBASE_PRFCNT_ACTIVE_TIMEOUT`
  120 s→4.5 s makes profiling sessions longer than 4.5 s impossible; suspend/stop waits abort
  earlier under load. Normal rendering and the long inference runs actually performed do not hit
  these paths (no reset messages observed) — the edges are where it bites.
- **The cap is patchable but only in the right tree:** change `mali_kbase_config_defaults.h:330`
  (or make it per-selector) and rebuild. **Caveat found while auditing:** the shipped `.ko` prints a
  `KCPU_FENCE_SIGNAL_TIMEOUT` cap line, but that selector does **not exist** in the open
  `cix_p1_k6.6_master` snapshot's enum — the deb is built from a different (newer or CIX-internal)
  source than the published tree. Patch the deb's build tree, confirmed via `modinfo`, not the open
  repo blindly. Whether multi-second compute jobs traverse the kCPU fence path is **UNVERIFIED**.
- **`BASE_MEM_UNCACHED_GPU`:** benign. `mali_kbase_mem_linux.c:325-329` clears the GPU-uncached bit
  when the buffer is CPU-cached, `dev_warn_once`, so the two sides agree on cacheability instead of
  presenting an MMA (memory-attribute) conflict. It over-warns (fires on any CPU-cached alloc), and
  the related `mma_wa_id` PBHA workaround is at `mali_kbase_native_mgm.c:132`.
- **Sources:** `temp/audit/dmesg-triage-B.md` §7; `mali_kbase_time.c:41-72,180-204`;
  `mali_kbase_config_defaults.h:236-260,330`; `mali_kbase_mem_linux.c:325-329`.

## NEEDS-R1 — group B (exact commands, read-only)

```
# B3: adjudicate the V100 IOMMU position (the claim in known-issues.md and its negation both need this)
ls /sys/kernel/iommu_groups/ 2>/dev/null
readlink /sys/bus/pci/devices/0000:c1:00.0/iommu_group
readlink /sys/bus/pci/devices/0000:91:00.0/iommu_group
cat /sys/kernel/iommu_groups/*/type 2>/dev/null | sort | uniq -c
# B4: efifb / V100 BAR1
lspci -nn -s c1: -vv | grep -E "Control:|Region|Kernel driver in use"
ls /sys/class/graphics/ ; cat /sys/class/graphics/fb0/name 2>/dev/null
dmesg | grep -i efifb
# B5: GPT state before any repair window (read-only)
sgdisk -v /dev/nvme0n1 ; sgdisk -p /dev/nvme0n1 ; lsblk -o NAME,SIZE,MODEL,SERIAL,MOUNTPOINT
# B6: confirm the LTSSTTRAN pairs are boot-time only (expect 2 pairs, timestamps < 1 s)
dmesg | grep -c LTSSTTRAN
# B7: settle the .ko-vs-snapshot divergence
ls /sys/module/mali_kbase/parameters/ ; modinfo $(modinfo -n mali_kbase) | head -5
```

## PENDING — group C (audio / display / net / USB)

Onboard audio dead via a pinctrl conflict (`SKY1_IOMUXC_HDA_BITCLK already requested by
7020000.i2s` → `cix-ipbloq-hda … no codecs found!`) · `macb 9320000.ethernet` PHY attach
`-EINVAL`/`-22` · `rts5453h` ×2 `Failed to register port` + `genirq: Flags mismatch irq 111` ·
edp-panel `bus_format`/`bpc`/`power-supply` · `i2c_hid_of 5-003a` supplies · `trilin-dptx … no
dp_phy` · `cdns-i2s … dmaengine component:-517` ×7 · `rtc-rx8900 Update was detected` · BT `HCI
Enhanced Setup Synchronous Connection` · `[drm] Connect mmu without internal TBU` + `FLIP happened
but no pending commit`. → merged from `temp/audit/dmesg-triage-C.md` when it lands. Several are
functional breakage with DT fixes; they feed the `c8` device-tree bump.

## PENDING — the pinctrl err-spam class

`sky1-pinctrl CIXHA017:00: does not have pin group pinctrl_usbN` ×22 (the largest single err
class) is currently explained only in [`known-issues.md`](known-issues.md) §"Boot-log noise
baseline", with the AML↔driver SKU mismatch traced to `ref/acpi/dsdt.dsl` and the caveat "what the
groups *would* have configured is unverified". It needs the same treatment as A1-A8 before that
section is deleted.
