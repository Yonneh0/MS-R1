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

1. **PRC0 is the only x8-capable RC, and its window is the one that grew.** All five RCs declare
   the same resource classes (ECAM + IO + 32-bit MEM + a 16 GiB 64-bit window —
   `Dsdt-CdnsPcie.asl:118-180/412-474/689-751/892-958/1104-1170`; patch 0010's own comment: "The
   stock Sky1 layout gives every root bridge exactly 16 GB, 16 GB aligned"). PRC0's `_CRS` carries:
   ECAM 0x2C000000 (64 MiB), bus range C0–FF, IO window 0x60100000–0x601FFFFF, 32-bit MEM window
   0x60200000–0x6FFFFFFF, and the 64-bit MEM window **0x18_0000_0000–0x1B_FFFF_FFFF** (stock;
   widened to 64 GiB post-Q3 — `firmware/FLASH-HISTORY.md` E14). What is unique to PRC0:
   `num-lanes=8` + the 8-lane `PX8P` PHY subnode + `pinctrl_pcie_x8_rc` (the others are
   x4/x2/x1/x1), the `0x18_0000_0000` window base — where the V100's BAR1 landed — and being the
   only window patch 0010 enlarges (the other four keep stock, `0010:18`).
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

### The slot is enabled-by-default, gated on link status

The dossier (pcie-bifurcation.md) claimed PRC0 **absent** / "no x8 connector". That is wrong.
PRC0 Port0 is **enabled-by-default** (`PcdPcieRootPort0Enable=TRUE`, x8, in both the retail and
HeyMeco trees; MGP1WSB.dsc:371/381). `GETV(0x0D)` reads byte 0x0D of the RAM-side ARV/GPNV table
at 0xFFFE0000, rebuilt every boot — it is the **RP0 link-up status** (0 = empty slot = normal),
**not** a factory SKU byte, and there is no NOR patch target. PRC0's ACPI `_STA` is gated on that
link-status byte (Dsdt-CdnsPcie.asl:109-117, "PCIe is only available if PCIe link is up"), and
UEFI skips link-down root bridges (`PciHostBridgeGetRootBridges`). So an untrained link is
invisible everywhere — no ECAM, no setup enumeration, no OS device — until it trains. With the
card seated and the link trained it enumerates as `c1:00.0 GV100GL [Tesla PG500-216]`
(`FACTS.md` §8). The boot failures seen during bring-up were our own bifurcation / lane-training
misconfiguration, not a pre-existing firmware condition (`FACTS.md` §8).

### Per-link Gen capability & LTSSM

- All five RCs are **Gen4-capable** (`max-link-speed=4` in DSDT _DSD and in every EVB DTB; CIX
  driver table `link_speed=4`). The Gen3 x8 prediction for the V100 is **superseded by measurement**:
  the OCuLink dock's 2-port splitter presents each half as x4 — measured LnkSta **8 GT/s (Gen3) x4**
  (`FACTS.md` §2, `firmware/FLASH-HISTORY.md` E14). NVMe slot currently trains Gen4 x4 (16 GT/s) per live probe.
- No LTSSM registers/properties exist in the ACPI/DT dumps. Nearest equivalents (from the dossier
  driver analysis): sky1 PHY straps program width/rate at probe (`strap_lane_count_in`,
  `strap_pcie_rate_max`, EQ-iteration timeout 2); **DLUC disabled** (`I_CFG_5=0x1F000000`) so
  links train at the strapped width and never renegotiate; width is strap/firmware-only, there is
  no runtime bifurcation anywhere on Sky1.

## Confidence

| Claim | Confidence | Basis |
|---|---|---|
| x8/OCuLink path = PRC0 (ctrl-id 0, C0–FF, ECAM 0x2C000000) | **High** | DSDT structure unambiguous (only x8-capable RC, slot-class resources, host-bridge mirror, EVB corroboration) |
| PRC0 present and enabled-by-default | **High** | `PcdPcieRootPort0Enable=TRUE` (x8) in retail + HeyMeco trees; `_STA` gated on RP0 link-status, not a SKU byte |
| Connector physically present & wired to PRC0 | **Medium-High** | README feature list + owner action + DSDT slot resources; no board schematic on hand |
| No pre-existing "pre-OS hang with card present" | **High** | The SKU-gate premise is wrong and no such condition existed; the bring-up boot failures were our own bifurcation / lane-training misconfiguration (`FACTS.md` §8) |
| Link exposed at Gen3 x4 — the dock splitter halves the width (DT-boot mode) | **Measured, mode-dependent** | live LnkSta 8 GT/s x4 (`FACTS.md` §2, FLASH-HISTORY E14). DT boot: port straps x8 (`LnkCap Width x8`) → x4 is the splitter leg. Q3/ACPI boot: NUML can resolve to 4 (`FACTS.md` §2, 2026-12-23) → there x4 is the strap itself. |

Open items: direct read of the 0xFFFE0000 region (needs a non-strict-devmem path); board schematic
for connector pinout. A UART capture is the right witness if a card-present boot failure is ever
reproduced.
