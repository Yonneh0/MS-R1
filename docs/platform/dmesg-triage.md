# dmesg error/warning triage — MS-R1 (CIX CP8180 "Sky1", vendor `6.6.10-cix-build-generic`, DT boot `acpi=off`)

> **Purpose.** One entry per message class that appears in this board's `dmesg`, each with its
> **mechanism** (never "documented as benign"), a verdict, the exact fix if one exists, and the
> command that verifies it. This file replaces the "do not re-investigate" noise baseline that
> used to live in [`known-issues.md`](known-issues.md): re-investigation is welcome here, but
> against a cited mechanism, not against a label.
>
> **Coverage.** Group **A (core platform)**: 11 classes. Group **B (SMMU / PCIe / storage / GPU
> timeouts)**: 7 classes, with the CIX-tree and mainline regions diffed rather than assumed equal.
> Group **C (audio / display / net / USB / GPU)**: 20 classes, C1–C20, each measured against the two
> tracked captures; where the mechanism is not established the verdict says `UNVERIFIED` rather than
> softening (C11, C19 are). Nothing here is "documented as benign". Working notes live in untracked
> scratch under `temp/` (purged periodically); the
> entries below are the record, and each entry's own citations are the evidence. The source logs
> are tracked: `evidence/boot-20261222/dmesg-full.txt` (healthy NORMAL boot, DT `acpi=off`, 1779 lines,
> **UTF-16LE with BOM**) and `evidence/variantC-readback-20261225.txt` (3528 lines, **ASCII/UTF-8**, no
> BOM). Encoding is per file and here it is measured from the bytes, not guessed, because guessing fails
> **silently in both directions**: read the UTF-16 file as UTF-8, or the ASCII file as UTF-16, and the
> search returns zero matches — which looks exactly like a citation being false. Checked the same way:
> `ref/dtbs/all_dtbs_dump.txt` is **UTF-16LE** (7.9 MB), so a UTF-8 grep of it reports 0 occurrences of
> every string in it, `compatible` included; the five logs in `evidence/v100/` are UTF-8.
>
> **Counting rule.** Every instance count below is a **per-capture** count with line numbers, never a
> sum across the two logs — they are two *different boots*. Strip the `[ts]`, `[pid:]` and optional
> `[YYYY:MM:DD HH:MM:SS]` wall-clock prefixes before grouping a class, or one class splits into two
> shapes.
>
> **Outside this file:** B5 (GPT) is a real on-disk defect with an offline-only repair; B3/B4 fix the
> V100's IOMMU position, which `known-issues.md` states too.
>
> Anything that needs the running board is written as `NEEDS-R1: <command>` — an open verification
> item, never a blocker claim. Where a claim has been read back on the board, the entry says which boot.

**Verdict legend** — `FIX-DT` device-tree edit · `FIX-VENDOR-PATCH` the defect is in CIX code we
carry · `FIX-OUR-MODULE` our own code · `FIX-CONFIG` Kconfig/sysctl ·
`ACCEPT-WITH-MECHANISM` correct behaviour, mechanism named, cost stated · `UNVERIFIED` mechanism or
caller not established — do **not** treat as benign · `OUT-OF-SCOPE` not ours.

---

## A1. `of_reserved_mem_lookup() returned NULL` — **RESOLVED: the dma-buf VPU heap asks for `vpu_private`, which our tree disables**

- **Instances:** 1, early boot, no device prefix (so a bare `pr_err`, not `dev_err`).
- **Boot-mode refinement (2026-12-25, after the group-C merge).** Of the eight captures listed above,
  `evidence/pstore/dmesg-ramoops-dec20.txt` and `evidence/usbdp/dmesg-now.txt` carry **`acpi=force`** on
  their command lines, and `evidence/video-audit/audit3.out` starts mid-boot on such a boot. On an ACPI
  boot there are no DT reserved-memory nodes at all, so `of_reserved_mem_lookup()` returns NULL for
  *every* name and the same line prints for an unrelated reason. The captures that carry the mechanism
  described here are the DT ones: `boot-20261222/dmesg-full.txt` and `variantC-readback-20261225.txt`
  (`acpi=off`), plus the three captures with no command line and no ACPI-table parsing at all. Same
  output, two causes — do not use an `acpi=force` log as evidence for this entry.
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
- **The caller (settled 2026-12-25 by `dgd`).** It is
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
- This board boots **DT** (`acpi=off`) and the line appears in the DT-boot log, so an ACPI-boot
  explanation cannot apply here.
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
- **Sources:** `drivers/dma-buf/heaps/{vpu_heap,dsp_heap}.c`, `drivers/of/{fdt.c,of_reserved_mem.c}`,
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
- **Cost of the line itself:** the EFI/NVRAM crash-log path only. Everything in this repo's forensics
  uses the DRAM backend, so the winner is the one we want.

  **The real problem is one level down: pstore never records on this board, under either backend, at
  any timing.** That is a measurement, not an inference, and it replaces the timing argument this repo
  used in four places (`boot-chain.md` §5, `kernel-upgrade.md` §10.4, `recovery-runbook.md` Rung 1,
  `memory-ddr.md` §3):

  | test | backend | result |
  |---|---|---|
  | boot as shipped | `ramoops` (`printk: console [ramoops-1] enabled` @0.0206 s, `using 0xa0000@0x83d00000, ecc: 0`) | `/sys/fs/pstore` empty |
  | `cix_ramoops` node `status = "disabled"` (tree `msr1-c11-paniclog`) | `pstore: Registered efi_pstore as persistent store backend`, `backend=efi_pstore` | empty |
  | real `echo c > /proc/sysrq-trigger`, `kernel.panic=15` | either | empty. The oops itself is in the previous boot's journal, last line `SMP: stopping secondary CPUs` |
  | `echo ... > /dev/pmsg0` read back in the same live boot | either | no record |
  | `printf ... > /sys/firmware/efi/efivars/MSR1Probe-<guid>` | - | **WRITE OK**: firmware variable writes work, so they are not the blocker |

  Reading the reservation directly - `drivers/msr1-ramoops-peek`, `memremap` and a scan, no pstore
  involved - shows `0x83d00000..0x83d9ffff` almost entirely zero, except a block starting ~`0x83d8f000`
  that holds real console text for `0.2 s` to `~6.7 s` of one boot and ends mid-line. That is not
  pstore's layout (from that base its zones would be console, ftrace, pmsg, in the first 0x21000), and
  it contains no panic; it is a separate vendor writer whose owner is OPEN.
- **Excluded by those rows:** timing (the pmsg control fails on a healthy live boot), retention (a warm
  `systemctl reboot` with a stamped pmsg still yields nothing), and firmware variable-write capability.
  What is left is the pstore write/expose path in this vendor kernel and how this reservation is mapped
  - one or the other must be at fault. `drivers/soc/cix/` competing for the store is the third candidate.
- **A hazard measured twice, on the way:** a module writing to this reservation through a `MEMREMAP_WT`
  alias panicked the board; both attempts' journals end `insmod ... SMP: stopping secondary CPUs`. The
  node has **no `no-map`** (`OF: reserved mem: 0x83d00000..0x83d9ffff (640 KiB) map non-reusable`), so
  the region is already write-back in the linear map, and arm64 does not allow a second mapping of the
  same memory with different cache attributes. Plain `memset()` on the `__iomem` cookie (wide, unaligned
  accesses) is the other candidate. `msr1_paniclog` now uses a WB mapping, `memset_io`, and a single-byte
  write/read-back probe, so the next attempt names its own failure point instead of just dying.
- **Consequence for every other document here:** an empty `/sys/fs/pstore` is not evidence about when or
  how a boot died. The only on-board witness is journald (`journalctl -b -1`), and only for a death that
  lived long enough to flush. `drivers/msr1-paniclog` is the sink that does not depend on pstore.
- **Verdict:** `ACCEPT-WITH-MECHANISM` for the message, `OPEN` for the write path. Optional silence
  `FIX-CONFIG` `CONFIG_EFI_VARS_PSTORE=n`.
- **Verify:** `cat /sys/module/pstore/parameters/backend` → `ramoops`, or `efi_pstore` with the tree
  above; `python3 tools/pstore-check.py state` for registration, node properties and record count;
  `drivers/msr1-ramoops-peek` for what is physically in the region.
- **Sources:** `fs/pstore/platform.c:470-474,495-501@linux-6.6.y`; `drivers/msr1-ramoops-peek/`;
  `drivers/msr1-paniclog/`; `tools/pstore-check.py`.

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
- **Sources:** `kernel/params.c` (`add_taint` call sites).

## A5. `arm-scmi firmware:scmi-smc: Malformed reply - real_sz:8 calc_sz:4 (loop_num_ret:1)`

- **Who prints it:** `drivers/firmware/arm_scmi/base.c:224-226` inside
  `scmi_base_implementation_list_get()` — `BASE_DISCOVER_LIST_PROTOCOLS` (msg id 0x6), run chunk-wise
  at ~0.139 s. The `firmware:scmi-smc` prefix is the SCMI **device** name, and this boot's transport
  genuinely is SMC: `compatible = "arm,scmi-smc"`, `arm,smc-id = <0xc2000001>`
  (`dtb/sky1-msr1.dts:5155-5156`, same bytes in the live tree). The emitting *code* is the BASE
  protocol handler running over that transport, not a different channel.
- **Mechanism:** the firmware returns a count (`loop_num_ret`) followed by protocol IDs. The kernel
  computes `real_list_sz = t->rx.len - sizeof(u32)` (`:220`) and
  `calc_list_sz = ROUNDUP(loop_num_ret, 4)` (`:221-222`) — i.e. **1 byte per protocol ID** (copy loop
  `:237-238`). CIX firmware sends 8 bytes of list for a count of 1, so `real=8`, `calc=4`. Because
  `calc < real` the `-EPROTO` abort (`:231-233`) does **not** fire: it copies the one entry and
  continues (`:243`).
- **Cost measured:** one warning line, at 0.139735 s, and nothing downstream of it is missing on this
  board. The in-tree SCMI client bus has no consumers here — `ls /sys/bus/scmi/devices/` is **empty** —
  and DVFS never went through it anyway: `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver` =
  `msr1-scmi`, which issues its own `scmi_xfer()` calls (`drivers/msr1-scmi-cpufreq/`). So this reply
  is not why a cpufreq policy is absent; that is A9, and the perf-domain enumeration it needed is in
  `drivers/msr1-scmi-probe/README.md`.
- **Not fixed by the CIX patches suggested earlier:** `2005-acpi-supply-the-cell-count…` and `2003`
  in `cix-linux-main` are ACPI-only (`CIXHA008` `#power-domain-cells`), and this boot is DT. No
  upstream relaxation of the size check was found.
- **Verdict:** `ACCEPT-WITH-MECHANISM` — a tolerated firmware/kernel wire-format mismatch, with the
  consequence measured (one line; no SCMI client devices to lose) rather than assumed.
- **Sources:** `drivers/firmware/arm_scmi/base.c:22,79,183,203,220-226,231-238,243,402@linux-6.6.y`;
  `dtb/sky1-msr1.dts:5155-5156`. Read live: `dmesg | grep "Malformed reply"` ·
  `ls /sys/bus/scmi/devices/` · `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver`.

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

## A9. `cpu cpu0: failed to get sharing cpumask` + `scmi-cpufreq …: registering cpufreq failed, err: -19` — **FIX-VENDOR-PATCH** (necessary, not sufficient)

- **Instances (per capture):** the warning ×12 — `evidence/boot-20261222/dmesg-full.txt:619-630`,
  one line per CPU (`cpu0`…`cpu11`; the board has 12, `:199` `smp: Brought up 1 node, 12 CPUs`) —
  then its consequence ×1 at `:631`
  `scmi-cpufreq scmi_dev.9: scmi_cpufreq_probe: registering cpufreq failed, err: -19`, for the
  device created at `:618` `Created SCMI device 'scmi_dev.9' for protocol 0x13 (cpufreq)`.
  Same 12+1 in `evidence/variantC-readback-20261225.txt:620-631` (a later boot). `-19` = `-ENODEV`.
  An earlier working note said ×24; that was two boots added together — see the header rule.
- **Why exactly 12:** the print is `dev_warn(cpu_dev, …)` inside the cpufreq `.init` callback
  (`scmi-cpufreq.c@6.6-cix:162-165`), the core runs `.init` per CPU, `scmi_cpufreq_driver` has no
  `.policy_init` to group CPUs into shared policies (`:292-305`), and every `.init` fails, so no
  policy ever survives to cover a sibling: 12 CPUs, 12 lines.
- **Mechanism, end to end** (vendor tree `cix_p1_k6.6_master`, which is 6.6.89; the running kernel
  is 6.6.10, whose source CIX has not published — the delta below is the repo's own probe result):
  1. `.init` → `scmi_get_sharing_cpus()` (`scmi-cpufreq.c:84-108`);
  2. it calls `perf_ops->device_domain_id(cpu_dev)` first (`:90`) and returns that error verbatim
     (`:91-92`);
  3. `scmi_dev_domain_id()` (`arm_scmi/perf.c:804-823`) resolves the domain **only** through
     `dev->fwnode` — `fwnode_property_match_string(dev->fwnode, "power-domain-names", "perf")`
     (`:810`), else a `clocks` reference (`:812-813`), else `-EINVAL` (`:814`);
  4. a NULL `fwnode` yields `-ENOENT` from `drivers/base/property.c:530-531`;
  5. on 6.6.10 the per-CPU `struct device` **has no fwnode**: `register_cpu()` sets `of_node` but
     not `fwnode`. Published 6.6.89 sets both, `drivers/base/cpu.c:402-403`, and that one line is
     the whole difference; the repo measured `dev->fwnode == 0` on all 12 cpu devices with `of_node`
     valid, and `device_domain_id == -22`
     ([`../../patches/msr1/dvfs/README.md`](../../patches/msr1/dvfs/README.md) §2-§3).
  The DT side is correct and needs nothing: the cpu nodes carry `clocks = <&scmi_dvfs N>`, so the
  `clocks` branch would resolve given a non-NULL `fwnode`. `dtb/sky1-msr1.dts:112-113` already
  documents this as "the 6.6.10 register_cpu() fwnode == NULL bug that breaks arm-scmi-cpufreq".
- **What it costs on the vendor path — everything, which is why `msr1-scmi-cpufreq` exists.** With the
  in-tree `arm-scmi-cpufreq` failing `-19` there is no CPU frequency scaling: no
  `/sys/devices/system/cpu/cpu*/cpufreq/` tree, no `scaling_driver`, no governors, silicon held at
  firmware boot frequency with no OS control. It also kills frequency-based thermal mitigation, because
  a CPU cooling device exists only once that CPU's cpufreq policy registers — so the five zones'
  `cooling-maps` (`dtb/sky1-msr1.dts:5351-5362`, plus `:5478,5517,5556,5595`) have nothing to bind
  to. That is the defect this line records, and it is worked around in service: `msr1-scmi-cpufreq`
  supplies the missing `fwnode`, **five policies are bound** (`ls /sys/devices/system/cpu/cpufreq/` →
  `policy0 policy1 policy5 policy7 policy9`, `scaling_driver` → `msr1-scmi`), and each CPU zone now
  reports six cooling devices (`gpu0/gpu1` keep theirs too). Read it live before repeating any
  "no cpufreq on this box" sentence — that describes the factory posture, not this machine.
  (Which CPUs those maps name varies by
  generation: factory aimed `cpu-b0/b1/m0/m1` at cpu4/6/8/10, `sky1-msr1.dts` re-points them at the
  policy primaries — `dtb/AUDIT-master-regressions.md:71-102`. The dependency on cpufreq is the
  same either way, and it is why a fan-only fix is not enough:
  [`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md).)
- **Fix:** [`../../patches/msr1/dvfs/0001-base-cpu-set-fwnode-for-cpu-devices-in-register_cpu.patch`](../../patches/msr1/dvfs/0001-base-cpu-set-fwnode-for-cpu-devices-in-register_cpu.patch)
  adds `cpu->dev.fwnode = of_fwnode_handle(cpu->dev.of_node);` to `register_cpu()` — literally the
  line CIX ships in 6.6.89, and it repairs every `fwnode` consumer, not just scmi-perf.
  `0002-…perf-fall-back-to-of_node…patch` is the contained alternative (inert on 6.6.89+, but
  leaves other consumers broken). Prefer 0001. Re-base and `git apply --check` against the actual
  6.6.10 tree before building.
- **Necessary, not sufficient** (same README §7): after the fix, `.init` continues into
  `device_opps_add()` (`scmi-cpufreq.c:190`) → `scmi_dvfs_device_opps_add()` (`perf.c:825-862`),
  which builds one OPP per **firmware** level. The PM firmware currently exposes no ladder, and no
  stock blob has `operating-points-v2`, so it would then fail with `No OPPs for this device`.
  Working cpufreq therefore needs **patch 0001 + the PMCF ladder** (`firmware/pmconfig/`, see
  [`dvfs-pm-config.md`](dvfs-pm-config.md)). `limits_get` also returned `-13` (`-EACCES`) on all 12
  domains — not on the registration path, but watch it for energy-model/limits logic.
- **Verify:** `NEEDS-R1: grep -n fwnode /usr/src/linux-cix-6.6/drivers/base/cpu.c` (expect the
  `of_fwnode_handle` line absent — that is the 6.6.10 delta); after 0001 + PMCF:
  `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver` → `scmi`, and
  `dmesg | grep "sharing cpumask"` → empty.

---

## A10. `arm-scmi firmware:scmi: Cannot configure FC for protocol 13 [MSG_ID:7 / RES_ID:1] - ret:-95. Using regular messaging.` ×4 — **ACCEPT-WITH-MECHANISM**

- **Instances (per capture):** ×4 — `dmesg-full.txt:468-471` — as `MSG_ID:7` and `MSG_ID:8` for
  `RES_ID:1` and `RES_ID:7`, all `ret:-95`, all protocol 13. Context: between `:467`
  `Created SCMI device 'scmi_dev.7' for protocol 0x13 (perf)` and `:472` `Initialized 12
  performance domains`, i.e. during **perf** init. Also ×4 in the 12-25 boot
  (`variantC-readback-20261225.txt:478-481`) and, where the device is named by ACPI HID, as
  `arm-scmi CIXHA006:00: …` (`evidence/pstore/dmesg-ramoops-dec20.txt:467-470`,
  `evidence/usbdp/dmesg-now.txt:457-460`) — naming only (C0), so this class is boot-mode neutral.
- **Reading the print.** It ends `Using regular messaging.` — not "Using polling"
  (`arm_scmi/driver.c:1714-1717`). "protocol 13" is **hex 0x13** because the print uses `%X`
  (`driver.c:1716`), which is `SCMI_PROTOCOL_PERF`
  (`include/linux/scmi_protocol.h:820`) — not 0x0d, and not a second protocol: there is only one
  protocol in these four lines.
- **Mechanism.** "FC" = **fast channel**. `scmi_common_fastchannel_init()` (`driver.c:1617-1718`)
  asks the firmware for a shared-memory + doorbell channel for one (protocol, message, domain) and,
  on any error, jumps to `err_out` (`:1714`) and prints this line with the channel left NULL; the
  comment at `:1644-1648` says explicitly that the bail-out "includes the case in which the
  requested domain/message_id does NOT support fastchannels at all". `-95` = `-EOPNOTSUPP`, the
  firmware's own reply propagated through `do_xfer` (`:1649`). MSG_ID 7/8 are `PERF_LEVEL_SET` /
  `PERF_LEVEL_GET` (`arm_scmi/perf.c:34-35`); RES_ID is the perf domain id (`driver.c:1717`).
- **Why only 4 lines for 12 domains:** `scmi_perf_protocol_init()` calls
  `scmi_perf_domain_init_fc()` **only** for domains whose firmware attribute word sets the
  fast-channel bit (`perf.c:1148-1149`, bit from `PERF_DOMAIN_ATTRIBUTES`, `:254-262`), and then
  only LEVEL_SET/GET when `set_perf` and LIMITS_SET/GET when `set_limits` (`:769-801`). Observed =
  LEVEL_SET+GET for domains 1 and 7 = 2 × 2 = 4, and the absence of LIMITS messages means those
  domains report `set_limits` false.
- **Not a missing DT node.** The trees carry `arm,scmi-shmem` + `arm,scmi`/`arm,scmi-smc`
  (`dtb/sky1-msr1.dts:5092-5129`, `:697-702`, same in `c5`/`c7`/`c8` and
  `dtb/factory/sky1-evb.dts`), but those describe the **message transport**, not per-message fast
  channels, and no `arm,scmi-fast-transport`/fast-channel node exists in any tree or in the 26
  stock blobs (`ref/dtbs/all_dtbs_dump.txt`). FC here is a runtime capability the firmware is asked
  about and refuses.
- **What it costs: nothing functional.** With the channel NULL, level set/get fall back to ordinary
  SCMI messages (`perf.c:710-717` for get, `:649-652` for set) — that *is* "regular messaging". The
  thing not used is a latency/power optimisation the platform does not offer. (Today it is doubly
  moot: perf level changes on the CPU domains cannot be happening anyway while A9 holds, and
  domains 1/7 are per the probe map gpu/dsu, not the CPU clusters —
  `patches/msr1/dvfs/README.md` §5. `INFERENCE:` that gpu/dsu identification assumes the FC message
  and the probe enumerate domains identically; not independently verified.)
- **Verdict reasoning:** the kernel probed for a capability, was told no, and continued correctly.
  Do **not** "fix" it by inventing a DT node — the firmware is the authority and it declines. If it
  ever becomes log hygiene worth paying for, the honest change is a vendor patch demoting
  `driver.c:1715` from `dev_info` to `dev_dbg`.
- **Open:** which domains actually set the fast-channel bit (only 1 and 7 are observable, because
  only they produced messages). `NEEDS-R1:` dump per-domain perf attributes (the existing
  `msr1-scmi-probe` path) to close "which domains" and check the gpu/dsu inference.

---

## A11. `watchdog: Delayed init of the lockup detector failed: -19` — **ACCEPT-WITH-MECHANISM** (and this is not A8)

- **Instances (per capture):** ×1 — `dmesg-full.txt:702` — always followed by its paired line
  `:703` `watchdog: Hard watchdog permanently disabled`. Also ×1 each in
  `variantC-readback-20261225.txt:700`, `evidence/pstore/dmesg-ramoops-dec20.txt:616`,
  `evidence/usbdp/dmesg-now.txt:626`; the last two are ACPI boots, so boot mode is irrelevant here.
- **Do not merge this into A8.** A8 (`debugfs: Directory '16003000.watchdog' … already present!`,
  `:615`) is the **hardware WDT driver** `drivers/watchdog/sky1_wdt.c` colliding on a regmap debugfs
  name — it probes fine (`:616` `sky1-wdt 16003000.watchdog: registeration successful`) and its
  verdict is a fix. This class is the kernel's **software lockup-detector framework**
  (`kernel/watchdog.c`, `pr_fmt` prefix `watchdog:`). Same word, different subsystem, different
  verdict; merging them would hide a build-configuration fact inside a driver bug.
- **Mechanism.** Both lines come from one `pr_info` block: `lockup_detector_delay_init()`
  (`kernel/watchdog.c:962-977`) calls `watchdog_hardlockup_probe()` (`:966`); on non-zero it prints
  `:968` and `:969` and returns. The probe returns `-ENODEV` because this kernel is built **without**
  the hard-lockup detector: `ref/kernel-config-6.6.10-cix-build-generic:9154`
  `# CONFIG_HARDLOCKUP_DETECTOR is not set` (contrast `:9150` `CONFIG_LOCKUP_DETECTOR=y`,
  `:9151` `CONFIG_SOFTLOCKUP_DETECTOR=y`). With it off, `kernel/watchdog_perf.c` is not compiled and
  the call resolves to the weak stub `kernel/watchdog.c:212-215` `int __weak __init
  watchdog_hardlockup_probe(void) { return -ENODEV; }`. Corroboration: the sibling message `Perf NMI
  watchdog permanently disabled` (`watchdog_perf.c:260`), printed only if the perf detector *were*
  built and its event creation failed, is absent from every capture.
- **Why "Delayed":** early `lockup_detector_init()` (`:1014-1028`) probes once, fails, and sets
  `allow_lockup_detector_init_retry` (`:1025`); `lockup_detector_retry_init()` (`:986-993`) then
  schedules `detector_work`, which probes again and prints. So the pair appears once, late, in
  `kworker` context — as observed.
- **What it costs:** hard-lockup detection — catching a CPU stuck with interrupts **off** — is
  absent, by compile-time configuration rather than by fault. Soft-lockup detection still works:
  `lockup_detector_init()` calls `lockup_detector_setup()` **unconditionally** (`:1027`, defined
  `:660-676`), and `CONFIG_SOFTLOCKUP_DETECTOR=y` is set, so `BUG: soft lockup` reporting and
  `/proc/sys/kernel/watchdog_thresh` remain live. `kernel.nmi_watchdog` stays read-only `0444`
  because `watchdog_sysctl_init()` only widens it when `watchdog_hardlockup_available` (`:947-948`),
  which never becomes true; `hardlockup_panic` exists but is moot. The board's real safety net is the
  hardware WDT (A8's driver), which is unaffected.
- **Verdict:** ACCEPT-WITH-MECHANISM — a bounded observability gap, correctly reported, nothing
  misbehaving. `FIX-CONFIG` (enable `CONFIG_HARDLOCKUP_DETECTOR`) is available but **gated**: on
  arm64 the PMU overflow interrupt is maskable, not a true NMI, so its value in exactly the
  interrupts-off case this detector exists for is questionable, and enabling it blind is not
  recommended. `NEEDS-R1: grep -E 'HARDLOCKUP|SOFTLOCKUP|LOCKUP_DETECTOR' /boot/config-$(uname -r)`
  and `cat /proc/sys/kernel/nmi_watchdog /proc/sys/kernel/watchdog_thresh` to confirm the cost
  statement against the running kernel.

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
- **Sources:** `arm-smmu-v3.c@v6.6:3473,3518-3522,3530-3536,3719-3720`;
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
- **Sources:** `iommu.c@v6.6:1052-1116,2944-3042`;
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
  path is the linlon DPU stack; the `fb0` claim in those two docs depends on the same answer.
- **Fixes that do NOT work, so nobody re-tries them:** `video=efifb:off` (the fixup has no cmdline
  gate — the message still prints), `nomodeset` (DRM-only), removing a DT `simple-framebuffer`
  (this is the `screen_info`/EFI path, not a DT node). Forcing MEM-enable via a quirk would paper
  over a firmware GOP misconfiguration. The clean options are UEFI setup (stop registering the
  headless V100's BAR as the GOP framebuffer) or accepting the line.
- **Sources:** `efifb.c@v6.6:352,368,635-691`.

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
- **Sources:** `efi.c@v6.6:430-439,536-543,560-561,581-667`.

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
  code, patch lines 459-496, 2996-3012). A draft for the 6.6 side is in
  [`patches/msr1/pci-sky1-loglevel/`](../../patches/msr1/pci-sky1-loglevel/) — log levels only, no
  message text changed, no interrupt masked, and every non-LTSSTTRAN local error keeps `dev_err`;
  verified against the tracked reference copy `ops/aer-port/refs/6.6-pci-sky1.c` by pre-image and by
  applying it, **UNBUILT** (see that README for the board-side checks it still needs). Separately noted gap: the 6.18 **DT** driver
  (`00305-PCI-sky1-Add-PCIe-host-support…`) has **no local-error IRQ handling at all**, so on a 6.18
  DT boot these lines cannot appear — and local-error/AER-local reporting is simply missing there.
  That absence is its own item for the 6.18 bring-up, not a reason to consider this resolved.

## B7. `mali 15000000.gpu: … is capped from Xms to 4500ms` ×11, and `Clearing BASE_MEM_UNCACHED_GPU flag…` — **ACCEPT-WITH-MECHANISM** (with teeth)

- **Mechanism:** DDK `kbase_device_set_timeout_ms()` (`backend/gpu/mali_kbase_time.c:180-204`,
  r53p0-00eac0) clamps any timeout ≥ `MAX_TIMEOUT_MS` **on silicon** (`impl_tech ≤ SILICON`) to
  `MAX_TIMEOUT_MS = 4500`, a compile-time `#define` in `mali_kbase_config_defaults.h:330` sized to
  stay under the Android ANR horizon. **There is no module parameter for it.** Every DDK timeout is
  a generous cycle count (62 s reset, 120 s profiling/stop, 31 s suspend), so on real hardware *all
  of them* collapse to 4.5 s.
- **Real consequences, stated rather than waved through:** `CSF_GPU_RESET_TIMEOUT` 62 s→4.5 s means
  a genuinely slow CSF reset is declared failed and the GPU left in the failed state (this board has
  GPU-hang forensics history: `mali-kbase.md` §2); `KBASE_PRFCNT_ACTIVE_TIMEOUT`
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
- **Sources:** `mali_kbase_time.c:41-72,180-204`;
  `mali_kbase_config_defaults.h:236-260,330`; `mali_kbase_mem_linux.c:325-329`.

## B8. `sky1-pcie …: root err status = 0x1, id = 0x9100 … EP's PCI_ERR_COR_STATUS: 0x1` — **ACCEPT-WITH-MECHANISM**, and it makes the sysfs AER counters blind

Two forms of the same vendor print, both observed on one boot (`uptime` 85 min):

```
[ 2726.98] sky1-pcie a070000.pcie: root err status =0x1,id = 0x9100
          sky1-pcie a070000.pcie: ep vid = 0x2646, pid = 0x502d
          sky1-pcie a070000.pcie: EP's dev_sts: 0x0011211f
          sky1-pcie a070000.pcie: EP's PCI_ERR_COR_STATUS: 0x1
[ 5065.30] sky1-pcie a0e0000.pcie: root err status =0x0,id = 0x0
          sky1-pcie a0e0000.pcie: RC's dev_sts: 0x0001381f
          sky1-pcie a0e0000.pcie: RC's PCI_ERR_COR_STATUS: 0x1
```

- **Who prints it:** `sky1-pcie`'s own AER interrupt handler (`irq/69-pcie-aer`, `irq/77-pcie-aer` in
  `/proc/interrupts`), not `drivers/pci/pcie/aer.c`. It reads the RC's vendor error-source register,
  then reads the offending function's `Device Status` and `Correctable Error Status` out of config
  space and prints them. `id` is the source: `0x9100` = bus 0x91 dev 0, `0x0` = no endpoint found, in
  which case the handler falls back to the root port itself (hence `EP's` vs `RC's`).
- **`0x1` in `PCI_ERR_COR_STATUS` is Receiver Error** — PCIe Base Spec §7.8.4.3 bit 0, the
  lowest-severity class: a received TLP/DLLP failed LCRC and the link's own sequence replay already
  recovered it. Data integrity is guaranteed by the link layer; nothing was lost or corrupted, and no
  reset is triggered (`root err status` never reaches the fatal classes).
- **Which device, verified:** `a070000.pcie` is PRC1 → `pci0000:90` → root port `0000:90:00.0` →
  `0000:91:00.0` = `Kingston Technology … [2646:502d]`, model
  `KINGSTON OM8TAP41024K1-A00` (`cat /sys/class/nvme/nvme0/model`), running `Speed 16GT/s, Width x4`
  (`lspci -vvv -s 91:00.0`). So: the **boot NVMe on a Gen4 x4 link**, the most-loaded device on the
  box. `a0e0000.pcie` → `pci0003:30` → `0003:30:00.0`, which has **no device behind it** (the empty
  PCIe x8 socket, PRC0 — `lspci -s 0003:30:` lists the bridge only), so that second event is a
  Receiver Error on the RC's own receiver with the link idle.
- **Why the counters do not show it (the part that bites):** `cat
  /sys/bus/pci/devices/0000:90:00.0/aer_dev_correctable` reads `RxErr 0` while the vendor handler has
  printed that exact bit twice. The vendor handler consumes the interrupt and reads config space
  itself, so `aer.c`'s accounting (`aer_dev_correctable`, `aer_rootport_total_err_cor`) never runs.
  Any "PCIe errors per hour" number on this board taken from sysfs is therefore **blind to these
  events**; the only counter is `dmesg | grep -c "root err status"`. Whether the handler also *clears*
  the bits is UNVERIFIED — `lspci -vvv -s 91:00.0` afterwards shows `DevSta: CorrErr+` with
  `CESta: RxErr-`, i.e. the sticky Device-Status bit is still set while the AER status bit is not.
- **Not B6:** B6 is `ltssttran` link-state transitions on `a0c0000`/`a0d0000` (LTSSM churn, boot-time,
  no AER interrupt). Same driver, different register, different failure class.
- **Verdict:** `ACCEPT-WITH-MECHANISM` for the events — correctable, replay-corrected, recurring at
  tens-of-minutes intervals on a link that is at Gen4 x4, no functional loss observed. The action item
  is the **observability** one: route these through `aer.c` (or at minimum count them) so a link
  degrading toward uncorrectable is visible before it costs a benchmark run. `ops/aer-port/` carries
  the upstream AER-port series (PR #103) that would do this; prepared, not compiled or deployed.
- **Sources:** `drivers/pci/pcie/aer.c` (kernel path *not* taken), PCIe Base Spec §7.8.4.3. Read live:
  `dmesg | grep -A3 "root err status"` · `dmesg | grep -c "root err status"` ·
  `cat /sys/bus/pci/devices/0000:90:00.0/aer_dev_correctable` · `grep pcie-aer /proc/interrupts` ·
  `realpath /sys/bus/pci/devices/0003:30:00.0`.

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

# Group C — audio, display, net, USB, pinctrl

The per-class working notes behind this group (audio + pinctrl in one pass, display / net / USB in
another) lived in untracked scratch under `temp/` (not versioned here, and purged periodically); the entries below are the record, and each entry's own citations
are the evidence. Verdicts: **two real gaps** (C1 audio, C6 Type-C role switching), **two DT fixes**
(C1, C10), **one held item** awaiting a schematic (C9), the rest noise-with-mechanism. Read **C0**
first — boot mode changes three verdicts on its own.

## C0. Which capture is which boot mode — settle this before interpreting anything else

Two boot paths exist for this board and their logs are not interchangeable evidence. The supported
path is **DT with `acpi=off`**; but `evidence/pstore/dmesg-ramoops-dec20.txt` and
`evidence/usbdp/dmesg-now.txt` carry **`acpi=force`** on their `Kernel command line`, and
`evidence/video-audit/audit3.out` is a partial capture of such a boot (its first line is already 4 s
in, and it shows `sky1-pinctrl CIXHA016:00` / `CIXHA017:00` — an ACPI `HID:UID` enumeration, which
cannot exist on a DT boot where the device is named by unit address).

Measured here, not assumed: `pinctrl … does not have pin group pinctrl_usbN` (C5) and
`rt5682s … ID register 0` (C3) appear **only** in the `acpi=force`/ACPI-enumerated captures, and are
absent from `evidence/boot-20261222/diag-full.txt`, `evidence/boot-20261222/dmesg-full.txt` and
`evidence/variantC-readback-20261225.txt`. A1 appears in **both** modes for **two different reasons**
— see the refinement in A1. Any future entry in this file that cites a capture should state its boot
mode, because at least three classes here are mode-dependent.

**The same discipline applies to the AML we cite, and it was being violated.** `ref/acpi/*.dsl` is a
factory-generation dump: it declares four thermal zones (`TZB0`/`TZB1`/`TZM0`/`TZM1`, `dsdt.dsl:1791-1965`)
and **no `TZGT`**, and its GPU `_DSD` says `"thermal-zone" = ""` (`:12232`). The tables from the installed
Q3 image are held *binary* in `evidence/acpi-tables-20261224.tgz`, and its DSDT does contain `TZGT` twice.
So a citation like `dsdt.dsl:12586` is a citation to the **factory** table, and the five-zone line numbers
used in [`mali-kbase.md`](mali-kbase.md) §2.1 belong to a Q3 disassembly that is not in this repo at all.
State which generation a cited table came from; `NEEDS-R1: acpidump -b && iasl -d dsdt.dat` produces the
one that matches the running image.

**And the same discipline applies to the device trees — including one file in this repo that misleads.**
The `2026-12-22` capture did **not** boot any tree in `dtb/`. It probes the `id = <2>`/`<3>` retimers on
i2c bus 1 (`:586`, `:589`, `:916-918`), the ChromeOS EC at `6-0076` (`:644-646`, all three lines failing
with `-6`), and `panel_edp0` (`:1020-1027`) — while every tree we hold disables the bus-1 retimer pair
(`dtb/sky1-msr1.dts:1166,1201`; `msr1-c5.dts:1051,1086`; `msr1-c7.dts:1017,1052`; `msr1-c8.dts:1041,1076`)
and disables `ec@76` (`msr1-c7.dts`, `msr1-c8.dts`). Together those exclude all four of our trees; the
EVB-lineage firmware blob (per `ec-supply-chain.md` §5, `SKY1-EVB-NICFIX.DTB` or a derivative) is what
matches, with the exact ESP file unresolved. Read C11 and the C entries with that stated: several describe
the **firmware** tree, not the tree we deploy, and "our tree would also print this" needs its own check.

Separately, and it matters to a lot of citations here: **`dtb/factory/sky1-evb.dts` is not a byte-faithful
decompile of what the firmware ships.** Its `rts5453@30`/`@31` (ids 2/3) read `status = "disabled"`
(`:848`, `:883`), whereas **all 76** retimer nodes across the stock blob dump are `okay`
(`ref/dtbs/all_dtbs_dump.txt` — decoded UTF-16; a UTF-8 search finds none of them). So it is a cleaned and
edited copy, and when the question is "what does the firmware ship", quote the blob, not that `.dts`.

## C1. `SKY1_IOMUXC_HDA_BITCLK already requested by 7020000.i2s` → `cix-ipbloq-hda … no codecs found!` — **FIX-DT** (onboard audio is dead)

- **Mechanism, read off the tree we boot.** `i2s@07020000` (`compatible = "cdns,sky1-i2s-sc"`) is
  `status = "okay"` with `pinctrl-0 = <0x58>` (`dtb/msr1-c7.dts:1774-1787`), and `0x58` is
  `pinctrl_substrate_i2s0`, whose `sky1,pins` triples (pad, mux, config) are
  `0xa8 0x01 · 0xac 0x01 · 0xb0 0x01 · 0xb4 0x01 · 0xb8 0x01` (`:4237-4240`). `ipb-hda@070c0000` uses
  `pinctrl-0 = <0x5d>` (`:1976`) = `pinctrl_hda_grp`, `0xa8 0x00 … 0xc0 0x00` (`:4232-4235`) — **the
  same five pads, mux 0 instead of 1**. Pinmux permits one owner, the HDA claim is refused, the jack's
  pads stay in I2S function, and the HDA controller then finds no codec. (The log spells the pads as
  `SKY1_IOMUXC_HDA_*`, which are these pad IDs in driver numbering.)
- **Independent corroboration — the firmware agrees with the HDA side, not with our tree.**
  `ref/acpi/dsdt.dsl:12586` gives the matching ACPI device (I2S0, `_HID CIXH6010`) a `_STA` of
  `Zero && GETV(0x28)`, i.e. permanently absent, and on an ACPI boot — where that holds — HDA probes
  and creates `card0` (`evidence/r1-acpi-boot-20261224/dmesg.log:1124-1144`). So firmware's position is
  "this I2S controller stays off on this board", and our device tree enables it and hands it the audio
  jack's pins.
- **Fix (c8).** `i2s@07020000`: `status = "okay"` → `"disabled"`. Latent second change, **gated**: the
  6.6 HDA driver picks its ALC256 verb tables from a `model` property on the HDA node (without it:
  `-EINVAL` "unsupport platform" — but only once a codec answers, which is why it has never fired);
  the 6.18 rework (patch 00135) renames it `cix,model`. Add it only together with a confirmed codec
  part ID, not before.
- **6.18:** unchanged on the DT path (ipbloq HDA is carried by patches 00132/00135), so the same fix is
  needed there.

## C2. `cdns-i2s …: Failed to register dmaengine component:-517` ×12 / ×15 — **ACCEPT-WITH-MECHANISM**

- **Instances.** ×12 in `evidence/boot-20261222/dmesg-full.txt:1441-1463` (`cdns-i2s-mc` ×8,
  `cdns-i2s-sc` ×4) and ×15 in `evidence/variantC-readback-20261225.txt` (×10 / ×5).
- **Mechanism.** Transient `-EPROBE_DEFER` from `devm_snd_dmaengine_pcm_register()`, waiting on the
  DMA-350 provider (`arm-dma350 7010000.dma-controller: initialized` at `dmesg-full.txt:1466`). Emitter
  is the *client* driver at two sites, not the DMA driver: `cdns_i2s_sc.c:1152-1156` and
  `cdns_i2s_mc.c:1052-1056` (published 6.6.89; the string occurs nowhere else in `sound/soc/cix/`, which
  holds five files).
- **Every failing controller does end up probed.** The set of
  `7*.i2s` nodes printing −517 and the set printing `I2S-MC/SC driver probed` are the same 8 devices in
  both captures (`dmesg-full.txt:1467-1475`, DMA350 init between the two groups); zero devices fail
  without a later successful probe, in either boot.
- **Why the line appears at all.** Both sites wrap the print in `if (ret != -EPROBE_DEFER)`
  (`sc.c:1154`, `mc.c:1054`) — so the published tree would not print this. The running 6.6.10 (built
  2026-04-29) predates the guard: source skew, not a defect. Contrast C12, where the *same* guard in the
  same kernel demonstrably does fire. Moot on `c8` once C1 disables `7020000.i2s`.

## C3. `rt5682s … ID register 0` — **ACCEPT-WITH-MECHANISM** (ACPI boots only)

The AML declares `Device (RTL5)` with `_HID RTL5682` at I2C2:0x1A (`ref/acpi/ssdt1.dsl:47-68`) and the
codec does not answer, so the driver reports ID 0. Our tree's counterpart `codec@1a` is
`status = "disabled"` (`dtb/msr1-c7.dts:1115` onward, verified) → a DT boot prints nothing, which is
correct. Whether the part is absent, unpowered or merely un-gated is `NEEDS-R1: i2cdetect -y <bus>`
(and `docs/platform/audio-msr1.md` already records the EVB I2S stack sitting on non-acking buses with
the jack on the HDA side).

## C4. `cix-audio-switch.service` — **FIX-CONFIG**

A vendor unit with no usable `ExecStart`: systemd refuses it and leaves a dead dependency edge, three
lines per boot. It is not in the `linux_repo__cix_debian12` HEAD we track and its intended purpose is
**UNVERIFIED**; find the owning package before touching it
(`NEEDS-R1: dpkg -S /lib/systemd/system/cix-audio-switch.service`). Masking is the right end state for
a no-op unit, but confirm it owns nothing first.

## C5. `sky1-pinctrl CIXHA017:00: does not have pin group pinctrl_usbN` ×22 — **ACCEPT-WITH-MECHANISM** (ACPI only; falsifies a standing claim)

The largest single err class, and it cannot occur on our boot path: with `acpi=off` nothing consults
AML, and the driver builds its group table from DT children (`pinctrl-sky1-base.c:590-646`,
`:836-839`, binding via `cix,sky1-iomuxc[-s5]`) — see C0 for the capture-by-capture evidence.

On an ACPI boot the group table *is* the AML producers (`ssdt1.dsl` `PinGroup` entries consumed via
`pinctrl-acpi.c`), and the failure is **inside the firmware**: DSDT *consumers* name groups no
producer declares — `PinGroupFunction … "pinctrl_usb0..9" → \_SB.MUX1` (`ref/acpi/dsdt.dsl:14190…17526`,
while MUX1 declares no usb groups at `ssdt1.dsl:1175-1310`), and
`"pinctrl_substrate_i2s5/6/8_dbg" → MUX0` (`dsdt.dsl:13221`, `:13347`, `:13599`, where producers exist
only under the non-`_dbg` names). Two messages per missing group (`core.c:755` +
`pinctrl-sky1-base.c:204`) → 11 × 2 = 22.

The driver's table matches the AML producers, and the mismatch is in the firmware: the same
firmware's consumers reference names it never declares. It is an EDK2 defect, and it is not part of
the DT-boot noise baseline at all.

## C6. Type-C data-role switching is absent (`rts5453.c:397` "USB role switch handle is error", `:489` "No switch control for port") — **REAL GAP**

The driver resolves a role-switch handle from the connector fwnode; `usbc_con0/1`
(`dtb/msr1-c7.dts:1338-1397`) declare no `usb-role-switch` property, and no provider is exposed to the
PD chip, so DFP↔UFP data-role switching does not happen. **Do not invent a phandle to silence it** —
the cdns-usbssp does role-switch work internally but is not a DT provider, so a plausible-looking
`usb-role-switch = <&something>` would create a binding that does not do what its name says. DP
alt-mode *lane* switching is a different path (typec mux → usbdp-phy) and works; the two must not be
conflated. Fix is either a real provider (vendor work) or our module exposing `usb_role_switch`.

## C7. `genirq: Flags mismatch irq NNN` + `rts5453h …: Failed to register port` ×2 — **ACCEPT-WITH-MECHANISM**, and **do not add `IRQF_SHARED`**

Both RTS5453H controllers share one level-low GPIO interrupt (`dtb/msr1-c7.dts:1330-1398`: same
`interrupt-parent = <0x24>` = gpio@16004000, same `interrupts = <0x07 0x08>`). The driver requests it
without `IRQF_SHARED` (`rts5453.c:613`), genirq refuses the second owner
(`kernel/irq/manage.c:1648-1651`, `:1837-1843`), and the loser is retained on `rts_list` and serviced
by the winner's ISR (`rts5453.c:160-196`) — an intentional single-owner fan-out, observed working in
the usbdp audit and `evidence/rts5453h-genirq-20261220.txt`. So: **do not** add `IRQF_SHARED` and
**do not** delete the DT `interrupts` property — `dtb/sky1-msr1.dts:1517-1529` records why the
property stays: production runs with exactly that refusal, and the fix belongs in the driver, not
the DT. In the log the mismatch is new `7-0031` against old `7-0030`.

## C8. Display / input / RTC / BT notices — **ACCEPT-WITH-MECHANISM** (bundle)

* `[drm] Connect mmu without internal TBU!` — the linlon DPU noting its MMU has no CoreSight TBU
  (`evidence/pstore/dmesg-ramoops-dec18-2024.txt`). This is the **display** block; it is neither related to nor
  contradicting the platform-SMMU entries (B1-B3), which are a different hardware block.
* `FLIP happened but no pending commit` — flip-completion vs pending-commit race at the mode-set
  handoff; warning only.
* `i2c_hid_of 5-003a: supply vdd not found, using dummy regulator` (and `vddl`) — optional supplies
  with the regulator core's dummy fallback (`i2c-hid-of.c` bulk-get); the device probes.
* `rtc-rx8900 … Update was detected` — a stale **UF** flag (`RX8900_BTC_FLAG_UF`, bit 5) left by a
  previous session's time write, printed by the CIX vendor RTC driver (`CONFIG_RTC_DRV_RX8900=y`, not
  mainline). **Not data loss**: `VLF` is absent and the clock is set correctly immediately after.
* Bluetooth `HCI Enhanced Setup Synchronous Connection … not supported` — the emitter is **not** in
  `net/bluetooth/hci_core.c` or `hci_event.c` at v6.6 (both grepped); it is a controller-advertises-
  unsupported-command notice. Source UNVERIFIED.

## C9. `macb 9320000.ethernet: Could not attach PHY (-22)` — **HELD** (and it is not the working NIC)

Mechanism nailed: `phylink_bringup_phy` → `phylink_validate` returns `-EINVAL`
(`net/phylink.c:1805-1807`), surfaced by `macb_phylink_connect` as "Could not attach PHY"
(`drivers/net/ethernet/cadence/macb_main.c:845`). But the front RJ45 ports are the **2× PCIe RTL8127
2.5 GbE** controllers — `docs/platform/connectors.md:16` records GMAC0/GMAC1 as present on die and not
wired to those jacks — so whether GMAC0's RGMII PHY is even populated is a schematic/MDIO question.
Held: `NEEDS-R1: mdio bus scan` before any DT edit to `ethernet@9320000`.

## C10. `panel_edp0` and `dp@14140000` are still `okay` on a board with no eDP panel — **FIX-DT** (hygiene)

The tree describes an EVB eDP panel that is not fitted, and describes it incompletely (no `bus-format`,
no `bpc`, no `power-supply`), which is what the resulting log noise is about. `dtb/sky1-msr1.dts:6012`
already disables it and `tools/msr1-dt-patch.py:73-87` encodes that intent, but the trees we boot
(`c7`, and therefore `c8`) still say `okay`. Fix: disable `panel_edp0` and `dp@14140000` in `c8`. The
related `trilin-dptx … no dp_phy` message is by design (the eDP DPTX has no external combo PHY,
`trilin_dptx.c:2489-2493`, `docs/platform/video-stack.md:16`) and needs no change.

## C11. `usb usb10-port1: Cannot enable. Maybe the USB cable is bad?` ×107 — **UNVERIFIED** (mechanism named, board cause not; largest noise source in the log)

- **Instances:** ×107 in `evidence/boot-20261222/dmesg-full.txt:1185-1778` — 101 with a bare
  timestamp, 6 whose line also carries the `[2026:12:22 15:45:00]` wall-clock stamp, which is why an
  un-normalised grouping reports this as two classes. **0** in
  `evidence/variantC-readback-20261225.txt`, so it is not an inherent property of the controller.
- **The timing is the whole story.** First at `t=6.151176`, last at `t=438.744068`, and 101 of the
  106 intervals are **exactly 4.08 s**. Nothing else is logged between them (lines 1679-1778 are
  contiguous on an otherwise idle system). A human plugging and unplugging a cable does not produce a
  4.08 s metronome for 7¼ minutes: this is a self-re-arming in-kernel loop on a port that keeps
  reporting a connection it cannot bring up, and it never gives up while the boot lives. It is 6 % of
  the entire capture and ~7.4 `hub_workq` wake-ups per minute, forever.
- **Which port.** Bus 10 is the **SuperSpeed** root hub of `xhci-hcd.7.auto` (`:945`; controller
  registered `:940-946`, `irq 119, io mem 0x09018000` at `:943`, 1 port at `:951`), i.e. DT
  `usb-controller@9010000`. The mapping rule is *io mem = node base + 0x8000*, independent of the
  `.auto` index, confirmed by `xhci-hcd.2.auto` at `0x09268000`, whose sysfs path is spelled out
  verbatim in this same capture (`:827`
  `…/soc@0/9250310.usb/9260000.usb-controller/xhci-hcd.2.auto/usb5/…`). Per
  [`../../dtb/C6-BUS-MAPPING.md`](../../dtb/C6-BUS-MAPPING.md) (USB-C front row),
  `usb@9000000 → 9010000` is the **front USB-C socket**, retimer `rts5453@30` id 0 (`usbc_con0`) on
  `i2c@04080000` — which is `7-0030` here, because adapter numbers follow DT order over
  `i2c@04010000 … i2c@04080000` → bus 0…7 (`dtb/msr1-c8.dts:931,1027,1112,1181,1206,1227,1252,1340`).
- **What the message means, precisely** (`drivers/usb/core/hub.c@6.6-cix`): printed at `:3086`, after
  the reset loop at `:3017-3084` has exhausted `PORT_RESET_TRIES` (5, or 2 under
  `CONFIG_USB_FEW_INIT_RETRIES`, `:2819-2832`), each attempt being `set_port_feature(RESET)` +
  `hub_port_wait_reset()`, with promotion from hot to **warm** reset when the SS port lands in
  SS.Inactive or Compliance (`:3057-3077`). Reset precedes any descriptor read, so **this is not an
  enumeration failure** — the port cannot leave reset at all. The advice in the message text is the
  kernel guessing, not a conclusion, and it is the only reason this class was ever called "bad cable".
- **The port was not idle.** In the 2 ms before its root hub even registered, the front retimer
  reported an attach: `:924` (`t=0.912773`) `rts5453h 7-0030: typec port(0):data status = 0x5 , 0x73,
  …`, `:925` `typec orientation switch: 2`, `:926` `usbdp_typec_mux_set mode: 1`, `:927`
  `cdns-usbssp 9010000.usb-controller: cur role:0, new role: 1`, `:932` `register partner`,
  `:929-931` `alt mode(Alt Mode:USB)` / `power role(power source), usb_data_role(usb host)` — while
  `xhci-hcd.7.auto` first appears at `:940` (`t=0.914467`). And **nothing ever enumerates on either
  root hub of that controller**: zero `usb 9-<n>` and zero `usb 10-<n>` device lines anywhere in the
  capture; the boot's only two USB devices are on buses 5 and 7 (`:784`, `:793`). So whatever was on
  the front socket was unusable at any speed, and the socket's USB2 sibling never even saw a connect
  to fall back on.
- **One candidate ruled out by reading, so it stops being suspected:** the mux *number* was correct.
  `drivers/phy/cix/phy-cix-usbdp.c:33-36` defines `UDPHY_MODE_NONE=0`, `UDPHY_MODE_USB=BIT(0)=1`,
  `UDPHY_MODE_DP=BIT(1)=2`, `UDPHY_MODE_DP_USB=3`, and `usbdp_typec_mux_set()` prints `state->mode`
  at `:865` before mapping it at `:868-883` — `mode: 1` is the USB path, exactly what a USB device
  attach wants. Also not this: the `rts5453h 1-0030` / `1-0031` failures in the same boot
  (`:916-923`, `i2c transfer error = -6` then `probe … failed with error -108`) are the `id = <2>` /
  `<3>` pair (`usbc_con2`/`con3`) on `i2c@04020000`, which is `status = "disabled"` in every tree we
  hold (`dtb/sky1-msr1.dts:1166,1201`; `msr1-c5.dts:1051,1086`; `msr1-c7.dts:1017,1052`;
  `msr1-c8.dts:1041,1076`) — a firmware-DT artifact of that boot, on a different connector. See C6,
  C7 for the retimer's own defects.
- **Remaining candidates, none settleable offline** — each is `INFERENCE`, not a finding: (a)
  link-electrical, a device or cable holding the SS pair in Compliance, which is literally what the
  message suspects; (b) xhci/SS-phy port state in which even a warm reset never completes, which
  needs live port status; (c) retimer→controller bring-up *ordering*, since the attach event arrived
  1.7 ms before the root hub existed — untested whether that leaves the lane misconfigured. The 12-25
  boot must **not** be cited as settling this: there the front socket was in **DP alt-mode**
  (`rts5453h 7-0030 … alt mode(Alt Mode:DP)`, `hpd_state(128)`, `usbdp_typec_mux_set mode: 6`,
  `set dp phy mode: 19`) — a display, not a USB device, so nothing was there to reset.
- **Why `UNVERIFIED` rather than `ACCEPT-WITH-MECHANISM`:** the message's mechanism is fully named
  above, but the *cause on this board* is not, and unlike A10 nothing here proves the behaviour is
  correct — an attached, retimer-confirmed device stayed unusable for 7 minutes and the kernel is
  still trying. Do not treat as benign.
- **Verify — only the board can.** `NEEDS-R1: lsusb -t` and `ls /sys/bus/usb/devices/` (does bus 10
  have any child; is `usb10-port1` there); `cat /sys/class/typec/port0/data_role
  /sys/class/typec/port0/power_role` (is the front socket's retimer registering a typec port at all);
  `journalctl -b | grep -c "Cannot enable"` for the current rate. Then the discriminating test: one
  known-good USB3 device and cable on the **front** socket versus the same device on the **rear**
  socket, watched with `dmesg -w`. Front-only ⇒ this socket's lane/mux; both ⇒ controller or
  software; neither ⇒ the device/cable from the 12-22 boot, and this entry gets re-labelled
   RESOLVED-not-reproduced with that boot recorded as the only instance.

## C12. `sky1-asoc-card sound: cix_card_parse_of failed (-517)` ×7 — **REAL GAP of the tree that boot used**; cannot occur on our trees

- **Instances:** ×7 in `dmesg-full.txt:1485, 1522, 1538, 1569, 1587, 1591, 1601`, each immediately after
  the link it is failing on (`dai-link name:codec_alc5682` / `cpu dai name:7020000.i2s`, e.g.
  `:1483-1484`). **0** in `variantC` — that boot printed no `sky1-asoc-card` line at all.
- **Mechanism, as far as the log supports it.** Emitter is `sky1-card.c:31`
  (`dev_err(dev, "cix_card_parse_of failed (%d)\n", ret)`), reached from the DAI-link parser:
  `card-utils.c:481` calls `snd_soc_of_get_dai_link_codecs()`, and `soc-core.c:3479` initialises
  `int ret = -EPROBE_DEFER`, cleared only if some registered ASoC component matches the codec phandle.
  So −517 here means *no codec component existed*, and the card re-probes — seven times, then stops.
- **A useful negative, and the opposite of C2.** The inner print `codec dai not found`
  (`card-utils.c:484`) is guarded by `ret != -EPROBE_DEFER` at `:483` and **does not appear** in the
  capture: at this site the running kernel honours the guard. Same kernel, same errno, one site silent
  (C12) and one site printing what its guard forbids (C2) — which is what pins C2 to a per-file source
  skew rather than to "the guard is a lie".
- **Why the codec component never appears is UNVERIFIED.** The candidates are exactly C3's (the
  rt5682s at 0x1a not answering, unpowered, or un-gated); settling them needs `i2cdetect`, i.e. the board.
- **The class is a boot-tree discriminator.** The `sound` node is `status = "disabled"` in all four
  trees we deploy (verified in `sky1-msr1.dts`, `c5`, `c7`, `c8`), so on our boots the card driver never
  probes and this cannot print — variantC's zero is that case. A capture containing it did **not** boot
  one of our trees (see C0's lineage evidence).
- **The card never comes up on that boot.** After `:1601` the capture has no line mentioning
  `sound`/`asoc`/`i2s`/`codec` until it ends at t=438 s, and `runtime_init` occurs nowhere in it: seven
  failed parses, then silence — not slow-but-correct deferred probing. On the `msr1-c5-pptt12` boot of
  2026-12-26 the class count is 0, as the discriminator above predicts.

## C13. `<dst::regsdump_init:27> cannot find reg-dump-regions in dts!` ×1 — **ACCEPT-WITH-MECHANISM** (optional property that nobody in the ecosystem populates)

- **Instances:** ×1 each — `dmesg-full.txt:457`, `variantC:465`, byte-identical shape. Any count of 2 is
  the two-boot sum.
- **Mechanism.** `drivers/soc/cix/cix_dst/blackbox/platform_ap/rdr_ap_regdump.c:25-29` reads
  `reg-dump-regions` with `device_property_read_u32()`; on failure it prints and jumps to `ioinit_fail`,
  which **returns 0** at `:76` — deliberately non-fatal "optional property absent". Caller:
  `rdr_ap_adapter.c:363`, bound by `compatible = "rdr,rdr_ap_adapter"` (`:420`).
- **The property exists nowhere:** 0 occurrences in all five tracked trees, 0 occurrences across the whole
  stock blob dump (`ref/dtbs/all_dtbs_dump.txt`, decoded UTF-16), and the vendor's own
  `arch/arm64/boot/dts/cix/sky1.dtsi:4251-4255` ships the example **commented out**. This is not us
  forgetting a property; it is a hook the vendor never wired up.
- **What it costs:** register snapshots inside cix_dst crash dumps, and nothing else — no runtime effect
  on a working system. Moot on 6.18, where cix_dst goes away (`docs/platform/kernel-upgrade.md:199-203`).

## C14. `mali 15000000.gpu: r0p0 status 8 not found in HW issues table;` ×1 / ×2 — **ACCEPT-WITH-MECHANISM** (the mechanism is in the two lines that follow it)

- **Instances:** ×1 (`dmesg-full.txt:1477`), ×2 (`variantC:1322, 1390`). It recurs: every GPU-enabled
  boot in evidence prints it, so it belongs to the baseline rather than to a watch-list.
- **Mechanism read from the capture, not from source.** The driver reads a `status` value from the GPU
  (8), finds no errata-table entry for that revision/status pair, and states its own remedy verbatim:
  `:1478 falling back to closest match: r0p0 status 0` → `:1479 Execution proceeding normally with
  fallback match` → `:1480 GPU identified as 0x0 arch 12.8.7 r0p0 status 0`. Initialisation continues
  (`:1476 Register LUT 000c0000 initialized for GPU arch 0x000c0807`; DDK `r53p0-00eac0` at `:1454`).
- **What is NOT established, and must not be overstated:** what `status 8` means, and whether the
  status-0 errata set is correct for this die. Mali kbase is **not in any source we hold** — for this
  kernel `drivers/gpu` has no `arm/` directory and `drivers/gpu/drm` contains `arm`, `cix`, `panfrost`,
  `panthor` … and no kbase — so the table's contents are unreadable here. "The driver says it is
  proceeding normally" is not the same as "the fallback is right".
- **Orthogonal to the thermal-zone defect** in [`mali-kbase.md`](mali-kbase.md): this is an `acpi=off` DT
  boot, so the thermal zone name comes from the DTB, not from AML (C0, and that file's §2.1a).

## C15. `macb 9320000.ethernet: invalid hw address, using random` ×1 — **ACCEPT-WITH-MECHANISM**, fixable only together with C9

- **Instances:** ×1 each (`dmesg-full.txt:1056`, `variantC:1072`).
- **Mechanism.** The `ethernet@9320000` node carries no `mac-address` and no `local-mac-address` in **any**
  of the four trees (measured: 0 occurrences of either property in every file), and the controller's MAC
  registers read empty, so the driver synthesises a random locally-administered address. That it is
  genuinely per-boot, not per-board: `eth0: … (c2:f3:da:45:a8:54)` at `dmesg-full.txt:1120` versus
  `(0a:13:e3:20:ea:ef)` at `variantC:1117`.
- **What it costs today: nothing**, because the interface is dead for a different reason —
  `Could not attach PHY (-22)` (`:1598` / `:1495`), which is C9. It becomes a real defect the day C9 is
  fixed: a MAC that changes every boot cannot be keyed on by anything (DHCP reservations, firewall,
  bridging, wake-on-LAN).
- **Fix, when C9 lands:** give the node a MAC. If one value is hardcoded it **must** be locally
  administered (bit 1 of the first octet set) — a universal address burned into every board is a
  LAN-wide collision — and a per-board burned-in value is better. No persistent MAC source on this board
  has been identified, so **held with C9**; do not "fix" this line in isolation.

## C16. `cfg80211: loaded regulatory.db is malformed or signature is missing/invalid` ×1 — **FIX-CONFIG** (userspace; the kernel is behaving correctly)

- **Instances:** ×1 each (`dmesg-full.txt:1529`, `variantC:1384`).
- **Mechanism.** The running build requires a regdb signed with keys compiled into the kernel:
  `CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=y`, `CONFIG_CFG80211_USE_KERNEL_REGDB_KEYS=y`
  (`ref/kernel-config-6.6.10-cix-build-generic:1640-1641`). Either the `regulatory.db`/`.p7s` pair is
  absent from `/lib/firmware` or it is signed with someone else's key (Debian's `wireless-regdb`
  signature does not satisfy an upstream-keys-only build); cfg80211 discards it and falls back to the
  kernel's built-in world regulatory domain.
- **What it costs:** conservative 2.4 GHz limits and largely `NO_IR`/DFS-bound 5 GHz — a regulatory
  ceiling, not a failure, on a stack that is certainly in use (`mt7921e`/`rtl8852be` load at
  `dmesg-full.txt:1531+` and `variantC:1468+`).
- **Fix:** install an upstream-signed `regulatory.db` + `.p7s`, or accept the world domain deliberately.
  Not a kernel change: the config is the security-correct setting, and weakening it is the wrong fix.
- **Verify:** `NEEDS-R1: ls -l /lib/firmware/regulatory.db*; iw reg get` — a `country XX`/world dump
  confirms the fallback is still in effect.

## C17. `Failed to start ifupdown-wait-online.service` ×1 — **FIX-CONFIG, already applied on the board 2026-12-22**; nothing in this repo to change

- **Instances:** ×1 in `dmesg-full.txt` — `:1369` start, `:1388-1390` `status=1/FAILURE`. **0 failures**
  in `variantC`, where the unit starts at `:1220` and finishes at `:1243`.
- **Mechanism.** The factory `/etc/network/interfaces` named `eth0`/`eth1`, which do not exist on this
  board (the front RJ45s are the PCIe RTL8127s — C9), so `/lib/ifupdown/wait-online.sh` exits 1. It costs
  ~20 ms and lands *after* `network-online.target` was already reached at 1.456 s through NetworkManager
  (`evidence/boot-20261222/diag-live-1616Z.txt:44-46`): no boot delay, just a failed unit and a red line.
- **The fix lives on the machine, not in this repo.** The file is now lo-only
  (`evidence/boot-20261222/diag-live-1616Z.txt:409-418`) and the unit exits 0 on the 16:05 boot
  (`:401-406`). Optional hygiene: `systemctl mask ifupdown-wait-online.service` — safe, because it is a
  pure synchronisation barrier, NetworkManager owns the RTL8127s, and masking cannot deconfigure anything.
- **Verify:** `NEEDS-R1: systemctl is-enabled ifupdown-wait-online.service; systemctl --failed`.

## C18. `rts5453h 1-0030 / 1-0031 … probe … failed with error -108` ×3 each — **RESOLVED in our trees** (firmware-DT ghost; do not touch)

- **Instances:** `dmesg-full.txt` only — `Failed to register port` at `:586, 589`, then
  `typec port(2|3):i2c transfer error = -6, disable irq` / `typec event handling error -108` /
  `probe of 1-0030 failed with error -108` at `:916-923`. **0** `rts5453h 1-*` lines in `variantC`.
- **Mechanism.** Nothing ACKs at 0x30/0x31 on the bus under `i2c@04020000` (`-6` = ENXIO); the driver
  converts any i2c failure to `ret = -ESHUTDOWN` at `rts5453.c:342-343` and the probe returns it through
  `:645-648`. Worth knowing for next time: the branch immediately above, `:641-643`, returns
  `-EPROBE_DEFER` instead — so **−108 specifically means "the chip never answered"**, not "not ready yet".
- **Whose device tree.** These are the `id = <0x02>`/`<0x03>` pair (`usbc_con2`/`usbc_con3`), already
  `status = "disabled"` in every tree we hold (`sky1-msr1.dts:1166,1201`; `c5:1051,1086`; `c7:1017,1052`;
  `c8:1041,1076`) — while **all 76** retimer nodes in the stock blob dump are `okay`
  (`ref/dtbs/all_dtbs_dump.txt`, UTF-16 decoded). Nothing is wired at that address on MS-R1
  (`dtb/C6-BUS-MAPPING.md:47,73`). So the message belongs to a firmware-tree boot, and its absence from
  variantC is exactly what our trees produce.
- **Do not touch.** Keep it apart from C7 (the *live* pair's `irq N already registerd` genirq refusal)
  and C11 (the front-port reset flood): one chip family, three unrelated defects.

## C19. `trilin-dptx-cix 141b4000.dp: … Wait too long for phy ready!` ×2 — **UNVERIFIED**, and it is **not** C10

- **Instances:** ×2 in `dmesg-full.txt:1267, 1670` —
  `[drm:trilin_dp_hpd_event_work_func][ERROR]Wait too long for phy ready!`, ~403 s apart, monitor
  attached. **0** in `variantC`.
- **Why it is not C10.** C10 is the **eDP** controller `dp@14140000` / `panel_edp0`, which `c8` disables.
  This is `dp@141b0000` (device `141b4000.dp`), `status = "okay"` in **both c7 and c8** (read from the
  node in each file) — a live output path that the C10 change neither touches nor can cure.
- **Established:** the hotplug-event work function timed out waiting for a PHY-ready bit, on a controller
  we ship enabled. **Not established:** which PHY, which timeout, and whether a real monitor was attached
  at both instants. Do not treat as benign, and do not count it as covered by C10.
- **Verify:** `NEEDS-R1:` on a `c8` boot, `dmesg -w` while (re)plugging a monitor into each DP/HDMI
  output. Recurrence on our trees ⇒ a real DP HPD/PHY bring-up investigation. Never recurring ⇒ artifact
  of that firmware-tree boot, and this entry gets re-labelled accordingly.

## C20. `NVRM: GPU 0000:c1:00.0: RmInitAdapter failed! (0x24:0x72:1589)` ×6 (+6 `rm_init_adapter failed`) — **ACCEPT-WITH-MECHANISM** for the log line; the defect itself is the project's objective, tracked in `FACTS.md`

- **Instances:** bursts of 6 + 6 in exactly **two** of the 107 files under `evidence/`:
  `variantC:1528-1539` (wall `2026:12:25 11:06:54`) and
  `evidence/v100/r1-up68-default.txt:1495-1506` (wall `18:44:32`). Interleaved
  `RmInitAdapter failed! (0x24:0x72:1589)` / `rm_init_adapter failed, device minor number 0`, ~170 ms
  apart, from a single userspace opener (`gsd-xsettings`), then silence. The module itself loads fine
  (`575.57.08`, `variantC:1470`); every other capture has 0 NVRM lines.
- **There is no success anywhere to soften this.** A repo-wide search for `succeeded (status 0x0)`,
  `NVRM: load success` and `RmInitAdapter succeeded` returns **no matches in any file we hold**. Any
  statement of the form "the V100 works now" is unsupported by this repository; `nvidia-smi -L`
  reporting "No devices found" is the consistent state (`FACTS.md:662`).
- **Adjacent, causally unproven.** One line earlier the same process prints
  `NVRM: Chipset not recognized (vendor ID 0x1f6c, device ID 0x0001)` (`variantC:1524`), and `1f6c:0001`
  is the **CIX PCIe root port** above the GPU (`evidence/boot-20261222/diag-full.txt:400`) — stock RM
  failing to recognise the host bridge. Log adjacency is not causation; keep it phrased that way.
- **The triple, decoded only as far as this repo can support.** Field 3 (`1589`) is a **source line
  number** in the closed RM, and moves with driver version (`FACTS.md:673-674`). Fields 1 and 2 are
  **UNRESOLVED**: no status-code header we hold reaches `0x72`, and neither the note mapping `0x24` to a
  named RM init stage nor the object file a string offset was quoted from is in this repository
  (`docs/v100/first-open-spine.md` and `fw-src/nv-kernel.o_binary` do not exist here). Uncitable decodes
  stay uncitable here rather than being promoted.
- **Scope of the verdict.** The mechanism and the decision — stock driver cannot initialise on this host,
  `nvdriver_rs` is the path — are canonical at `FACTS.md:659-686`, `docs/v100/README.md:9-14`
  ("No CUDA run has ever happened on this card") and `ops/nvdriver-msr1/README.md:7-8`. This entry adds
  per-capture counts and changes nothing. Blacklisting the stock module is cosmetic: 12 fewer log lines,
  nothing cured, nothing lost (the capability is already absent).

## DT changes for `c8` from group C

| Node | Change | Entry | Status |
|---|---|---|---|
| `i2s@07020000` | `status = "okay"` → `"disabled"` | C1 | ready — the audio fix |
| `ipb-hda@070c0000` | `+ model = "CIX SKY1 EVB HDA";` | C1 | **gated** on a confirmed codec part ID |
| `panel_edp0`, `dp@14140000` | `status` → `"disabled"` | C10 | ready |
| `ethernet@9320000` | (PHY fixup) | C9 | **held** — schematic/MDIO first |
| `ethernet@9320000` | `+ local-mac-address` (locally administered, or per-board) | C15 | **held with C9** — fixing it alone is pointless until the PHY attaches |
| `usbc_con0/1` | `usb-role-switch` | C6 | **not applicable** until a real provider exists |
| RTS5453H `interrupts` | — | C7 | **do not touch** |
| RTS5453H `usbc_con2/3` | — | C18 | **do not touch** — already `disabled` in all four trees; the ghost is the firmware's |
| `dp@141b0000` | — | C19 | **not part of the C10 change**; enabled deliberately in c7/c8, so C19 is not cured by it |
| `cix-pm-fan@6590000` | `compatible = "msr1,sky1-fan"` only, `#cooling-cells = <2>`, cooling-maps | fan | see `drivers/msr1-fan/README.md` + `drivers/msr1-pm-fan/README.md` §0 |

## NEEDS-R1 — group C (read-only)

```sh
# C1: after c8, is audio actually up?
ls /sys/class/sound/ ; cat /proc/asound/cards ; dmesg | grep -iE 'hda|azx|no codecs'
# C1/C3: what codec is on the board, and does it answer?
i2cdetect -l ; i2cdetect -y <bus-with-0x1a>
# C4: who owns the dead unit, does anything depend on it
dpkg -S /lib/systemd/system/cix-audio-switch.service
systemctl show cix-audio-switch.service -p UnitFileState,ActiveState,ExecMainStatus
# C9: is anything on GMAC0's MDIO bus?
cat /sys/bus/mdio_bus/devices/*/*/phy_id 2>/dev/null ; dmesg | grep -i mdio
# C15: does the interface even have a stable name/MAC now?
ip -br link show ; cat /sys/class/net/eth0/address 2>/dev/null
# C16: which regulatory path did cfg80211 take?
ls -l /lib/firmware/regulatory.db* ; iw reg get
# C17: did the unit stay fixed?
systemctl is-enabled ifupdown-wait-online.service ; systemctl --failed
# C12: is this boot's DT one of ours? (compare against the deployed blob, not against our .dts)
md5sum /sys/firmware/fdt ; ls -l /boot/efi/EFI/BOOT/*.DTB 2>/dev/null
# C19: reproduce on our own tree with a monitor attached
dmesg -w | grep --line-buffered -iE 'trilin|phy ready|hpd'
# C0 discipline: record which mode a capture came from
cat /proc/cmdline
```
