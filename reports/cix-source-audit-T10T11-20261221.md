# T10 / T11 addendum — V100 PCIe plumbing in public CIX trees + native ACPI thermal-zone path (auditor-b, 2026-12-21)

Read-only web/source research; no board contact. Trees searched: `cixtech/cix-linux-main`
(patches-6.18 106 / patches-7.0 97 / patches-7.3 90), `Sky1-Linux/linux-sky1` (patches 139 /
patches-latest 140 / patches-rc 43 / patches-next 43), `cixtech/cix_opensource__linux@cix_p1_k6.6_master`
(6.6.89 BSP), `torvalds/linux` (v6.6 / v6.12 / v6.18 / master). Every claim carries file:line or URL.

## T10 — V100-relevant PCIe plumbing

### T10(a) The "CD8180 MSI" quirk — FOUND, but in linux-sky1 `0002`, not `0011`
The quirk the question describes exists verbatim in `Sky1-Linux/linux-sky1`
`patches/0002-pci-cadence-Add-CIX-Sky1-PCIe-host-controller-driver.patch` (≈L5045-5063; a variant
lives in `patches-rc|next/0008-PCI-cadence-sky1-Add-ACPI-support-and-fixes.patch`):
```c
/*
 * CIX CD8180 PCIe root ports (used in Sky1/Orion SoCs) advertise MSI-X
 * capability but the MSI-X table is located in BAR0 which doesn't exist.
 * Accessing the non-existent BAR causes an SError. Disable MSI/MSI-X for
 * these root ports; downstream devices can still use MSI.
 *
 * These root ports appear with two different vendor IDs:
 * - 0x17cd (Cadence) with device 0x0000 - raw hardware ID
 * - 0x1f6c (CIX Technology) with device 0x0001 - vendor-programmed ID
 */
static void pci_quirk_cix_disable_rp_msi(struct pci_dev *dev)
{
	dev->no_msi = 1;
}
DECLARE_PCI_FIXUP_CLASS_EARLY(0x17cd, 0x0000, PCI_CLASS_BRIDGE_PCI, 8, pci_quirk_cix_disable_rp_msi);
DECLARE_PCI_FIXUP_CLASS_EARLY(0x1f6c, 0x0001, PCI_CLASS_BRIDGE_PCI, 8, pci_quirk_cix_disable_rp_msi);
```
- **CD8180** = the CIX Sky1/Orion SoC's **PCIe root port / root complex** (the same "CIX CD8180 SoC"
  named in linux-sky1 `0009-misc-armchina-npu-…`: "NPU found in the CIX CD8180 SoC"). The root ports
  enumerate as PCI bridges (class 0x0604) under two IDs: `0x17cd:0x0000` (Cadence raw HW ID) and
  `0x1f6c:0x0001` (CIX vendor-programmed ID).
- **Number discrepancy:** linux-sky1's own `0011` is `irqchip-iommu-perf-Add-CIX-Sky1-support`
  (and `drm-panthor-…-ACPI` in patches-rc/next) — **not** this quirk. The MSI quirk is `0002`
  (and the `0008` ACPI variant). It is **absent** from `cix-linux-main` patches-6.18/7.0/7.3 and from
  the 6.6.89 BSP `drivers/pci/quirks.c` (whose only CIX section, :2516-2529, is ASPM-disable for
  endpoints, not MSI). So this is a **Sky1-Linux (linux-sky1) addition, not a CIX-BSP one.** If the
  lead's "0011" came from another bundle/renumbering, the content above is the match.
- **Interrupt path vs data path — answer: interrupt path, and it doesn't even touch the endpoint.**
  `dev->no_msi=1` is set on the **root port (bridge)** only; the comment states "downstream devices
  can still use MSI", so the GPU endpoint keeps MSI/MSI-X. MSI/MSI-X is purely the **interrupt
  signaling path** (memory-write transactions to raise an interrupt); it has **zero** effect on the
  data path — MMIO BAR reads/writes, DMA, config space, BAR sizing/assignment, or completion
  behavior. A GPU that enumerates, links at rated width/speed, gets BARs assigned, binds nvidia, and
  then fails at stage-8 ACR (a **BAR2 MMIO** operation) is **not** explained by MSI disabling. Even
  the root port's own defect (MSI-X table in a non-existent BAR0 → SError) is about the *root port's*
  interrupt capability, not the endpoint's data path. **Verdict: not a candidate cause of the
  ACR/BAR2 failure.**

### T10(b) 64-bit BAR / bridge-window / scan-quirk / ATU-IOV / prefetch / ReBAR — exists vs absent
**Exists (file:line):**
- Host-bridge MMIO/IO windows come from **firmware _CRS**, not hardcoded:
  `bsp-pci-sky1.c:2071 devm_acpi_pci_bridge_init()` (`IORESOURCE_WINDOW` check :2104,
  `list_splice_init(&info.resources,&bridge->windows)` :2108); `devm_acpi_pci_alloc_host_bridge` :2127.
- **Max Payload Size / DEVCTL:** `bsp-pci-sky1.c:1628 sky1_pcie_parse_max_payload()`;
  `:1732/:1734 PCI_EXP_DEVCTL_PAYLOAD_128B/256B`.
- **ATU / outbound-region programming** lives in the **Cadence common/HPA layer**, not the Sky1 layer:
  `cix-linux-main patches-6.18/00304-…High-Perf-Architecture…` programs
  `CDNS_PCIE_HPA_AT_OB_REGION_PCI_ADDR0*` (:98-100) + AXI link-down regs (:92-94);
  `00303` moves RP common fns incl. `cdns_pcie_retrain()` (:113),
  `cdns_pcie_host_wait_for_link()` (:94), `cdns_pcie_host_training_complete()` (:72, reads PCI_EXP_LNKSTA);
  `00302` splits the header (CDNS_PCIE_LM_* etc.). `0031 add-cix-vendor-pci-driver` adds
  `pci-sky1-cix.c` (2578 ln) — register-level Sky1 host driver (CDNS_PCIE_* offsets, AER, link/ASPM/power).
- **Resource-assignment tolerance quirk:** linux-sky1 `0090` patches `drivers/pci/setup-res.c`
  `_pci_assign_resource`/`pci_io_failure_expected` (≈L981+) — tolerates I/O assignment failure when the
  bridge has no I/O windows (ARM64/RISC-V) and handles bridge I/O windows sized for child I/O BARs but
  never given IORESOURCE_IO.
- **ECAM/MCFG:** linux-sky1 `0090` "PCI: sky1: Add MCFG quirk for CIX Sky1 (CD8180) PCIe controllers
  under ACPI" adds `pci-sky1-acpi.c` (650 ln) + `drivers/acpi/pci_mcfg.c` + `drivers/pci/pci-acpi.c`
  (184 ln; "CIX Sky1 Cadence PCIe resource fixups for ACPI boot … the MCFG quirk in pci-sky1-acpi.c
  handles full controller initialization"); `0091` switches from MCFG quirk to a vendor scan handler.
  (Note: on the MS-R1's **CIX 6.6 BSP**, ACPI PCIe init is `bsp-pci-sky1.c` + its
  `devm_acpi_pci_bridge_init`; `pci-sky1-acpi.c` is the **community 6.18/6.19** ACPI path.)

**Conspicuously absent** (targeted search of 0031, 00302/00303/00304, bsp-pci-sky1.c, all linux-sky1
tracks, BSP quirks.c — terms prefetch/Resizable/rebar/IOV/iatu/outbound/inbound/64-bit/pci_assign/
bridge_window/pci_scan/PCI_BASE_ADDRESS):
- **No CIX/Sky1 64-bit-BAR sizing/assignment quirk** (no code forcing 64-bit prefetchable BAR
  assignment beyond generic upstream behavior).
- **No `pci_rebar` / Resizable-BAR support or quirk anywhere.**
- **No prefetchable-window-limit quirk.**
- **No `pci_scan_*` resource quirk** beyond generic upstream scan (0090's setup-res change is
  assignment-*tolerance*, not scan).
- IOV/ATS: only linux-sky1 `0050-iommu-arm-smmu-v3-Add-PCIe-ATS-override-option` (SMMUv3 ATS
  override); **no CIX-specific SR-IOV/VF enabling code.**
- Generic BAR sizing/window assignment remains **upstream `drivers/pci`** (probe/setup-bus/setup-res)
  with only the 0090 I/O tweak; CIX added no 64-bit-BAR/prefetch/ReBAR quirks.

### T10(c) ACR / NVIDIA secure-boot / flknvsmce / nvidia BAR0-mailbox / signed-firmware — NONE (searched)
Searched all 120 local patches (patches-6.18 + curated), all linux-sky1 patches (4 tracks), BSP
`drivers/pci/quirks.c`, `bsp-pci-sky1.c`, `0031`/`0032` for
`nvidia|flknvsmce|ACR|secure.boot|signed.firmware|confidential`. **Only matches:**
- `00100-drm-add-cix-linlon-dp-driver.patch`: "Copyright (C) 2013, NVIDIA Corporation" +
  "CONFIDENTIAL AND PROPRIETARY" — **NVIDIA-licensed source inside the DisplayPort driver**, not GPU
  secure-boot/ACR.
- `0002`: references the existing upstream `pci_quirk_nvidia_tegra_disable_rp_msi` (the model the CIX
  quirk copies) — not ACR/secure-boot.
**No flknvsmce, no ACR, no nvidia BAR0/mailbox, no signed-firmware path exists in any public CIX/Sky1
tree.** Negative stated as searched, matching expectation.

### T10(d) link retrain / D3→D0 / ASPM / Completion-Timeout / DEVCTL — exists vs absent
**Exists:**
- **Link retrain:** `00303 cdns_pcie_retrain()` (:113) + `cdns_pcie_host_wait_for_link()` (:94) +
  `cdns_pcie_host_training_complete()` (:72); `00304 quirk_retrain_flag:1` ("Retrain link as quirk for
  PCIe Gen2"); `bsp-pci-sky1.c` LTSSM debug regs (`LTSSM_TRANS_DEBUG_CTRL_REG0-3/STATUS` :55-59),
  `LINK_TRAINING_ENABLE`/`LINK_COMPLETE` (:74-75), `sky1_pcie_ltssttran_clear()` (:493) on "ltssm
  changed" local-err IRQ (:528-530), `sky1_pcie_link_up()` (:2219, `.link_up` :2262).
- **D3→D0 / power:** `bsp-pci-sky1.c:1864` "if set D3hot, it will hang, power state change set to 0";
  `sky1_pcie_refresh_x8_gpu_resume_delay()` (:341) arms a **500 ms** (`SKY1_PCIE_X8_GPU_RESUME_MS`)
  pre-EP-power delay on the x8 RC when a **display-class GPU is downstream**, called from
  **suspend_noirq before link teardown** (:338-339); `sky1_pcie_downstream_has_display()` (:348);
  `POWER_STATE_CHANGE_CTRL` reg (:52); pm_runtime get/put/enable/disable in probe/remove (:2480-2566).
  linux-sky1 `0090` quirks.c `quirk_cadence_bridge_no_d3` (≈L935+): under ACPI,
  `pm_runtime_forbid` + `pci_d3cold_disable` + `pci_disable_link_state(PCIE_LINK_STATE_ALL)` on
  Cadence bridges — "the Cadence IP link drops on any D-state transition."
- **ASPM:** `sky1_pcie_parse_max_aspm_support()` (:1552, reads "max-aspm-support" prop, default 2,
  0-3); applied :1858/:1860 (BIT(0)/BIT(1) gate L0s/L1); LNKCAP ASPM bits cleared :1826/:1837.
  linux-sky1 `0051` "PCI: Add ASPM quirks for Phison and Kingston NVMe"; BSP quirks.c `/* CIX */`
  :2516-2529 ASPM-disable fixups.
- **DEVCTL:** `bsp-pci-sky1.c` PCI_EXP_DEVCTL r/w :581/:612 (RC, AER status clear) + :659 (EP, AER
  read); `PCI_EXP_DEVCTL_PAYLOAD_128B/256B` :1732/:1734 (Max Payload). `0031` mirrors (:547/:578/:625/
  :1645/:1653/:1655).

**Absent / notable:**
- **No Completion-Timeout (CTO) programming.** No `Completion`/`CTO`/Device-Control-2 timeout writes
  anywhere in `bsp-pci-sky1.c`/`0031`/cadence patches; the only "timeout" is `SKY1_PHY_TIMEOUT_CNT`
  (:104, a PHY link-training timeout). So the public Sky1 driver does **not** tune CTO — a completion
  -timeout issue would have to come from firmware/default CTO or generic upstream code, not a CIX knob.
- The DEVCTL writes present are for **AER status clearing + Max Payload Size**, not retrain-after-
  enumeration or CTO. Retrain exists as a link-up helper (00303) + Gen2 quirk (00304), not "retrain a
  dying endpoint after enumeration."
- D3→D0 handling is **avoidance + resume-delay**, not general retrain: the driver forbids D-state
  transitions on ACPI (0090 quirk; "D3hot … will hang") and adds a 500 ms resume delay for a
  downstream display GPU (suspend_noirq → link teardown → resume).
- For the lead's "enumerates but dies on first big MMIO read ⇒ window or CTO" hypothesis: the public
  trees expose **no CIX-specific window/CTO knob** that would obviously fix it — bridge windows come
  from firmware _CRS (:2071-2108), ATU outbound regions from the Cadence HPA layer (00304), and there
  is no CTO programming. Points away from a driver window/CTO bug toward firmware _CRS sizing, ATU
  outbound config, or a hardware/signaling issue. (Observation, not a diagnosis.)

## T11 — native ACPI thermal-zone path (`thermal_acpi_get_thermal_zone_by_name`)

### T11(a) Does it exist upstream? — NO. It is a CIX-BSP-local addition.
- **Upstream (torvalds/linux): absent in every ref checked.** `drivers/acpi/thermal.c`: ABSENT in
  v6.6, v6.12, v6.18, master. `include/linux/thermal.h`: ABSENT in v6.6 and master.
  `drivers/thermal/thermal_core.c`: ABSENT in v6.6. → not upstream public API in any version tested.
- **It EXISTS in the CIX 6.6.89 BSP** at `cixtech/cix_opensource__linux@cix_p1_k6.6_master`
  `drivers/acpi/thermal.c:147-160` (`EXPORT_SYMBOL` :160):
```c
struct thermal_zone_device *thermal_acpi_get_thermal_zone_by_name(struct acpi_device *adev, const char *name)
{
	struct thermal_zone_device *tzd = NULL;
	if (adev) {
		struct fwnode_handle *fwnode = fwnode_find_reference(&adev->fwnode, name, 0);
		if (!IS_ERR(fwnode)) {
			struct acpi_thermal *athermal = (struct acpi_thermal *)to_acpi_device_node(fwnode)->driver_data;
			if (!IS_ERR_OR_NULL(athermal))
				tzd = athermal->thermal_zone;
		}
	}
	return tzd;
}
```
- **What it does / does it match by ACPI handle — YES.** Given the GPU's ACPI device (`adev`) and a
  reference name (`name` = the `tz_name` ipa_simple passes, i.e. "tzgt"), it calls
  `fwnode_find_reference(&adev->fwnode, name, 0)` to resolve the **_DSD reference**, casts the target
  node to `acpi_thermal` via `driver_data`, and returns that zone's `thermal_zone`. **It never
  compares `tz->type`.** On the MS-R1 (DSDT publishes `Package { "thermal-zone", "tzgt" }` +
  `Package { "tzgt", TZGT }`, a reference to the ThermalZone object) it therefore resolves the GPU's
  `power_model`→"tzgt" reference to the **TZGT zone regardless of whether that zone's registered type
  is "acpitz" or "TZGT".** → **0042 is NOT needed on this path; the zone is found by ACPI
  handle/reference, not by type string.** (Confirms the lead's hypothesis in T11(a).)
- Companion `drivers/thermal/thermal_acpi.c` (Linaro/Intel 2023) is a **different** thing: a
  trip-point helper library (`thermal_acpi_active/passive/hot/critical_trip_temp`, evaluating
  _AC0-_AC9/_PSV/_HOT/_CRT). It does **not** contain `thermal_acpi_get_thermal_zone_by_name`. That
  library **was upstream in v6.6** (3927 B, identical to BSP) + `CONFIG_THERMAL_ACPI`, and was
  **removed by v6.12** (404). So: trip library = upstream ≤6.6, gone 6.12+; `get_thermal_zone_by_name`
  = CIX-local only.

### T11(b) Would mali_kbase on 6.12+/6.18 take that branch? — NO.
- The branch is `#if IS_ENABLED(CONFIG_THERMAL_ACPI)` (`mali_kbase_ipa_simple.c:322`).
  `CONFIG_THERMAL_ACPI` exists only ≤6.6 (upstream) / CIX BSP; **absent in v6.12, v6.18, master** (no
  `config THERMAL_ACPI` in `drivers/thermal/Kconfig` at those refs). On those kernels
  `IS_ENABLED(CONFIG_THERMAL_ACPI)` = false → the ACPI branch is **compiled out** → mali_kbase falls
  through to generic `thermal_zone_get_zone_by_name(tz_name)` (`ipa_simple.c:327`), which matches by
  zone **`type`** (strncasecmp). So on mainline 6.18 mali_kbase does **NOT** get ACPI-handle
  resolution; it needs the zone `type` to match → **0042 (or the shim) is still required on 6.18.**
  This path is **not** an alternative to 0042 for the 6.18 community build.
- Kconfig symbol: **`CONFIG_THERMAL_ACPI`** (`drivers/thermal/Kconfig:79`, `depends on ACPI`, `bool`,
  `default y` — auto-y on any ACPI build, not user-prompted).
- Community configs: **`CONFIG_THERMAL_ACPI` is NOT present in `config.sky1` (6.18 LTS) nor
  `config-msr1-7.0.1`** (grep returns nothing; they carry `CONFIG_ACPI_THERMAL=y`, `CONFIG_THERMAL=y`,
  `CONFIG_THERMAL_OF=y`, etc., but no `CONFIG_THERMAL_ACPI`). Consistent with 6.18/7.0 targets where
  the symbol no longer exists. → **not `y`** there (absent/undefined).
- Neither the linux-sky1 6.18/7.0 tracks nor `msr1-7.0.1.patch` contain
  `thermal_acpi_get_thermal_zone_by_name` or `THERMAL_ACPI` (grep: zero references) → the 6.18/7.0
  community kernels do **not** backport the function either.

### T11(c) Which kernel introduced it / commit — not upstream; CIX BSP-local.
- **Does not exist upstream** in any version checked (6.6/6.12/6.18/master) — stated plainly.
- It is a **CIX BSP-local addition** to `drivers/acpi/thermal.c` in
  `cixtech/cix_opensource__linux` (6.6.89 line).
- No dedicated CIX commit message could be retrieved: the GitHub commits-for-path query for
  `drivers/acpi/thermal.c` returns mostly upstream 2023 "ACPI: thermal: …" reworks plus a bulk
  `fd1a9d06ce` "CIX P1 2025Q3 RELEASE" (2025-09-30); the function most likely arrived inside a CIX
  release squash rather than an individually-attributed commit. (Minor open item; the file:line +
  EXPORT_SYMBOL is the solid proof.) The related **trip-point library** (`thermal_acpi.c` +
  `CONFIG_THERMAL_ACPI`) **was upstream in v6.6** (Linaro/Intel 2023) and removed by v6.12.

## Bottom line
- **T11 verdict:** the ACPI-handle resolution path is a **CIX-6.6-BSP-only** capability. It is **not**
  an alternative to 0042 on the 6.18/7.0 community kernels (symbol+function absent; kmd ACPI branch
  compiles out; generic type-string lookup is used). **T9's conclusion stands and is NOT superseded:**
  for the 6.18 work, 0042 (or the tzgt shim) is still required. The only place "no 0042, no shim"
  ACPI-handle resolution exists is the CIX 6.6 vendor BSP — not the 6.18 target.
- **T10 verdict:** the CD8180 MSI quirk is a linux-sky1 root-port interrupt-path workaround (endpoint
  keeps MSI); it cannot explain the V100 BAR2/ACR data-path failure. No CIX 64-bit-BAR/ReBAR/
  prefetch-limit/CTO quirk exists in the public trees; bridge windows come from firmware _CRS and ATU
  outbound regions from the Cadence HPA layer. No NVIDIA ACR/secure-boot/flknvsmce/BAR0-mailbox code
  exists anywhere (searched).