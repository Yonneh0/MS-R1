# dmesg error/warning triage — MS-R1 (CIX CP8180 "Sky1", vendor `6.6.10-cix-build-generic`, DT boot `acpi=off`)

> **Purpose.** One entry per message class that appears in this board's `dmesg`, each with its
> **mechanism** (never "documented as benign"), a verdict, the exact fix if one exists, and the
> command that verifies it. This file replaces the "do not re-investigate" noise baseline that
> used to live in [`known-issues.md`](known-issues.md): re-investigation is welcome here, but
> against a cited mechanism, not against a label.
>
> **Status (2026-12-25).** Group **A (core platform): merged**, 8 classes, from
> `temp/audit/dmesg-triage-A.md` (419 lines, every claim `file:line@version` + URL).
> Groups **B (SMMU / PCIe / storage)** and **C (audio / display / net / USB)**: research running,
> entries below are marked **PENDING** — they are *not* resolved, and nothing here should be read as
> if they were. Source log: `temp/dmesg-warnerr.txt` (88 lines ≈ 30 classes), captured from a
> healthy NORMAL boot.
>
> **No live measurement in this file is newer than that log.** R1 went down during the research
> (see [`kernel-upgrade.md`](kernel-upgrade.md) §10.4), so anything needing the board is written as
> `NEEDS-R1: <command>` — an open verification item, never a blocker claim.

**Verdict legend** — `FIX-DT` device-tree edit · `FIX-VENDOR-PATCH` the defect is in CIX code we
carry · `FIX-OUR-MODULE` our own code · `FIX-CONFIG` Kconfig/sysctl ·
`ACCEPT-WITH-MECHANISM` correct behaviour, mechanism named, cost stated · `UNVERIFIED` mechanism or
caller not established — do **not** treat as benign · `OUT-OF-SCOPE` not ours.

---

## A1. `of_reserved_mem_lookup() returned NULL` — **UNVERIFIED**

- **Instances:** 1, early boot, no device prefix (so a bare `pr_err`, not `dev_err`).
- **What is established:** the string is **not in upstream v6.6** `drivers/of/of_reserved_mem.c`, and
  the CIX copy of that file is byte-identical (13607 B). The only in-tree occurrence of that exact
  text in v6.6 is NXP DPAA (`drivers/soc/fsl/qbman/dpaa_sys.c:56`), which is `dev_err`-prefixed and
  is not hardware on this board.
- **Why it is still open:** the running kernel is Minisforum's `6.6.10-cix-build-generic`, whose
  source is **not published** (`docs/sources/cix-source-map.md`), so the caller may exist only
  there. Neither the caller nor the missing region name is known, therefore no impact statement is
  possible. Explicitly **not** marked benign.
- **Correction to the old note:** `known-issues.md` explained this as "an OF-only helper on an ACPI
  boot". Wrong on both counts — this board boots **DT** (`acpi=off`) and the line appears in the
  DT-boot log, so the ACPI explanation could not have applied.
- **How to settle it (cheapest first):**
  1. `NEEDS-R1: grep -rn "of_reserved_mem_lookup" /usr/src/linux-cix-6.6/drivers /usr/src/linux-cix-6.6/sound 2>/dev/null`
     — enumerate callers; each looks a region up **by name**, which is the useful part.
  2. Compare those names with the names actually present in the booted tree:
     `NEEDS-R1: for n in /proc/device-tree/reserved-memory/*; do tr -d '\0' < $n/name 2>/dev/null; echo; done`
     (the committed inventory is `dtb/msr1-c7.dts:528-674`). A caller asking for a name the tree does
     not declare is the whole answer.
  3. Off-board fallback: `git clone --depth=1 --branch cix_p1_k6.6_master
     https://github.com/cixtech/cix_opensource__linux.git` then `git grep -n "returned NULL"` —
     tried once by the research agent and inconclusive; a full (non-shallow) clone was not done.
- **Sources:** `temp/audit/dmesg-triage-A.md` §1; `drivers/of/of_reserved_mem.c@linux-6.6.y`;
  `drivers/soc/fsl/qbman/dpaa_sys.c:56@linux-6.6.y`.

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

## PENDING — group B (SMMU / PCIe / storage)

`arm-smmu-v3 IDR0.COHACC overridden` · `2-level strtab only covers 25/32 bits of SID` · `IOMMU
driver was not able to establish FW requested direct mapping` · `pci 0000:c1:00.0: BAR 1: assigned
to efifb but device is disabled!` · GPT `partition_entry_array_crc32` mismatch · `sky1-pcie
LTSSTTRAN` link-state spam on empty slots · Mali `capped from Xms to 4500ms` ×11 and
`BASE_MEM_UNCACHED_GPU`. → merged from `temp/audit/dmesg-triage-B.md` when it lands. Two of these
already have real consequences recorded in [`known-issues.md`](known-issues.md) ("Not noise, still
open") and must be carried over, not downgraded.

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
