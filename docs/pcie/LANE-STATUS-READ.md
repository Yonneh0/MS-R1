# PCIe lane status — can software tell *which* x4 half is trained?

Repo-only source read (cycle 9), with the board reads that bear on it tagged `[MEASURED]` below.
Classes: `[SOURCE]` file:line in repo, `[UNVERIFIED]` inference.

**Question.** The operator moved a V100 between the two x4 halves of an x8 slot's
splitter. Post-swap the link reads *identical* to the pre-swap baseline (port `c0`:
`LnkCap x8 / LnkSta 8 GT/s x4`; GPU `GV100GL [Tesla PG500-216]`, `10de:1df0`, Gen3
x16-capable, running x4 "downgraded"; DT strap `num-lanes=8`). `LnkSta` gives **width
only**, and the Linux PHY prints only `num_lanes` (a **count**, not an offset), so
software cannot distinguish "populated far half" from "never moved". Is there a
**permanent** software discriminator for *which physical lanes* trained?

**What the endpoint does expose.** `[MEASURED]` `lspci -vvv -s c1:00.0` on the occupied half reads
`LnkSta2: EqualizationComplete+ EqualizationPhase1+ EqualizationPhase2+ EqualizationPhase3+` at
`-6dB` de-emphasis, and the Secondary PCIe capability reads `LaneErrStat: 0`. That second field is
worth understanding precisely, because it is the one **per-lane** register on this device: the Lane
Error Status bitmap in the Secondary PCIe capability holds one bit per lane, set when that lane took
error symbols since the field was last cleared. So per-lane state is not entirely unreadable after
all — with a caveat that keeps the original question open: it reports *errors*, not identity, and a
zero is what both a healthy lane and an unpopulated one look like. A **nonzero** `LaneErrStat` under
load would leak lane offsets and is worth reading before concluding anything about signal quality;
that is what `make pcie-watch` samples during load rather than at idle.

## Short answer

**No devmem-able lane-status register offset exists in what we hold** — but a real
per-lane discriminator **does exist, in the UEFI firmware**, and it is printed to the
boot console. The mirrored Linux PHY driver does not read or expose it, and the PCIe
host driver (`pci-sky1.c`) is not mirrored at all. Details + the practical route below.

---

## Q1 — per-lane state in `phy-cix-pcie.c` / `pci-sky1.c`?

### `phy-cix-pcie.c` (mirrored) — writes config, reads back **nothing** per-lane

The driver is mirrored inside
`reference/armbian-cix/cix-6.18-0024-phy-add-cix-phy-driver.patch` (and
`cix-7.3-0024-…`), which **creates `drivers/phy/cix/phy-cix-pcie.c`** (patch header
`diff --git a/drivers/phy/cix/phy-cix-pcie.c … new file mode`). Line numbers below are
**patch-file lines**:

- `struct cix_pcie_phy` (patch ~409): `void __iomem *base`, `struct regmap
  *phy_regmap`, `int nsubnodes`, `u32 num_lanes`, `already_configured`, `powered`,
  `struct cix_phy_instance phy_instances[MAX_LANES]`. Each `cix_phy_instance`
  (~404) = `{ phy, num_lanes, mlane, status }`.
- `pcie_phy_regmap_write/read` (~423/~433): `writel/readl(base + (reg << 2))` — a plain
  MMIO regmap (`reg_bits=32, reg_stride=1, val_bits=16`, ~445).
- `pcie_phy_common_init` (~452): **writes** one of three `reg_sequence` tables —
  `pcie_x8` (~129), `pcie_x4` (~185), `pcie_x211` (~241) — chosen by
  `num_lanes`/`nsubnodes`. These tables are anonymous `{ offset, value, delay }`
  **write** entries (e.g. `{ 0xC003, 0x0144, 0 }`, `{ 0x6002, 0x55A0, 0 }`, …); **no
  register is named, and none is a documented status read-back.**
- `pcie_phy_link_enable/disable` (~488/~494): only set a **software** flag
  `ins->status = LINK_ENABLED / LINK_DISABLED` (enum ~124). `pcie_phy_power_on` has a
  literal `//TODO Implement Link Enable` — link bring-up is partially unimplemented.
- probe (~600–690): reads each child node's `reg` → `inst->mlane` and `num-lanes` →
  `inst->num_lanes` **from the device tree**, sums them, and prints
  `"nsubnodes = %d, num_lanes = %d"` (~688). `base = devm_platform_ioremap_resource(pdev, 0)`
  (~639). **`num_lanes`/`nsubnodes` are DT straps, not hardware observations** — this is
  exactly why the dmesg line is a count, not an offset.

**Verdict:** `phy-cix-pcie.c` exposes **no** lane-status / lane-active register
read-back, **no** lane-reversal detection, **no** per-lane RX-detect, **no**
LTSSM/LaneMgmt read-back, **no** per-lane equalization-preset read-back, and reads
**nothing** after link-up. (The `PHY_PMA_LANE_MAP 0xc010` / "per-lane" hits elsewhere in
the same patch belong to the **USB/DP** phys `phy-cix-usbdp`/`usb3`, not PCIe.)

### `pci-sky1.c` (the `cix,sky1-pcie-host` driver) — **not mirrored**

The host controller driver is **not present** in `reference/` or `ref/`. It is only
*referenced* by `reference/cix-repo-inventory.tsv:1073` as
`patches-6.18/00305-PCI-sky1-Add-PCIe-host-support-for-CIX-Sky1.patch`, inside the
**un-mirrored** `cix-linux-main` blob (9322 patches). `ref/` has **no kernel tree**
(no `drivers/pci|phy|usb`). The edk2 mirror has a UEFI `PcieInitDxe` (binary `.efi`,
**no `.c` source**) — firmware, not the Linux runtime driver. So the host-side link
state code **cannot be inspected** from what we hold.

### Firmware *does* read per-lane state — `PcieInitDxe.efi` (strings)

`reference/q3-research/edk2-cix-sky1/edk2-non-osi/Silicon/CIX/Sky1/Drivers/PcieInitDxe/PcieInitDxe.efi`
contains these literal strings (probing it with `Select-String`):

- `" Negotiated link speed is "` + `"2.5GT"` / `"8GT"` / `"16GT"`
- `" Negotiated Lane Count is "` + `"x1"` (…x2/x4/x8)
- **`" Negotiated lane map is %x'h"`**  ← the per-lane discriminator
- **`"Lane numbers not reversed"`** (lane-reversal detection)
- full LTSSM state list (`DETECT_QUIET … CONFIGURATION_LINKWIDTH_START … L0 …
  RECOVERY_EQUALIZATION_PHASE_0/1/2/3 …`), `"Root Port %d: Link Up Fail,Ltssm State:%x"`

So the **firmware reads the negotiated lane map + reversal during boot link training
and prints them**. `PcdPcieRootPort0..4LaneNum` (`PcieInitDxe.inf:54-58`) are
**build-time FixedPcds** — `edk2-platforms/Platform/CIX/Sky1/Alcor/Alcor.dsc:326-330`
sets them `0x03/0x02/0x01/0x00/0x00`, consumed by
`…/Drivers/PlatformSetupVariableInitDxe/PlatformSetupVariableInitDxe.c:350,361` into
`PlatformSetupVar->PcieWidth[]`. Those are **straps** (like the DT `num-lanes`), *not*
observations — but the *negotiated* lane map above **is** an observation.

## Q2 — does anything reach userspace? (debugfs / sysfs / devmem-able reg)

- **No debugfs, no sysfs, no `DEVICE_ATTR`** anywhere in `phy-cix-pcie.c` (the patch
  has none). The driver ioremaps its register region but exposes **nothing** to userspace.
- The PHY register **base** is the DT `reg` of each `pcie_phy` node
  (`dtb/sky1-msr1.dts`): `pcie_phy@0a020000` → **`0x0a020000`** (8-lane, the x8-capable
  `c0` port), `pcie_phy@0a080000` → `0x0a080000` (4-lane), `pcie_phy@0a0f0000` →
  `0x0a0f0000` (3 sub-nodes 1+1+2). Regmap accesses `base + (reg_index << 2)`.
- **But there is no documented lane-status register offset.** The only register tables
  in the source are the **config-write** sequences (`pcie_x8/x4/x211`); none is named or
  commented as a status/lane-active register. So I **cannot** hand you a
  "base + lane-status offset" pair backed by source — doing so would be invention.
- The negotiated-lane-map register the firmware reads **does exist in hardware**, but
  its address is compiled into `PcieInitDxe.efi` (binary; no source mirrored). It is
  **not** exposed to Linux userspace by any mirrored code.

## Q3 — Lane Margining at the Receiver (`LnkCap2`)?

- **No** `LnkCap2` / "lane margining" / "margin" symbol anywhere in the mirror
  (source, config, DT, patches). `[SOURCE negative]`
- The link is **Gen3 (8 GT/s)** per the operator's `LnkSta`. Lane Margining at the
  Receiver is a **PCIe 4.0+ (16 GT/s)** feature; a Gen3 link/root port does not
  implement it, and the V100 (GV100) is Gen3. `PcieInitDxe` shows
  `RECOVERY_EQUALIZATION_PHASE_0..3` (standard Gen3 training equalization), **not**
  margining. → **Not applicable / not available on this link.**
  *The hardware-specific confirmation (root port truly lacking `LnkCap2`) is
  `[UNVERIFIED]` because `pci-sky1.c` is not mirrored; the Gen3-no-margining reasoning
  is PCIe-spec knowledge.*

## Q4 — verdict + what would actually work

**No permanent *software* discriminator is obtainable from the mirrored source as a
devmem-able register offset.** Clean negative, with the search list below.

**But two real routes exist:**

1. **Boot serial log (fastest, no devmem).** `PcieInitDxe` prints, per root port,
   `Negotiated link speed`, `Negotiated Lane Count`, **`Negotiated lane map is 0x…`**,
   and **`Lane numbers not reversed`/`reversed`**. If the operator captures the UEFI
   boot console (serial), those lines reveal the **trained lane map and reversal** —
   which is exactly the "which half" information `LnkSta` lacks. *Whether a given lane
   -map value means "far half" vs "near half" depends on how the splitter wires the two
   x4 groups to lanes; that bit-encoding is **not in any mirrored source** →
   `[UNVERIFIED]`, but the map/reversal values themselves are real firmware output.*
2. **Disassemble `PcieInitDxe.efi`** (or obtain the vendor PHY register map / firmware
   source) to recover the **address of the negotiated-lane-map register** it reads, then
   `devmem` that address at runtime. The PHY base is `0x0a020000` (for the x8 `c0` port);
   the offset is **not** in the mirror.

### Files read / searched for TASK C

- `reference/armbian-cix/cix-6.18-0024-phy-add-cix-phy-driver.patch` (+ `cix-7.3-0024-…`)
  — creates `drivers/phy/cix/phy-cix-pcie.c` (analyzed above).
- `dtb/sky1-msr1.dts` + `dtb/factory/sky1-evb.dts` — PCIe host/phy nodes, `num-lanes`.
- `reference/cix-repo-inventory.tsv` — confirms `pci-sky1`/00305 host patch is in the
  **un-mirrored** `cix-linux-main` blob.
- `reference/q3-research/edk2-cix-sky1/edk2-non-osi/Silicon/CIX/Sky1/Drivers/PcieInitDxe/`
  (`.efi` strings + `.inf` PCDs); `…/edk2-platforms/Platform/CIX/Sky1/Alcor/Alcor.dsc`;
  `…/Drivers/PlatformSetupVariableInitDxe/PlatformSetupVariableInitDxe.c`.
- `ref/` — confirmed **no kernel tree** (no `drivers/pci|phy|usb`).
- Negative: no `LnkCap2`/margin/LTSSM/lane-status symbol in any mirrored Linux source.

**Mirror-completeness caveat:** `reference/vendor-kernel/` is a curated 18-file subset,
so "not found there" is weak on its own; the strong negatives are (a) the resolved
6.6.10 `.config`, (b) the absent `pci-sky1.c`/00305 patch (inventory-confirmed
un-mirrored), and (c) `ref/` having no kernel tree at all.
