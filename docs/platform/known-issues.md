# 06 — Known issues (MS-R1 platform + adjacent)

Curated from probes/incidents/upstream trackers. Static board facts: `C:\Projects\docs\hardware\R1.md`.

## RAM corruption (the byte-18 saga) — platform, mitigated HERE
- 64 GB units carry an open upstream corruption report (silent wrong stores; Inline ECC escalates to `synchronous external abort`). Upstream fix progress: 2026-12-19 Armbian merged the ipbloq **RSVL-DMA-pool patch** (root cause: driver DMA pool allocated on unreserved "usable" RAM); watch cixtech/bios#5 and #81.
- **This unit: screened CLEAN** — pre-OC memtester + stress gate, post-OC pass, 12-min sustained soak 0 errors at 6400 MT/s (`firmware/MEM-6400.md`). Re-screen (memtester ≥4 GB, 2 passes) after any mem-profile or firmware change before trusting long inference/build results.
- Related classes (different causes, keep distinct): cixtech/bios#2 MTE-tag corruption on Orion (fix direction = LOWER DDR); cixtech/bios#7 A720 voltage-margin crashes at 2.5–2.6 GHz (never at 2.2 — this unit ran 26-min sustained at 2.6 clean, but keep in mind); cix-linux#70 panthor runtime-PM → stray DMA corruption (GPU/HDA lack IOMMU groups; `power/control=on` workaround).

## Display stack
- `rmmod linlon_dp` = guaranteed oops → DST forced reboot (pstore-captured 2026-12-18; trace in `evidence/pstore/pstore-oops-dec18.txt`). Mechanism is a **double release, not a watchdog**: the `linlon_dp` remove path (`component_master_del` → devres) `clk_put`s an already-released clock a second time — WARN at `drivers/clk/clk.c:4594` (`__clk_put+0x12c`), then a write through list-poison (`dead000000000122`, `STR X0,[X1]`, `WnR=1`), i.e. a use-after-free on the connector/clock teardown; the double-teardown source (fbdev release and `drm_dev_put` each running `drm_atomic_helper_shutdown`) is `[INFERRED]`, the fault signature `[MEASURED]`. Load-time config only (TEST slot; boot-chain.md).
- `enable_fb=N` is the vendor default (no fbdev by design). The two display claims that used to sit here — warm-plug Type-C link-EQ failure (`chanel_eq_ok[0]`) and "BIOS has regressed to HDMI-only painting" — were **falsified 2026-12-22**: both Type-C sockets train and scan out at boot (`Alt Mode:DP` → `mux_set mode: 6` → `main link training done`), and the HDMI socket is driven by Linux (`dp3`/card3), not by firmware. See [video-stack.md](video-stack.md) §1-§2.
- **Type-C role/lane switching is not wired** (boot log, 2026-12-20): `genirq: Flags mismatch irq 152 … (i2c-CIXH200D:01) vs … (i2c-CIXH200D:00)` — the two RT5453H PD controllers contend for one IRQ and the second request fails — and on **both** ports `rts5453h i2c-CIXH200D:0n: USB role switch handle is error.` + `No switch control for port`. So the PD chips have no role-switch consumer to drive, which is a live suspect for the warm-plug EQ failure above. Probe: `dmesg -l err | grep -E "genirq|rts5453h"`.
- Black console while Linux runs normally = expected (dummy fbcon/EFI fb), not a fault.

## GPU / Mali iGPU
- `mali_kbase` **loads and runs on the DT boot** (measured 2026-12-26, Q3 firmware: `bios-version` `1.0`, `bios-release-date` `11/17/2026`): `mali_kbase` in `lsmod`, `/dev/mali0` present, `gpu0-thermal`/`gpu1-thermal` zones live, box stable — and nothing blacklists it, because `/etc/modprobe.d/blacklist.conf` blacklists `mali-dp` only and `module_blacklist=` is absent from `/proc/cmdline`. The unfixed defect is the **ACPI** boot: there are no DT thermal zones on that path, so kbase's `tzgt` by-name lookup gets `-ENODEV` and the vendor power model NULL-derefs within ~4 s (the vendor defect in [`mali-kbase.md`](mali-kbase.md)). **Acceptance line (2026-12-20):** the `bench/mali-tzgt-shim` zone — a stand-in for the vendor driver's broken thermal-zone lookup, **not intended behaviour** — was verified on-board with **default parameters** (`enable_sky1_power_model=Y` captured while loaded): `Probed as mali0`, `/dev/mali0`, OpenCL enumerates 1 platform; two load/unload cycles clean; **unload order matters** (`rmmod mali_kbase` before `rmmod tzgt_shim` — mali pins the zone). Measured scope = probe + device node + enumeration only; sustained load uncharacterised; shim not installed by default. Do not read this as "the iGPU works". Evidence: `evidence/mali/task4-run-record-20261220.txt`; vendor defects: `docs/platform/upstream-cix-mali.md` (1, 2, 4).

## Boot / firmware
- EC will not restore power after AC loss without power-key press or internal auto-power-on switch.
- "Hard watchdog permanently disabled" on this kernel: lockup detector failed (-19) → **lockups** are silent; serial console is the witness. Precision (2026-12-21): an **Oops/panic is journalled** — journald persists on the rootfs, so read the dead boot with `journalctl -b -1 --no-pager`. Recorded after I mis-classified one of my own board deaths as having left no evidence; only pstore is empty (`ACPI GTDT: found 1 SBSA generic Watchdog(s)` + `watchdog: Hard watchdog permanently disabled` are what the boot says about it).
- 7.3.9 mainline attempt (Dec 17) purged its own package on a 0-byte initrd and left orphaned dpkg entries; vendor 6.6.10 is the kernel of record (`README.md` row).

## Boot-log err baseline (`dmesg -l err`, 2026-12-20 boot)

**[dmesg-triage.md](dmesg-triage.md) is canonical for any class listed there** — it carries the
mechanism, verdict, fix and verification command per class, which is why this section no longer
adjudicates them. What follows is only what that file has not yet absorbed; "we have seen this
before" is not a verdict, so nothing here should be read as exonerated.

Triaged since (do not re-derive here; the sentences that used to be in this file were wrong in
mechanism, so they were deleted rather than caveated):

* **The largest err class — `sky1-pinctrl CIXHA017:00: does not have pin group pinctrl_usbN` ×22 — is
  not part of our boot path at all.** It was described here as an "AML↔driver SKU mismatch". Wrong: on
  an ACPI boot the driver's group table *is* the AML producers, and it is the firmware's own DSDT
  **consumers** that name groups the same firmware never declares. It occurs only in `acpi=force`
  captures, and cannot occur on the DT boot we ship, where pinctrl builds its groups from DT children.
  See [dmesg-triage.md](dmesg-triage.md) C5 (and C0 for the per-capture boot modes — reading a
  `journalctl -p err` count across boot modes is what made this class look like a 22-line constant).
* **The recurring `sky1-pcie … PCI_ERR_COR_STATUS: 0x1` lines are correctable Receiver Errors, not
  data loss** — the boot NVMe (`2646:502d` on PRC1) and the empty x8 socket's own root port, twice in
  85 min. Worth knowing separately: because `sky1-pcie`'s own handler consumes the AER interrupt,
  Linux's `aer_dev_correctable` sysfs counters stay at `RxErr 0`, so a sysfs error rate on this board
  is blind. Mechanism, decode, and the counter that does work:
  [dmesg-triage.md](dmesg-triage.md) B8.
* `rt5682s … Device with ID register 0 is not rt5682s` — ACPI-boot-only; the codec is declared in AML
  while our DT node is `status = "disabled"` (C3).
* `cix-audio-switch.service: Service has no ExecStart=` — dead vendor unit, owner unknown (C4).
* `of_reserved_mem_lookup() returned NULL` — **solved** (A1): `drivers/dma-buf/heaps/vpu_heap.c:389`
  asks for the `vpu_private` reserved region, which our tree declares with `status = "disabled"`, so the
  FDT scan never registers the name. The "OF-only helper on an ACPI boot" explanation that used to sit
  here was wrong twice over, and the line prints on **both** boot modes for **two different reasons**.

Still not triaged, recorded without a mechanism: `armchina CIXH4000:00: sky1_npu_probe: … done` logged at
err level though it is an info line; `Error: Driver 'sdei' is already registered, aborting...` (vendor
double-registration); `module ice: .gnu.linkonce.this_module section size must match` — out-of-tree
`extra/ice.ko` 2.3.10 built against a different ABI, attempted every boot, irrelevant to this hardware.
The GPIO static-base deprecation ×4 is [dmesg-triage.md](dmesg-triage.md) A7.
**Not noise, still open:**

* **The V100's IOMMU position is unresolved, and the old sentence about it is withdrawn.** This file
  used to say the `FW requested direct mapping` line meant "the identity map was not honored" and
  that "the V100 sits in iommu group 1, so its DMA is translated". Both halves failed
  ([dmesg-triage.md](dmesg-triage.md) B3): the identity map **is** established — the warning is a
  first attempt that returns `-ENODEV` before `pgtbl_ops` exists and upstream retries it after
  attach, silently succeeding — and on the current DTB a *group* is unlikely at all, because all
  five PCIe hosts' `iommu-map` point at `iommu@0b010000`, which is `status="disabled"`
  (`dtb/msr1-c7.dts:703-711`), and a device behind a disabled SMMU gets no `iommu_group`. That
  would make V100/NVMe/NIC/Wi-Fi DMA **untranslated physical** — the reverse of the assumption the
  falcon/ACR address reasoning here rested on. `NEEDS-R1: readlink
  /sys/bus/pci/devices/0000:c1:00.0/iommu_group; ls /sys/kernel/iommu_groups/` before using either
  version of the claim; it decides whether falcon-programmed addresses are IOVA or physical.
* **GPT: backup table on the root NVMe is stale** (`partition_entry_array_crc32 0x6155aaa7 !=
  0xab54d286`, every boot since the 2026-12-22 re-flash; the Dec-18 evidence in
  `evidence/usbdp/gpt_ss.txt` already showed `Backup partition table: ERROR` with a *different*
  primary CRC). Boot is unaffected — the kernel uses the primary — but the **recovery copy describes
  an older layout**, so a fallback after primary damage reconstructs the wrong partitions. Repair is
  **offline-only** (rescue USB, dump both GPT regions first, `gdisk` `w`; **not** `sgdisk -e`), full
  procedure and abort rule in [dmesg-triage.md](dmesg-triage.md) B5. Do it before anything that
  could endanger the primary table; never as a live write on the root disk.
* **`pci 0000:c1:00.0: BAR 1: assigned to efifb but device is disabled!` — mechanism now named,
  still load-bearing as evidence provenance.** UEFI's GOP framebuffer pointer falls inside the
  V100's BAR 1 (`0x18_0000_0000`, the 32 GiB ACR window) and the card's `PCI_COMMAND.MEM` was clear
  at fixup time, so efifb claims the range and refuses to bind
  ([dmesg-triage.md](dmesg-triage.md) B4). What that means for us is unchanged and important: the
  host resource tree records BAR1 as `efifb`-owned, so the kernel never assigned or validated it —
  our placement evidence is the firmware-set BAR read via `lspci`, not a kernel-validated
  allocation. BAR1 access demonstrably works. `video=efifb:off` does **not** silence it (no cmdline
  gate). One consequence to check: if efifb never binds, the `/dev/fb0` = "EFI VGA" line in
  `README.md` / `FACTS.md` is stale — `NEEDS-R1: ls /sys/class/graphics/`.

## USB — recurring `usb14-port1` enable failure (hardware, undiagnosed)
- **Dated observation, 2026-12-20:** `usb usb14-port1: Cannot enable. Maybe the USB cable is bad?` recurs at err level on this unit. Present in three consecutive boots that day — `-3` (16:55–18:22 UTC): 1100 lines; `-2` (18:23–18:24): 26; `-1` (18:28–19:00): 286 — and none in boot `0` (from 19:00:57) as of ~19:06, i.e. intermittent or not yet triggered. **Confined to `usb14-port1` exclusively**; no other port or controller in any boot (per-boot `journalctl` grep).
- **Not diagnosed.** Whether it is the cable, the port, or the attached device is unknown — the kernel's `Maybe the USB cable is bad?` is a guess, not a finding. One-of-one machine. Recorded so a future lane does not mistake it for GPU/ACR fallout or re-chase it; it is not evidence about the V100 or the OCuLink dock, and it is not ours to fix.
- **Update 2026-12-22b — supersedes the root-cause note below/above.** The `Cannot enable` retries do correlate 1:1 with `trilin-dptx-cix …: mode is not PHY_MODE_DP` on the port whose combo PHY has no typec consumer, but the conclusions drawn then were wrong. Alt-mode entry **does complete** wherever a RT5453 typec port is bound (`Alt Mode:DP`, `register partner`, `mux_set mode: 6`, `main link training done`) and those sockets carry a desktop; the gate is not fatal even where it bites (HDMI scans out through 101 log lines). So this is **software-visible and already characterised**: a device-tree property (`mode-switch`) inherited from `sky1-evb.dts` on the two PHYs that have no typec port on this board — not a hardware/PD wall. This boot: bad-cable storm **0** lines, `No switch control for port` **0**, genirq mismatch **1**. Details [video-stack.md](video-stack.md) §2-§3, [display-bringup.md](display-bringup.md).

## Model-adjacent (llama.cpp, affects serving choices)
- qwen4exp UD-IQ4_XS >40 K ctx stutter on prefix-resume (#34331) → `cache_prompt:false` in soak/serving until resolved.
- Spec-decode breaks temp-0 output identity on qwen35moe targets (#31472, open; backend-independent, GDN recurrent-state suspect; divergence persists at 100% acceptance) → needle gates, not byte-diffs, are the acceptance bar for MTP/DFlash serving configs.
- `LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output with both drafters (#34508) → never set.
