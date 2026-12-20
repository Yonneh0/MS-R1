# 06 — Known issues (MS-R1 platform + adjacent)

Curated from probes/incidents/upstream trackers. Static board facts: `C:\Projects\docs\hardware\R1.md`.

## RAM corruption (the byte-18 saga) — platform, mitigated HERE
- 64 GB units carry an open upstream corruption report (silent wrong stores; Inline ECC escalates to `synchronous external abort`). Upstream fix progress: 2026-12-19 Armbian merged the ipbloq **RSVL-DMA-pool patch** (root cause: driver DMA pool allocated on unreserved "usable" RAM); watch cixtech/bios#5 and #81.
- **This unit: screened CLEAN** — pre-OC memtester + stress gate, post-OC pass, 12-min sustained soak 0 errors at 6400 MT/s (`firmware/MEM-6400.md`). Re-screen (memtester ≥4 GB, 2 passes) after any mem-profile or firmware change before trusting long inference/build results.
- Related classes (different causes, keep distinct): cixtech/bios#2 MTE-tag corruption on Orion (fix direction = LOWER DDR); cixtech/bios#7 A720 voltage-margin crashes at 2.5–2.6 GHz (never at 2.2 — this unit ran 26-min sustained at 2.6 clean, but keep in mind); cix-linux#70 panthor runtime-PM → stray DMA corruption (GPU/HDA lack IOMMU groups; `power/control=on` workaround).

## Display stack
- `rmmod linlon_dp` = guaranteed oops → DST forced reboot (pstore-captured 2026-12-18; trace in `evidence/pstore/pstore-oops-dec18.txt`). Load-time config only (`grub-reboot 2`).
- `enable_fb=N` is the vendor default (no fbdev by design); warm-plug Type-C DP link-EQ fails (`chanel_eq_ok[0]`) — cold-attach policy candidate; BIOS has regressed to HDMI-only painting (timeline open).
- **Type-C role/lane switching is not wired** (boot log, 2026-12-20): `genirq: Flags mismatch irq 152 … (i2c-CIXH200D:01) vs … (i2c-CIXH200D:00)` — the two RT5453H PD controllers contend for one IRQ and the second request fails — and on **both** ports `rts5453h i2c-CIXH200D:0n: USB role switch handle is error.` + `No switch control for port`. So the PD chips have no role-switch consumer to drive, which is a live suspect for the warm-plug EQ failure above. Probe: `dmesg -l err | grep -E "genirq|rts5453h"`.
- Black console while Linux runs normally = expected (dummy fbcon/EFI fb), not a fault.

## Boot / firmware
- EC will not restore power after AC loss without power-key press or internal auto-power-on switch.
- "Hard watchdog permanently disabled" on this kernel: lockup detector failed (-19) → hangs are silent; serial console is the witness.
- 7.3.9 mainline attempt (Dec 17) purged its own package on a 0-byte initrd and left orphaned dpkg entries; vendor 6.6.10 is the kernel of record (`README.md` row).

## Boot-log noise baseline (`dmesg -l err`, 2026-12-20 boot) — do not re-investigate
22 of the err-level lines every boot are one benign class: `sky1-pinctrl CIXHA017:00: does not have pin group pinctrl_usbN` / `Pin group cannot be found` (usb0–5,7,8 + `pinctrl_substrate_i2s5/6/8_dbg`). The names come from AML (`ref/acpi/dsdt.dsl:14191`…`:17526`, one `ResourceConsumer` per xHCI controller); the vendor pinctrl driver bound to `CIXHA016:00`/`CIXHA017:00` (`ssdt1.dsl:737`,`:1166`) has no such groups in its table — an AML↔driver SKU mismatch logged at KERN_ERR. **No functional loss**: all ten `CIXH2030:0n` xHCIs enumerate, USB devices attach, and PHY/muxing is handled by `cix,sky1-usb2-phy` / `cix-usb3-phy` / `cix-usbdp-phy` + RT5453H, not by pinctrl defaults. What the groups *would* have configured is unverified (driver source not in our tree). Real cost is log hygiene — this is what drowns `journalctl -p err` monitoring.
Also benign: `gpio gpiochipN: Static allocation of GPIO base is deprecated` (per-chip deprecation); `rt5682s i2c-RTL5682:00: Device with ID register 0 is not rt5682s` + `cix-audio-switch.service: Service has no ExecStart=` (codec declared in AML, absent on this SKU; empty vendor unit); `of_reserved_mem_lookup() returned NULL` (OF-only helper on an ACPI boot); `armchina CIXH4000:00: sky1_npu_probe: … done` logged at err level though it is an info line; `Error: Driver 'sdei' is already registered, aborting...` (vendor double-registration); `module ice: .gnu.linkonce.this_module section size must match` — out-of-tree `extra/ice.ko` 2.3.10 built against a different ABI, attempted every boot, irrelevant to this hardware.
**Not noise, still open:** `iommu smmu3.0x000000000b1b0000: IOMMU driver was not able to establish FW requested direct mapping` — the firmware-requested identity map was not honored; the V100 sits in iommu group 1, so its DMA is translated, and any reasoning about whether falcon-programmed addresses are IOVA or physical must account for that. And `pci 0000:c1:00.0: BAR 1: assigned to efifb but device is disabled!` — the host resource tree records BAR1's range (`0x18_0000_0000`, the 32 GiB window the ACR image is loaded through) as owned by `efifb`, so the kernel never assigned or validated it; our placement evidence is the firmware-set BAR read via `lspci`, not a kernel-validated allocation. BAR1 access demonstrably works, but the discrepancy is unexplained and load-bearing.

## Model-adjacent (llama.cpp, affects serving choices)
- qwen4exp UD-IQ4_XS >40 K ctx stutter on prefix-resume (#34331) → `cache_prompt:false` in soak/serving until resolved.
- Spec-decode breaks temp-0 output identity on qwen35moe targets (#31472, open; backend-independent, GDN recurrent-state suspect; divergence persists at 100% acceptance) → needle gates, not byte-diffs, are the acceptance bar for MTP/DFlash serving configs.
- `LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output with both drafters (#34508) → never set.
