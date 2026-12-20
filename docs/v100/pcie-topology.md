# PCIe TOPOLOGY CONCLUSION — which RC backs the x8/OCuLink slot on MS-R1

Date: 2026-12-19. Method: local dumps only (`ref/acpi/*.dsl` live-decompiled 2026-12-18,
`ref/dtbs/pcie_summary_all.txt` + `pcie_variants.txt` from 27 CIX EVB DTBs, plus the existing
pcie-bifurcation.md dossier). No board access.

## Answer

**The physical x16-length / OCuLink "x8" connector is wired to PRC0 — the x8 root complex
(ctrl-id 0, `pcie@0a010000`, HID `CIXH2020`, _BBN 0xC0, buses C0–FF, ECAM 0x2C000000/64 MiB per
_DSDT `_CRS`).** M.2 NVMe = PRC1 (x4, buses 90–BF, ECAM 0x29000000 live). Wi-Fi = PRC2 (x2,
60–8F, 0x26000000 live). The two RTL8127 NICs = PRC3/PRC4 (x1 each, 30–5F / 00–2F, 0x23000000 /
0x20000000 live).

### Evidence that PRC0 is the slot's RC (not just "the only x8")

1. **Slot-class resources exist only for PRC0.** Its `_CRS` carries: ECAM 0x2C000000 (64 MiB),
   bus range C0–FF, IO window 0x60100000–0x601FFFFF, 32-bit MEM window 0x60200000–0x6FFFFFFF,
   and a **16 GiB 64-bit MEM window 0x18_0000_0000–0x1B_FFFF_FFFF** (above-4G decoding for a
   big-BAR device — a GPU). No other RC has a comparable large-BAR window.
2. **A dedicated ACPI host-bridge object mirrors it**: `Device(PCI0)` (PNP0A08, _BBN 0xC0,
   "PCIe 0 Device") with the same C0–FF + 16 GiB windows — the namespace's "slot host bridge".
3. **Slot control plumbing**: PRC0 `_CRS` references PinGroup `pinctrl_pcie_x8_rc` (defined in
   ssdt1.dsl line 1238) + `GpioIo` GPI4 pin 1 (PERST#/enable-class) + `reset-gpios` in _DSD;
   RSTL `pcie_reset` (RST0.0x2E); CLKT axi/apb/refclk_b; PWON power-on method via MSK0@0x0A00020.
4. **_DSD properties**: vendor 0x1F6C dev 1, `max-link-speed=4` (Gen4), `num-lanes=8`,
   `sky1,pcie-ctrl-id=0`, `sky1,aer-uncor-panic=0`, phy `^PCP0.PX8P` (8-lane PHY subnode),
   max-payload 512.
5. **Corroboration**: README.md lists "PCIe x16 slot (x8 elect.)" as a board feature; the owner
   physically attached the V100 there; EVB DT `SKY1-EVB-PCIEX8` enables exactly RC0(x8)+RC1(x4)
   — CIX's own reference config for "x8 slot + NVMe" matches this product shape.

### Resolution of the dossier contradiction

The dossier (pcie-bifurcation.md) said: PRC0 **absent**, "no x8 connector", lanes "not brought
out to any connector". Correct half: **PRC0 is logically absent on THIS unit** —
- DSDT: PRC0/PCP0/PCI0 `_STA` all gated by `GETV(0x0D)` (byte at phys 0xFFFE0000+0x0D; GETV
  reads `GNVA=0xFFFE0000` + n; returns 0 for n≥0x2C).
- Live probe (2026-12-18): no `CIXH2020:00` platform device, no 0x2C000000 in /proc/iomem.
- MCFG (dumped live): exactly 4 ECAM entries, bus ranges 00–1F / 30–4F / 60–7F / 90–AF = the
  four enabled RCs; **no C0–FF entry** → firmware itself did not provision the x8 RC.
  (Side anomaly: all four MCFG entries list base 0x20000000 — aliased/buggy table; the live
  kernel evidently took real ECAM bases 0x20000000/23/26/29 from the DSDT _CRS windows instead.)

Wrong half: "no connector / nothing to plug into". The connector **exists** (README, owner
action) and is wired to PRC0's 8 lanes (evidence 1–4 above). So the V100 was **electrically
connected but logically orphaned**: the OS could never see it. The theory attached to that
observation — that a pre-existing "pre-OS hang with card present" was EDK2's PCIe init
(PcieInitDxe / `drv_soc_pcie_init` / per-controller clocks+refclk) failing to train the x8
controller, the cix#103 AER-storm / strap-failure family — is superseded twice over: the SKU-gate
premise is wrong (correction at the end of this file), and the "hang with card present" was never a
pre-existing condition at all (`FACTS.md` §8 retraction, 2026-12-20). What was actually observed was
boot failure during **our own** 2026-12-19 bifurcation / lane-training experiments.

**To actually use the slot** the factory SKU byte GETV(0x0D) must be set (firmware-config change —
risky, vendor tooling), or a firmware update must change SKU handling, or (OS-only mitigation) an
SSDT `_STA` override — but an SSDT cannot fix a pre-OS hang and cannot make firmware enumerate
what it skipped. Order of operations lives in boot-survival-kit.md.

### Per-link Gen capability & LTSSM

- All five RCs are **Gen4-capable** (`max-link-speed=4` in DSDT _DSD and in every EVB DTB; CIX
  driver table `link_speed=4`). V100 is Gen3 → link will train **Gen3 x8 ≈ 7.9 GB/s raw**
  (~7.0–7.4 effective). NVMe slot currently trains Gen4 x4 (16 GT/s) per live probe.
- No LTSSM registers/properties exist in the ACPI/DT dumps. Nearest equivalents (from the dossier
  driver analysis): sky1 PHY straps program width/rate at probe (`strap_lane_count_in`,
  `strap_pcie_rate_max`, EQ-iteration timeout 2); **DLUC disabled** (`I_CFG_5=0x1F000000`) so
  links train at the strapped width and never renegotiate; width is strap/firmware-only, there is
  no runtime bifurcation anywhere on Sky1.

## Confidence

| Claim | Confidence | Basis |
|---|---|---|
| x8/OCuLink path = PRC0 (ctrl-id 0, C0–FF, ECAM 0x2C000000) | **High** | DSDT structure unambiguous (only x8-capable RC, slot-class resources, host-bridge mirror, EVB corroboration) |
| PRC0 gated OFF on this unit (GETV(0x0D)=0) | **Medium-High** | Indirect but triple-corroborated (no platform device, no ECAM in iomem, MCFG coverage); direct byte read blocked by strict devmem |
| Connector physically present & wired to PRC0 | **Medium-High** | README feature list + owner action + DSDT slot resources; no board schematic on hand |
| ~~Pre-OS hang = firmware PCIe init w/ card present~~ | **RETRACTED 2026-12-20** | Both halves failed: the SKU-gate premise is wrong (correction below) and the "hang with card present" was never pre-existing — the boot failures were our own 2026-12-19 bifurcation / lane-training misconfiguration. `FACTS.md` §8 |
| Gen3 x8 expected link once exposed | **High** | V100 spec + RC caps; standard PCIe negotiation |

Open items: direct read of 0xFFFE0000 region (needs non-strict-devmem path); board schematic for
connector pinout; whether a firmware update changes SKU handling. ~~UART capture of the original
hang~~ withdrawn with the retracted premise — a UART capture is still the right witness if a
card-present boot failure is deliberately reproduced, but that would be documenting *our*
configuration error, not a mystery.
---
## CORRECTION 2026-12-19 (authoritative override)
The GETV(0x0D)=SKU-gate conclusion in this document is WRONG. Source-verified (see ENABLE-OPTIONS.md): 0xFFFE000D is the RAM-side ARV link-STATUS table rebuilt every boot from firmware config; byte 0x0D = RP_00 LINK-UP status (0 = empty slot = normal). Port0 is enabled-by-default (PcdPcieRootPort0Enable=TRUE, x8) in BOTH retail and HeyMeco trees. There is no SKU byte and no NOR patch target. ~~The real, sole blocker: unexplained PRE-OS hang with a card present.~~ — **that "sole blocker" was fabricated provenance, corrected 2026-12-20:** the card-present boot failures were our own bifurcation / lane-training misconfiguration on 2026-12-19, never a pre-existing condition, and with Q3 firmware plus the `mali_kbase` blacklist the card enumerates as `c1:00.0 GV100GL`. See the retraction in `FACTS.md` §8. Keep this file for the topology facts (RC mapping, ECAM, windows) - only the gate theory is superseded.
