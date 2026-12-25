# ENABLE-OPTIONS — turning on PRC0 (x8/OCuLink slot) on MS-R1 (CIX CP8180/MGP1WSB)
Date 2026-12-19. Method: local dumps + source forensics on cloned repos (HeyMeco/edk2-cix-sky1,
cixtech/cix_opensource__release__edk2-platforms, minisforum-cix-p1-repo retail branch
`a0fb5/5cf6e/cix_p1_mg_mp_dev`), all under `_research/`. No board contact.

## 0x0D is the GPNV link-status byte, not a factory SKU byte
- `GETV(n)` reads the **System GPNV/ARV table at phys 0xFFFE0000+0x0D** — a RAM-side table
  firmware REBUILDS EVERY BOOT from `CONFIG_PARAMS_DATA_BLOCK` (AcpiSocDxe.c:824 /
  AcpiPlatformDxe.c:605 in BOTH retail and 2026Q3 sources). It is not NOR, not a varstore byte.
- Byte layout (AcpiRamVariable.h, identical retail & Q3): 0x00–0x04 = RP0–4 enable, 0x05–0x0C =
  I2C enable, **0x0D–0x11 = RP0–4 LINK STATUS**. Our DSDT gates PRC0/PCI0 on `GETV(0x0D)` =
  **x8-RC link-up** ("PCIe is only available if PCIe link is up", Dsdt-CdnsPcie.asl:109–117).
- PRC0 hidden on our unit = link never trained (normal for an empty slot), NOT a SKU lockout.
  PRC1–4 show because their links are up. MCFG lacks C0–FF because UEFI skips link-down bridges
  (PciHostBridgeLib.c:217).
- Port0 is **already enabled in config by default**: retail MGP1WSB.dsc:307/317 AND HeyMeco
  MGP1WSB.dsc:371/381 both set `PcdPcieRootPort0Enable|TRUE`, `PcdPcieRootPort0LaneNum|0x03`(x8).
- Chain: setup var `PlatformSetupVar.PcieRpEnable[0]` → ConfigData (PlatformSetupVariableInitDxe.c:110)
  → closed trainer (PcieInitDxe) → PcieLinkUpStatus → GPNV 0x0D → _STA. Width/strap = PHY strap regs
  from ConfigData (pci-sky1 driver); no runtime bifurcation (dossier §2 unchanged).

## Ranked options
### 1. Flash HeyMeco 2026Q3 image (`ms-r1_2026Q3.bin`, sha256 c91950dc…) — FIRMWARE-UPDATE PATH [RECOMMENDED FIRST]
Mechanism: Port0 enabled x8 by default + UEFI setup menu (per-port enable/width x1–x8/speed/ASPM/
link-timeout, PcieConfig.hfr) + **PcieWindowLib** "PCIe 64-bit Window" Auto/16/32/64/128G (patch
0010, from Neol00 unlocked V2.5, HW-tested) — fixes V100's 16GB BAR1 that exactly fills the stock
16G window (resize fails) — + **patch 0009** placeholder I/O window so a GPU legacy BAR can't make
the allocator drop the whole root bridge + 90s boot watchdog. Sources:
github.com/HeyMeco/edk2-cix-sky1 (README, docs/architecture.md, patches/2026Q3/edk2-platforms/0009,0010,0012),
release 2026Q3 asset. Community: EvilOlaf + HeyMeco booted MS-R1 from this tree OK (issue #5);
igorpecovnik bricked his MS-R1 and RECOVERED by reflash (same issue) — brick+recover precedent.
5 downloads; NOBODY has reported a card in the slot yet. Evidence strength: STRONG (source+reports).
Risk: MEDIUM — settings reset on flash; the 2026-12-19 card-in boot failure was our own bifurcation / lane-training misconfig, not an unexplained hang (see §4 + verdict below); flash is **1.8 V**
(docs/platform/recovery-runbook.md SPI notes — CH341A needs 1.8V adapter/level-shift; in-firmware `FlashUpdate.efi -dump/-s 7/-f`
avoids the programmer entirely; image carries retail-extracted BL1/BL2 so the boot chain matches).
Do: flash CARD-OUT first via FlashUpdate.efi, verify menu+boot, keep vendor recovery path ready.

### 2. Check retail UEFI setup menu — ZERO-RISK, OWNER 5 MIN
Retail tree HAS a PCIe setup form (MGP1WSB Drivers/SetupManagerDxe/PcieMenu/PcieConfig.hfr); our
UTF-16 scan of BOTH local retail images (20251115, 20260429) found NO menu strings (compressed or
older tree — inconclusive). Owner enters setup (HDMI+keyboard) and looks for a PCIe/Port0 form:
settles "does the shipped BIOS expose the toggle" without flashing. Risk: ~none (don't change
anything else; screenshot only).

### 3. SPI-region patch path — CLOSED (false premise)
There is no persistent "SKU sector": GPNV is RAM rebuilt per boot; enable defaults are FixedAtBuild
PCDs compiled into BL33 (blind binary patch = high risk, zero benefit over option 1); the NVRAM
setup var has no public write tool and the trainer is closed-source. No vendor config/efuse/strap
tool exists: ~~cixtech/cix_package-tool = packager only~~ **[CORRECTED 2026-12-22]** — that sentence
was wrong on the evidence now in hand. `cixtech/cix_package-tool` carries `fiptool`, `cert_create_rsa`,
`cert_uefi_create_rsa`, **`cix_regen_trusted_key_cert`**, `cix_package_tool`, `cix-build.sh` and the
flash-layout config `spi_flash_config_all.json`; `cixtech/cix_opensource__release__edk2-non-osi`
carries `Platform/CIX/Sky1/FlashTool/` (**`FlashUpdate.efi`**, the config-write path);
`cixtech/tools__cix_binary` carries `device/{fct_test,images,misc}`. So vendor signing/packaging/
flashing tooling is public; what remains a closed blob is the **DDR trainer itself** (shipped in
`cix_proprietary__cix_firmware/release/se_fw`) and any fuse-blowing procedure, which is still
`[UNVERIFIED]`. See [boot-chain.md](../platform/boot-chain.md) §3.
`PcbId` lives in the MemConfig CDCB (DDR config,
0x3F8000) — memory training, not PCIe SKU.

### 4. Abandon-what-is-known — FALLBACK
The slot's _STA is link-up-gated BY DESIGN on every CIX board. **Re-scoped 2026-12-20:** this
fallback was originally justified as "without solving the pre-OS hang", which rests on the retracted
premise (`FACTS.md` §8) — there was no pre-existing hang; the boot failures were our own 2026-12-19
bifurcation / lane-training misconfiguration, and the card now enumerates with Q3 firmware plus the
`mali_kbase` blacklist. What is still legitimately unknown about this fallback is power delivery
(V100 250 W passive through the OCuLink dock, unverified) and cix-linux-main #103 (AER/strap family)
as a **load-time** risk — not a pre-OS mystery, and no firmware lever guarantees a load-time result.

## What remains UNKNOWN
(a) ~~WHY the V100 hung pre-OS (training? power? PERST?)~~ — **withdrawn 2026-12-20:** it did not
hang pre-OS as a property of the hardware (`FACTS.md` §8). Genuinely still unknown: training vs power
vs PERST behaviour **under load**. UART remains the only evidence channel for any real pre-OS failure.
(b) whether the SHIPPED image's setup menu has the PCIe form (option 2 answers);
(c) whether the closed retail trainer honors PcieRpEnable[0] identically to Q3 source;
(d) link-training is ANSWERED by measurement (2026-12-25): the card trains and stays up at
    Gen3 **x4** — the dock's 2-port splitter presents each half as x4 (`LnkSta 8GT/s x4`,
    `FACTS.md` §8); the strap-failure family stays closed unless a new dock appears.
(e) V100 aux-power path used by the owner. Narrowed by the vendor I/O tables
    (`docs/platform/connectors.md`): the board exposes a **"U.2 power" 12 V** connector beside
    the internal x8 socket and is fed by a **19 V
5.5×2.5 mm** barrel, so the open question is specifically which plug the dock expects and how many
amps - not whether a 12 V source exists.

## Cheapest experiment (zero card, zero risk) — converts biggest unknowns
1. Owner: retail setup screenshot (option 2) → converts (b).
2. Us, read-only: SPI dump via existing capability → run repo `reference/q3-research/edk2-cix-sky1/scripts/extract/ifr.py` on the dump
   to enumerate shipped-image setup questions/defaults (is Port0 default TRUE in retail?) → (b)+(c).
3. Only after 1–2: HeyMeco flash card-out, then card-in behind non-default GRUB entry per
   boot-survival-kit.md → converts (a)/(d) if and only if the card-in test runs.

## Verdict
**GO (plausible, not guaranteed) without vendor help** — the gate is link-up, not a SKU lock; Port0
is already config-enabled; HeyMeco 2026Q3 removes both provable firmware blockers (16G BAR window,
I/O-window bridge drop) and has community-verified MS-R1 boots. ~~The unexplained pre-OS hang with
the card present is the residual risk~~ — **corrected 2026-12-20:** that hang was our own
bifurcation / lane-training misconfiguration on 2026-12-19, never a pre-existing risk
(`FACTS.md` §8). The card-in test on the Q3 image that this verdict called decisive has since been
done and the card enumerates (`c1:00.0`); the live residual risk is **load-time** — dock power
delivery (250 W passive) and the AER/strap family.
## WORKING BANDWIDTH ACCEPTANCE BAR (2026-12-19; origin via lead-relay only — unresolved or replace)
Working figure used here: sustained >= Gen3-x4 (~3.5 GB/s). The V100 is PCIe3-only.
Projected one-time 20.5 GB weight-load times (Gen3 arithmetic, not measured on this card): x1 ~20 s / x4 ~5.5 s / x8 ~2.6 s; expert-offload configs pay per token.
Projected (Gen3 arithmetic, not measured on this card): PRC0 through the 2-port splitter realizes Gen3 x4 ~= 3.94 GB/s raw per half (a direct unsplitted x8 would be ~= 7.88 GB/s raw); PRC1 M.2 riser x4 ~= 3.94 GB/s raw (weights-resident only); TB-host-chip chains ~= 2.2-2.8 GB/s (community figure, source not archived) — below the ~3.5 GB/s working figure. See `usb4-egpu.md`.
