# Community intel — URL-backed watch-register

Every claim carries its source URL; re-verify before acting on it. Consolidated register, not a
running log.

## 🔴 HEADLINE: the bandwidth wall is the FABRIC, not DRAM
[cixtech/bios#3](https://github.com/cixtech/bios/issues/3) — OPi6 (same Sky1/CI700 fabric): DRAM at
full 6400 (dficlk 800 MHz ✓ — same as our board) yet STREAM **measured ~44 GB/s with `ci700_gclk0`
is fixed at 1.5 GHz** (the fabric clock, not the DRAM rate, was the limiter in that configuration — not a universal ceiling; controller achievable bandwidth unmeasured). Raising it to 1.7 GHz → **48 GB/s**; ≥1.8 GHz → watchdog resets **under GPU
load** (CPU-only survived 1.8 GHz — voltage doesn't follow; our llama.cpp use is CPU-only: extra
  headroom). Our board verified (`grep ci700 /sys/kernel/debug/clk/clk_summary`): `ci700_pll=1.5 GHz, ci700_gclk0=1.5 GHz` — and our
measured figure is 44.22 GB/s in that configuration. **The next bandwidth lever appears to be the fabric clock, not DDR rate** (controller achievable bandwidth still unmeasured).

## Corruption class: first real FIX exists (not just workarounds)
- [armbian/build cix-7.3/4031](https://github.com/armbian/build/blob/main/patch/kernel/archive/cix-7.3/4031-ALSA-hda-cix-ipbloq-take-the-ACPI-DMA-pool-from-memory-the-driver-owns.patch) (+ cix-6.18/2014 twin): the `cix-ipbloq` HDA **RSVL DMA pool sat on RAM the firmware reports usable but nothing reserved** → page allocator shares pages with driver DMA. Diagnosed by jbuck2005 2026-12-08 ([cix-linux#81 comment](https://github.com/cixtech/cix-linux-main/issues/81#issuecomment-7520358979)); merged into Armbian. Our unit screens clean — patch is preventive if we ever move kernels; note vendor 6.6.10 ships the ipbloq driver active.
- Watch: [cixtech/bios#5](https://github.com/cixtech/bios/issues/5) (byte-18 fault matrix — 86 addrs/3195 flips on the affected unit; deterministic address decode 9 bits), [MS-R1-Docs#31](https://github.com/minisforum-docs/MS-R1-Docs/issues/31) (that unit corrupts on EVERY kernel incl. zero-CIX-generic → hardware fault; vendor silent).
- Different classes, know-them: [bios#2](https://github.com/cixtech/bios/issues/2) MTE-tag corruption on Orion (fix suggestion: LOWER DDR speed — inverse of our story, different cause), [bios#7](https://github.com/cixtech/bios/issues/7) OPi6 A720 voltage-margin crashes at 2.5–2.6 GHz (never at 2.2 — cap big pair 2.4; our board: 26-min sustained load at 2.6 clean, but keep in mind), [cix-linux#70](https://github.com/cixtech/cix-linux-main/issues/70) panthor runtime-PM resume → stray DMA corruption (GPU/HDA have no IOMMU group; workaround `power/control=on`; firmware answer = edk2 PR#2 SMMU-in-IORT).

## PCIe / V100 kernel material (exacted)
- **[PR #103](https://github.com/cixtech/cix-linux-main/pull/103) AER storm fix** — verbatim: https://patch-diff.githubusercontent.com/raw/cixtech/cix-linux-main/pull/103.diff. One new file patches-7.3/4016; touches `drivers/pci/controller/cadence/pci-sky1-cix.c/.h` (exists in our vendor 6.6.10 lineage — same driver file, "apart from register-base and helper names" per author). Mechanism: `I_LOCAL_ERR_STS_REG0` bit31 = LTSSM-transition latch arrives UNMASKED on `aer_nf` and nobody acks → level IRQ storm (~62k log lines/13 min; 1730 IRQs/19 s → hard lockup; **silent resets on 6.18**). Fix: ack LTSSM properly, spurious-guard (64 strikes → disable_irq + rearm ≤5×/2s), + real bug: Root Error Command restore wrote to wrong reg (offset vs aer_offset) leaving Root Error Cmd dead. jbuck's testing: storm handled cleanly; "RAM speed was not the cause" of his resets.
- [PR #112](https://github.com/cixtech/cix-linux-main/pull/112) PHY lane-split strap guard (`phy-cix-pcie.c`, 10 lines): firmware NUML=1+1+1 has no sequence → "Invalid Phy Config" + uninitialized ret. Not the x16 slot — the x2 port. No MS-R1-specific x16/OCuLink strap patch exists anywhere (dossier contradiction remains open → nvprobe forensics).
- [PR #106](https://github.com/cixtech/cix-linux-main/pull/106) NVMe handoff: shut firmware's NVMe down before host driver resets it — fixes ~2% boots with no root disk + 1-in-40 warm-reboot probe fails (kill switch `sky1_pcie_nvme_handoff=0`). Headless survival material. edk2 twin: [edk2#18](https://github.com/HeyMeco/edk2-cix-sky1/pull/18).
- [Issue #110](https://github.com/cixtech/cix-linux-main/issues/110): ~40 reviewed error-path bugs in patches-6.18 (Armbian carries them unchanged).

## Firmware watch
- HeyMeco/edk2-cix-sky1: only release = **2026Q3** (nothing newer; `ms-r1_2026Q3.bin` sha c91950dc…). Brick scare [#5 resolved] — works on MS-R1 (3+ users). Reflash = full SPI overwrite incl. our memconfig → **re-apply `mem6400.bin` after any image flash** (proven 2-boot procedure). It brings: PCIe SMMU in IORT (PR#2), VDD_*/PmConfigVar, FAN/HWMN thermal ACPI, NvmExpress shutdown-at-EBS (#18), GPU `_CCA=0` (#17).
- [cixtech/bios#1](https://github.com/cixtech/bios/issues/1): CIX explicitly won't support MGP1WSB — **no vendor BIOS updates are coming**; Minisforum's open source tree is stale beta. Minisforum possibly ceased MS-R1 production ([MS-R1-Docs#23](https://github.com/minisforum-docs/MS-R1-Docs/issues/23)).
- [edk2#16](https://github.com/HeyMeco/edk2-cix-sky1/issues/16) (ArisZou diff, masterclass): 6400-class instability on OPi6Plus was a deterministic Armbian clobber, not DRAM regression; IFR memory options identical 1.4/1.5/2026Q3.

## OC precedents
- **MS-R1 above 5500: still nobody reported — unsourced priority claim.** "Our board is the only known 6400" is our reading of the public record as of 2026-12-19, **not** a survey: no link or dated comparison backs it anywhere in this repo (`FACTS.md` §4 — it needs a dated survey with sources before publication). What the artifacts do support: this board trained and ran 6400 MT/s on stock cooling, 49 °C sustained peak, STREAM 42.68 → 44.22 GB/s.
- OPi6 (same family) ran **6400 stable with 0 ECC errors** (2026-10-19 fw, 4 h soak; llama.cpp numbers identical at 5500/6000/6400 — matching our 1B-canary-flat finding; their early fw at 6400 was sick, later fw clean) → CP8180 silicon tolerates 6400 when fabric/PLL/errata are right ([jbuck2005/orangepi6 HISTORY](https://github.com/jbuck2005/orangepi6/blob/main/HISTORY.md)).

## Headless-owner misc (ranked usefulness)
1. **Family NIC bug**: loses link training after warm reboot (~30 s full power cut recovers); vendor driver can't read MACs under sky1 ACPI → random MACs; pin via systemd .link `Path=*pci-<addr>`. jbuck has smart-plug auto-recovery.
2. **"Restore AC Power Loss = Power On" doesn't actually work** (family; EC hook commented out) + SBSA watchdog needs explicit refresh writes for self-recovery — unattended-recovery story is DIY ([bios#9](https://github.com/cixtech/bios/issues/9)).
3. Ready-made newer kernels for MS-R1: [EntropyGenerator/linux-sky1](https://github.com/EntropyGenerator/linux-sky1) (.deb builds; 6.18 LTS preferred over 7.0); Armbian `current-cix` line.
4. jbuck2005/orangepi6 repo = headless-ops goldmine: initramfs netconsole boot logging, GRUB auto-fallback w/ confirmed grubenv, SCMI timeout 30→300 ms, watchdog refresh.
5. Thermal traps: some family firmware has `_PSV` w/o `_PSL` (85° passive unusable) + six PCB_* SCMI sensors stuck at 0°C — verify sensor sanity before trusting fan curves ([bios#10](https://github.com/cixtech/bios/issues/10)). OPi6 SSD fan at 5V → 80-84°C; 7.5V → ~61°C.
6. BIOS 1.0 (ours) known: CIXH2020 i2c resource-claim conflicts (`pci=realloc` suggested), CPPC `AE_NOT_FOUND` (no OS perf hints — explains why governor tweaks are decorative), KASLR "lack of seed" (no randomization), NPU works on open stack but no LLM path ([#23](https://github.com/minisforum-docs/MS-R1-Docs/issues/23), #20, #27).
7. FlashUpdate.efi quirk: USB stick beats ESP copy (our ESP+FU.efi works fine — noted).
