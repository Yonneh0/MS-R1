# V100-Q3-PLAYBOOK — first card-in test of Tesla V100S 32 GB PCIe card (Minisforum OCuLink dock) on MS-R1 (CIX CP8180) running HeyMeco edk2-cix-sky1 2026Q3 firmware

Date: 2026-12-19. Author: v100-plan (delegated by lead). **Board is offline; this playbook was written read-only from local sources. Nothing here has been executed on hardware.** Every claim carries a `path:line` citation or an explicit `[INFERRED]` tag.

---

## 0. Source map and conventions

| Alias | Root | What it is |
|---|---|---|
| `REPO\` | `C:\Projects\MS-R1\ref/q3-research/edk2-cix-sky1\` | HeyMeco/edk2-cix-sky1 clone (HEAD `166f3e4`), the repo that builds the 2026Q3 image: board packages in `edk2-project\`, patch queue in `patches\2026Q3\`, docs in `docs\` |
| `PLAT\` | `C:\Projects\MS-R1\docs/v100/_research\cix-edk2-platforms\` | cixtech/cix_opensource__release__edk2-platforms @ `e5cb70f` "CIX P1 2026Q3 RC2.3 RELEASE" — the pristine SoC/base tree the Q3 image is built on (`docs\architecture.md:8`) |
| `MSR1\` | `C:\Projects\MS-R1\` | project root: `docs/v100/` docs, `docs\platform\known-issues.md` |
| `Q3\` | `ref/q3-research\` | q3-mine's research clone: `edk2-cix-sky1\` (same repo), `cix.config` (vendor kernel config fragment), `wdt-Kconfig` |
| `REF\` | `MSR1\docs/v100/_ref\` | kept references, incl. `kernel-parameters-6.6.txt` |

Layering fact used throughout: the shipped 2026Q3 firmware = `PLAT\` base + `REPO\patches\2026Q3\edk2-platforms\*.patch` applied in order (`docs\architecture.md:203-223`), with board packages from `edk2-project\` (`docs\architecture.md:10-16`). Where base and patched behavior differ, both are cited.

Prior context (all in `MSR1\docs/v100/`): `enable-options.md` (why Q3, ranked options), `pcie-topology.md` (which RC backs the slot), `boot-survival-kit.md` (defensive cmdline, blind-revert, do-not list), `driver-plan.md` (580.x-only driver branch), `volta-capability.md` (card capability), `firmware/FLASH-HISTORY.md` (the 2026Q3 flash + boot-loop incident), `known-issues.md`.

**Precondition.** This playbook assumes the board is *back*: it posts, reaches UEFI setup, and boots Linux (or at least UEFI shell). If the 2026-12-19 boot loop is still live, run the recovery ladder in `firmware/FLASH-HISTORY.md` §7 (recovery ladder) first — the V100 test is meaningless on a board that does not boot.

---

## 1. Fact sheet (what we are testing, and what is already known)

- **Slot → root complex.** The physical x16-length/OCuLink "x8" connector is wired to **PRC0**, the x8 root complex (ctrl-id 0, `pcie@0a010000`, HID `CIXH2020`, _BBN 0xC0, buses **C0–FF**, ECAM 0x2C000000) — `MSR1\docs/v100/pcie-topology.md:9-13`. All five RCs declare the same resource classes (each has ECAM + IO + 32-bit MEM + a 16 GiB 64-bit window, `Dsdt-CdnsPcie.asl:118-180/412-474/689-751/892-958/1104-1170`); what is unique to PRC0 is the x8 width (`num-lanes=8`, `PX8P`, `pinctrl_pcie_x8_rc`), the `0x18_0000_0000` window base where the V100's BAR1 landed (stock 16 GiB 0x18_0000_0000–0x1B_FFFF_FFFF, widened by the Q3 re-flash to 64 GiB 0x18_0000_0000–0x27_FFFF_FFFF, `firmware/FLASH-HISTORY.md` E14), and the only window patch 0010 enlarges — `pcie-topology.md:15-31` (2026-12-25 correction).
- **Port0 is enabled by default.** Both retail and HeyMeco trees set `PcdPcieRootPort0Enable|TRUE` and `PcdPcieRootPort0LaneNum|0x03` (x8) — `MSR1\docs/v100/enable-options.md:16-17`; verified in `edk2-project\Platform\CIX\Sky1\MGP1WSB\MGP1WSB.dsc:371,381`. The base PCD default is FALSE (`Silicon\CIX\Sky1\CixPkg.dec:157`), so the board DSC override is what makes it Enabled.
- **There is no SKU byte.** 0xFFFE000D is byte 0x0D of the RAM-side ARV/GPNV table rebuilt every boot, and 0x0D = **RP0 link-up status** (0 = empty slot, normal) — `enable-options.md:6-20`. PRC0's ACPI `_STA` is gated on that link-status byte: `Platform\CIX\Sky1\Drivers\AcpiSocTables\Dsdt-CdnsPcie.asl:109-117` ("PCIe is only available if PCIe link is up"), offset defined at `Platform\CIX\Sky1\Include\AcpiRamVariable.h:25-29` (`ARV_PCIE_RP_00_LINK_STS_OFFSET 0x0D`).
- **UEFI skips link-down root bridges.** `PciHostBridgeGetRootBridges` skips any bridge whose `PcieLinkUpStatus` is FALSE (`patches\2026Q3\edk2-platforms\0010-Platform-CIX-Sky1-selectable-PCIe-64-bit-MMIO-window.patch:1197-1200`, context of `PLAT`→patched `PciHostBridgeLib.c`; also `enable-options.md:14-15`: "MCFG lacks C0–FF because UEFI skips link-down bridges (PciHostBridgeLib.c:217)"). Consequence: **an untrained link is invisible everywhere** — no ECAM, no setup enumeration, no OS device.
- **Residual risk.** The V100 attempt's boot failure was a PCIe bifurcation / lane-training misconfiguration in our own experiments, not a pre-existing condition. What is genuinely still unknown is behaviour at link training and under load: power delivery (V100 250 W passive through the OCuLink dock, unverified) and the cix#103 AER/strap-failure family. UART remains the correct witness for any real pre-OS failure — `boot-survival-kit.md:34-35`, `known-issues.md:17`.
- **The 2026Q3 firmware changes the SMMU story.** Stock 2026Q3 RC2.3 has `PCIE_SMMU_ENABLE 0` (`Platform\CIX\Sky1\Drivers\AcpiSocTables\CommonDefines.h:35`); patch 0014 flips it to 1, so the shipped Q3 image describes a **SMMUv3 in front of PCIe** in the IORT — `patches\2026Q3\edk2-platforms\0014-Platform-CIX-Sky1-enable-PCIe-SMMU.patch:4-11,24-27` (this is the lead's "SMMU/IORT enablement via PR #2"; the patch file itself carries no PR number). The 2026-12-19 boot loop after flashing Q3 has kernel-generation mismatch as its top suspect precisely because of this plus new ASPM/boot-perf defaults — `firmware/FLASH-HISTORY.md` §7.
- **Card identity (settled).** The card is a **32 GB** Tesla V100 PCIe — the operator's physical inspection; `lspci -vvv -s c1:00.0` reads `Region 1: Memory at 1800000000 (64-bit, prefetchable) [size=32G]`, so BAR1 = 32 GiB and the 32 GiB row of the window table below applies. That BAR1 needs the 64 G "PCIe 64-bit Window" (2026Q3 firmware / patch 0010), not the stock 16 G window.
- **V100 has no Resizable BAR capability (likely).** GV100 predates ReBAR (ReBAR is Ampere-era) [INFERRED — not in local sources; verify: `lspci -vv` shows no "Resizable BAR" capability, or the UEFI-side ReBAR scan in patch 0010 finds cap ID 0x0015 absent]. This matters because firmware Auto mode keys off the ReBAR capability (§2.4).

---

## 2. UEFI setup menu — exact navigation and values (MS-R1 / MGP1WSB, 2026Q3)

### 2.1 Getting in

- Power-on, press **Del or F2** during POST to enter setup — confirmed reachable on this exact board/image: `firmware/FLASH-HISTORY.md` §7 ("setup reachable (F2/Del) = `2026Q3-w20261116`").
- The setup main page is titled **"System Manager"** — `edk2-project\Platform\CIX\Sky1\MGP1WSB\Drivers\SetupManagerDxe\SetupManagerStrings.uni:14` (`STR_SETUP_MENU_TITLE`), form at `SetupManagerVfr.Vfr:37-126`.
- Navigate to **"Soc Configuration"** — `SetupManagerStrings.uni:20`; the goto is shown only when the system-table selector is ACPI (the default): `SetupManagerVfr.Vfr:110-114` gated by `SystemTableVar.SystemTableSelect == 0x00`, and that selector itself is hidden (`suppressif TRUE`, `SetupManagerVfr.Vfr:97-105`), so ACPI is the standing mode.
- **Every PCIe option is `RESET_REQUIRED`** (`PcieConfig.hfr` option lines carry `flags = RESET_REQUIRED`, e.g. `:15-19,52-53,61-64,71-74,91-94,100-108,115-117,136-137,148-152`) — change, then Save & Exit / reboot for anything to take effect. Settings live in the NVRAM variable `PlatformSetupVar` (`SetupManagerVfr.Vfr:22-25`, efivarstore `PLATFORM_SETUP_DATA`).

### 2.2 Identify / enable the dock's root port (Port0)

Path: **System Manager → Soc Configuration → PCIE Configuration → PCI Express X8(Port0)**.

- "PCIE Configuration" is the form title — `PcieConfig.uni:21` (`STR_PCIE_FORM_SET_TITLE "PCIE Configuration"`); goto at `SetupManagerVfr.Vfr:209-211`.
- **Port0 = the dock slot.** Its form title and enable prompt are both **"PCI Express X8(Port0)"** — `PcieConfig.uni:24` (`STR_PCIERP0_OPTIONS_FORM_TITLE`) and `:34` (`STR_PCIE_PROMPT0`); goto `PcieConfig.hfr:24-26`; enable oneof `PcieConfig.hfr:48-54` (`PlatformSetupVar.PcieRpEnable[0]`, Disabled/Enabled, default from `PcdPcieRootPort0Enable`).
- Cross-check that Port0 is PRC0/x8/the OCuLink slot: `pcie-topology.md:9-13` (topology) + `enable-options.md:16-17` (Port0 enabled x8 by default). Do **not** touch Port1–4: Port1 = M.2 NVMe (x4), Port2 = Wi-Fi (x2), Port3/4 = the two RTL8127 NICs (`pcie-topology.md:11-13`). Note the deliberately confusing menu naming: Port3's form says "PCI Express X1_1(Port4)" and Port4's says "PCI Express X1_0(Port3)" — `PcieConfig.uni:27-28,37-38`. Only Port0 matters here.
- Expected default state: **Enabled** (`MGP1WSB.dsc:371`). If it shows Disabled, set Enabled — but note the menu default is already Enabled, and a Disabled port would also explain a missing device (§5.3).

### 2.3 ASPM off (patch 0012 item names)

Inside **PCI Express X8(Port0)** there are two ASPM items (patch 0012 restored the per-port menu that stock CIX 2026Q3 hides — `docs\architecture.md:139-151`; `patches\2026Q3\edk2-platforms\0012-Platform-CIX-Sky1-PcieMenu-manual-ASPM-selection-x4-.patch:7-20,75-106`):

| Menu item (exact string) | Values | Default on this board | Set to |
|---|---|---|---|
| **"ASPM Max Support"** (`PcieConfig.uni:64-69`; `PcieConfig.hfr:87-95`) | Disable / L0s / L1 / L0sL1 | **L1** (`MGP1WSB.dsc:502` `PcdPcieRootPort0MaxAspmSupport\|0x02`; base default also 0x02, `Silicon\CIX\Sky1\CixPkg.dec:181`) | **Disable** |
| **"ASPM"** (`PcieConfig.uni:72-81`; `PcieConfig.hfr:96-110`, options filtered by the Max setting) | Disable / L0s / L1 / L0sL1 | **Disable** (`PcdPcieRootPort0AspmSupport` base default 0x00, `CixPkg.dec:187`; `MGP1WSB.dsc` does not override) | **Disable** (keep) |

Why "ASPM Max Support" is the lever that matters: `AcpiSocDxe` publishes it as the root port's `max-aspm-support` `_DSD` property, and the CIX `pci-sky1` kernel driver **clears L0s (bit 0) and L1 (bit 1) from the root port's Link Capabilities when they are not set**, so the OS can only enable what remains — `docs\architecture.md:141-148`. The per-port "ASPM" value goes into the `aspm` `_DSD` property "which none of those kernels read" (`architecture.md:146-148`) — set it to Disable anyway for consistency. The DSDT path: ARV bytes 0x43–0x47 (max ASPM) and 0x48–0x4C (ASPM) are read at `...\Dsdt-CdnsPcie.asl:101-106` and published at `:195-196` (`max-aspm-support`, `aspm`); offsets at `Platform\CIX\Sky1\Include\AcpiRamVariable.h:79-88`; firmware copies setup values into those ARV bytes via `ConfigData->Pcie.PcieAspm[]` (`patches\...\0010-...patch:71-73`, AcpiSocDxe) from `PlatformSetupVar.PcieAspm[i]` (`Platform\CIX\Sky1\Drivers\PlatformSetupVariableInitDxe\PlatformSetupVariableInitDxe.c:114-115`).

Belt-and-suspenders on the kernel side: this board's cmdline already carries `pcie_aspm=off` (`boot-survival-kit.md:25,45`), and the vendor kernel config has `CONFIG_PCIEASPM_POWERSAVE=y` (`Q3\cix.config:330`). `pcie_aspm=force` is documented to cause lockups — never use (`boot-survival-kit.md:45,103`; `REF\kernel-parameters-6.6.txt:4464-4469`).

### 2.4 PCIe 64-bit MMIO window (patch 0010) — Auto vs manual, and the memory-map math

Menu item: first entry of **PCIE Configuration**, **"PCIe 64-bit Window"** — `PcieConfig.hfr:12-20`, strings `PcieConfig.uni:10-16`. Values: **Auto** (default, `value=0`, `DEFAULT` flag) / **16G (stock)** / **32G** / **64G** / **128G (experimental)**. Help text (`PcieConfig.uni:11`): "Size of the 64-bit MMIO window of the x8 slot. Auto picks the smallest layout that fits the Resizable BAR of the installed card. 32G suits 16 GB GPUs, 64G suits 24 GB GPUs; 128G is experimental. Requires a reboot." (patch 0012 reworded "x8 slot" → "Port0" on x4-slot boards; MS-R1 keeps the x8 wording — `0012-...patch:274-276`).

**The five layouts** (all keep the other four root bridges at stock; only the x8 window grows, upward from its fixed hardware base — `patches\2026Q3\edk2-platforms\0010-Platform-CIX-Sky1-selectable-PCIe-64-bit-MMIO-window.patch:655-726`, `mLayouts[]`):

| Setting | RB0 (x8) base | Size | Window end | Source |
|---|---|---|---|---|
| 16G (stock) | 0x18_0000_0000 | 16 GiB | 0x1B_FFFF_FFFF | patch 0010:679-685 |
| 32G | 0x18_0000_0000 | 32 GiB | 0x1F_FFFF_FFFF | patch 0010:692-698 |
| 64G | 0x18_0000_0000 | 64 GiB | 0x27_FFFF_FFFF | patch 0010:705-711 |
| 128G (experimental) | 0x18_0000_0000 | 128 GiB | 0x37_FFFF_FFFF | patch 0010:719-725 |

Why the base never moves: the root complex decode base is fixed in hardware; relocating bridge 0 was tried and fails completely (card never comes up, integrated graphics taken down with it); growth upward is measured good at least to 0x27_FFFF_FFFF, and nothing else claims 0x1C_0000_0000 upward because DRAM-high does not start until 0x80_0000_0000 — patch 0010:655-666.

**What Auto does** (`ResolveAutoMode`, patch 0010:972-1038): reads each root port's largest Resizable-BAR capability (cap ID 0x0015 walk, `GetFunctionMaxRebarSize`, patch 0010:773-857), then picks the **smallest** of Stock/Large/Huge that houses every port's BAR with ≥ **512 MB headroom** (`PCIE_WINDOW_HEADROOM SIZE_512MB`, patch 0010:460-464; fit test `WindowFitsBar`, patch 0010:737-766: BAR must be size-aligned inside the window and ≥512 MB must remain past it). Auto never selects 128G (patch 0010:1011-1016, 967-970). Fallbacks: no link-state protocol → Stock (patch 0010:986-990); nothing confirmed fits → Huge with a warning (patch 0010:1030-1037).

**The math, per BAR size** (window base 0x18_0000_0000 is 8/16/32-GiB aligned, so `AlignedStart == Base` in every case below):

| BAR1 size | Stock 16G leftover | Large 32G leftover | Huge 64G leftover | Auto picks | Manual recommendation |
|---|---|---|---|---|---|
| 8 GiB | 16−0−8 = **8 GiB ≥ 512 MB → fits** | fits | fits | **Stock 16G** (smallest that fits) | 16G is sufficient; 32G/64G also work, waste address space |
| 16 GiB | 16−0−16 = **0 → fails** (this is exactly the "16 GB BAR fills the window" case, patch 0010:7-11, 675-678) | 32−0−16 = **16 GiB → fits** | fits | **Large 32G** | **32G** |
| 32 GiB | fails (BAR > window) | 32−0−32 = **0 → fails** | 64−0−32 = **32 GiB → fits** | **Huge 64G** | **64G** |

**The V100 caveat that changes the recommendation:** Auto keys off the *Resizable BAR capability*. A GV100/V100 almost certainly has **no ReBAR capability** [INFERRED — see §1 card-identity check]. Then `GetFunctionMaxRebarSize` returns 0 (cap walk finds nothing, patch 0010:802-818), `WindowFitsBar(0)` returns TRUE unconditionally (patch 0010:747-749), and **Auto picks Stock 16G regardless of the actual BAR1 size**. For a fixed 16 GiB BAR1 card that means the BAR must sit at the window base with **zero** room for the bridge window and the device's other BARs inside the 64-bit aperture — the exact situation patch 0010 exists to avoid (patch 0010:7-11: "A Resizable BAR must be aligned to its own size, so a 16 GB BAR can only sit at the window base and leaves no room for the device's other BARs or the bridge window"). Whether UEFI/Linux then fails allocation is board-allocation-logic dependent [INFERRED]; the safe manual choice is therefore:

- **8 GiB BAR1** (task brief): leave **Auto** (= Stock 16G) or set **16G (stock)** — identical outcome, 8 GiB spare.
- **16 GiB BAR1** (the documented V100 case): set **32G** manually. Do not rely on Auto.
- **32 GiB BAR1**: set **64G** manually.
- Never use 128G: it reaches 0x37_FFFF_FFFF, past the highest address confirmed to decode, and Auto deliberately never selects it (patch 0010:713-717, 1011-1016).

**Consistency plumbing (why the setting is boot-global, not per-OS):** the chosen window is published to (a) the UEFI host bridge as MemAbove4G/PMemAbove4G (patch 0010:1153-1182 — note PMemAbove4G aliases it, "so PciBusDxe takes a GPU's large BAR from the prefetchable pool, it follows the window too", patch 0010:1171-1175); (b) ACPI `_CRS` for PCI0–4 and `_INI` for PRC0–4 via ACPI RAM variables 0x4D–0x56 (base/size in 4-GiB units, `ARV_PCIE_MEM64_UNIT_SHIFT 32`), patch 0010:388-410, 102-238, 240-340; (c) the device-tree `ranges` for DT boots, patch 0010:550-607. Summary: `docs\architecture.md:125-137`. "Linux resizes BARs against these windows" — patch 0010:75-77 comment.

### 2.5 Per-port gen / width (exposed? yes)

Inside **PCI Express X8(Port0)** (`PcieConfig.hfr:44-155`):

| Item | Values | Default | Recommendation for V100 |
|---|---|---|---|
| **"PCIe Bandwidth"** (`PcieConfig.uni:40-49`; `hfr:57-65`) | X1 / X2 / X4 / X8 | **X8** (`MGP1WSB.dsc:381` LaneNum 0x03; `CixPkg.dec:163`) | Leave **X8**. Width is strap/firmware-only — the driver exposes no runtime width/bifurcation control, and the strap is a single lane count with no lane offset (`pcie-topology.md:64-66`); DLUC disabled so links train at the strapped width and never renegotiate (`pcie-topology.md:63-65`). |
| **"PCIe Max Speed"** (`PcieConfig.uni:52-62`; `hfr:67-75`) | Gen1 / Gen2 / Gen3 / Gen4 | **Gen4** (`MGP1WSB.dsc:376` 0x03; `CixPkg.dec:175`) | Either is fine: V100 is Gen3-only, so the link negotiates down. Setting **Gen3** explicitly removes one negotiation variable. Measured 2026-12-25 with the docked card: `LnkSta 8GT/s x4` — negotiates down to Gen3 as predicted; width x4 is the dock splitter, not the strap (`pcie-topology.md:50`). |
| "Target Link Speed" | — | — | **Hidden** (`suppressif TRUE`, `hfr:76-86`) — not reachable; ignore. |
| "Max Payload Support" (`hfr:111-118`) | 128/256/512 B | 512 B (`CixPkg.dec:193` 0x02) | Leave. DSDT already advertises max-payload 512 (`pcie-topology.md:28`; `Dsdt-CdnsPcie.asl:194`). |
| "Maximum Read Request" | — | — | Hidden (`hfr:119-130`); ignore. |
| "DTI Support" (`hfr:132-138`) | Disabled/Enabled | Disabled (`CixPkg.dec:223` 0x00) | Leave. |
| **"LinkUp Timeout(ms)"** (`hfr:140-153`, numeric 300–1000, step 10) | 300–1000 | **300** (`CixPkg.dec:240`; `MGP1WSB.dsc` does not override) | Leave at 300 for attempt 1. If the link never comes up with the card seated, raising to 1000 ms is a legitimate second attempt for a slow-training docked card [INFERRED — no local source ties this to the V100 hang; it is a training-timeout lever, nothing more]. |

### 2.6 SMMU Enable — the toggle exists; use it (see §3.4)

Path: **System Manager → Soc Configuration → "SMMU Enable"** (Enabled/Disabled) — `SetupManagerVfr.Vfr:233-239` (MGP1WSB copy), strings `SetupManagerStrings.uni:107-108`: "SMMU Enable" / "Enable or Disable SMMU. **When disabled, IORT without SMMU is exposed to OS.**" Default: **Enabled** (`PcdAcpiSmmuEnable|TRUE`, `Silicon\CIX\Sky1\CixPkg.dec:461`; `MGP1WSB.dsc` does not override). Mechanism: `PlatformSetupVar.SmmuEnable` → `ConfigData->Misc.SmmuEnable` (`PlatformSetupVariableInitDxe.c:221`) → `AcpiSocDxe` uninstalls the no-SMMU table (SIOR) and keeps the SMMU IORT when enabled (`Platform\CIX\Sky1\Drivers\AcpiSocDxe\AcpiSocDxe.c:659-688`), or uninstalls the SMMU IORT and exposes no-SMMU content when disabled (`AcpiSocDxe.c:690-712`).

**Recommendation for the first card-in test: set SMMU Enable = Disabled.** Rationale in §3.4. (Also visible in the same Soc Configuration menu: "Support SPCR" — `SetupManagerVfr.Vfr:221-227`; leave at default, it controls the SPCR serial-console table.)

Note: the **"Platform Configuration"** menu (which contains "SOC Watchdog Timer", `Platform.uni:16-17`, plus over-voltage/device-power/network-stack/restore-AC-power-loss strings, `Platform.uni:14-148`) is **hidden on MS-R1** — the goto is `suppressif TRUE` (`SetupManagerVfr.Vfr:115-119`). This matches the 2026-12-19 finding "no watchdog item found by eye" (`firmware/FLASH-HISTORY.md` §7). Do not waste time looking for it.

### 2.7 Checklist — setup state to leave the board in

- [x] Soc Configuration → PCIE Configuration → **PCIe 64-bit Window**: Auto (8 GiB BAR) / **32G** (16 GiB BAR1) / 64G (32 GiB BAR1) — per §2.4 table. **SET = 64 G (measured 2026-12-20: PRC0 window `0x18_0000_0000–0x27_FFFF_FFFF` = 64 GiB, `/proc/iomem` `CIXH2020:00`; card `Region 1 … [size=32G]`).**
- [x] PCI Express X8(Port0): **Enabled**; Bandwidth **X8**; Max Speed Gen3 or Gen4 (leave default Gen4 acceptable). **Measured 2026-12-20: link is Gen3 x4 and that is correct for this rig** — the OCuLink connector goes through a **2-port splitter = 2× x4**, and the controller's own `c0:00.0 LnkCap` reads `Speed 16GT/s, Width x4` even though DSDT `PRC0` declares `NUML=0x08` (`FACTS.md §2`). **Do not treat x4 as a strap/cable failure.** Width is latched from platform data at probe, so it is *editable* (setup var → GPNV → `_DSD "num-lanes"` → `sky1_pcie_set_strap_pin0`), but one controller carries only one link — getting a second x4 out of the x8 PHY is a separate engineering task, planned in `docs/pcie/bifurcation-impl.md`.
- [ ] Port0 **ASPM Max Support = Disable**; **ASPM = Disable**.
- [ ] Soc Configuration → **SMMU Enable = Disabled** (first-test posture; re-enable only with a firmware-matched kernel, §3.4).
- [ ] LinkUp Timeout 300 (raise to 1000 only on retry, §2.5).
- [ ] Save & Exit (all items are RESET_REQUIRED).

---

## 3. Linux-side prerequisites — the hard way (IORT/SMMU routing)

### 3.1 What the Q3 firmware actually publishes

With patch 0014 applied (the shipped Q3 image), the IORT contains, for PCIe: an **ITS node** (always, for MSI), a **SMMUv3 node** at `SMMU0_BASE` with identifier `PCIE_SMMU_ID = 0` (`...\AcpiSocTables\CommonDefines.h:49`; node built at `...\AcpiSocTables\Iort.aslc:168-199`), and the **RC node whose ID mapping outputs to that SMMU** (`Iort.aslc:223` "maps to SMMU when enabled, else directly to ITS for MSI"; `:248-251`). The SMMU node's own ID map outputs to the ITS node (`Iort.aslc:194-199`), so **MSIs still reach the ITS through the SMMU node** — patch 0014 commit message, `0014-...patch:6-10`. HTTU (HA+HD) is advertised so Linux keeps hardware access-flag/dirty-state updates — `0007-...patch:4-8,23-29,39`. Stock 2026Q3 without the patch: `PCIE_SMMU_ENABLE 0` (`CommonDefines.h:35`), RC maps directly to ITS (`Iort.aslc:250-251`), node count 2 instead of 3 (`Iort.aslc:19-20,58-66`).

### 3.2 What the kernel must do about it

The OS must have an IOMMU driver that binds the IORT-described SMMUv3 — upstream that is `drivers/iommu/arm/arm-smmu-v3/` (arm-smmu-v3), which parses IORT SMMUv3 nodes and probes by MMIO base [INFERRED — kernel-internal, not present in local sources; the local corpus only proves the firmware side]. **The critical local fact:** the vendor kernel config fragment we hold, `Q3\cix.config`, contains **no `CONFIG_ARM_SMMU_V3` line at all** — only `CONFIG_ARM_SMMU_PMU=y` (`Q3\cix.config:429-430`) — while the file is explicitly an overlay ("Cix specific options / overlay configs", `Q3\cix.config:1-3`), so it is **not proof** of what the built 6.6.10-cix kernel contains. Verify on the board before trusting anything:

```sh
zcat /proc/config.gz 2>/dev/null | grep -E 'ARM_SMMU|IOMMU_SUPPORT|IO_PGTABLE' \
  || grep -E 'ARM_SMMU|IOMMU_SUPPORT' /boot/config-$(uname -r)
dmesg | grep -iE 'smmu|iommu'          # did arm-smmu-v3 probe? any faults?
```

If `CONFIG_ARM_SMMU_V3` is not set: the kernel ignores the IORT SMMU nodes, PCIe DMA runs untranslated (no protection, but also no translation faults) — the V100 works without SMMU involvement [INFERRED: standard no-IOMMU-driver behavior]. If it **is** set: the SMMU is live in the DMA path, and the platform's known failure family applies (§3.3).

**Version/quirk landing (the "hard way" answer):** no Sky1-specific arm-smmu-v3 quirk exists in any local source; the only SMMU-platform facts we hold are (a) HTTU advertising fix (`0007`), (b) the PCIe-SMMU enablement itself (`0014`), (c) the documented **C_BAD_STREAMID event-storm** family on this SoC ("SMMU event-storm on this SoC documented broken elsewhere (Neol00 issue #2: C_BAD_STREAMID flood…)", `firmware/FLASH-HISTORY.md` §7), and (d) the vendor kernel predates the 2026Q3 BSP by ~a year (`firmware/FLASH-HISTORY.md` 7, whose wording is that the installed 6.6.10-cix "predates the Q3 BSP by about a year"). Which arm-smmu-v3 release carries which fix for which erratum is **not verifiable locally** — treat "kernel understands the IORT SMMU routing" as an on-board check (§3.2 commands + §4 watch list), not an assumption.

### 3.3 The iommu.passthrough caveat (GPU black-screen)

`iommu.passthrough=1` makes DMA bypass the IOMMU by default — `REF\kernel-parameters-6.6.txt:2238-2245` ("1 - Bypass the IOMMU for DMA"). The local record of the hazard: on Orange Pi 6 Plus (same SoC family), the SMMU fix `iommu.passthrough=1` produced a **black screen because the GPU is also behind the SMMU** — `firmware/FLASH-HISTORY.md` §7 ("orangepi-6plus-cix-sky1-smmu-fix: `iommu.passthrough=1` → black screen — GPU also behind SMMU"). On MS-R1 the topology differs — the integrated GPU/HD-audio "lack IOMMU groups" (`known-issues.md:8`, cix-linux#70) — so whether passthrough blackscreens *this* board's display path is **unverified** [INFERRED]; the V100 itself is headless anyway (`volta-capability.md:65-66`: "V100 has NO display outputs — pure compute card"). Rule: treat passthrough as a **last-tier** experiment on a non-default GRUB entry, and watch the integrated display, not the V100. Also note already tried `iommu.passthrough=1` (×2 variants) against the 2026-12-19 boot loop with **no change** (`firmware/FLASH-HISTORY.md` §7) — so passthrough is not a universal cure on this board.

### 3.4 Should SMMU be setup-disabled instead? — Yes, for the first test

A toggle exists (§2.6): **SMMU Enable = Disabled** makes firmware expose the IORT *without* SMMU (`AcpiSocDxe.c:690-712`; `SetupManagerStrings.uni:108`). Reasons to prefer it for the first card-in run:

1. It removes the newest variable: the Q3 image's PCIe-SMMU-in-IORT is the prime suspect of the 2026-12-19 boot loop together with the year-old kernel (`firmware/FLASH-HISTORY.md` §7, suspect H1 "HIGH").
2. The V100 compute workload needs no DMA isolation; nothing in the plan uses VFIO/passthrough of the device.
3. It is firmware-side, so it works even if the kernel's arm-smmu-v3 state is unknown (§3.2).

Trade-offs to record, not to skip: disabling exposes **no SMMU at all** — the MM-hub SMMUs (DPU/NPU/ISP/CSI behind `MmSmmuNode`, `Iort.aslc:303-411`, enabled by `MM_HUB_SMMU_ENABLE 1`, `CommonDefines.h:36`) also drop out of the OS view [INFERRED consequence of `AcpiSocDxe.c:690-712` exposing the no-SMMU table; the board's DPU/NPU drivers currently run with those SMMUs exposed under factory firmware — re-test display/NPU function after changing this toggle]. If the board must keep MM-hub SMMUs exposed, the alternative is: keep SMMU Enable = Enabled **and** run a firmware-matched kernel (the q3-kernel agent's `Q3-KERNEL-PATHS.md` — **in-repo, consolidated into `docs/platform/kernel-upgrade.md`**, referenced at `d1510e5^:docs/firmware/flash-event-2026-12-19.md:20` (git object)), accepting the event-storm risk.

### 3.5 Kernel cmdline (one tier at a time, non-default GRUB entry)

From `boot-survival-kit.md:37-49` (table) and `_ref/kernel-parameters-6.6.txt`:

- Keep `pcie_aspm=off` (already present, `boot-survival-kit.md:25`).
- `pci=noaer` — first AER-suspect lever (`boot-survival-kit.md:43`; param at `REF\kernel-parameters-6.6.txt:4277`; requires `CONFIG_PCIEAER`, check `/boot/config-$(uname -r)`, `boot-survival-kit.md:55`).
- `pcie_ports=native` — alternative branch, **instead of** `pci=noaer` (`boot-survival-kit.md:44`; `REF\kernel-parameters-6.6.txt:4470-4478`).
- `pci=realloc` — if BAR allocation fails for the big BAR (`boot-survival-kit.md:47`; `REF\kernel-parameters-6.6.txt:4431-4437`).
- `iommu.passthrough=1` — §3.3 caveat; last tier.
- `pci=nomsi` / `pcie_pme=nomsi` — last resort for interrupt-storm hangs (`boot-survival-kit.md:48-49`).
- Do **not** rely on `pci=assign-busses` / `pci=nocrs` — documented [X86], likely no-ops on arm64 (`boot-survival-kit.md:51-54`; `REF\kernel-parameters-6.6.txt:4330`).
- Never `pcie_aspm=force` (`boot-survival-kit.md:45,103`).
- Method: add a **new** GRUB menuentry, keep the existing default with short timeout; never edit the default in place; physical revert = unplug the card (`boot-survival-kit.md:57-74`).

### 3.6 Driver prerequisite (pointer)

Only after enumeration is proven: install the **proprietary 580.x** branch (`.run`, aarch64; 580.159.03 pinned; open modules cannot drive Volta; apt repos carry only 590+) — `driver-plan.md:11-22,29-43,58-62,64-74`; order of operations `driver-plan.md:126-140` (firmware exposes slot → `lspci` sees `10de` → then driver). Headless: `nvidia.ko` + `nvidia-uvm` only, skip nvidia-drm/modeset, run `nvidia-persistenced` (`volta-capability.md:65-68`).

---

## 4. First card-in cold boot — runbook

### 4.0 Preconditions (card OUT first)

1. Board boots clean **without** the card (proven-good baseline; record `cat /proc/cmdline`, `lspci -tv`, `dmesg | grep -iE 'pcie|aer|smmu'`, GRUB state, ESP listing — `boot-survival-kit.md:21-24`).
2. Serial/UART attached and capturing **before** power-on — "the ONLY forensic channel for a pre-OS hang" (`boot-survival-kit.md:34-35`); hangs are silent on this kernel ("Hard watchdog permanently disabled … serial console is the witness", `known-issues.md:17`). The Q3 build defaults the console preference to **serial** and publishes SPCR (`patches\2026Q3\edk2\0005-EmbeddedPkg-ConsolePrefDxe-default-to-serial.patch:4-10`; SPCR toggle "Support SPCR" at `SetupManagerVfr.Vfr:221-227`). Baud/flow settings: not in local sources [INFERRED: CIX EVB convention 115200 8N1 — confirm against the board's debug-connector doc].
3. A UEFI Shell is available for pre-OS checks: the board ships one (`FS0:\EFI\UPD>` prompt observed 2026-12-19, `firmware/FLASH-HISTORY.md` §7). Shell command syntax below is standard EDK2 ShellPkg [INFERRED for exact flags — no ShellPkg source locally]; the board's own hard-won rule: **EDK2 Shell is single-line commands only**, no `if exist … ( … ) else` blocks (`firmware/FLASH-HISTORY.md` §7).
4. Card identity confirmed (§1): actual BAR1 size recorded; aux-power connector type and rating known; OCuLink cable rated for the link; PERST#/refclk wiring sane — "a bad cable alone can hang training" (`boot-survival-kit.md:30-33`). **Vendor I/O inventory is now on disk** (`docs/platform/connectors.md`): the board carries one internal **PCIe 4.0 x8** socket (no bifurcation) and one **"U.2 power" 12 V** connector, and takes **19 V / 5.5×2.5 mm** at the barrel. Minisforum's own port tables list **no OCuLink receptacle**, so what remains unknown here is the dock-side plug and its current rating; the board's spare 12 V rail is the first thing to check against it.
5. Power/cooling ready: 250 W TDP **passive** card — directed airflow + correct aux power **before first spin** (`boot-survival-kit.md:30-31`); V100 aux-power path on this dock is explicitly unverified (`enable-options.md:55-56,62-63`).

### 4.1 Power and cabling order (cold boot only)

1. Board **powered off** (AC connected). Seat the V100 in the dock; connect OCuLink to the board's x8/OCuLink connector; connect the dock's aux power.
2. Power the dock/PSU so dock rails are live **before** board power-on [INFERRED ordering rationale: the slot's power-on is firmware/GPIO-controlled — PRC0 `_CRS` references `PCIE_X8_VCC_REGULATOR` and a PWON power-on method via MSK0@0x0A00020, `pcie-topology.md:23-25`; `Dsdt-CdnsPcie.asl:200-201,236` — so the board must be able to see stable rails when it releases PERST#; no local source proves the exact required sequence, this is the conservative order].
3. Board AC → power button. Note: **EC will not restore power after AC loss without a power-key press** or the internal auto-power-on switch (`known-issues.md:16`) — after any AC pull, press power.
4. **Cold boot only — no hot-plug.** The slot's `_STA` is link-up gated (`Dsdt-CdnsPcie.asl:109-117`) and the whole failure history is cold-boot history; treat hot-plug as unsupported [INFERRED: PciBusDxe has hotplug scaffolding (`Platform\CIX\Sky1\Drivers\Pci\PciBusDxe\PciHotPlugSupp*.c`) but nothing local validates slot hot-plug, and the pre-OS hang risk makes it contraindicated].

### 4.2 What to watch, in order

**A. Serial console from power-on.** Expected: BL1/BL2 → UEFI → (setup if entered) → GRUB → kernel. The image carries retail-extracted BL1/BL2 so the boot chain matches retail (`enable-options.md:34-35`; retail boards only start the `fb3f60e4…` chain, `docs\architecture.md:69-72`). Any silence or halt point = capture it verbatim; that capture is the primary evidence for the pre-OS hang question (`enable-options.md:59-60`).

**B. UEFI stage (if reachable).** Enter shell; run:

```
pci            # list all PCI devices; look for vendor 10de on bus C0-FF
devtree        # device-tree/handle view: is a child hung off the x8 root bridge?
```

- `10de:xxxx` visible behind bus **C0–FF** → port enumerated; note the B/D/F for Linux steps.
- Nothing on C0–FF → either the link never trained (root bridge skipped at `PciHostBridgeLib`, §5.3) or enumeration dropped it (§5.1). Distinguish: if **no C0–FF entries at all**, the bridge itself was skipped (link-down or resource-skip); if the root port is present but no endpoint, the endpoint failed BAR/enum.
- `dmpstore dump-type*` — lists leftover Linux crash-dump UEFI variables [flag/wildcard syntax INFERRED]; relevant only after crash loops (§5.5).

**C. Linux stage (if it boots).** Watch loop and greps:

```sh
# enumeration watch (first ~2 min)
for i in $(seq 1 60); do lspci -nn | grep -qiE '10de|nvidia' && { echo FOUND; break; }; sleep 2; done
lspci -tv                                  # hierarchy: expect 10de endpoint under the x8 RC (buses C0-FF)
lspci -nnk | grep -A3 -iE '10de|nvidia'   # driver binding state
BDF=$(lspci -nn | awk '/10de/{print $1; exit}')
lspci -vvv -s "$BDF"                      # LnkCap/LnkSta (speed+width), Region sizes, Resizable BAR presence
dmesg | grep -iE 'pcie|pcieport|aer|smmu|arm-smmu|10de|nvidia|nvrm|BAR|resource'
dmesg -w | grep -iE 'aer|smmu|pcie'       # live storm watch during load
ls -la /sys/fs/pstore/                    # console-ramoops-*, dmesg-ramoops-* after any crash
cat /proc/cmdline                         # confirm the intended test entry's options
```

Expected-signature references: `10de` Volta endpoint behind the x8 RC on buses C0–FF (`boot-survival-kit.md:93-94`); AER watch even on "successful" boots (`boot-survival-kit.md:95`); pstore precedent on this board (`known-issues.md:11`, trace kept at `evidence/pstore/pstore-oops-dec18.txt`); ramoops region 0x83d00000+0xa0000 (`...\AcpiSocTables\CommonDefines.h:31-32`); UEFI-side crash-dump vars `dump-type*` under LINUX_EFI_CRASH_GUID, auto-swept below 50% free store (`patches\2026Q3\edk2-platforms\0008-Platform-CIX-Sky1-PlatformBootManagerLib-sweep-Linux.patch:4-12,101,107-111`).

**D. If the driver stage is reached** (only after §4.2-C is clean): install per `driver-plan.md` (§3.6), then `nvidia-smi` must show the full VRAM (`volta-capability.md:65-68` headless notes; ECC on by default, `nvidia-smi -q -d ECC`).

### 4.3 Abort criteria (stop, capture, pull)

| Observation | Meaning | Action |
|---|---|---|
| No serial output at all from power-on | BL-stage or UART-path failure, not PCIe | Power-cycle; re-check UART; if public-BL1 silence recurs, note `docs\architecture.md:69-72` (retail chain requirement) — but our image carries retail BL1/BL2 (`enable-options.md:34-35`), so suspect cabling/UART first [INFERRED] |
| Reset loop with ~90–120 s period, card in; clean card-out | Pre-OS PCIe init/training hang — the global boot watchdog (90 s, unconditional SoC reset, armed at DXE entry, disarmed at ReadyToBoot) is firing: `0004-...patch:4-8,18-24` | **Abort.** Capture UART. This is the known unexplained failure (`enable-options.md:33,59-60`; hypothesis `pcie-topology.md:46-50`). Do not retry blindly; the 2026Q3 image did not remove it (`enable-options.md:33` "hang-with-card cause still unexplained") |
| Freezes solid after POST/GRUB (no reset) | Hang post-ReadyToBoot — boot WDT is disarmed by then (`0004-...patch:18-19`) | Manual power off (power button; EC needs key press after AC loss, `known-issues.md:16`). Capture serial + pstore next boot |
| UEFI shell: no `10de` behind C0–FF after 60 s | Link did not train, or bridge skipped (§5.1/§5.3) | One retry with setup changes per §5.1/§5.3 levers (window manual value, LinkUp Timeout 1000); if still absent → abort, pull card |
| Linux: AER storm / repeated correctable-uncorrectable spam | cix#103 family (`boot-survival-kit.md:43`) | Reboot into `pci=noaer` test entry; if stable, collect data, then decide |
| Linux: SMMU faults / C_BAD_STREAMID / boot loop with SMMU enabled | §3.2/§3.4 failure family (`firmware/FLASH-HISTORY.md` §7) | Reboot with **SMMU Enable = Disabled** in setup; if still looping, the loop is not SMMU — fall back to `firmware/FLASH-HISTORY.md` §7 recovery ladder |
| Black screen on integrated display after `iommu.passthrough=1` | OPI6+ precedent (`firmware/FLASH-HISTORY.md` §7) | Revert to default entry (blind-revert property, `boot-survival-kit.md:66-69`); do not chase passthrough on this board |
| Any hang, any reason | — | **Pull-the-card escape** (§4.4) |

### 4.4 Pull-the-card escape (always available)

Power off → disconnect OCuLink + dock power → cold-boot card-out. "Physical revert always exists: unplug the OCuLink card → board boots clean (proven baseline)" (`boot-survival-kit.md:74`; also `driver-plan.md:122`). Reseat cold only; record what the serial console showed before pulling — that capture is the deliverable of a failed attempt.

---

## 5. Known Q3 failure modes (and how to detect each pre-OS)

### 5.1 Root-bridge skip on BAR allocation failure (patch 0009 family)

Mechanism: every endpoint I/O BAR is submitted as a resource request; if allocation for a root bridge fails, `PciHostBridgeResourceAllocator` **skips that entire root bridge** and all its devices vanish from UEFI — `docs\architecture.md:169-175`; code: `IsRootBridgeResourceSatisfied` at `Platform\CIX\Sky1\Drivers\Pci\PciBusDxe\PciLib.c:466`, skip path with console messages "PciBus: skip RootBridge [%02x] because proposed resources are unavailable" / "…due to unsatisfied resources" at `PciLib.c:943-952` [INFERRED: DEBUG-level messages may be compiled out of release builds — do not rely on seeing them]. Patch 0009's fix keeps a placeholder I/O window starting at 0x1000 so allocation succeeds and the bridge stays enumerated — `0009-...patch:7-19,30-48` (commit msg: reporting the window absent makes PciBus skip the whole root bridge, "hiding all of its devices, for example an RTL8126 NIC and with it PXE"; diff: `Bridge->Io.Base = 0x1000`). Pre-0009 behavior also allowed a legacy I/O BAR at CPU physical address 0 with I/O decode enabled → garbage/fault on discrete-GPU legacy BARs (`0009-...patch:7-9`; `architecture.md:160-168`).

**Detect from UEFI before OS:** the setup menu has **no enumeration view** — `PcieConfig.hfr:1-594` contains only varid oneof/numeric controls, no device list [verified by full read]. Use the shell: `pci` (look for `10de` behind C0–FF) and `devtree`. If the root bridge was skipped, **no devices appear on C0–FF at all**. If the port enumerates but BARs failed, the endpoint may be absent or unassigned — `pci -v` [flag INFERRED] shows BAR state. Mitigation levers, in order: manual 64-bit window value (§2.4 — gives the big BAR headroom), then `pci=realloc` at the Linux tier (`boot-survival-kit.md:47`).

### 5.2 Legacy I/O BAR at address 0 (pre-patch-0009 behavior)

Fixed by 0009 on Q3 (`0009-...patch:46`: `Bridge->Io.Base = 0x1000`). If a discrete GPU's legacy BAR ever lands below 0x1000 on this firmware, the patch is not in the image — verify the image is the patched Q3 build before debugging anything else.

### 5.3 Link-down → root bridge never constructed

`PciHostBridgeGetRootBridges` skips bridges with `PcieLinkUpStatus == FALSE` (patch 0010 context, `0010-...patch:1197-1200`; `enable-options.md:14-15`). Linux side: PRC0/PCP0/PCI0 `_STA` all gated on the ARV 0x0D link-status byte (`Dsdt-CdnsPcie.asl:109-117,271-273`; `pcie-topology.md:36-43` — the corrected reading: 0x0D is link status, **not** a SKU byte, `enable-options.md:6-20`). Detection: shell `pci` shows **no C0–FF bus at all**; Linux shows no `CIXH2020:00` platform device and no 0x2C000000 in `/proc/iomem` (`pcie-topology.md:39`). Causes to check in order: Port0 enabled in setup (§2.2); cable/PERST/refclk (`boot-survival-kit.md:32-33`); strap/width family (cix#103, `pcie-topology.md:62-66`); LinkUp Timeout raise (§2.5).

### 5.4 SMMU event storm / boot loop (the 2026-12-19 class)

Q3 enables PCIe SMMU in IORT (patch 0014) + new ASPM/boot-perf defaults; the 6.6.10-cix kernel predates the Q3 BSP by ~a year; SMMU event storms (C_BAD_STREAMID) are a documented family on this SoC — `firmware/FLASH-HISTORY.md` §7. Detection: boot loop with reset shortly after kernel start; `dmesg`/pstore SMMU faults; cmdline tests (iommu.passthrough ×2, nomodeset, panic=-1) already shown ineffective for that loop (`firmware/FLASH-HISTORY.md` §7). Lever: **SMMU Enable = Disabled** (§2.6/§3.4) or firmware-matched kernel. Global boot WDT is exonerated for post-ReadyToBoot loops (disarmed at ReadyToBoot, `firmware/FLASH-HISTORY.md` §7; `0004-...patch:18-19`).

### 5.5 pstore / variable-store fill

Linux efi-pstore writes `dump-type*` variables under LINUX_EFI_CRASH_GUID; if the OS never drains them the SPI variable store fills, SetVariable starts failing, boot slows — `0008-...patch:4-12`. Q3 sweeps them automatically below 50% free (`PstoreSweeper.c` in `0008-...patch:76-378`, threshold `:101`, GUID+prefix `:107-111`). Check after any crash-loop session: `/sys/fs/pstore/` and shell `dmpstore dump-type*` [syntax INFERRED].

### 5.6 Adjacent known issue (not the dock, listed for completeness)

PRC1 (M.2, x4) bus-range `_DSD`/`_CRS` mismatch 0x90–0xBF vs 0x90–0xAF — fixed by patch 0006 (`0006-...patch:4-7,18-25`). Does not affect Port0; relevant only if M.2 devices misbehave during the test window.

---

## 6. Verdict

Expected values, computed from the topology notes: RC is Gen4-capable (`max-link-speed=4`, `num-lanes=8` in DSDT `_DSD` — `pcie-topology.md:26-27`; `...\Dsdt-CdnsPcie.asl:188-189`), the V100 is Gen3 **and sits behind the board's 2-port OCuLink splitter**, so the negotiated link is **Gen3 x4 ≈ 3.94 GB/s raw / ~3.4 GB/s effective** (projection). A direct, unsplitted x8 connection would be ≈ 7.88 GB/s raw (8 lanes × 8 GT/s × 128b/130b ÷ 8 = 7.877 GB/s [computed]). Working acceptance bar (2026-12-19; origin via lead-relay only — unresolved or replace): **usable = sustained ≥ Gen3 x4 (~3.5 GB/s)** is the working floor (projection, not measured on this card); the realized x4 link meets it only for weights-resident configs. Stream math for the 20.5 GB model at x4: ~5.5 s one-time load (`enable-options.md:80`).

| # | Check | Command / source | Expected | Actual | Pass? |
|---|---|---|---|---|---|
| 1 | Setup state recorded | photos of §2.7 items | matches checklist | *no setup-photo record in the repo* | — |
| 2 | UEFI enumerates card | shell `pci`: `10de` on bus C0–FF | present | *no UEFI-shell enumeration record in the repo* | — |
| 3 | Linux enumerates card | `lspci -nn \| grep 10de` | present, driver `nvidia` after §3.6 | present; GPU on `nvidia` at its BDF (`bifurcation-impl.md` §0) | ✅ |
| 4 | Link speed | `lspci -vvv -s $BDF` → LnkSta Speed | **8 GT/s (Gen3)**; 16/5/2.5 = degraded → investigate | 8 GT/s (`bifurcation-impl.md` §0: `LnkSta: Speed 8GT/s`) | ✅ |
| 5 | Link width | LnkSta Width | **x4 expected on this rig** (2-port OCuLink splitter on PRC0; `FACTS.md §2`). On a rig without the splitter, expect x8; x2/x1 = strap/cable issue → §5.3 levers | x4 — one half of the 2-port splitter (`bifurcation-impl.md` §0; `FACTS.md` §2) | ✅ |
| 6 | Raw bandwidth | computed from #4/#5 | **≈3.9 GB/s** (Gen3 x4, dock splitter) | ≈3.94 GB/s raw, computed from the measured 8 GT/s × 4 (this section's math) | ✅ (computed) |
| 7 | Acceptance bar | sustained transfer test (e.g. model stream, `enable-options.md:80`) | ≥3.5 GB/s (Gen3 x4 floor); ~2.6 s for 20.5 GB at x8 | *never measured — no sustained-transfer run exists in the repo* | — |
| 8 | AER clean | `dmesg \| grep -i aer` over 30-min soak + load | zero correctable/uncorrectable storms (`boot-survival-kit.md:95`) | AER `CESta`/`UESta` clear on the path (`bifurcation-impl.md` §0; `FACTS.md` §2) | ✅ |
| 9 | SMMU state | `dmesg \| grep -i smmu`; setup toggle state | no C_BAD_STREAMID/stage-1 faults; or SMMU disabled by design (§3.4) | *no SMMU-state record for this test in the repo* | — |
| 10 | BAR1 mapped | `lspci -vvv` Region 1 size + address | full VRAM size, inside the §2.4 window (0x18_0000_0000 base) | ✅ `Region 1: Memory at 1800000000 (64-bit, prefetchable) [disabled] [size=32G]` (2026-12-20) — `[disabled]` is decode-off with no driver bound, **not** an allocation failure | ✅ |
| 11 | Driver | `nvidia-smi` | full VRAM visible, ECC state noted (`volta-capability.md:67-68`) — the bar's intent: the card fully functional under the stock driver. **Unreachable on this host:** the driver stack does not initialise — no `/dev/nvidia*` service, `nvidia-smi -L` lists no device (blocker owned by `arm64-nvidia-bringup.md` §2) | blocked — no `nvidia-smi` output exists | unproven, not failed |
| 12 | No regressions | card-out boot still clean; display/NPU OK after SMMU toggle | yes | *no card-out / display / NPU regression record in the repo* | — |

**Verdict:** firmware-side checks pass on measurement — link 8 GT/s × 4, AER clear, BAR1 32 GiB mapped; the ≥3.5 GB/s sustained bar (row 7) was never measured and the driver bar (row 11) is unreachable on this host, so no overall PASS/FAIL is recorded.

Record back into: `firmware/FLASH-HISTORY.md` §7 ("To record once resolved" list), `enable-options.md` (unknowns a–e, `:58-63`), `pcie-topology.md` (open items, `:78-79`), `known-issues.md`.

---

## 7. One-paragraph summary of the decision logic

The slot is PRC0/Port0, enabled by default, gated only by link-up status (§1, §2.2). The two firmware blockers the Q3 image removes are the 16 GiB window that cannot house a 16 GiB BAR (patch 0010 — set the window manually to 32G for a 16 GiB BAR1 card because Auto keys off a Resizable-BAR capability a GV100 likely lacks, §2.4) and the I/O-window root-bridge drop (patch 0009, §5.1). The newest risk the Q3 image *adds* is the PCIe SMMU in the IORT (patch 0014) meeting a year-old vendor kernel — the prime suspect of the 2026-12-19 boot loop — so the first card-in test runs with **SMMU Enable = Disabled** (§3.4), ASPM forced off at both firmware and kernel level (§2.3), a non-default GRUB entry with the defensive cmdline (§3.5), serial attached from the first power-on (§4.0), and the pull-the-card escape always one power-cycle away (§4.4). Success = `10de` endpoint at Gen3 x4 (the dock splitter's ceiling; ≈3.9 GB/s raw / ~3.4 GB/s effective), ≥3.5 GB/s sustained, zero AER/SMMU storms, full BAR1 mapped (§6).
