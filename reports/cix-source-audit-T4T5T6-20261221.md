# CIX source audit — T4 / T5 / T6 (auditor-b, 2026-12-21)

Read-only web/source research. No board contact, no `r1` access. Every claim below is
backed by a URL or a file:line in a repo I fetched; where I could not prove something I
say so explicitly.

Repo states fetched 2026-12-21:
- `cixtech/cix_opensource__linux` @ `cix_p1_k6.6_master` (HEAD `9c2c8c5`, "usb: audio:
  Suppress spurious -ENODEV errors during disconnect"). Sparse-fetched via
  `git clone --depth 1 --filter=blob:none` + `git grep`/`git show` (Windows checkout of the
  full tree fails on the reserved name `drivers/gpu/drm/nouveau/nvkm/subdev/i2c/aux.c`;
  irrelevant to the paths audited).
- `cixtech/cix-linux-main` @ `main` (patches-6.18 / patches-7.0 / patches-7.3 / config /
  README).
- `Sky1-Linux/linux-sky1`, `RandomLemon/linux-sky1`, `EntropyGenerator/linux-sky1` (trees +
  READMEs).
- `Sky1-Linux/cix-gpu-kmd` @ `main` (public mali_kbase).
- `cixtech/cix-manifest`, `cixtech/linux_repo__cix_build_scripts`,
  `cixtech/cix_p1_ubuntu_adaption_debs`, `cixtech/linux_repo__cix_debian12`,
  `cixtech/cix-developer-docs` (empty), `cixtech/linux-mainline`.

---

## T4 — where the real CIX BSP 6.6 source lives; exact-running-kernel source; AER fix; thermal.c

### T4.1 Is the CIX BSP 6.6.x source public, and where?

**Yes — exactly one public repo: `https://github.com/cixtech/cix_opensource__linux`.**
Default branch `cix_p1_k6.6_master`. `git ls-remote --heads` returns:

| branch | HEAD |
|---|---|
| `cix_p1_k6.6_master` (default) | `9c2c8c53ac83654ec452345ad0e539a265f02cf2` |
| `cix_k6.6.89_2026q3` | `9c2c8c53ac83654ec452345ad0e539a265f02cf2` (== master) |
| `cix_k6.6.89_2026q2` | `2ec99ef99058b6dbcf4321975e5958fd216218ed` |
| `cix_k6.6.89_2025q4` | `3f327149376a6bf1a10c06017b553340323f88db` |
| `cix_p1_A16_K6.6_2025Q3_dev` | `9c2c8c53ac83654ec452345ad0e539a265f02cf2` |
| `cix_p1_k6.6_xenomai3` / `xenomai4` | `ef3ab261…` / `da607772…` |

`git ls-remote --tags` (filtered `6.6`) returns exactly three tags:
`p1_6.6.89_v1.0.0`, `p1_6.6.89_v2.0.0`, `p1_6.6.89_v3.0.0`.
**There is no 6.6.10 branch or tag.** `Makefile` at master: `VERSION=6 PATCHLEVEL=6
SUBLEVEL=89` → the public tree is **6.6.89**, not the board's 6.6.10.

`drivers/pci/controller/cadence/` at master contains `pci-sky1.c` (69,897 B),
`pci-sky1.h` (4,303 B), `pci-sky1-debugfs.c/.h`, alongside `pci-j721e.c`,
`pcie-cadence*.c/.h`. **`pci-sky1.c`/`.h` exist here** (they do not exist in vanilla 6.6;
the CIX lineage is the only source). Proof of lineage: this repo's `pci-sky1.c`/`.h` are
**byte-identical** to our `pcie/aer-port/refs/6.6-pci-sky1.c`/`.h` —
SHA256 `E79D7EB5…90D0` (.c) and `A1DF3870…1FC700` (.h) match on both sides. So the
"6.6 refs" the port was validated against **are** the CIX BSP 6.6.89 files.

The three community repos are **not** a 6.6 source:
- `Sky1-Linux/linux-sky1` (385 tree entries): patches-only, four tracks — `patches/`
  (v6.18.x LTS), `patches-latest/` (v6.19.x), `patches-rc/`, `patches-next/` (origin/master).
  **No 6.6 track, no kernel source, no `pci-sky1.c` file** (only patches that create/modify
  it for 6.18/6.19, e.g. `patches-latest/0002-pci-cadence-Add-CIX-Sky1-PCIe-host-controller-driver.patch`).
  README: boards = **Radxa Orion O6 / O6N** (no MS-R1); APT repo
  `https://sky1-linux.github.io/apt` (components `main`/`latest`/`rc`/`next`).
- `RandomLemon/linux-sky1` and `EntropyGenerator/linux-sky1`: **the same repository content**
  — both resolve to HEAD `278dc49b8db6887b6bb1ca7d021d1d3ae94e16d7` and identical READMEs
  ("linux-sky1 for Minisforum MS-R1"). MS-R1 fork of Sky1-Linux adding
  `.github/workflows/msr1-kernel.yml` + `msr1-kernel-6.18.yml` and `msr1-7.0.1.patch`;
  kernels are built as GitHub-Actions artifacts ("6.18 Kernel recommended"), grub example
  `7.0.1-sky1-msr1`. Same four patch tracks, **no 6.6**.

### T4.2 Does the vendor ship a `linux-source`/`.dsc` for `6.6.10-cix-build-generic`?

**Not found anywhere public. I could not prove existence; I can state what is absent.**
- No 6.6.10 ref in `cix_opensource__linux` (above).
- The board package version `6.6.10-gb5b0f59a94f9-2` carries git fragment `b5b0f59a94f9`.
  `GET /repos/cixtech/<repo>/commits/b5b0f59a94f9` returns **404 "No commit found for SHA"**
  for `cix_opensource__linux`, `linux_repo__cix_build_scripts`, `cix-manifest`,
  `cix_p1_ubuntu_adaption_debs`, `linux-mainline` (control: a known-good SHA resolves).
- `cix-developer-docs` repo is **empty** (API 404 "This repository is empty").
- `cix_p1_ubuntu_adaption_debs/debs` holds only driver debs (alsa/bt/firmware/noe/npu/vpu/
  wlan) + `cix-go-2025q3.tar.gz` — **no kernel source package**.
- `cix-manifest/default.xml` pins `linux` → `cix_opensource__linux` @
  `refs/tags/p1_6.6.89_v3.0.0` (upstream `cix_k6.6.89_2026q3`) — the public line is 6.6.89.
- Web search for a public CIX apt repo / `6.6.10-cix` / `7.3.9-cix` source: no results.
- `linux_repo__cix_debian12/script` is postinstall scripts only; the kernel enters the image
  via the manifest above.

**Conclusion (stated plainly):** the exact `6.6.10-cix-build-generic` tree is **not publicly
available**. The closest public source is the **6.6.89** BSP (`cix_opensource__linux`), which
is *newer* than the running kernel and may differ from it. I cannot exclude that the 6.6.10
state exists in unreachable/internal history of `cix_opensource__linux` (a full-history clone
was not performed); every *current* ref is 6.6.89 and commit `b5b0f59a94f9` is not resolvable.
The board's `linux-headers-6.6.10-cix-build-generic` and orphaned `linux-image-7.3.9-cix-r1`
came from the vendor image / an internal repo that is not publicly mirrored.

### T4.3 Does the BSP source already contain the AER storm fix? — **NO. The port is not obsolete.**

Searched the 6.6.89 BSP `pci-sky1.c/.h` and **all 105 patches of `patches-6.18`** for the
fix fingerprints (`clear_local_aer`, `aer_irq_handler` spurious guard, `sky1_aer_stats`,
`struct sky1_aer`, `Root Error Command`, `PCI_ERR_ROOT_UNCOR_STAT`, `aer_guard`,
`SKY1_AER_SPURIOUS`).

What the 6.6.89 BSP **has** (older AER infrastructure, `pci-sky1.c`/`.h` @
`cix_p1_k6.6_master`):
- `.h:85` `struct sky1_aer_stats {…}`; `.h:148` `spinlock_t aer_lock`; `.h:150`
  `bool is_aer_uncor_panic`; `.h:161-163` `aer_c_irq/aer_f_irq/aer_nf_irq`; `.h:165`
  `struct sky1_aer_stats aer_stats;`; `.h:166` `bool aer_uncor_dump;`
- `.c:553` `sky1_pcie_handle_rp_aer_irq()`, `.c:626` `sky1_pcie_handle_ep_aer_irq()`,
  `.c:681` `sky1_pcie_aer_irq_handler()` (reads/clears `PCI_ERR_ROOT_STATUS`, dispatches on
  `_AER_ERR_STATUS_MASK`), `.c:739-747` three `devm_request_threaded_irq(... IRQF_ONESHOT)`.

What it **lacks** (the PR #103 storm fix):
- **No `clear_local_aer`** (zero hits anywhere in the tree or in any patch).
- **No `struct sky1_aer_guard` / `aer_guard[3]` / `SKY1_AER_SPURIOUS_LIMIT`** (zero hits).
- **The IRQ handler has no spurious guard**: `.c:703-716` reads root status, clears it, and
  if no error-status bits are set falls into `sky1_pcie_handle_rp_aer_irq()` and returns
  `IRQ_HANDLED` unconditionally; `dev_info` on every interrupt (no rate limit).
- **The Root Error Command offset bug is still present**: `pci-sky1.c:623`
  `writel(reg32, reg_base + offset + PCI_ERR_ROOT_COMMAND);` uses `offset` (the PCI_EXP
  capability offset from `cdns_pcie_find_capability`, `.c:573`) instead of `aer_offset`.
  PR #103 (`inner-7.3.patch`) changes exactly this to
  `writel(root_cmd, reg_base + aer_offset + PCI_ERR_ROOT_COMMAND)`.

`patches-6.18` also does **not** contain the fix:
- `0031-add-cix-vendor-pci-driver.patch` adds `pci-sky1-cix.c` (2,578 lines) carrying the
  **same bug** — patch line 589: `+ writel(reg32, reg_base + offset + PCI_ERR_ROOT_COMMAND);`
- `0032-pci-cadence-sky1-cix-fix-…patch` touches `sky1_pcie_aer_irq_handler` but only
  renames `CDNS_PCIE_RP_BASE`→`CDNS_PCIE_HPA_RP_BASE` and
  `cdns_pcie_find_ext_capability`→`sky1_cdns_pcie_find_ext_capability`; it does **not** fix
  the offset bug or add a guard.
- Grep of all 105 patches-6.18 for the fingerprints hits only 0031/0032 (above). `patches-7.0`
  and `patches-7.3` carry the same PCI set (0030/0031/0032/0035/0039) and no AER patch.

**Correction to `pcie/aer-port/PARTIAL-STATUS.md:22-24`:** it claims the patch anchors
`struct sky1_aer_stats aer_stats;` / `bool aer_uncor_dump;` are "7.3-era members that DO NOT
EXIST in 6.6 (verified: no aer_* in refs .h)". **That is false for the refs on disk.**
Both `refs/6.6-pci-sky1.h` (lines 165-166) and `refs/6.6-old-pci-sky1.h` (lines 157-158)
contain `aer_stats`/`aer_uncor_dump`, and the 6.6.89 BSP `.h` has the full aer_* set. The
.h hunk's anchor lines exist; whatever made `git apply --check` fail at "cluster B" was not
missing members (likely context drift elsewhere). The .c-side drift (cluster A) and the
missing storm-fix components remain real.

**Bottom line:** the 6.6.89 BSP has the *pre-fix* AER machinery with the Root-Command offset
bug and no spurious guard; neither the BSP nor any CIX patch set contains PR #103. Route D /
`4016-6.6.10-final.patch` is still the only public source of the fix. For a 6.18 build the fix
must be re-ported onto `pci-sky1-cix.c` (the 6.18 BSP driver name), same mechanical work.

### T4.4 Does the BSP `drivers/acpi/thermal.c` have the devfreq branch (CIX 0060)?

**The 6.6 BSP has devfreq-cooling binding, but NOT in `acpi_thermal_should_bind_cdev()` —
that function does not exist in the 6.6 lineage at all.** `git grep
acpi_thermal_should_bind_cdev` over `drivers/acpi` @ 6.6.89: **zero hits**. The
`should_bind_cdev` filter is a 6.18/7.0-era refactor; patch 0060 targets it.

The 6.6.89 implementation lives in the bind/unbind ops callback
`acpi_thermal_cooling_device_cb()` (`drivers/acpi/thermal.c:620-696`), quoted:

```c
612  static bool check_cdev_type(struct thermal_cooling_device *cdev, const char *type)
613  {
614  	if (cdev->type && !strncmp(cdev->type, type, strlen(type)))
615  		return true;
616  	else
617  		return false;
618  }
...
624  	struct acpi_device *device = cdev->devdata;
...
633  	if (check_cdev_type(cdev, "devfreq")) {
634  		struct devfreq_cooling_device *dfc = (struct devfreq_cooling_device *)cdev->devdata;
635  		device = to_acpi_device_node(dfc->devfreq->dev.parent->fwnode);
636  	}
...
648  			dev = acpi_fetch_acpi_dev(handle);
649  			if (dev != device)
650  				continue;
```

i.e. it resolves a `devfreq*` cdev to its real ACPI device via
`dfc->devfreq->dev.parent->fwnode` (same mechanism as 0060, but **without** 0060's NULL
guards `dfc && dfc->devfreq && …->fwnode` and without 0060's `pr_debug`), then compares
against `acpi_fetch_acpi_dev(handle)` for each handle in the zone's passive/active lists.
`#include <linux/devfreq_cooling.h>` at `thermal.c:33`, and
`include/linux/devfreq_cooling.h:65` **already exposes `struct devfreq_cooling_device`** —
the same header move 0060 performs for 6.18. Present identically in all three 6.6.89 branches
(`cix_k6.6.89_2025q4/_2026q2/_2026q3`; thermal.c 32,856 bytes each).

0060's own commit message says it "brings the 7.0 ACPI thermal binding behavior **in line with
the 6.6 BSP**" — confirming devfreq-cooling binding is a 6.6-BSP-native feature and 0060 is
the 6.18/7.0 port of it.

**Answer to the board question:** backporting **0060 to 6.6.10 is the wrong target** (the
function it patches does not exist in 6.6). For the unbound `devfreq-CIXH5000:00`:
- If the board's 6.6.10 predates the devfreq branch (plausible — it is older than the whole
  public 6.6.89 line, and I **cannot verify** 6.6.10's content), the fix is to backport the
  **6.6.89-style branch** into `acpi_thermal_cooling_device_cb`, not 0060.
- If 6.6.10 already has the branch, the unbound state is a firmware/binding-path issue
  (TZGT's `_PSL` must list the GPU's ACPI handle and the cdev's parent fwnode must resolve to
  it) — needs board-side verification.
- Note the GPU dmesg "Continuing without devfreq" coexists with `cooling_device12` existing,
  so a devfreq cooling device *is* registered; the failure is in binding, not registration.

---

## T5 — CIX patch 0042 in detail

**Files:** `patches-6.18/0042-thermal-set-thermal_zone-type-from-firmware-in-acpi_.patch`,
`patches-7.0/…`, `patches-7.3/…` — **byte-identical content** in all three (only the hunk
offset differs: `@@ -620,16` in 6.18 vs `@@ -621,16` in 7.0/7.3). Author Jianfeng Liu
<Jianfeng.Liu@cixtech.com>, 2026-05-21. One file, `drivers/acpi/thermal.c`, +3/−2.

**The diff (quoted verbatim):**
```diff
@@ -620,16 +620,17 @@ static int acpi_thermal_register_thermal_zone(struct acpi_thermal *tz,
  					      unsigned int trip_count,
  					      int passive_delay)
 {
+	const char *tz_type = acpi_device_bid(tz->device);
 	int result;
 
 	if (trip_count)
 		tz->thermal_zone = thermal_zone_device_register_with_trips(
-					"acpitz", trip_table, trip_count, tz,
+					tz_type, trip_table, trip_count, tz,
 					&acpi_thermal_zone_ops, NULL, passive_delay,
 					tz->polling_frequency * 100);
 	else
 		tz->thermal_zone = thermal_tripless_zone_device_register(
-					"acpitz", tz, &acpi_thermal_zone_ops, NULL);
+					tz_type, tz, &acpi_thermal_zone_ops, NULL);
```

**What it changes:** every ACPI thermal zone stops registering under the hardcoded type
`"acpitz"` and instead registers under `acpi_device_bid(tz->device)`.

**What string that produces (the load-bearing question):**
- `acpi_device_bid(d)` is `#define acpi_device_bid(d) ((d)->pnp.bus_id)`
  (`include/acpi/acpi_bus.h:250`); `bus_id` is `typedef char acpi_bus_id[8]` documented
  `/* Object name */` (`acpi_bus.h:220,239`).
- `pnp.bus_id` is set in `drivers/acpi/scan.c:1114-1144`: comment *"The device's Bus ID is
  simply the object name"*, filled via `acpi_get_name(device->handle, ACPI_SINGLE_NAME,
  &buffer)` then `strcpy(device->pnp.bus_id, bus_id)` (trailing underscores stripped from
  positions 3..2). For `\_SB_.TZGT` this yields **`"TZGT"`** (uppercase, as declared).
- Cross-check in the same tree: `drivers/acpi/thermal.c:1021` already does
  `strcpy(tz->name, device->pnp.bus_id);` and `:1040-1041` prints
  `acpi_device_bid(device)` for the zone — so for a thermal zone `bus_id` == the AML object
  name. (6.6 also caches it in `struct acpi_thermal.name`, `thermal.c:127`.)

**Does the firmware GPU zone then register with a type mali_kbase accepts? — YES, and this
corrects the prior audit.** `mali_kbase` resolves via
`thermal_zone_get_zone_by_name("tzgt")`. That function
(`drivers/thermal/thermal_core.c:1507-1532` in the 6.6.89 BSP; **identical in upstream
torvalds v6.6** at `thermal_core.c:1492-1518`) matches with:
```c
if (!strncasecmp(name, pos->type, THERMAL_NAME_LENGTH)) {   /* thermal_core.c:1517 */
```
`strncasecmp` is **case-insensitive**, so registered type `"TZGT"` matches the query
`"tzgt"`. Uniqueness handling (`:1523-1528`): `found==0` → `-ENODEV`; `found>1` → `-EEXIST`.
On this board only TZGT matches "tzgt" (the other zones are TZB0/TZB1/TZM0/TZM1), so the
lookup succeeds uniquely.

Therefore the caveat in `docs/platform/kernel-upgrade-6.18.md:61` ("acpi_device_bid() yields
the ACPI unique-id/namespace form, so case/path may not match kbase's … 'tzgt'") is
**resolved and its worry is unfounded**: the value is the object name `TZGT`, and the lookup
is case-insensitive. **With 0042 applied, the firmware TZGT zone becomes resolvable by
mali_kbase, and the `tzgt` stand-in shim is unnecessary for the name-resolution half of
defect 1.** (Live-boot confirmation of the resulting `type` string is still cheap insurance,
but the source-level case objection does not hold.)

**Applicability to 6.6.10:** mechanism applies, **hunk does not apply verbatim**.
- 0042's context assumes the 6.18/7.0 signature
  `acpi_thermal_register_thermal_zone(struct acpi_thermal *tz, unsigned int trip_count,
  int passive_delay)`. The 6.6 BSP signature is `…(struct acpi_thermal *tz)`
  (`thermal.c:747`), computing trip_count/passive_delay internally, and its registration call
  differs (`thermal.c:823-830`: `thermal_zone_device_register_with_trips("acpitz",
  tz->trip_table, trip_count, 0, tz, &acpi_thermal_zone_ops, &tzp, passive_delay, …)`).
- Everything 0042 needs exists in 6.6: `acpi_device_bid` (acpi_bus.h macro), `tz->device`
  (`struct acpi_thermal.device`, `thermal.c:126`), and the 6.6 code already stores the same
  value in `tz->name` (`thermal.c:1021`), so a 6.6 backport can use `tz->name` or
  `acpi_device_bid(tz->device)` interchangeably. The 6.6.89 BSP hardcodes `"acpitz"`
  (`thermal.c:823`) — i.e. **0042 is absent from the 6.6 lineage too**, so it is genuinely
  new even relative to the running kernel's family.
- 6.6.10 itself: unverifiable (source not public), but 6.6.89 lacking it strongly implies
  6.6.10 lacked it.

**Dependencies:** **none on 0060** (0042 changes zone *registration type*; 0060 changes
*cooling-device binding*; different functions, disjoint hunks in the same file). No other
patch in the set is required by 0042. (0063 GPU-energy-model is thermal-adjacent but
independent.)

**Scope limits:** 0042 fixes name resolution only. It does **not** by itself fix defect 2
(the `sky1_power_model_work_handler` NULL deref) — though if the zone resolves, IPA/power-model
init succeeds and defect 2's trigger path is not entered (inference, not proven). It does not
touch the unbound devfreq cooling device (that is the 0060 / 6.6-branch domain, T4.4).

---

## T6 — integration backlog from CIX's own patch set

Set measured: `patches-6.18` = **105 patches** (96 numbered `0xxx`, 8 `1xxx` linlondp, 3
`2xxx` firmware-compat); `patches-7.0` and `patches-7.3` are near-identical siblings (7.3 adds
panthor `00111-00116` and `1008`). A prior "~55" estimate undercounts; the 0xxx series has gaps
(e.g. no 0036/0046/0056/0069).

Ranking key: **(matches a measured defect) × (applies to a 6.18.1 build) × (integration
risk)**. "In 6.6.89 BSP?" = whether the running-lineage BSP already carries the equivalent
(verified by grep of `cix_opensource__linux@cix_p1_k6.6_master` where noted; otherwise
presumed present in 6.6 form, not individually verified).

### Tier 1 — direct hit on a board-measured defect, low risk

| # | patch | what it fixes | defect addressed | type | in 6.6.89 BSP? | risk |
|---|-------|---------------|------------------|------|----------------|------|
| 1 | **0042** thermal: set zone type from firmware | zone type `"acpitz"` → AML object name (`TZGT`); kbase lookup is case-insensitive → resolves | **Defect 1** (GPU zone unresolvable by `mali_kbase`; tzgt shim) | kernel, `drivers/acpi/thermal.c`, +3/−2 | **NO** (hardcoded `"acpitz"`, thermal.c:823) | **LOW** — 3 lines; needs re-wrap to 6.6 signature; makes tzgt shim unnecessary |
| 2 | **mali_kbase guard** (not a cix-linux-main patch — public `Sky1-Linux/cix-gpu-kmd`) | `sky1_power_model_work_handler()` gains `if (!kbdev->ipa.configured_model) return;` (`mali_kbase_config_sky1.c:265-266`) | **Defect 2** (NULL deref → panic loop on Q3 firmware, default params) | out-of-tree module | n/a (mali_kbase is out-of-tree; factory r53p0 lacks the guard) | **LOW-MED** — 2-line backport to r53p0, or move to cix-gpu-kmd (r54p1, builds 6.12–7.0, **not** 6.6.10) |
| 3 | **AER storm fix** (our `4016-6.6.10-final.patch` / PR #103) | spurious-IRQ guard + `clear_local_aer` + Root-Command offset bugfix in the Sky1 host bridge | **AER interrupt storm** (measured) | kernel, `pci-sky1*.c` | **NO** — absent from BSP *and* from patches-6.18/7.0/7.3 (0031 ships the bug at its line 589; 0032 doesn't fix it) | **MED** — existing port; for 6.18 re-target `pci-sky1-cix.c` |

### Tier 2 — defect-adjacent, medium risk / needs board verification

| # | patch | what it fixes | defect addressed | type | in 6.6.89 BSP? | risk |
|---|-------|---------------|------------------|------|----------------|------|
| 4 | **0060** ACPI: thermal bind devfreq cooling via devfreq parent fwnode | devfreq cdev never bound (compares `devdata` vs `acpi_fetch_acpi_dev` only) | unbound `devfreq-CIXH5000:00` / `thermal_zone4 bound_cdevs=0` | kernel, thermal.c + devfreq_cooling.c/h | **equivalent YES** (6.6 branch in `acpi_thermal_cooling_device_cb`, thermal.c:633-636; struct already in devfreq_cooling.h:65) — but 0060 itself patches `acpi_thermal_should_bind_cdev`, **absent in 6.6** | **MED** for 6.18; **wrong target for 6.6** — backport the 6.6-style branch instead |
| 5 | **0063** thermal: register GPU Energy Model using SCMI (DPTSW-16421) | devfreq cooling EM only via DT `dynamic-power-coefficient`; adds SCMI-read EM | GPU thermal/power ecosystem (defect 1's consumer side) | kernel, new `drivers/thermal/cix/cix_scmi_em.c` + scmi_perf_domain hooks | **YES** (`drivers/thermal/cix/cix_scmi_em.c`, `CIX_SCMI_ENERGY_MODEL` present) | **LOW-MED** (additive) |
| 6 | **0051/0052/0064** CIX thermal IPA driver + support + enhance | CIX thermal-management (IPA) stack | thermal management broadly | kernel, new drivers | presumed YES in 6.6 form (not individually verified) | **MED** (new subsystems) |
| 7 | **0041** pmdomain: fix `dev_pm_domain_attach_by_name` for sky1 mali | power-domain attach for the sky1 mali driver | GPU power management (adjacent to defect 2) | kernel, pmdomain | presumed YES | **LOW** |
| 8 | **0037 / 0070** arm-smmu-v3 suspend/resume + IRQ-setup-on-resume fixes | SMMU resume path | V100/iommu-group + SMMU resume (known-issues:27 FW-direct-map note is separate) | kernel, arm-smmu-v3 | presumed YES | **LOW-MED** |
| 9 | **0055** watchdog: sbsa refresh register on Sky1 | SBSA watchdog refresh value | "hard watchdog permanently disabled"/silent lockups (known-issues:21) | kernel, watchdog | presumed YES | **LOW** |
| 10 | **0026** typec: rts5453 driver (+0025/0054/0062/0065/0068 cdns3, 0027 usb scan) | Type-C/PD + USB controller stack | rts5453 role-switch/IRQ contention (known-issues:13), usb14-port1 | kernel, typec/usb | presumed YES | **MED** |

### Tier 3 — display/video (our HPD root cause is NOT fixed by any of these)

| # | patch | note |
|---|-------|------|
| 11 | **0053** dptx HPD fast-replug link train (stream-keep) | closest named HPD patch; **the repo's own records show it does NOT fix** "all five DPTX read init hpd high is 0" — that is a firmware/AML or DPTX-init issue, unaddressed by the set |
| 12 | **00100/00101/00102 + 1001-1009** linlon-dp driver + fixes | the DP display pipeline; 1004 disables enable_render by default, 1007 fixes 26q2 for mainline |
| 13 | **0043** AFBC 32x8 priority, **0047** HDMI STR, **0057** dptx null check | display fixes, not HPD-root-cause |

### Tier 4 — remaining set (needed for a 6.18 build; already present in 6.6 form on the board)

Infra/core: 0001-0009 (mailbox/SCMI/clk/reset/pmdomain/remoteproc ACPI), 0012 (PDC irqchip),
0014-0019 (dma/syscon/dma350/gpio/clkdev/i2c), 0023-0024 (syscon/phy), 0033 (regulator),
0034 (mailbox IRQF_NO_SUSPEND), 0045 (sky1 GPT timer), 00481-00485 (pinctrl + ACPI — relevant
to the `sky1-pinctrl CIXHA017:00` err-noise, known-issues:25), 0049 (rx8900 RTC — board has
RX008900, ssdt1.dsl:123), 0050 (model name), 0058 (SCMI mailbox timeout), 0059 (optee
shutdown), 0066 (cix_dst — the vendor crash blackbox), 0028/0044/0067 (pwm/backlight),
00050-00054 (audss cru/clock/STR).
Audio: 00131-00135 (CIX IPBLOQ HDA), 0021/00220/00221/00222 (SOF/cix soc/DP-audio), 0071
(realtek auto-mic).
GPU/panthor (upstream driver, not mali_kbase): 0011 (panthor ACPI), 0038 (panthor STR), 0040
(panthor DPM). **GPU coherency/DVFS only in 7.0/7.3**: 00690-00695 / 00111-00116 (panthor
CIXH5000 ACPI binding, ACE-Lite coherency rework, SCMI DVFS via perf genpd).
Firmware-compat: 2003/2004/2005 (old-CIX-firmware SCMI cell counts) — lower priority on Q3
firmware.
PCI: 00301-00306 (cadence module/header/HPA/upstream sky1 host), 0031/0032 (vendor driver +
fix), 0035 (clk under ACPI), 0039 (PCI_SKY1_HOST_CIX). **None contains the AER storm fix.**

### Gaps / absent
- **NVMe:** no patch in any set addresses NVMe.
- **HPD "init hpd high is 0":** no patch demonstrably fixes it (0053 doesn't — see the table above).
- **mali_kbase panic:** no cix-linux-main patch touches it (out-of-tree); the only public fix
  is the cix-gpu-kmd guard above.
- **Exact 6.6.10 source:** not public (T4.2).

### "Already have vs genuinely new" summary
- **Already in the 6.6 lineage (verified):** 0060-equivalent devfreq binding; 0063 GPU SCMI EM;
  the pci-sky1 vendor driver itself (0031/0032 ≙ BSP `pci-sky1.c`).
- **Genuinely missing even from the 6.6 lineage (verified):** **0042** (BSP hardcodes
  `"acpitz"`), the **AER storm fix** (nowhere public), the **mali_kbase power-model guard**
  (only in cix-gpu-kmd r54p1).
- **New only in the sense of "needed for a 6.18 build":** the whole patches-6.18 set is the
  mainline port of functionality the 6.6.10 BSP already carries in 6.6 form.

---

## Things I could NOT prove (stated plainly)
1. The content of the board's actual **6.6.10** tree (source not public; only 6.6.89 is).
   Every "the BSP has/lacks X" claim is about **6.6.89** unless marked otherwise.
2. Whether commit `b5b0f59a94f9` exists in *unreachable* history of `cix_opensource__linux`
   (a full-history clone was not run; all current refs + the commits API say no).
3. Whether the board's unbound `devfreq-CIXH5000:00` is caused by a missing devfreq branch in
   6.6.10 vs a firmware/binding-path issue — needs board-side check (T4.4).
4. That 0042 produces a *working* kbase probe on real hardware — source-level it resolves the
   name (case-insensitive match, unique), but a live boot is the only proof (cheap to run).
5. Whether `Sky1-Linux/cix-gpu-kmd`'s guard is the *complete* fix for defect 2 (it matches
   defect 2's ask #1 exactly; asks #2-#4 — abort-probe, default-off, insmod script — are not
   evidenced there).