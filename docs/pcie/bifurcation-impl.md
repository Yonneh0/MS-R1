# BIFURCATION-IMPL — making PRC0 host two x4 links (2× V100) on MS-R1

Status: **plan, 2026-12-20.** This supersedes the "strap-only → cannot be changed" verdict in
`docs/pcie/bifurcation.md §4`, which is an accurate description of the **stock firmware's
configuration**, not a property of the silicon. Width is strap-only means "latched once from
platform data at probe" — and platform data is source we can edit.

**The 2026Q3 source is now fully checked out** (see §3): the `edk2-platforms` submodule — CIX
2026Q3 RC2.3, the SoC layer — was pinned but never initialized in our clone. My earlier note that
the decisive layer was "missing" was wrong; it is present and read through for the PCIe path.

Owner: lead. Not blocking `task-1` (driver) or `task-2` (llama.cpp/CUDA): both run on the
single-x4 V100 regardless of what is decided here.

---

## 0. What is measured, not inferred (2026-12-20, Q3 firmware, live board)

| observation | value | source |
|---|---|---|
| root port capability | `c0:00.0 LnkCap: Speed 16GT/s, **Width x8**` | `lspci -vvv` |
| negotiated link | `LnkSta: Speed 8GT/s, Width x4` (V100 trains, endpoint x16-capable) | `lspci -vvv` |
| ACPI lane description | `Device (PRC0) { Name (NUML, 0x08) … }` | `/root/acpi/DSDT-q3-live-20261220.dsl:5986` |
| NUML is **recomputed at boot** | `NUML = Local1` | same file `:6017` (`_INI`) |
| property the OS reads | `_DSD` `"num-lanes"` (and `"max-link-speed"`) | same file `:6217-6224` |
| physical rig | OCuLink → **2-port splitter → 2× x4**, ports the operator labels **0 (inside)** and **1 (outside)**. **Both halves carry a working 4-lane link**: with the V100 on port 0 the port reads `LnkSta: Speed 8GT/s, Width x4` with AER `CESta`/`UESta` entirely clear and the GPU on `nvidia` at the same BDF — identical to port 1, so the inherited "port B dead" claim is **retracted**. The two halves are still indistinguishable *by read* (`LnkSta` gives width only, `cix-pcie-phy` prints `num_lanes`, a count and not an offset), so the operator's physical label is the identifier | `make pcie-link; make pcie-strap` |

Whether software can identify *which* half is trained — the gap the last row leaves open — is
analysed in [`LANE-STATUS-READ.md`](LANE-STATUS-READ.md): no devmem-able lane-status register exists
in the mirrored source, but UEFI `PcieInitDxe` prints the negotiated lane map and lane-reversal
state at boot.

*(2026-12-25 audit note: the `LnkCap Width x8` row above is the DT-boot / NUML=8 state. On a Q3/ACPI
boot the NUML recomputation (`_INI`) can resolve to 4 and the controller then reads `LnkCap Width x4`
— `FACTS.md` §2, 2026-12-23 measurement. The splitter explanation for the negotiated x4 holds in the
x8 state; in the x4 state the strap itself is x4. Measure per mode; do not mix them up.)*

**Firmware and the strap both describe 8 lanes** (`NUML = 0x08`; `PcdPcieRootPort0LaneNum = 0x03`
→ X8), and the root port presents **x8** (`LnkCap Width x8`). The negotiated link is **x4** because
that is one half of the 2-port splitter, not a controller limit. The strap value reaches silicon:

```
PcdPcieRootPort0LaneNum  (MGP1WSB.dsc:381, 0x03 = X8 at build time)
  → PlatformSetupVar.PcieWidth[0]        PlatformSetupVariableInitDxe.c:350-394
  → GPNV / ARV RAM table byte            AcpiSocDxe.c:829-833  (ARV_PCIE_RP_0x_BANDWITCH)
  → DSDT _INI: NUML = Local1             Dsdt-CdnsPcie.asl:43-63
  → _DSD "num-lanes"                     (live DSDT:6223)
  → sky1_pcie_parse_num_lanes()          armbian/linux-cix drivers/pci/controller/cadence/pci-sky1.c
  → sky1_pcie_get_max_lane_count()       {8→3, 4→2, 2→1, 1→0}
  → sky1_pcie_set_strap_pin0()           writes PHY strap  ← SILICON, from platform data
```

### Correction to `docs/firmware/firmware-menu-diff.md §4a`
That analysis concluded *"the selected width never touches the PHY … it is an ACPI description of
lane count shown to the OS"*. Half right: **EDK2 itself** does not reprogram the serdes. But the
**vendor kernel does**, from exactly that property, at controller probe. Independent confirmation
from outside this repo — cix-linux-main **PR #112** commit text: *"the firmware puts the x2 port …
(DSDT PX2P.NUML **from a setup variable**) at one lane"*, and its `else` branch is reached because
*"`pcie_phy_common_init()` has register sequences for x8, x4 and the x2/x1/x1 split"*. So the
setup variable → NUML → PHY path is real end to end, and `phy-cix-pcie.c` writes PHY register
sequences selected by it.

**Therefore: bifurcation is a firmware/software authoring problem, not a locked door.** What is
actually hard is stated in §1.

---

## 1. The genuine obstacle (one controller = one link)

* The strap field is a **single** 3-bit lane count per controller (`{8,4,2,1}`). It carries **no
  lane offset** and **no per-half control** — a controller cannot be told "4 lanes starting at
  lane 4".
* `phy-cix-pcie.c: pcie_phy_common_init()` dispatches on **total PHY lanes** and ships exactly two
  register sequences: the x8 one, and `pcie_x211` (the 4-lane macro's 2+1+1 split). Anything else
  hits `else → "Invalid Phy Config"`.
* So an x8→**4+4** split needs two things we do not have today:
  1. a **second controller instance bound to the upper half of `PX8P`** (`pcie_phy@0a020000`) —
     i.e. a controller↔PHY-lane-group mapping that may or may not exist in silicon; and
  2. a **PHY register sequence for that partition**, which is vendor register knowledge.
* The x211 macro proves multi-controller-on-one-PHY is an architectural reality on Sky1 (PRC2/3/4
  share one 4-lane macro), so the *pattern* exists. The probe path prints it directly, one line per
  macro with its lane and controller counts: `dmesg | grep cix-pcie-phy` yields
  `a020000.pcie_phy: nsubnodes = 1, num_lanes = 8` (the PRC0 slot), `a080000…num_lanes = 4`, and
  `a0f0000.pcie_phy: nsubnodes = 3, num_lanes = 4` — three controllers on one 4-lane macro. Whether
  `PX8P` can be partitioned is the open question: nothing in the source we hold answers it, and no
  runtime read does either, because `num_lanes` is a count, not a lane offset.

---

## 2. Ranked paths to a second V100

**A. Put GPU #2 on PRC1 / `PX4P` (the M.2 x4) — set aside by operator preference; never tested.**
An M.2→OCuLink adapter is **not acceptable** on this rig (operator ruling, 2026-12-20); the
sanctioned second-card path is the existing PRC0 splitter plus docks (see §0 physical rig row and
FACTS §2). For the record: PRC1 is a Gen4 x4 root complex, and a V100 on it would negotiate
**Gen3 x4 ≈ 3.94 GB/s raw** (the V100 is a Gen3 endpoint) — the same per-card bandwidth as the
current splitter half. This path was reasoned about, never tested on this board. The engineering
analysis below is kept as evidence of why it was considered; it is set aside by the ruling above.
Historical gate notes (superseded): the once-cited symptom **"M.2 disappears when the V100 is
present"** was **ours** (a boot failure from our own 2026-12-19 bifurcation/lane experiments,
misrecorded as pre-existing and unrecorded; retracted, see FACTS §8). The 2×250 W rail
question (`firmware-menu-diff.md` §4d/§4e) remains a real pre-condition for **any** second card.

**B. Patch `PX8P` to partition 4+4 — the actual "fix the BIOS" goal. Assessment after reading the
2026Q3 tree: the PHY-partition authoring is closed-source (an implementation cost), not a hardware
impossibility.** The ACPI side is
*expressible* (host bridge = pure data: `sky1,pcie-ctrl-id`, `cdns,pcie-phy` by path, width/speed
from the GPNV byte) and `edk2-project` shadows any CIX file via `PACKAGES_PATH`. But:
`ConfigParamsDataBlockLib.c:516-520` is the firmware's own capability model — **Port0 max x8,
Port1 max x4, Port2 max x2, Port3/4 x1; five ports, one link each** — `_INI` only ever yields
`NUML ∈ {1,2,4,8}` for a single link, there is **no lane-offset concept anywhere in the tree**, and
`docs/closed-firmware.md:24` puts **PCIe among the closed CIX DXE drivers** ("PCIe, TypeC PHY, DPU,
CDNSP are large", i.e. not clean-roomable), while `closed-firmware.md:132` puts **clocks and resets
inside the SE firmware** (Cortex-M, `se_fw.elf`). So the partition programming is not in open code.
Treat B as research, not a deliverable; A is the path with a defined cost.

**C. Drive all 8 lanes from one card — prior raised, and raised by measurement rather than by a
strap change.** The port is *already* strapped to 8 (`num-lanes = <8>` → `LnkCap: Width x8`), and
each splitter half was found to train its own 4-lane link, so the connector does present all 8
lanes, as two groups. What is unresolved is a **direct 8-lane connection with no 2×4 splitter in
between**: if that trains at x8, the existing V100 doubles to ~7.9 GB/s raw. D already proved the
control chain, so this is now a cable/connector question, not a firmware one.

**D. Kernel-side `num-lanes` override — the decisive, zero-flash experiment.** Force PRC0's
`num-lanes` to 8 (driver quirk / property override / a local patch to
`sky1_pcie_parse_num_lanes()`), reboot, re-read `LnkCap`.
* `LnkCap` becomes **x8** → the setup→NUML→strap chain is confirmed end to end → **any** firmware
  patch we author will actually take effect, and we know exactly which knob to change.
* `LnkCap` stays x4 → the strap is board-fixed (strapping resistors / bootloader-side), the EDK2
  path is a dead end for width, and path A is the answer.
* Link fails to train at 8 → the connector is 4-lane wired, which is itself the answer to the
  splitter question and kills path C permanently.
Reversible by one reboot. **Do this first.**

**E. External PCIe switch on PRC0.** Sidesteps SoC bifurcation entirely (one x8 link → two x4
downstream). Costs money, needs the x8 link to train (see C/D), and adds a known-bad-component
class to a board with a fragile PCIe history. Keep as the commercial fallback.

---

## 3. Source we hold vs source we need

**Held** — `ref/q3-research/edk2-cix-sky1` (HeyMeco clone, 455 files; board layer only):
`Platform/CIX/Sky1/MGP1WSB/` — `Drivers/SetupManagerDxe/PcieMenu/PcieConfig.hfr` + `.uni` (the
setup form: where a new knob goes), `ACPI/AcpiPlatfomTables/CdnsPciePwr.asl`,
`ACPI/LinuxAcpiConfig.h`, `MGP1WSB.dsc` (`PcdPcieRootPort{0..4}LaneNum`), and
`patches/2026Q3/edk2-platforms/0001,0005,0006,0007,0010,0012,0014`.

Those patches are the **precedent library** for precisely this class of edit — each one is a
menu item + GPNV/ARV byte + DSDT generator change:
* **0006** `AcpiSocTables — fix PCIe X4 bus range` → how per-RC bus ranges are authored.
* **0010** `selectable PCIe 64-bit MMIO window` → how a value becomes a host-bridge `_CRS`,
  `_INI` window, and DT `ranges` (the thing that fixed our BAR1).
* **0012** `PcieMenu — manual ASPM selection, x4` → how a width-related menu option is added.
* **0014** `enable PCIe SMMU` → IORT side of the same subsystem.

**Now present — checked out 2026-12-20.** `git submodule update --init --filter=blob:none
edk2-platforms` → `e5cb70f6` (`heads/cix_p1_dev`) = **CIX 2026Q3 RC2.3**, 8,219 files, from
`github.com/cixtech/cix_opensource__release__edk2-platforms` (the *vendor* release tree — this is
the source the board's BIOS came from, not a reconstruction). Still pinned-but-unfetched: `edk2`
(`9212cf39`, CIX EDK2-core fork) and `edk2-non-osi` (`e725a1d3`, **binary modules + packaging +
keys** — the file that matters for deciding what is closed).

The PCIe lane chain, end to end, with our own verified line references:

| stage | file:line | what it does |
|---|---|---|
| build default | `Platform/CIX/Sky1/Include/PlatformSetupVar.h:26` `UINT8 PcieWidth[MAX_PCIE_PORT_NUM]` | one byte per port |
| PCD → var | `Drivers/PlatformSetupVariableInitDxe/PlatformSetupVariableInitDxe.c:350-394` | `PcieWidth[0] = FixedPcdGet8(PcdPcieRootPort0LaneNum)` |
| var → ConfigData | same file `:111` | `ConfigData->Pcie.PcieWidth[i] = PlatformSetupVar.PcieWidth[i]` |
| capability model | `Silicon/CIX/Sky1/Library/ConfigParamsDataBlockLib/ConfigParamsDataBlockLib.c:516-520` | **Port0 `0:x1,1:x2,2:x4,3:x8`; Port1 max x4; Port2 max x2; Port3/4 x1** — firmware's own per-port ceiling table, one link per port |
| → GPNV/ARV | `Drivers/AcpiSocDxe/AcpiSocDxe.c:829-833` | `pSystemGpnvArea[ARV_PCIE_RP_0x_BANDWITCH_OFFSET] = …` |
| → ACPI | `Drivers/AcpiSocTables/Dsdt-CdnsPcie.asl:43-63` | `_INI`: GPNV byte 0/1/2/3 → 1/2/4/8, `NUML = Local1` (defaults `NUML=8`, `MLKS=4` at `:37-38`) |
| → OS | same file `:181-207` `_DSD` | `bus-range {0xc0,0xff}`, `max-link-speed MLKS`, **`num-lanes NUML`**, **`sky1,pcie-ctrl-id 0x0`**, **`cdns,pcie-phy \_SB.PCP0.PX8P`**, `reset-gpios`, `vcc-pcie-supply`, `sky1,str-pwron`/`std-pwron` (board guards from `ACPI/LinuxAcpiConfig.h`) |

Three things this changes about the plan:

1. **`PACKAGES_PATH` precedence is the patch mechanism** (`docs/architecture.md:12-23`:
   `edk2-project : edk2 : edk2-platforms : edk2-non-osi`, "first package path that contains the
   file … `edk2-project` wins"). We do **not** fork vendor code; we shadow the specific CIX file in
   `edk2-project`, exactly as patches 0001/0006/0010/0012 do.
2. **PR #112's consequence is bigger than its size.** After it, an unmodelled (lanes, ports)
   combination is **non-fatal and keeps the firmware's PHY setup** ("No PHY register is written").
   So *if* firmware programs a 4+4 partition, the vendor kernel will not clobber it. That flips B
   from "kernel must learn a new sequence" to "firmware must be able to program one".
3. **The build is trustworthy, and the flash hazard is specific.** `docs/validation.md:10`: the
   community MS-R1 image is "all regions except BL33 and the pm_config timestamp **identical to the
   vendor 2026-04-29 image**". But `docs/architecture.md:65-72`: Minisforum's *public* BL1/BL2 are
   signed with the CIX default root key (`c6d0e93f…`) and **"with the public BL1 the board stays
   silent"** — retail boards boot the `fb3f60e4…` chain from the retail SPI image
   (`vendor/minisforum/ms-r1/`, `cix_flash_all2_MGP1WSB_20260429.bin`). **Never build-and-flash a
   full image using public-tree BL1/BL2**; keep to `-s <image> 7` (UEFI entry only).

**Answered — the gate is closed code.** `docs/closed-firmware.md:24`: the CIX DXE drivers ship as
`Silicon/CIX/Sky1/Drivers/*.efi` and `Platform/CIX/Sky1/Library/*.lib`, source exists in
`edk2-platforms` for **none** of them except `NorFlashStmmRuntimeDxe`, `I2cDxe`, `SpiDxe`, and the
doc explicitly rates **PCIe** / TypeC PHY / DPU / CDNSP as "large" → not clean-roomable. Clocks and
resets live in SE firmware (`:132`). What is open and ours to edit: the ASL, `AcpiSocDxe.c` (the
GPNV→`_DSD` publisher), the setup menu, the PCDs, and the patch queue.

### How big is that closed code, really? (measured 2026-12-20)

The "not clean-roomable" rating is **their** constraint — this project redistributes images, so
provenance binds. For one-off local use the only currencies are effort and bricking risk, and the
target turns out to be small. Measured from `edk2-non-osi` @ `e725a1d3` (1,172 files; 18.7 MB across
285 modules):

| module | size | note |
|---|---:|---|
| `Silicon/CIX/Sky1/Drivers/PcieInitDxe/PcieInitDxe.efi` | **53,248 B** | the whole PCIe init we would be up against |
| `Silicon/CIX/Sky1/Library/PlatformPcieLib/PlatformPcieLib.lib` | 7,722 B | its helper lib |
| `Silicon/CIX/Sky1/Drivers/DpuDxe/DpuDxe.efi` | 57,344 B | for scale |
| `Silicon/CIX/Sky1/Drivers/TypecPhyDxe/TypecPhyDxe.efi` | 196,608 B | "large" is relative |
| `Silicon/CIX/Sky1/Drivers/CdnspDxe/CdnspDxe.efi` | 262,144 B | |

The `.efi` still carries its build paths and debug strings, which map the whole flow without any
disassembly: authored source is a **single file** (`Silicon/CIX/Sky1/Drivers/PcieInitDxe/PcieInitLib.c`
+ `AutoGen.c` + open EDK2 libs — PrintLib, IoLibNoIo, String, Unaligned, `PciSegmentLib`; built
`RELEASE_GCC5 AARCH64` for Merak from a `cix_p1_K6.6_2025Q3_dev` Jenkins workspace). The strings name
exactly three PHY paths — **`PCIE X8 PHY Config`, `PCIE X4 PHY Config`, `PCIE X211 PHY Config`** —
bracketed by `Program PCIe PHY register Start`/`End`, plus `PCIe PHY base address %X`,
`Program RCSU register to release phy_p**_rst_n and phy_rst_n`,
`Program RCSU register to strap link_training_enable`, `%a LTSSM Timer Control`,
`%a Set Preset start/end cfg Address`, and `Pcie Get Link Training State Failed`. It locates
`gResetProtocolGuid` / `gClockProtocolGuid` / `gPowerProtocolGuid` and the **CIX Config Params Manage
Protocol** — i.e. it consumes the same `ConfigData->Pcie.PcieWidth[]` bytes we already know how to
change from the setup menu.

**The decisive corroboration is open.** `drivers/phy/cix/phy-cix-pcie.c` in `armbian/linux-cix`
branch `cix-6.6` (GPL-2.0, CIX-authored — same company, same hardware) publishes those sequences as
literal `struct reg_sequence` tables: `pcie_x8[]`, `pcie_x4[]`, `pcie_x211[]`, with
`#define MAX_LANES 8`, `X8 8`, `X4 4`, a `nsubnodes` child-node count, and per-child `reg` (lane
offset) + `num-lanes`. Three observations from reading the tables:

1. **`pcie_x8[]` and `pcie_x4[]` are the same writes.** So link *width* is not what those tables
   select — consistent with width being latched by the RCSU strap (`sky1_pcie_set_strap_pin0`, also
   open), not by the PHY common init.
2. **`pcie_x211[]` is that same block repeated at ~`0x200` stride** (`0x60xx`–`0x61xx`, then
   `0x62xx`–`0x63xx`, then `0x64xx`–`0x65xx`) plus a few extra writes (`0xC00E:0x0012`,
   `0x0098:0x2100`, `0x00E2:0x1912`, `0x603B:0x0050`). That is the multi-port idiom: **one
   register block per lane group, and a handful of registers encoding how many links exist.**
3. Therefore a `4+4` split is plausibly *authorable as data* — program two blocks, set the split
   encoding — rather than something requiring recovery of an algorithm. The kernel lacks only the
   dispatch case (it checks `num_lanes == X8` first, so 8 lanes with 2 subnodes still gets
   `pcie_x8`).

**Decision rule this gives us:** recovering *algorithms* (link training, equalization search, preset
heuristics) is too big and we would not attempt it; recovering *register values and sequencing* is
cheap, and PCIe init here is overwhelmingly the latter. The irreducible unknown is not code at all:
whether the uPHY's 8 lanes can be routed to **two** controllers' DBI/APB at all — an interconnect
fact no register table answers. That is why the zero-flash `num-lanes=8` experiment (§4 step D) still
runs first, and why path A still leads: it needs none of this.

---

## 3b. What upstream has already accomplished (survey of the 2026Q3 tree + HeyMeco, 2026-12-20)

**There is no CIX bifurcation work anywhere.** Every `bifurcat*` hit in 8,219 files belongs to Intel
Whitley/Purley IIO (`IIO_BIFURCATE_x4x4x4x4` …), Ampere Altra `RootComplexConfigDxe`, or Marvell —
vendor reference code for other SoCs. `git log` on the pinned CIX tree for "bifurc" returns only
those. The CIX PCIe model is one-link-per-port, and nobody has extended it.

What *is* there, and directly reusable:

| upstream work | what it proves / gives us |
|---|---|
| **patch 0012** (HeyMeco `511d31c`) "PCIe setup: manual ASPM selection, **x4 Port0** on O6N and Orange Pi" | a **complete, shipped template** for exactly our edit class: new/changed menu item in `SetupManagerDxe/PcieMenu` → setup var → `ConfigParamsDataBlock` → GPNV → `AcpiSocDxe` publishes a **`_DSD` property** → the CIX `pci-sky1` **kernel driver consumes it** ("clears L0s/L1 from the root port's Link Capabilities when they are not set"). Also introduces the build flag **`PCIE_RP0_X4_SLOT`** (`VFRPP_FLAGS`) that reshapes the Port0 width menu per board. |
| **O6N `PcdPcieRootPort0LaneNum` x8 → x4** (`architecture.md:153-158`, `provenance/orangepi.md:63`) | boards legitimately override Port0 width in the DSC — Radxa had it wrong at x8. **The PCD is a real knob, edited by board maintainers today.** MS-R1's is `MGP1WSB.dsc:381` = `0x03` (x8). |
| **CIX vendor commit `1825d3b1`** "Platform/Sky1: increase PCIe 64-bit bar size to 32G" | the vendor themselves moved this window before; our patch 0010 made it selectable, and `validation.md:14` records it "verified on an Orion O6 by its original author". |
| **patch 0014 / PR #2** (Enable PCIe SMMU in the IORT) | the SMMU-in-IORT change our Q3 boot-loop history involves; read it before touching `SMMU Enable`. |
| **patch 0009** (PCIe I/O window) | **a hazard we must design around, quoted below in §5.** |
| `docs/validation.md:10` | the community MS-R1 image is byte-identical to the vendor 2026-04-29 image except BL33 + pm_config timestamp — the **build pipeline is proven**, so a patched build is trustworthy. |
| `ref/q3-research/edk2-cix-sky1/docs/closed-firmware.md` (19 KB, vendored edk2-cix-sky1 tree) | the authoritative inventory of what we cannot recompile. Read before proposing any firmware change. |

Net effect on this plan: the *menu + property + GPNV + ACPI* half of path B is a solved problem with
a shipped precedent (0012); the *PHY partition* half has no precedent, no open code, and is rated
not-clean-roomable. That asymmetry is why path A leads.

**Blocking artifacts to obtain:**
1. **MS-R1 schematic / OCuLink lane wiring** — does the connector carry lanes 0–7, or two quads on
   separate route groups? This single answer decides C vs A.
2. **Sky1 PCIe/PHY register TRM** (or the vendor PCIe-init source) — the gate for path B.
3. ~~Whether an M.2→OCuLink adapter for GPU #2 is acceptable~~ — **answered 2026-12-20: no,
 ruled out**; second card goes on the existing splitter/dock topology.

---

## 4. Experiment ladder (each step reversible; no step assumes the next)

| # | action | flash? | reverses by | decides |
|---|---|---|---|---|
| 0 | `FlashUpdate.efi -dump full.bin`, `-i info.txt`, `-r 3`, `-r 4` (read-only **only with the Q3 build** — the `0312` build answers `status unsupported`; see `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md`) | no | n/a | offline rollback image + current NVRAM/memconfig baseline |
| 1 | **D**: kernel-side `num-lanes`=8 on PRC0, reboot, read `LnkCap`/`LnkSta` | no | reboot | whether firmware edits can move the strap at all |
| 2 | Set Port0 Bandwidth = **X8** in setup, reboot, re-read | no | setup menu | same question via the firmware route; §2-C |
| 3 | With the chain proven: author the ACPI/NUML/bus-range change for the **second x4 host bridge**, build via the repo's `build.sh`, flash with **`-s image 7`** (UEFI entry only) | **yes** | `-s backup 7` | path A or B going live |
| 4 | Only if source is unavailable: differential read of PHY registers (`PX8P` vs the x211 macro) from the dumped SPI + live `devmem` (the board's devmem is strict — expect to need a kernel-side reader) | no | reboot | whether a partition field exists for path B |

**Flash discipline (non-negotiable, `firmware/FLASH-SPEC.md`):** surgical `-s <pkg> 7` only. Never
`-f` (rewrites NVRAM → boot entries/settings lost), never `-force`. Full `-dump` backup before any
write, read-back verify after every write. Brick-and-recover on this exact board is documented and
survivable (HeyMeco issues #4, #5), but recovery needs someone **at the bench** — schedule a step 3
only with physical presence.

---

## 5. Two arithmetic catches that will bite path A/B

1. **The 64-bit window is boot-global, and two 32 GiB BAR1s do not fit in 64 GiB.** Today:
   `0x18_0000_0000–0x27_FFFF_FFFF` (64 GiB) hosts one 32 GiB BAR1 + 32 MiB. Two V100s need
   **≥ 64 GiB of BAR1 space plus every other 64-bit BAR** → the setup table's **128 G** option, and
   a check against the SoC memory map (`MemoryMap.h`, and the known 4-entry MCFG base-aliasing bug,
   `FACTS.md §2`) before assuming 128 G is placeable above the 62 GiB of RAM.
2. **Bus ranges and `_STA` are per-RC and currently sized for one.** PRC0 owns buses C0–FF with
   `_STA` gated on RP0 link-up. A second host bridge needs its own bus range that does not collide,
   and its own link-status gate — exactly what patch 0006 had to fix for X4.
3. **A resource request that cannot be satisfied makes a whole root bridge vanish — silently.**
   Documented in `patches/2026Q3/edk2-platforms/0009` / `architecture.md:169-180`: with the CIX
   2026Q3 `PciBusDxe`, every endpoint I/O BAR is submitted as a resource request; if allocation
   fails for a root bridge, `PciHostBridgeResourceAllocator` **skips that entire root bridge**
   (`IsRootBridgeResourceSatisfied()`) and *every device behind it disappears from enumeration* —
   that is the mechanism behind the historical "RTL8126 + PXE vanished" report, and it is the shape
   a failure would take if we add a second 32 GiB BAR1 that the window cannot seat. **So the
   symptom of getting §5.1 wrong is a missing GPU with no error message, not a clean failure.**
   Precondition for any 2-GPU flash: window sized for both BARs **before** the second card is
   enabled, and a `lspci` bridge census recorded before/after.

---

## 6. What "success" means here

Not "V100 works" (that is `task-1`). Success for this plan = `lspci` showing **two** NVIDIA
endpoints under two distinct host bridges, each link `LnkSta` trained at x4 or better, with
`nvidia-smi` enumerating both and `FACTS.md §2` rewritten from *measured* bus ranges, windows, and
strap values. Until then this file stays a plan and §0's table stays the only claims of fact.
