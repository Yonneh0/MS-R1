# T7 / T8 addendum — community MS-R1 tree + mali_kbase power-model guard (auditor-b, 2026-12-21)

Read-only web/source research; no board contact. Every claim carries a URL or file:line.

## T7 — what "linux-sky1 for Minisforum MS-R1" actually contains

Repos: `RandomLemon/linux-sky1` and `EntropyGenerator/linux-sky1` are the **same content**
(both HEAD `278dc49b8db6887b6bb1ca7d021d1d3ae94e16d7`; the EntropyGenerator API now returns
"Moved Permanently" → repo id 1220639581, i.e. renamed/transferred mirror). They fork
`Sky1-Linux/linux-sky1` and add only: `.github/workflows/msr1-kernel.yml` (7.0.1),
`.github/workflows/msr1-kernel-6.18.yml` (KERNEL_VERSION 6.18.14), `msr1-7.0.1.patch`
(6,629,694 B consolidated 7.0.1 tree-as-patch), `config/config-msr1-7.0.1`. 391 tree entries.

### T7(a) MS-R1-specific content — essentially NONE beyond config + version suffix
- The 6.18 workflow (`msr1-kernel-6.18.yml`) = vanilla `linux-6.18.14.tar.xz` + `patches/*.patch`
  (the shared 6.18 LTS track) + `cp ../config/config-msr1-7.0.1 .config` + `make olddefconfig` +
  `make ... LOCALVERSION="-sky1-msr1" bindeb-pkg` → Actions artifact. The 7.0.1 workflow applies
  `msr1-7.0.1.patch` + the same config.
- Grepped `msr1-7.0.1.patch` and the tree for `MS-R1|MSR1|CP8180|MGP1WSB|Minisforum|dmi_|DMI|
  acpi_override|initrd|cmdline|udev|blacklist|quirk|tzgt|TZGT|mali|kbase|CIXH5000`: **no** ACPI
  override table / DSDT-SSDT injection / `acpi_override` / initrd table / udev rule / module
  blacklist / board cmdline / DMI quirk keyed to this board. The DMI/CMDLINE hits are the kernel's
  own generic Kconfig text carried by the consolidated patch; the mali/DTS hits are generic Sky1
  DTS (`arm,mali-valhall`, `mali_protected` reserved-memory, `arm,mali-simple-power-model`) plus a
  PS185 DP-to-HDMI bridge for the **Orange Pi 6 Plus** — not MS-R1.
- The only MS-R1 deltas: (1) `config/config-msr1-7.0.1`, which is **identical to the LTS
  `config.sky1` except `CONFIG_ARMCHINA_NPU_SOC_SKY1` is disabled** (verified by Compare-Object
  over the thermal/cooling/GPU/PCIe/OPP/EDAC/AER symbol set — the single difference); (2) the
  `-sky1-msr1` LOCALVERSION; (3) README/workflow framing.
- **Verdict: the README's "for Minisforum MS-R1" is largely marketing; the tree is the
  Radxa/Sky1-Linux patch set + config, with no MS-R1 board-quirk layer.** (Caveat: I grepped the
  msr1 patch + tree paths, not all 141 `patches/` files line-by-line; the MS-R1 6.18 build uses
  the shared `patches/` + `config-msr1`, and that config delta is just the NPU.) A DMI-board-
  detection patch exists but only in the 6.19 track (`patches-latest/0081-scripts-sky1_lib-Add-
  DMI-board-detection-for-ACPI-bo.patch`), not in the MS-R1 6.18 path.

### T7(b) config — the gating answer (real paths; there is NO `debian/config/arm64/config`)
The repo has no `debian/` dir. The configs are `config/config.sky1` (6.18 LTS) and
`config/config-msr1-7.0.1` (the MS-R1 6.18 build uses the latter). **They are identical in every
queried subsystem except `CONFIG_ARMCHINA_NPU_SOC_SKY1` (y → not set).** Requested symbols (both
files):
- `CONFIG_ACPI_THERMAL=y` (+`_LIB=y`) → ACPI thermal zones (acpitz/TZGT) register. **thermal_zone
  behaviour preserved.**
- `CONFIG_CPU_THERMAL=y`, `CONFIG_CPU_FREQ_THERMAL=y`.
- `CONFIG_DEVFREQ_THERMAL=y` → devfreq cooling devices (`devfreq-CIXH5000:00` class). **cooling-
  device behaviour preserved.**
- `CONFIG_THERMAL=y`, `THERMAL_HWMON=y`, `THERMAL_EMULATION=y`; gov STEP_WISE=y (default),
  POWER_ALLOCATOR=y; FAIR_SHARE/BANG_BANG/USER_SPACE not set.
- `CONFIG_DRM_PANTHOR=m` (upstream Arm Mali driver) **plus** vendor display: `DRM_CIX=m`,
  `DRM_LINLONDP=m`, `DRM_TRILIN_DP_CIX=m`, `DRM_TRILIN_DPSUB=m`, `DRM_CIX_VIRTUAL=m`,
  `DRM_CIX_EDP_PANEL=m`, `DRM_SKY1=m`, `DRM_MALI_DISPLAY=m`, `VIDEO_LINLON=m`.
- `CONFIG_PCI_SKY1=y`, `PCIE_CADENCE=y`, `PCIE_CADENCE_HOST=y`.
- `CONFIG_PM_OPP=y`, `PM_DEVFREQ=y` (SIMPLE_ONDEMAND=y, USERSPACE=y, PASSIVE=m), `PM_DEVFREQ_EVENT=y`.
- `CONFIG_EDAC=y`, `EDAC_GHES=y`, `EDAC_SUPPORT=y`.
- `CONFIG_PCIEAER=y`, `ACPI_APEI_PCIEAER=y` → **AER reporting on** (PCIEAER_INJECT not set).
- No `ARM_CIX_COOLING`-style symbol exists; cooling-adjacent vendor bits: `SENSORS_CIX_FAN=m`,
  `SKY1_WATCHDOG=y`, `SKY1_GPT_TIMER=y`, `CIX_SKY1_SOCINFO=y`, `PWM_SKY1=y`, `CLK_SKY1_ACPI=y`,
  `USB_CDNSP_SKY1=y`.
- **Delta that decides thermal/cooling/GPU on a 6.18.1 build vs the running 6.6.10 vendor kernel:**
  the 6.18 community build keeps ACPI thermal + devfreq cooling + AER + the vendor display stack,
  and **adds DRM_PANTHOR** — but carries **no `mali_kbase`** (the CIX DDK is out-of-tree, not a
  kernel config; 6.18 drives the GPU via panthor). So defect-1/defect-2 (mali_kbase zone-name +
  power-model NULL deref) **do not apply the same way on 6.18** — panthor uses a different thermal
  binding. `ARMCHINA_NPU_SOC_SKY1` is off in the MS-R1 config (matches issue #12: kernel crashes
  unless the NPU is disabled). Caveat: 6.18.x has its own reported sky1-pcie root errors (#11/#5).

### T7(c) APT repo — `https://sky1-linux.github.io/apt` (source repo `Sky1-Linux/apt`, 138 entries)
- Suite `sid`, components `main latest rc next non-free-firmware`, arch arm64.
  `dists/sid/Release` Date: Sat, 07 Mar 2026 21:56:46 UTC.
- **6.18 track = 6.18.11, NOT 6.18.1.** From `dists/sid/main/binary-arm64/Packages`:
  - `linux-image-6.18.11-sky1.r1` → `pool/main/l/linux-sky1/linux-image-6.18.11-sky1.r1_1_arm64.deb`
  - `linux-headers-6.18.11-sky1.r1` → `pool/main/l/linux-sky1/linux-headers-6.18.11-sky1.r1_1_arm64.deb`
  - meta `linux-sky1` / `linux-image-sky1` / `linux-headers-sky1` = `6.18.11-1` →
    `pool/main/l/linux-sky1-meta/…` (Maintainer "Entrpi <entrpi@proton.me>").
  - latest = 6.19.4, next = 6.19.0, rc = empty (Packages size 0).
- **No `linux-source`, no `.dsc`, no `.changes`, no source package** anywhere (tree holds only
  binary .debs; the `Source:` stanzas in Packages are binary-control fields for ffmpeg/gstreamer).
  **You cannot diff the built config against yours without building** — extract
  `/boot/config-6.18.11-sky1.r1` from the image/headers deb. The MS-R1 6.18.14 build is an
  **Actions artifact only**, not in APT.

### T7(d) issues (MS-R1 / Mali / DP-HDMI / AER / thermal)
`Sky1-Linux/linux-sky1` (56 issues+PRs):
- **MS-R1:** #12 "MS-R1 experience report & findings" (closed 2026-12-14, opened 2026-02-13) —
  ran **6.18.10** on MS-R1: `rtl8127` 10GbE missing; **`armchina_npu` must be disabled or the
  kernel crashes**; USB-C DP works but monitor-USB doesn't; "more stable than vendor 25Q4 kernel".
  #35 "config: xt_nat … r8169 for the MS-R1 NICs" (open, 2026-10-01).
- **PCIe/AER:** #11 "sky1-pcie.4.auto: root err on O6N" (open, 2026-03-02) — sky1-pcie errors,
  occasional panic, needs clean power cycle; #5 "sky1-pcie error … 6.18.5" (closed, 2026-01-20);
  #16 "Root cause identified: SMMU event queue interrupt storm … freezes" (closed, 2026-02-22);
  #23 "CONFIG_PCIE_CADENCE_PLAT_HOST … broken" (open, 2026-04-09).
- **DP/HDMI/display:** #7 "linlon_dp panics in ACPI mode" (closed, 2026-02-03); #6 "…6.18.x …
  crashes in linlondp and cix_" (open, 2026-01-29); #26 "linlondp Firefox crashes" (open,
  2026-04-17); #19 "HDMI/DP audio … freeze" (open, 2026-03-02); #30 "patches … hdmi issues"
  (open, 2026-05-11); #28 "audio hangs the kernel on 6.19.4" (closed, 2026-05-04).
- **thermal:** none titled thermal; #33 "ACPI and DT expose incomplete CPU topology" (open,
  2026-06-27) adjacent.
`Sky1-Linux/cix-gpu-kmd` (3): #3 "failure to load mali_kbase.ko" (closed, 2026-05-07); #2
"Failing to build on current Sky1-linux" (open, 2026-03-26); #1 "Actually doesn't build"
(closed, 2026-02-20). `RandomLemon/linux-sky1`: 0 issues.
- **"Someone ran the GPU on 6.18":** **no public evidence.** #12 is NIC/NPU/USB-C-DP, not GPU
  compute; the GPU-driver repo's issues are build/load failures. README claims 6.18-6.19 "Builds"
  but #2 says it fails to build on current Sky1-linux.

## T8 — mali_kbase power-model guard

### T8(a) the guard, quoted (Sky1-Linux/cix-gpu-kmd@main, r54p1)
`drivers/gpu/arm/midgard/platform/sky1/mali_kbase_config_sky1.c:259-277`:
```c
static void sky1_power_model_work_handler(struct work_struct *work)
{
	struct kbase_device *kbdev = container_of(work, struct kbase_device, sky1_power_work);
	u32 power;
	u32 static_power = get_sky1_static_power(kbdev);

	if (!kbdev->ipa.configured_model)      /* <-- the guard, :265 */
		return;                         /* <-- :266 */

	mutex_lock(&kbdev->ipa.lock);
	kbase_get_real_power_locked(kbdev, &power, kbdev->current_nominal_freq,
					(kbdev->current_voltages[0] / 1000));
	mutex_unlock(&kbdev->ipa.lock);

	if(power > static_power)
			power -= static_power;

	mali_writel(power, kbdev->dynamic_power_addr);
}
```
Timer gate also differs: cix-gpu-kmd starts the timer only `if (enable_sky1_power_model &&
kbdev->devfreq)` (:290); the vendor starts it on `enable_sky1_power_model` alone (:316).

### T8(b) release + symbols
- Tree = **ARM Mali DDK r54p1** (README: "Based on ARM Mali DDK r54p1 sources from the CIX
  cix-go-2025q4 SDK, with patches to build against mainline kernels 6.12 through 7.0";
  dkms.conf PACKAGE_NAME=cix-gpu-kmd, PACKAGE_VERSION=1.0.0).
- Guard depends on `kbdev->ipa.configured_model` (field of `struct kbase_ipa`, set in
  `mali_kbase_ipa.c` `kbase_ipa_init` :328-337) and calls `kbase_get_real_power_locked`
  (`mali_kbase_ipa.c:663` under `#if !IS_ENABLED(CONFIG_MALI_CIX_POWER_MODEL)`, and `:759` for
  the CIX variant) + `get_sky1_static_power` (ipa.c:655).

### T8(c) the same NULL path exists in the vendor r53p0-lineage kmd
Vendor public kmd = `cixtech/cix_opensource__gpu_kernel`, branch `cix_p1_k6.6_master` (6.6.89
lineage; a separate `cix_r54p1-11eac0_dev` branch exists, not fetched). I could not tie master to
the exact "r53p0-00eac0" string from a version file, but its code matches the board's crash path:
- `platform/sky1/mali_kbase_config_sky1.c:287-303` `sky1_power_model_work_handler` has **NO
  `configured_model` guard** — straight `mutex_lock(&kbdev->ipa.lock); kbase_get_real_power_locked(…)`
  (:293-295). Timer start (:316) has **no `&& kbdev->devfreq`** condition.
- `ipa/mali_kbase_ipa.c` is line-for-line identical to cix-gpu-kmd at every relevant site
  (configured_model :283/284/287/328/329/334/337/347/444; get_current_model callers :532/679/774/910;
  kbase_get_real_power_locked :663/759; export :840; wrapper :851).
- Crash path reproduced: work handler → `kbase_get_real_power_locked` → `get_current_model`
  (ipa.c:432-458) returns `kbdev->ipa.configured_model` (**NULL when IPA init failed**) →
  `model->ops->get_dynamic_coeff(model, …)` NULL-deref. Matches the measured
  `sky1_power_model_work_handler+0x78 → kbase_get_real_power_locked+0xc8`, x22=0.

### T8(d) is the 2-line guard sufficient? — for the measured crash YES; as full hardening NO
`get_current_model()`'s result is dereferenced **without a NULL check** at four sites; the
work-handler guard only blocks the timer-driven entry:
- `mali_kbase_ipa.c:681` — `model->ops->get_dynamic_coeff(...)` in
  `kbase_get_real_power_locked` variant #1 (`#if !IS_ENABLED(CONFIG_MALI_CIX_POWER_MODEL)`, :662).
- `mali_kbase_ipa.c:776` — same deref in variant #2 (CONFIG_MALI_CIX_POWER_MODEL, :759); has a
  gpu-powered early-return (:769) and a fallback retry (:778-782) but the **first** deref is unguarded.
- `mali_kbase_ipa.c:912` — `model->ops->reset_counter_data(model)` in `kbase_ipa_reset_data()`
  (:888, under `#if !IS_ENABLED(CONFIG_MALI_CIX_POWER_MODEL)`, :907).
- `mali_kbase_ipa.c:533` — `get_static_power_locked(kbdev, model, …)` in `kbase_get_static_power()`
  (:516) — but this whole block is `#if KERNEL_VERSION < 5.10` (:543), so **compiled out on 6.6**.
Plus `kbase_get_real_power_locked` is exported (`KBASE_EXPORT_TEST_API`, :840) and wrapped (:851),
so any other caller in the NULL-configured_model state would still oops.

**Decision input:** the 2-line guard (`if (!kbdev->ipa.configured_model) return;` at the top of
`sky1_power_model_work_handler`) is **sufficient for the measured panic-loop** — it blocks entry
before the NULL deref — and it is exactly what CIX/Sky1-Linux shipped in r54p1 (they added neither
a check inside `get_current_model` nor inside `kbase_get_real_power_locked`). It is **not** a
complete hardening: ipa.c:681/776/912 remain unguarded for other callers. For defense-in-depth put
the same check inside `get_current_model()` (or at the top of `kbase_get_real_power_locked`) — one
place covers all callers — but note the community did not, so the 2-line backport is the proven-
minimal fix. Replacing the module with cix-gpu-kmd r54p1 additionally brings the `&& kbdev->devfreq`
timer gate (a second independent defense), but r54p1 targets 6.12–7.0 kernels, **not** the 6.6.10
vendor kernel, so it is not a drop-in for the running board.