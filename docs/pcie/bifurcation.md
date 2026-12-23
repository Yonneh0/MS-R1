# PCIe bifurcation on CIX P1 (Sky1) — and what R1 (MS-R1) actually has

Research date: 2026-12-18. Method: live probe of R1 (SSH, `scripts/probe_pcie*.sh`),
decompilation of R1's live ACPI tables (`ref/acpi/*.dsl`, via `acpidump`+`iasl` on-box),
decoding of all 27 CIX EVB device trees from the ESP (`ref/dtbs/`, `scripts/dtb_dump.py`,
`scripts/dtb_pcie_summary.py`), string scan of the vendor flash image
(`ref/extract/.../cix_flash_all2_MGP1WSB_20251115.bin`), and the CIX source itself
(Armbian `linux-cix` tree + upstream submissions).

---

## 1. What "PCIe bifurcation" is, precisely

Bifurcation = presenting one multi-lane PCIe **port** as several independent logical
ports (e.g. x16 → x8+x8, or x8 → x4+x4), each with its own link training, config space,
and bus range. Key points:

- The PCIe spec has **no runtime bifurcation negotiation**. Width is decided *before*
  training: each logical port trains its own link over a fixed lane subset (TS1/TS2
  lane numbers). It is a hardware/firmware/strap decision, made by the platform before
  the OS boots.
- On x86 it appears as a BIOS/UEFI setup option or board straps; the OS merely
  enumerates whatever root ports firmware describes.
- On ARM SoCs (this platform) the equivalent is firmware description: device tree
  (`num-lanes`, PHY child nodes) or ACPI (`_CRS`/`_DSD`), plus controller/PHY lane
  muxing registers. The OS sees N root ports; there is nothing to "enable" in Linux.
- Distinct concept: **link upconfigure / width reduction** (Cadence "DLUC") — dynamic
  fallback to a narrower width when training fails. Not bifurcation. CIX explicitly
  disables it (see §3).

## 2. CIX Sky1 (P1 / CD8180 / CP8180) PCIe hardware — from the CIX source

The SoC has **5 PCIe Gen4 (16 GT/s) root complexes over 16 lanes**, Cadence HPA
controller IP + CIX uDSL PHY. Source of truth: `drivers/pci/controller/cadence/
pci-sky1.{c,h}` and `drivers/phy/cix/phy-cix-pcie.c` in Armbian's `linux-cix`
(branch `cix-6.6-2025q4`), the CIX EVB device trees, and the DSDT.

| RC | DT node | ctrl-id | buses | lanes | PHY macro | PHY subnodes |
|----|---------|---------|-------|-------|-----------|--------------|
| RC0 `pcie@0a010000` | x8 | 0 | 0xC0–0xFF | **8** | `pcie_phy@0a020000` | 1×8 (`PX8P`) |
| RC1 `pcie@0a070000` | x4 | 1 | 0x90–0xBF | **4** | `pcie_phy@0a080000` | 1×4 (`PX4P`) |
| RC2 `pcie@0a0c0000` | x2 | 2 | 0x60–0x8F | **2** | `pcie_phy@0a0f0000` | `PX2P` (2 lanes) |
| RC3 `pcie@0a0e0000` | x1 | 3 | 0x30–0x5F | **1** | `pcie_phy@0a0f0000` | `PX11` (1 lane) |
| RC4 `pcie@0a0d0000` | x1 | 4 | 0x00–0x2F | **1** | `pcie_phy@0a0f0000` | `PX10` (1 lane) |

Driver facts (`pci-sky1.c`, authors Peter Chen / Shuyu Li / Hans Zhang @ cixtech.com):

- `enum sky1_pcie_id { PCIE_ID_x8, PCIE_ID_x4, PCIE_ID_x2, PCIE_ID_x1_1, PCIE_ID_x1_0 }`,
  `MAX_RC_NUM = 5`, `SKY1_MAX_LANES = 8` (per PHY).
- Controller table `sky1_pcie_desc[]`: all five are `link_speed = 4` (Gen4),
  `max_lanes` 8/4/2/1/1. **Only `PCIE_ID_x8` has `dualmode = true`** — `sky1_pcie_ctrl_set_work_mode()`
  writes STRAP_REG(4) bit1 to select RC (1) or EP (0) mode. The other four are RC-only.
- **Lane width is a strap**: `sky1_pcie_set_strap_pin0()` programs PHY strap register 0 —
  `strap_lane_count_in` (3 bits) via `sky1_pcie_get_max_lane_count()` {8→3, 4→2, 2→1, 1→0},
  plus `strap_pcie_rate_max = link_speed-1`, presets 0x7ff, EQ-iteration timeout 2.
  Width comes from firmware (`num-lanes` DT property / ACPI `_DSD`), parsed at probe by
  `sky1_pcie_parse_num_lanes()`. **There is no runtime width/bifurcation control.**
- `sky1_pcie_init()` writes `I_CFG_5 = 0x1F000000` — the Cadence **DLUC (Disable Link
  Upconfigure)** path: links train at the strapped width and do not renegotiate width.
- **The x2/x1_1/x1_0 controllers share one 4-lane PHY macro** ("x211"): shared strap
  block `rcsu + 0x300 + STRAP_REG(40)`, refcounted power-on (`pwr_en_cnt`), refclk
  refcount (`x211_refclk_enable_cnt`), serialized by `sky1_x211_mutex`. This is the
  *only* lane-splitting structure in the whole SoC — and it is hardwired as **2+1+1**.
- PHY driver (`phy-cix-pcie.c`, author Chao Zeng): init sequence chosen purely by
  (total lanes, subnode count):
  - 8 lanes → `pcie_x8[]` register table
  - 4 lanes, 1 subnode → `pcie_x4[]`
  - 4 lanes, >1 subnode → `pcie_x211[]` (three lane-bank register blocks 0x60xx/0x62xx/0x64xx)
  - anything else → `dev_err("Invalid Phy Config")`
  Per-subnode power is a stub (`//TODO Implement Link Enable`); the macro powers up as
  a unit. `nsubnodes`/`num_lanes` are counted from child nodes at probe — exactly the
  `cix-pcie-phy ...: nsubnodes = N, num_lanes = M` lines in R1's dmesg.
- Pin muxing is static per width: pinctrl groups `pinctrl_pcie_x8_rc / x4_rc / x2_rc /
  x1_1_rc / x1_0_rc` (SSDT1 in R1's DSDT) — each controller width has its own fixed pad set.

**What the source shows: the firmware exposes one lane count per port and no lane offset — the
strap is a single 3-bit count (`{8,4,2,1}`), and the only multi-controller-on-one-PHY structure in
the tree is the x211 macro (fixed 2+1+1). Nothing in the driver, PHY driver, DT bindings, or
firmware *demonstrates* an x8→x4+x4 split. That is a statement about what is implemented and
described, not about what the silicon cannot do: whether `PX8P` can be partitioned 4+4 is
undemonstrated either way. The experiment that would settle it is the zero-flash `num-lanes`
override + re-read `LnkCap` (path D in `docs/pcie/bifurcation-impl.md`), already queued.**

Upstream status: binding `cix,sky1-pcie-host.yaml` exists in u-boot `dts/upstream`
(maintainer Hans Zhang); a cleaned 238-line RC-only `pci-sky1.c` was submitted for
6.18 (Nov 2025, Hans Zhang; signed-off Manivannan Sadhasivam, Bjorn Helgaas) — it
contains no PHY/strap/lane logic at all (that stays vendor-side), and nothing
bifurcation-related. The vendor driver remains out-of-tree (Armbian `linux-cix`,
`CONFIG_PCI_SKY1`/`CONFIG_PCI_SKY1_HOST`).

## 3. R1 (MS-R1) — measured truth

Boot is **ACPI** (CIXTEK "SKY1EDK2" EDK2 firmware; DSDT v02, AML 20241212). The DSDT
declares **all five** RCs (`PRC0..PRC4`, HID `CIXH2020`) and **all three** PHYs
(`PCP0..PCP2`, HID `CIXH2023`), mirroring the SoC. Each RC's `_STA` is gated by
`GETV(n)`, a method reading byte `n` of the factory config region at physical
`0xFFFE0000` (`GNVA`):

| Device | RC | lanes | _STA gate | state on this unit |
|--------|----|-------|-----------|--------------------|
| PRC0/PCP0 | x8 | 8 | `GETV(0x0D)` | **absent** (byte = 0; no `CIXH2020:00` platform device, no ECAM 0x2C000000 in /proc/iomem) |
| PRC1/PCP1 | x4 | 4 | `GETV(0x0E)` | present → NVMe |
| PRC2/PCP2.PX2P | x2 | 2 | `GETV(0x0F)` | present → Wi-Fi |
| PRC3/PCP2.PX11 | x1 | 1 | `GETV(0x10)` | present → RTL8127 #2 |
| PRC4/PCP2.PX10 | x1 | 1 | `GETV(0x11)` | present → RTL8127 #1 |

(`PCP2._STA` = any of 0x0F/0x10/0x11 — the shared x211 macro.)

dmesg confirms: `cix-pcie-phy CIXH2023:01: nsubnodes = 1, num_lanes = 4` (the x4
macro) and `CIXH2023:02: nsubnodes = 3, num_lanes = 4` (the x211 macro, 2+1+1).

Live topology (`lspci -vv`, 2026-12-18):

| Root port | ECAM | Buses | LnkCap | LnkSta | Endpoint |
|-----------|------|-------|--------|--------|----------|
| `00:00.0` [1f6c:0001] | 0x20000000 | 00–2F | Gen4 (16GT/s) x1 | **16GT/s x1** | Realtek RTL8127 multi-gig (10M–10G) `10ec:8127` → `enp1s0`, negotiating 2.5Gb/s |
| `30:00.0` | 0x23000000 | 30–5F | Gen4 x1 | **16GT/s x1** | Realtek RTL8127 → `enp49s0` (no carrier) |
| `60:00.0` | 0x26000000 | 60–8F | Gen4 **x2** | **5GT/s x1** | MediaTek MT7922 `14c3:0616` → `wlp97s0` (endpoint caps: Gen3 x1) |
| `90:00.0` | 0x29000000 | 90–BF | Gen4 **x4** | **16GT/s x4** | Kingston NVMe `2646:502d` (root) |

Root-port capabilities observed: PCIe v2 expr cap structure with Gen4 support
(LnkCap2 2.5–16GT/s), AER, L1 PM substates, lane margining, PTM (root), Virtual
Channel, Device Serial Number, MSI/MSI-X; per-root IOMMU group (SMMU v3,
`arm-smmu-v3.disable_bypass=0`); common-clock design (driver sets `PCI_EXP_LNKSTA_SLC`);
ASPM fully off (cmdline `pcie_aspm=off`; driver also clears L0s/L1 bits per
`max_aspm_support`). NVMe endpoint: MaxPayload 512, 64-bit BAR.

**UEFI/firmware:** the full SPI flash image (`cix_flash_all2_MGP1WSB_*.bin`, 6.3 MB)
contains PCIe init code (`PcieInitDxeStart/End`, `drv_soc_pcie_init`, per-controller
AXI clocks `pcie_ctrl0..4_axi`, refclk groups `pcie_ref_x8/_x4/_x211`, SKU strings
`PCIEX8`/`PCIEX421`) but **no user-facing bifurcation or lane-width setup option**
(ASCII + UTF-16 scans). Lane configuration is the factory `GETV` SKU bytes, not a
BIOS setting.

**EVB device trees** (shipped on the ESP and in `/usr/lib/linux-image-*/cix/`) confirm
how CIX reconfigures width per product — by swapping whole controller configs, never
by splitting: `SKY1-EVB-PCIE_WIDTH_X1/X2/X4` rewrite RC0/RC1 `num-lanes` (1/2/4) and
disable the rest; `PCIEX2/X4/X8/X10/X11` enable different RC subsets for EVB slot
populations. The base `SKY1-EVB` runs all five RCs (x8 included). None contains a
split of the x8 or x4 macro.

## 4. Answer: R1's PCIe capabilities, and what the firmware exposes

**Capabilities (SoC):** 5× PCIe Gen4 root complexes, 16 lanes total (x8+x4+x2+x1+x1),
Cadence HPA controllers, uDSL PHY; x8 controller additionally dual-mode (RC/EP).

**What R1 actually uses:** 8 of 16 lanes, all committed:
- x4 Gen4 → M.2 NVMe (Kingston, training at full 16GT/s x4)
- x2 Gen4 → Wi-Fi slot (MT7922, limited by the endpoint to Gen3 x1)
- x1 Gen4 ×2 → RTL8127 multi-gig NICs (each supports 10M/100M/1G/2.5G/5G/10G base-T; `enp1s0` active at 2.5Gb/s, `enp49s0` no carrier)

**What the firmware exposes** *(about the STOCK firmware configuration — the implementation plan for
changing it is `docs/pcie/bifurcation-impl.md`; "strap-only" means latched from platform data at
probe, and that platform data is source we hold or can fetch)*:
1. **No user-accessible bifurcation exists on R1.** The only split-capable PHY (x211,
   2+1+1) is already fully consumed by Wi-Fi + 2 NICs, and its split is fixed at
   firmware-provision time anyway.
2. The x4 NVMe port **cannot** be split 2×x2: no 2+2 mode exists in the PHY driver
   (only 8 / 4-monolithic / 4-as-2+1+1), the strap encoding has no such value, and
   DLUC/upconfigure is disabled.
3. **CORRECTION (2026-12-20, hardware): the x8 RC is ENABLED and there IS a connector.** The
   earlier claim here — "disabled by SKU byte `GETV(0x0D)=0`, its 8 lanes are not brought out to
   any connector, there is physically nothing to plug into" — is **falsified**: a Tesla V100 dock
   plugged into the board's OCuLink connector enumerates at `c1:00.0` under PRC0 (buses C0–FF,
   ECAM 0x2C000000 live in `/proc/iomem`). `0x0D` is the **RP0 link-status** byte, not a SKU byte
   (`docs/v100/enable-options.md`; `docs/v100/pcie-topology.md:81-82`). What survives of this
   item: **CIX's own EVB never splits the x8, and no x8→x4x4 mode exists** in the PHY driver or
   the strap encoding — and the vendor board doc agrees in four words: the internal "PCIe port" is
   **PCIe 4.0 x8 (does not support bifurcation)**
   (`C:\Projects\minisforum-docs\MS-R1-Docs\PlayBook\MS-R1-BaseGuide.md:87`, summarised in
   `docs/platform/connectors.md`).
    Measured on the live link: the root port `0000:c0:00.0` straps to **x8** (`num-lanes=8`,
    `LnkCap Speed 16GT/s Width x8`) and the link trains `8GT/s x4`. The x4 is the negotiated width
    of one half of the 2-port OCuLink splitter, not a port-width limit, and 8 GT/s is the V100's own
    Gen3 ceiling (the port is Gen4-capable) — see §4a below.
4. **What is actually split (measured 2026-12-20, re-measured this session):** the OCuLink
   connector feeds a **2-port OCuLink splitter** that breaks the board's x8 into **2× x4 OCuLink
   ports**; the V100 dock is in port 0 (inside) and negotiates x4, which is **expected behavior for
   that splitter**, not a fault. **Both physical halves were measured carrying a working 4-lane
   link** (`LnkSta 8GT/s x4`, AER `CESta`/`UESta` clear on the path), so the earlier "port B is
   dead" note is retracted. What the splitter does **not** provide is a second host bridge: the
   strap is a single lane count with no lane offset, and the only multi-controller-on-one-PHY
   structure in the source is the x211 macro (already consumed by Wi-Fi + 2 NICs), so a second GPU
   would need a **different root complex** (PRC1 = the M.2 x4, its own PHY and its own reset —
   `docs/firmware/firmware-menu-diff.md` §4b), subject to the obvious power question (two 250 W
   cards on a board whose slot rails the firmware does not manage). (The
   "M.2 disappears with the V100 present" symptom once attached here was **ours** — a boot failure
   from our own 2026-12-19 bifurcation/lane experiments, misrecorded as a pre-existing
 unrecorded condition; retracted 2026-12-20, see FACTS §8.)

If the goal is "more NVMe on R1": not possible via bifurcation. The only lever the
hardware offers is replacing the Wi-Fi card's slot usage (x2 RC) — but that slot is
wired for the M.2 Wi-Fi form factor and the driver/firmware assume it; repurposing it
is a board-level mod with no firmware support path (the x2 RC's `_STA` and the x211
PHY power domain are bound to the WLAN power sequencer: `WLAN_POWEREN_PCIE`,
`vdd_3v3_pcie` regulator notes in dmesg).

## 5. Source map (where every claim above comes from)

| Claim | Evidence |
|-------|----------|
| Live topology, link states | `scripts/probe_pcie*.sh` output, this repo |
| 5 RCs + gating, GETV mechanism, pinctrl groups | DSDT/SSDT1 decompiled on-box → `ref/acpi/*.dsl` |
| DT lane config, EVB width variants | 27 DTBs from ESP → `ref/dtbs/`, decoded with `scripts/dtb_dump.py` / `dtb_pcie_summary.py` |
| Controller/PHY driver behavior (straps, x211, DLUC, dualmode) | `armbian/linux-cix@cix-6.6-2025q4`: `drivers/pci/controller/cadence/pci-sky1.{c,h}`, `drivers/phy/cix/phy-cix-pcie.c` |
| Upstream direction (6.18) | patch `00305-PCI-sky1-Add-PCIe-host-support-for-CIX-Sky1` (Hans Zhang, Nov 2025); binding `cix,sky1-pcie-host.yaml` in u-boot `dts/upstream` |
| No UEFI bifurcation option | string scan of `ref/extract/.../cix_flash_all2_MGP1WSB_20251115.bin` |
| Corroboration | `bingo1991/lenovo_lacm_mn101_cix_p1_cd8180` (CD8180 dmesg), `1001-sky1-pcie-x2-fix.patch` (rcsu strap addr typo fix) |

Open item: `/dev/mem` is locked down on R1 (strict devmem), so the actual `GETV` bytes
at 0xFFFE0000 could not be read directly; their values are inferred from which ACPI
devices instantiated (sound inference, not a direct read).
