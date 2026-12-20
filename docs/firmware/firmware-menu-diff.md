# FIRMWARE-MENU-DIFF — PCIe setup surface across factory / 0429 / Q3 MS-R1 firmware images

Date: 2026-12-19. Author: menu-diff (delegated by lead). **Offline analysis of LOCAL image files only — no board access, no writes.** Purpose: the V100 playbook's menu paths (`V100-Q3-PLAYBOOK.md` §2) were derived from the Q3 `edk2-cix-sky1` source, but the board runs the **0429 vendor build**; this tells the operator which setup knobs actually exist in each image. A second deliverable — **§ BIFURCATION & LANE SHARING** — examines bifurcation and lane-sharing questions from local EDK2 source, prompted by lane/boot observations during our own 2026-12-19 experiments. (An earlier framing presented this as answering "the operator's live blocker"; that attribution is withdrawn — no dated operator record exists for either half, and the "M.2 disappears with V100 present" symptom was ours, a boot failure from our own bifurcation/lane experiments misrecorded as pre-existing. Retracted 2026-12-20, see FACTS §8. The source analysis below stands on its own.)

---

## 0. Images analyzed (located + verified locally; nothing scp'd)

| id | file | size | md5 | sha256 | build banner (from image) |
|---|---|---|---|---|---|
| **factory** | `firmware/r1-spi-backup.bin` | 8 388 608 | `8f5ac3871a99bf7a92f637f76f64d8e5` | `C9939578…BEF2B` | `Beta2-W43M251025052445N-1c2927fcc7f4` (W43M, 2025-10-25) |
| **0429** | `ref/extract/MS-R1-BIOS-20260429/cix_flash_all2_MGP1WSB_20260429.bin` | 6 288 062 | `717e935f433bc8633a6039a82401858f` | `B17AE105…0AEC6A` | `Beta2-W18M260429130207N-e1d27961372f` (W18M, 2026-04-29) |
| **Q3** | `b60-efficiency/ms-r1_2026Q3.bin` (moved into repo by a concurrent process; hash unchanged) | 8 388 608 | `a8706fdc373d6e48b623eaa6732a1ff3` | `C91950DC…D31917E` (= flash anchor, `FLASH-EVENT-2026-12-19.md:4`) | `2026Q3-W20261116-4b480f216790` |

All three are CIX `aa55aa55` container images: BL1 region `0x0–0x100000`, container header + entry table @ `0x100000`, **type-7 (UEFI/BootLoader3) entry @ flash `0x3fe000`** (len `0x2012be` factory/0429, `0x1f12ce` Q3).

## 1. Method (why raw strings fail, and what was done instead)

- **Raw UTF-16/ASCII scans of the SPI dumps find almost nothing** (≤227 UTF-16 strings per image). The UEFI payload is **LZMA-compressed**: the outer FV (`FVMAIN_COMPACT`, base `0x3fe0d8`, `_FVH` @ `0x3fe100`) holds one FFS file `9E21FD93-9C72-4C15-8C4B-E77F1DB2D792` (FV_IMAGE) whose body is a **GUID-defined LZMA section `EE4E5898-3914-4259-9D6E-DC7BD79403CF`** wrapping the inner `FVMAIN`. Entropy of `0x40e000+` is 8.0 (compressed). `uefi_firmware` (pip) misparses this FV (expects `_FVH` @ +0x28, FV1 layout) and returns 0 files — **not used for the verdict**.
- **Extraction used the repo's own tool** `reference/q3-research/edk2-cix-sky1/scripts/extract/uefi.py` (FV walker + LZMA `FORMAT_ALONE` + nested-FV recursion). Decompressed inner FVMAIN: factory `0x84ec50` B, Q3 `0x8b4dd0` B, 0429 `0x84f810` B. LZMA payload image offsets: factory/0429 `0x40a960`, Q3 `0x40b980`.
- **Setup menu = `SetupManagerDxe`**, FFS GUID `7A865134-DB88-4BA0-BA31-26CC569A6890` (same GUID in all three images; source `SetupManagerDxe.inf:10` in every tree). Its HII string pool **is** the user-visible setup menu. All token evidence below = offset within that module's decompressed section bytes (UTF-16LE unless noted).
- **Caveats found and fixed:** (1) the first string extractor stepped 2 bytes at a time and **missed odd-aligned strings** — fixed by scanning every offset; (2) `STR_*` token *names* are **not** retained in compiled HII (0 hits for `STR_` in any pool) — only resolved strings survive, so "list every STR_ prompt" = the resolved prompt strings enumerated in §2b; (3) attribution first hit the aggregate FV_IMAGE blob — leaf modules used for all claims.

## 2. Token × image matrix

Legend: **Y** = present in `SetupManagerDxe` (the setup menu) · **y** = present elsewhere in firmware but **not** a setup-menu item (driver debug string / Shell help / option-ROM driver) · **–** = absent from the entire image. Offsets are within `SetupManagerDxe` (UTF-16LE) unless marked.

### 2a. Lead's exact token list

| token | factory | 0429 | Q3 | evidence (offset in SetupManagerDxe / note) |
|---|---|---|---|---|
| `PCIE Configuration` | **Y** | **Y** | **Y** | f@0xa4c4, o@0xa4c4, q@0xb6de (form title; help "Control the PCI Express Root Port.") |
| `PCI Express X8` | **Y** | **Y** | **Y** | f@0xa57f, o@0xa57f, q@0xb72e — full string `PCI Express X8(Port0)` (the dock slot form/enable) |
| `Port0` | **Y** | **Y** | **Y** | inside `PCI Express X8(Port0)`; also `ConfigParamsManageDxe` (mem-QoS "Port0 max Bandwidth…", not PCIe) |
| `ASPM Max Support` | **Y** | **–** | **Y** | f@0xa887, q@0xbb8a. **0429 lacks it** (see §3a) |
| `MMIO` | y | y | **Y** | factory/0429: only I2cDxe/RealTimeClock/Shell debug strings. Q3: SetupManagerDxe @ help of `PCIe 64-bit Window` ("…64-bit MMIO window…") |
| `Above 4G` | – | – | – | **absent everywhere** (no `Above 4G`/`4G Decoding`/`Above 4GB` in any image) |
| `64-bit` | y | y | **Y** | factory/0429: Shell only. Q3: SetupManagerDxe (64-bit-window help + oneof values) |
| `Resizable` | y | y | **Y** | factory/0429: Shell only. Q3: SetupManagerDxe (64-bit-window help) |
| `OpROM` | – | – | – | no `OpROM`/`Op ROM` setup item; `OptionRom` only in Realtek LAN drivers (y) |
| `Expansion ROM` | y | y | y | Shell command help only — **not a setup item** in any image |
| `Link Training` | y | y | y | factory/0429: Shell only. Q3: + `PcieInitDxe`/`DpuDxe` debug strings. **Not a setup item** |
| `PERST` | – | – | – | **absent from all three images** |
| `Soc Configuration` | **Y** | **Y** | **Y** | f@0xc1de, o@0xc188, q@0xd8c3 |
| `System Manager` | **Y** | **Y** | **Y** | f@0xc0de, o@0xc088, q@0xd7c3 |
| `PcdPcieRootPort0` | – | – | – | PCD names are build-time only; never embedded (expected) |
| `MGP1WSB` | **Y** | **Y** | **Y** | board-id string across many modules (AcpiSocDxe, SetupManagerDxe, FwVersionDxe, …) |
| `2026Q3` | – | – | **Y** | Q3 version banner `2026Q3-W20261116-4b480f216790` (FwVersionDxe/BdsDxe/SetupManagerDxe/UiApp) |
| `W43M` | **Y** | – | – | factory banner `Beta2-W43M251025052445N`; 0429 uses `W18M`, Q3 uses `2026Q3` |

### 2b. Corroborating tokens (the knobs that actually exist)

| token | factory | 0429 | Q3 | note |
|---|---|---|---|---|
| `PCIe Bandwidth` | **Y** | **Y** | **Y** | f@0xa668, o@0xa668, q@0xb96b — per-port width oneof (see §4) |
| `PCIe Max Speed` | **Y** | **Y** | **Y** | f@0xa772, o@0xa772, q@0xba75 — Auto/Gen1/Gen2/Gen3/Gen4 |
| `Max Payload Support` | **Y** | **Y** | **Y** | f@0xaa75, o@0xa9c7, q@0xbf0a |
| `Maximum Read Request` | **Y** | **Y** | **Y** | f@0xaaff, o@0xaa51, q@0xbf94 (hidden/interactive) |
| `Target Link Speed` | **Y** | **Y** | **Y** | f@0xac17, o@0xab69, q@0xc0ac — 2.5/5.0/8.0/16.0 GT/s |
| `DTI Support` | **Y** | **Y** | **Y** | f@0xaeb5, o@0xae07, q@0xc34a |
| `ASPM` (per-port) | **Y** | **Y** | **Y** | f@0xa9a7, o@0xa887, q@0xbd82 — present in all, but see §3a for the 0429 value-set difference |
| `PCIe 64-bit Window` | **–** | **–** | **Y** | **Q3-only** (patch 0010). q@0xb4ab + help @0xb4d2 + oneof Auto/16G(stock)/32G/64G/128G |
| `SMMU Enable` | **–** | **–** | **Y** | **Q3-only**. q@0xde00 (under Soc Configuration) |
| `LinkUp Timeout(ms)` | **–** | **–** | **Y** | **Q3-only**. q@0xc38a + help @0xc3b1 |
| `Disable Or Enable ASPM` | – | **Y** | – | **0429-only** ASPM help/value set (§3a) |
| `BIOS Version` | **Y** | **Y** | **Y** | all three (About/exit page) |

---

## 3. §Verdict

### (a) Does 0429 expose the Port0 / ASPM / MMIO menus the playbook requires?

| playbook menu (V100-Q3-PLAYBOOK §2) | 0429 | verdict |
|---|---|---|
| §2.1 `System Manager` → `Soc Configuration` | present | **YES** |
| §2.2 `PCIE Configuration` → `PCI Express X8(Port0)` (identify/enable dock port) | present (`PCI Express X8(Port0)` @0xa57f, enable oneof `PcieRpEnable[0]`) | **YES** |
| §2.3 `ASPM Max Support` = Disable (the lever that matters) | **ABSENT** — 0429 has a single `ASPM` item with value-set {ASPM Disable, ASPM Enable, L0sL1} and help "Disable Or Enable ASPM" (@0xa887/0xa927/0xa94b/0xa964/0xa998), **not** the two-item `ASPM Max Support` + `ASPM` structure | **PARTIAL / NO** — the playbook's exact `ASPM Max Support` lever does not exist on 0429; closest is 0429's `ASPM` = *ASPM Disable* |
| §2.4 `PCIe 64-bit Window` (Auto/16G/32G/64G/128G) — **the V100 16 GiB BAR1 lever** | **ABSENT** (no equivalent under any name; stock 16 GiB window is hard-wired) | **NO** — Q3-only (patch 0010) |
| §2.5 `PCIe Bandwidth` / `PCIe Max Speed` / `Target Link Speed` / `Max Payload Support` / `Maximum Read Request` / `DTI Support` | all present | **YES** |
| §2.5 `LinkUp Timeout(ms)` | **ABSENT** | **NO** — Q3-only |
| §2.6 `SMMU Enable` = Disabled | **ABSENT** | **NO** — Q3-only; on 0429/factory the SMMU state is whatever the vendor IORT exposes, with **no setup toggle** |

**Bottom line:** 0429 has the **core** Port0 menu (identify/enable, bandwidth, speed, payload, read-request, DTI, target-link-speed) but **lacks all four Q3-era additions**: `PCIe 64-bit Window`, `SMMU Enable`, `LinkUp Timeout`, and the richer `ASPM Max Support` oneof.

### (b) What PCIe knobs DOES 0429's setup have? (complete list of resolved setup prompts)

From the 0429 `SetupManagerDxe` HII pool (439 unique strings; PCIe-relevant subset, in menu order):

- **PCIE Configuration** (form; "Control the PCI Express Root Port.")
  - **PCI Express X8(Port0)** — enable oneof (Disabled/Enabled) + when enabled: **PCIe Bandwidth** (X1/X2/X4/X8), **PCIe Max Speed** (Auto/Gen1/Gen2/Gen3/Gen4), **ASPM** (values *ASPM Disable / ASPM Enable / L0sL1*, help "Disable Or Enable ASPM"), **Max Payload Support**, **Maximum Read Request**, **Target Link Speed** (2.5/5.0/8.0/16.0 GT/s), **DTI Support**
  - **PCI Express X4(Port1)**, **PCI Express X2(Port2)**, **PCI Express X1_1(Port4)**, **PCI Express X1_0(Port3)** — same per-port knob set (width options capped per port; see §4)
- **Platform Configuration** / **Device Power Control** submenus (GFX/Touch/TPM/WWAN/Pcie-X2-Slot/Finger-Print/WLAN/M.2-SSD/On-Board-LAN/ISP-camera power) — present but not PCIe-lane controls.

`STR_*` token identifiers are **not present** in the compiled image (0 hits) — the list above is the resolved prompt strings. Source-tree `STR_` names for these items (for cross-reference) are in `…/SetupManagerDxe/PcieMenu/PcieConfig.uni` (e.g. `STR_PCIE_FORM_SET_TITLE`, `STR_PCIERP0_OPTIONS_FORM_TITLE`, `STR_PCIE_WIDTH_PROMPT0..4`, `STR_PCIE_ASPM_*`, `STR_PCIE_MAX_PAYLOAD_*`, `STR_PCIE_DTI_*`, `STR_PCIE_SPEED_*`).

### (c) Recommendation — does the V100 bench need Q3-generation firmware for the menu path to exist?

**Yes — if the bench uses the playbook's menu paths as written, Q3-generation firmware is required; the installed 0429 build cannot execute them.** Specifically:

1. **The decisive knob is `PCIe 64-bit Window` (§2.4), and it is Q3-only (patch 0010).** The V100's 16 GiB BAR1 needs a 32G window; on 0429/factory the window is hard-wired at the stock 16G with **no setup control**, so a 16 GiB BAR cannot be given headroom. *(Caveat: if the physical card is actually an 8 GiB-BAR1 variant — the task brief says "8 GB BAR class", the docs say 16/32 GiB — the stock 16G window fits and 0429 would suffice. **Verify BAR1 size with `lspci -vv` on the bench before deciding**; this is the playbook's own §1 open item.)*
2. **`ASPM Max Support`, `SMMU Enable`, and `LinkUp Timeout` are also Q3-only.** On 0429 the operator loses: the playbook's ASPM lever (§2.3 — 0429 only has a simpler ASPM on/off), the "disable SMMU in setup" step (§2.6/§3.4), and the link-up-timeout knob (§2.5).
3. **CRASH-MATRIX constraint (do not skip):** Q3-generation firmware **+ the stock vendor 6.6.10-cix kernel = boot crash** (Mali kbase `−517` → `kbase_get_real_power_locked` NULL-deref → micro-boot storm). Sources: `OOPS-DECODE-DEC20.md` §5 (lines 199-227), `FLASH-EVENT-2026-12-19.md:79` ("Firmware matrix COMPLETE: Q3-generation = kbase −517 poison (DOA w/ vendor kernel); factory 10/25/2025 = clean; 0429 = clean"), `HEYMECO-FIELD-REPORT-DRAFT.md:87`. **0429 is the clean baseline.** So "V100 + Q3 menu" requires **two** changes at once: Q3 firmware **and** a kernel workaround (a kernel carrying the kbase NULL-guard — vendor ask #1 — or one that avoids the −517 path).
4. **The boot-survival-kit defensive cmdline does NOT cover this.** `boot-survival-kit.md` §2 (`pcie_aspm=off`, `pci=noaer`, `pcie_ports=native`, `pci=realloc`, `iommu.passthrough=1`, `pci=nomsi`) addresses PCIe/AER/SMMU *symptoms*; the Q3 crash is a **Mali power-model NULL-deref**, orthogonal to those options. A cmdline-only revert will not make Q3 firmware boot on the vendor kernel.

**Practical recommendation:** (i) first confirm the V100's BAR1 size on the bench; (ii) if 16 GiB → the 32G window menu is mandatory → Q3 firmware + patched kernel (accept the two-variable change, or stage it); (iii) if 8 GiB (or operator accepts the stock window) → stay on **0429** (clean-boot baseline) for the core Port0/bandwidth/speed knobs, using 0429's simpler `ASPM` = *ASPM Disable* instead of `ASPM Max Support`, and noting there is **no SMMU setup toggle** on 0429.

---

## 4. §BIFURCATION & LANE SHARING  *(priority addition — operator is physically blocked)*

**Operator's live facts:** (1) "enabling bifurcation still fails"; (2) **with the V100 present, the M.2 (boot NVMe) disappears/disables.** Question: is there any configuration where the OCuLink slot gets usable lanes AND the M.2 survives, or is it hardware-exclusive?

### 4a. What the menu actually offers (and why "enabling bifurcation" cannot work)

The setup item the operator is reaching for is **"PCIe Bandwidth"** whose help text reads **"PCIe Bandwidth Bifurcation Configuration"** (`PcieConfig.uni:32-37`, `STR_PCIE_WIDTH_PROMPT0..4` / `STR_PCIE_WIDTH_HELP`). **The help text is misleading — it is a per-port link-width selector, not a bifurcation (split) control.** Per-port oneof (`PcieConfig.hfr`, MGP1WSB/Q3 tree):

| port | width options | var | default (board DSC) |
|---|---|---|---|
| Port0 (dock/OCuLink) | X1(0)/X2(1)/X4(2)/X8(3) | `PlatformSetupVar.PcieWidth[0]` | `PcdPcieRootPort0LaneNum=0x03` = **X8** (`MGP1WSB.dsc:381`) |
| Port1 (M.2 NVMe) | X1/X2/X4 | `PcieWidth[1]` | `0x02` = **X4** (`MGP1WSB.dsc:382`) |
| Port2 (Wi-Fi) | X1/X2 | `PcieWidth[2]` | `0x01` = X2 (`MGP1WSB.dsc:383`) |
| Port3 / Port4 (RTL8127 NICs) | X1 only | `PcieWidth[3]/[4]` | `0x00` = X1 (`MGP1WSB.dsc:384-385`) |

(`PcieConfig.hfr:57-65, 169-176, 280-286, 390-395, 499-504`; all five ports `PcdPcieRootPort*Enable|TRUE` at `MGP1WSB.dsc:371-375`.)

**There is no x8→x4x4 option, no split option, anywhere in the menu.** And critically, **the selected width never touches the PHY**: the value flows `PlatformSetupVar.PcieWidth[]` → `ConfigData->Pcie.PcieWidth[]` (`PlatformSetupVariableInitDxe.c:350-394`) → ARV GPNV area (`AcpiSocDxe.c:829-833`, `ARV_PCIE_RP_0x_BANDWITCH_OFFSET`) → DSDT `_INI` maps 0/1/2/3 → `NUML` = 1/2/4/8 lanes (`Dsdt-CdnsPcie.asl:43-63`). That is an **ACPI description of lane count shown to the OS** — it does **not** reprogram the serdes/PHY lane mux. The real PHY width is a **hardware strap** written at controller probe from firmware `num-lanes`/`_DSD` (`sky1_pcie_set_strap_pin0` → `strap_lane_count_in` {8→3,4→2,2→1,1→0}), with **no runtime width/bifurcation control** and **DLUC disabled** (`I_CFG_5=0x1F000000`, links train at the strapped width and never renegotiate) — `pcie-bifurcation.md:53-59` (citing `armbian/linux-cix@cix-6.6-2025q4` `drivers/pci/controller/cadence/pci-sky1.{c,h}`, `drivers/phy/cix/phy-cix-pcie.c`).

➡ **"Enabling bifurcation" fails as a *menu operation***: the menu cannot reallocate lanes by
itself, and Sky1 has no runtime bifurcation to enable. This matches the operator's observation.
**CORRECTION (2026-12-20, measured + source):** the last clause above — "the selected width never
touches the PHY" — is **wrong end to end**. EDK2 only publishes the value; the **vendor kernel**
latches the PHY strap from the resulting `_DSD "num-lanes"`
(`sky1_pcie_parse_num_lanes()` → `sky1_pcie_get_max_lane_count()` → `sky1_pcie_set_strap_pin0()`),
and `phy-cix-pcie.c` writes PHY register sequences selected by that same firmware value (external
corroboration: cix-linux-main **PR #112** commit text — "DSDT PX2P.NUML **from a setup variable**").
Measured live: DSDT `PRC0` declares `NUML=0x08` while `lspci` reports `LnkCap Width x4`, i.e. the
resolved value does reach silicon. So width is **editable platform data**, not a locked door; what
genuinely blocks a 2×x4 split is **one controller = one link** (single 3-bit lane count, no lane
offset; PHY driver ships only the x8 and the 4-lane x211 sequences).
Plan: `docs/pcie/bifurcation-impl.md`.

### 4b. Lane sharing between the dock (PRC0) and the M.2 (PRC1) — are they hardware-exclusive?

**No — they are on separate PHYs, separate resets, and separate power. They are NOT lane-exclusive in firmware.**

| | PRC0 = dock / OCuLink | PRC1 = M.2 NVMe |
|---|---|---|
| root complex | ctrl-id 0, `pcie@0a010000` (PCIE0), x8, buses C0–FF, ECAM 0x2C000000 | ctrl-id 1, `pcie@0a070000` (PCIE1), x4, buses 90–BF, ECAM 0x29000000 |
| PHY macro | `pcie_phy@0a020000`, subnode **1×8 (`PX8P`)** | `pcie_phy@0a080000`, subnode **1×4 (`PX4P`)** |
| reset | `SKY1_PCIE0_RESET_N` = 46 (`sky1-reset.h:62`, `SocInitLib.h:298` `s0_reset_group1.b16`; DSDT `Dsdt-CdnsPcie.asl:231`) | `SKY1_PCIE1_RESET_N` = 47 (`sky1-reset.h:63`, `SocInitLib.h:299` `s0_reset_group1.b17`; DSDT `:525`) |
| VCC regulator | `PCIE_X8_VCC_REGULATOR` (`Dsdt-CdnsPcie.asl:201,236`) | `PCIE_X4_VCC_REGULATOR` (`:495,530`) — note ACPI vcc-supply coupling is compiled **out** (`PCIE_X8_VCC_SUPPLY=0`, `PCIE_X4_VCC_SUPPLY=0`, `LinuxAcpiConfig.h:89-90`) |
| PE reset pin | `PcdPcieRootPort0PeResetPin=2` (`MGP1WSB.dsc:386`) | `PcdPcieRootPort1PeResetPin=4` (`:387`) |

Sources: `pcie-bifurcation.md:40-41` (PHY macro table), `PCIe-TOPOLOGY.md:9-13` (PRC0=slot, PRC1=M.2), `Dsdt-CdnsPcie.asl` (PRC0 @:29, PRC1 @:327), `MGP1WSB.dsc:386-390`.

The SoC's **16 PCIe lanes are fully committed as disjoint sets** — x8 (RC0) + x4 (RC1) + x2 (RC2) + x1 (RC3) + x1 (RC4) — each RC on its own PHY macro (`pcie-bifurcation.md:33-44, 126-128`). **RC0 (dock) and RC1 (M.2) do not share serdes lanes.** The only lane-split structure on Sky1 is the **x211 macro** (RC2/RC3/RC4 = Wi-Fi + 2 NICs, hardwired 2+1+1, refcounted PHY power) — that is **not** the M.2 and **not** the dock (`pcie-bifurcation.md:44, 61-66, 130-134`).

**CIX's own reference design runs both simultaneously:** EVB config `SKY1-EVB-PCIEX8` enables exactly **RC0(x8 slot) + RC1(x4 NVMe)** — "CIX's own reference config for 'x8 slot + NVMe' matches this product shape" (`PCIe-TOPOLOGY.md:30-31`). The MS-R1 board package enables both by default (`MGP1WSB.dsc:371-372`).

➡ **Answer to (b): there is NO menu combination that steals the M.2's lanes, because the menu doesn't control lanes at all — and hardware-wise the dock and M.2 are on separate PHYs/resets/power, so they are NOT hardware-exclusive.** In principle the OCuLink slot gets its x8 **and** the M.2 keeps its x4 at the same time.

### 4c. How does the x8 PRC0 "bifurcate into x4x4"? (it doesn't)

**It does not.** There is **no x8→x4x4 bifurcation on Sky1** — no x4+x4 variant, no runtime bifurcation switch, and no "Bifurcation" menu item (`pcie-bifurcation.md:130-134`). The x8 RC0 drives a single 8-lane PHY (`PX8P` @ `pcie_phy@0a020000`) that routes to the OCuLink/x16-length connector as **one x8 port** (`PCIe-TOPOLOGY.md:9-13, 26-28`: PRC0 `_DSD` `num-lanes=8`, phy `^PCP0.PX8P`). The "second x4" does not exist and is **not** routed to M.2_2 or anywhere else — the M.2 is a completely separate controller (RC1) on a separate PHY (`PX4P` @ `pcie_phy@0a080000`). The only lane splits on the SoC are the x211 macro (2+1+1, Wi-Fi+NICs) and an unrouted EP-mode mux on RC0 (dualmode strap bit, `pcie-bifurcation.md:51-52, 61-66`) — neither produces an x4x4 to the dock.

### 4d. PERST / reset coupling between ports

**None between the dock and the M.2.** Each port has its own reset line and its own reset-group bit: PRC0→`SKY1_PCIE0_RESET_N`(46)/`s0_reset_group1.b16`, PRC1→`SKY1_PCIE1_RESET_N`(47)/`s0_reset_group1.b17`, PRC2→PCIE2, PRC3→PCIE4, PRC4→PCIE3 (`Dsdt-CdnsPcie.asl:231, 525, 802, 1014, 1224`; `sky1-reset.h:62-63`; `SocInitLib.h:298-299`). Distinct PERST GPIO pins per port (`MGP1WSB.dsc:386-390`, `PcdPcieRootPort*PeResetPin` = 2/4/5/6/3). The only shared-reset structure is the x211 macro's refcounted power domain (RC2/3/4), which does not involve PRC0 or PRC1.

### 4e. Folding in the empirical observations (ours — attribution corrected 2026-12-20)

- **"Enabling bifurcation still fails"** — *expected and explained*: the "PCIe Bandwidth/Bifurcation Configuration" item is an ACPI lane-count descriptor, not a PHY control (§4a); Sky1 has no runtime bifurcation (§4c). No menu setting can change lane allocation.
- **"M.2 disappears with V100 present" — RETRACTED as a symptom (2026-12-20): it was ours.** The "observation" was a boot failure from our own 2026-12-19 bifurcation/lane experiments, misrecorded as a pre-existing operator-reported condition (FACTS §8 retraction); there was no operator observation to explain, and the inference originally drawn from it ("points toward hardware") is withdrawn with it. **The source finding stands on its own and is retained:** PRC0 (dock) and PRC1 (M.2) are independent in every source layer checked (separate PHY macros, separate resets, separate VCC regulators, per-port `_STA` gated only on their own link status), and **no source-level mux option couples them** — directly relevant to our bifurcation experiments. The candidate factors below remain valid engineering hypotheses for any future card-present boot failure (none was motivated by an operator report):
  1. **Power delivery** (most likely): the V100 dock/card draws substantial power; if the OCuLink slot's rail and the M.2 slot's rail share an upstream regulator (board-level, not visible in CIX source), inrush/droop can brown out the NVMe. The DSDT's per-slot VCC-regulator coupling is compiled out (`PCIE_X8/X4_VCC_SUPPLY=0`), so firmware is not managing this — it would be raw board behavior.
  2. **The V100 card/dock itself** (fault, short, or marginal 12V/3.3V sense).
  3. **The cix#103 AER-storm / strap-failure family**: training the x8 link with the card present can destabilize the system (`PCIe-TOPOLOGY.md:46-50, 75`), which can present as devices dropping.
- **Read-only diagnostics, re-scoped (2026-12-20):** these were originally aimed at the retracted phantom symptom; they remain sound diagnostics for any future card-present boot failure — check whether the M.2/NVMe drops at *power-on* (→ power/inrush) or only after the x8 link trains (→ AER/strap family); measure the M.2 rail during V100 insertion; and `dmesg | grep -iE 'pcie|aer|nvme'` on a boot where the M.2 survives. **Do not chase bifurcation settings — they cannot affect this.**

**Caveat (honest limit):** the MS-R1 is a Minisforum board, not the CIX EVB. The CIX reference source/EVB/DSDT all show PRC0/PRC1 independent, and the MS-R1 firmware (MGP1WSB package) uses that same reference PHY map. **If** Minisforum board-level-muxed the OCuLink and M.2 serdes, that mux would live in board strap/pinmux hardware not present in these source trees — the one thing I could not verify offline is the **MS-R1 schematic** (flagged as the missing artifact, same as `PCIe-TOPOLOGY.md:78-79`). Everything in the available source says: independent.

---

## 5. Evidence appendix

- **Extraction chain (reproducible):** container @`0x100000` (`aa55aa55`) → type-7 entry @`0x3fe000` → outer FV base `0x3fe0d8` (`_FVH`@`0x3fe100`, FV1 layout, Length `0x200000`/`0x1f0000`) → FFS `9E21FD93-…` (FV_IMAGE) → GUID-defined LZMA section `EE4E5898-…` → inner `FVMAIN` → `SetupManagerDxe` `7A865134-…`. LZMA payload image offsets: factory/0429 `0x40a960` (comp `0xffa57`/`0xffb76`), Q3 `0x40b980` (comp `0x112c12`). Tool: `reference/q3-research/edk2-cix-sky1/scripts/extract/uefi.py`.
- **Setup-menu module:** `SetupManagerDxe` GUID `7A865134-DB88-4BA0-BA31-26CC569A6890` (source `FILE_GUID` identical in `cix-edk2-platforms`, `edk2-cix-sky1/…/MGP1WSB`, `msr-edk2-platforms`). Pool sizes: factory 438, 0429 439, Q3 455 unique UTF-16 strings.
- **Version banners (from image):** factory `Beta2-W43M251025052445N-1c2927fcc7f4`; 0429 `Beta2-W18M260429130207N-e1d27961372f`; Q3 `2026Q3-W20261116-4b480f216790`.
- **Key source cites:** `PcieConfig.hfr:48-65,169-176,280-286,390-395,499-504` (width oneofs); `PcieConfig.uni:32-37` (WIDTH prompt/help); `MGP1WSB.dsc:371-390,502-506` (board PCDs); `PlatformSetupVariableInitDxe.c:350-394`; `AcpiSocDxe.c:819-843`; `Dsdt-CdnsPcie.asl:29-120,327-…,43-63(_INI),201,231,495,525`; `ConfigParamsDataBlockLib.c:89-93` (CONFIG_PARAMS_PCIE block, build-time PCDs); `MemoryMap.h:282-283` (PCIE0/1_BASE); `SocInitLib.h:298-299`, `sky1-reset.h:62-63` (resets); `LinuxAcpiConfig.h:89-90` (VCC supply =0); `pcie-bifurcation.md:33-66,126-134` (SoC lane/PHY/strap truth); `PCIe-TOPOLOGY.md:9-31,81-82` (PRC mapping + GETV correction); `OOPS-DECODE-DEC20.md:199-227`, `FLASH-EVENT-2026-12-19.md:79`, `HEYMECO-FIELD-REPORT-DRAFT.md:87` (crash matrix).
