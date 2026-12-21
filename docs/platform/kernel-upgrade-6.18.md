# Kernel upgrade feasibility — moving R1 off vendor 6.6.10-cix onto **6.18 LTS**

Operator's question (2026-12-21): can/should this board move to a newer kernel. Original framing was
"bleeding-edge 7.x"; the operator redirected to **LTS** ("perhaps 7.x is too much of a change"), and
the redirect turned out to be load-bearing — see §3.

**Verdict: 6.18 LTS + CIX `patches-6.18` is the only supported forward path for this SoC, and R1's
firmware looks like it would actually enumerate under it (measured, §4) — but it is an *open-stack
migration*, not a kernel bump: the GPU becomes `panthor`, whose upstream floor is Mesa ≥ 25.1 (CIX
README). The userspace is a packaging decision, and re-imaging R1 is an available route (§5.4), so it
is work with a first step, not a gate.** Effort **L**, risk **M**. Nothing here has been executed on
the board.

## The buildable substrate: `linux-sky1` 6.18.1-sky1.1 (community Debian packaging of the CIX tree)

Found and cloned on-board 2026-12-21 (`git ls-remote` + `git clone --depth 1 --branch v6.18.1-1
https://github.com/Sky1-Linux/linux-sky1`, 3.4 MB): a Debian-packaged kernel for the CIX Sky1 SoC -
`debian/changelog`: "linux-sky1 (6.18.1-sky1.1) unstable ... Rebase to Linux 6.18.1 stable with 55
Sky1 patches". `RandomLemon/linux-sky1` is a single-branch fork; `cixtech/cix-linux-main` carries one
branch and no tags. **A public CIX 6.6 BSP does exist**: `github.com/cixtech/cix_opensource__linux`, default branch
`cix_p1_k6.6_master` (auditor T4, 2026-12-21; its `Makefile` says **6.6.89**, with tags `p1_6.6.89_v1.0.0
/v2.0.0/v3.0.0`), and its `drivers/pci/controller/cadence/pci-sky1.{c,h}` are **byte-identical to our
`pcie/aer-port/refs/6.6-pci-sky1.{c,h}`** (SHA-256 `E79D7EB570A5076D...` / `A1DF3870C75FC883...` - the
auditor and I computed these independently and they match), so those two refs files *are* the CIX BSP
6.6.89 sources and route D (build a vendor-lineage kernel carrying the AER port) is executable. What is
still not public is the tree for the **exact** running kernel: no 6.6.10 branch or tag exists anywhere,
and the package's git fragment `b5b0f59a94f9` (from `6.6.10-gb5b0f59a94f9-2`) returns 404 "No commit
found" in `cix_opensource__linux`, `linux_repo__cix_build_scripts`, `cix-manifest`,
`cix_p1_ubuntu_adaption_debs` and `linux-mainline` (a known-good SHA resolves there, so the probe works).
An earlier sentence here said no public 6.6 BSP exists anywhere searched; that was a generalisation from
two forks and is withdrawn - `pci-sky1.c` is BSP-only, and the BSP is public at 6.6.89.

Build recipe (read from `debian/rules`, not assumed): drop kernel.org `linux-6.18.1.tar.xz` beside the
repo, `patch -p1` each of `debian/patches/*.patch`, copy `debian/config/arm64/config`, `localversion
-sky1`, then `make ARCH=arm64 olddefconfig` + `-j$(nproc) Image modules dtbs`, install into
`linux-image-6.18-sky1`. Build-Depends are all present on the R1 already (debhelper 13.11.4, bc, bison,

Two packaging facts measured while building it (2026-12-21, on the R1):

1. **`dpkg-buildpackage -us -uc -j12` fails at once** on the tagged tree: `dpkg-source: error: can't
   build with source format '3.0 (native)': native package version may not have a revision` - the version
   is `6.18.1-sky1.1`, i.e. native with no Debian revision. `dpkg-buildpackage -b -us -uc -j12` (binary
   only) is the invocation that gets to the actual build.
2. **The patch loop cannot fail the build.** `override_dh_auto_configure` runs every patch in one shell
   without `set -e`, so a failed hunk mid-series does not stop it; only the last patch's status leaks out.
   Verify the result independently (`find linux-6.18.1 -name '*.rej'`, and grep the log for `FAILED`) -
   a clean `build_rc` is not evidence that all 55 patches landed.
cpio, flex, kmod, libelf-dev 0.188, libssl-dev 3.0.22, rsync, patch, dpkg-dev, fakeroot).

### What the patch set means for this machine (measured from the patch files themselves)

| patch | what it does | does it reach an ACPI board like the MS-R1 |
|---|---|---|
| 0051/0053/0018/0020/0021/0043 `drm/panthor` Sky1 G720 | open-source GPU driver path: match switched from `cix,sky1-mali` to `arm,mali-valhall`, plus power-on/reset | **No, as shipped.** Selection is DT-only (`of_device_is_compatible(...)`, `of_device_id dt_match[]`). The MS-R1 enumerates via ACPI/UEFI, so panthor would never bind here without an ACPI path or a software node. The vendor `mali_kbase` (ACPI `CIXH5000`) stays the only bound GPU driver on this board. |
| 0012 `drm/cix` display (linlon-dp, trilin) | adds the CIX display drivers | **Yes, potentially.** It carries `struct acpi_device_id cix_display_acpi_ids[]` + `MODULE_DEVICE_TABLE(acpi, ...)` alongside the DT table. |
| 0054 `PCI: cadence: sky1: Disable portdrv AER/PME` | `bridge->native_aer = 0; bridge->native_pme = 0` so portdrv stops claiming the root port legacy IRQ ("irq N: nobody cared" on WiFi hotplug) | Complements, **does not replace**, the CIX PR #103 storm fix (`pcie/aer-port/4016-6.6.10-final.patch`): PR #103 acks the unacked LTSSM level latch (`I_LOCAL_ERR_STS_REG0` bit 31) that produced the 62k-line/13-min storm and hard lockups; 0054 removes a duplicate claimant. Both live in `pci-sky1.c`, so they can coexist. Vendored for comparison: `pcie/aer-port/refs/upstream-sky1-0054-portdrv-aer-pme.patch`. |
| 0003/0004/0007/0009 `pci-cadence-sky1` | capability-finder API fix, ATU/ECAM register layout, vendor-style resource assignment, graceful fail when link down | Shared code path; the MS-R1's PCIe problems (AER storm, V100 link) live here. |
| 0011 `PCI: quirk to disable MSI for CIX CD8180 PCIe root port` | MSI quirk on the root port | Root-port level, applies regardless of DT/ACPI. |
| 0041 PDC thermal + DT nodes, 0042 `irqchip/pdc` opt-in | thermal/IRQ chip enablement | DT-node-driven; on ACPI the equivalent must come from firmware `_DSD`/`_PSL` - exactly the binding gap measured here (`thermal_zone4` acpitz with zero cooling devices bound). |
| 0001/0002/0006/0010/0013 `arm64/dts` cix | Sky1 SoC + **Radxa Orion O6** boards, mailbox addresses, 5GBE, x16 slot, USBDP PHYs | **Not applicable to the MS-R1** (no DT). They are the map of what the MS-R1's ACPI tables must express instead. |

Consequence for the board-partner job: a 6.18.1 build of this tree is the executable forward route (it
builds on the R1 with the packages already installed), but the GPU half of it is DT-shaped, so on this
board the open driver needs an ACPI enumeration path before it can replace `mali_kbase` - and the
display half is already ACPI-aware. Neither is a reason to stay on 6.6.10; they are the two concrete
integration tasks that the vendor never did.

## 0. Evidence classes in this file

| Tag | Meaning |
|---|---|
| **SELF** | Measured or fetched by me in this session, on this repo/board, output inspected. |
| **CHILD** | From the `kernel-research` subagent's two passes (2026-12-21); I spot-checked the load-bearing items and say which. |
| **REPORTED-BY-USER** | Dated first-hand field report by a third party (mostly `jbuck2005/orangepi6`). |
| **UNVERIFIED** | Searched for and not established. Stated as unknown, not as false. |

## 1. Version landscape — SELF (fetched kernel.org/releases.json, 2026-12-21)

| Series | Latest | Date | Status |
|---|---|---|---|
| 7.4 (mainline) | 7.4 | 2026-12-20 | current mainline |
| 7.3 (stable) | **7.3.10** | 2026-12-19 | active stable. **7.3.9 existed**: the entry carries `incr/patch-7.3.9-10.xz` — so the "7.3.9" in our board history is a real kernel.org point release, not a vendor build number. |
| **6.18 (LTS)** | **6.18.70** | 2026-12-20 | released 2025-11-30; **EOL Dec 2028** (CHILD: LWN 1060271 2026-02-25 + kernel.org-website commit `d04587da`) |
| 6.12 (LTS) | 6.12.123 | 2026-12-19 | Debian 13 kernel. **No CIX patch set exists for it** (§3) |
| **6.6 (ours)** | 6.6.166 | 2026-12-19 | still maintained; **EOL Dec 2027** (same refs) |
| 6.1 / 5.15 / 5.10 | 6.1.196 / 5.15.227 / 5.10.276 | 2026-12-19 / 12-01 | 5.15, 5.10 **EOL** |

Our base is `6.6.10-cix-build-generic` — i.e. ~156 stable releases behind the tip of our own LTS line,
plus whatever the vendor folded in (vendor delta not audited: **UNVERIFIED**).

## 2. What CIX actually maintains — SELF (github.com/cixtech/cix-linux-main README + contents API)

* Patch dirs shipped: **`patches-6.18`** (comment in README: *"This will track the latest LTS version of
  kernel"*) and `patches-7.0`. **There is no `patches-6.12`** → 6.12 LTS is a dead end for this SoC: the
  vendor ACPI stack does not exist for it.
* **`patches-6.18` file count: ≥ 88** — I recovered 88 distinct names from the contents API and my
  listing truncated after `0065`; the exact total is UNVERIFIED (API truncation; CHILD's git-tree pass
  additionally confirms `2003`/`2004`/`2005` exist).
* Firmware requirements, verbatim from that README: *" `Device Manager -> O/S Hardware Description
  Selection` has to be set to `ACPI` "*; mandatory kernel parameter **`clk_ignore_unused`**;
  tested on edk2 firmware `1.1.0-2`, with *"Firmware from other vendors based on 2025Q3 SDK release
  should also work."* (our image is `ms-r1_2026Q3.bin` — same naming lineage, one year newer; whether it
  is the same SDK generation is **UNVERIFIED**).
* Userspace requirement, verbatim: *"panthor | mesa since v25.1 supported by upstream MR"*
  (gitlab freedesktop mesa !34032); panthor GPU firmware in linux-firmware **since 2025-08-08**
  (commit `930ef9046e38`).
* Support table (CIX's own, current): Type-C DP **alt-mode works**; DP, HDMI *supported*; **DP sound
  TODO**; GPU/VPU/NPU/USB OK; **PCIe "works without patches"**; caveat on all three displays: VPU-decoded
  video via GL glitches (clapper fullscreen test).

### Patches that matter to *our* open problems — SELF (names+sizes verified in the listing)

| Patch | Size | Why it matters here |
|---|---|---|
| `0042-thermal-set-thermal_zone-type-from-firmware-in-acpi_.patch` | — | The title *is* the mechanism: set `thermal_zone_device` type from firmware instead of hardcoded `acpitz`. This is the fix for the defect my `tzgt_shim` works around. **Name half now settled (auditor T5): it resolves.** `acpi_device_bid()` returns `d->pnp.bus_id`,
documented as the object name and set in `scan.c:1114-1144` from `acpi_get_name(ACPI_SINGLE_NAME)` - "the
device's Bus ID is simply the object name" - so `\_SB_.TZGT` yields `"TZGT"`; and
`thermal_zone_get_zone_by_name()` compares with `strncasecmp(name, pos->type, THERMAL_NAME_LENGTH)`
(`drivers/thermal/thermal_core.c:1507-1532` in the 6.6.89 BSP, identical at `:1492-1518` in torvalds
v6.6), i.e. **case-insensitive**, so `TZGT` matches kbase's `"tzgt"` and uniqueness holds (`found>1`
->`-EEXIST`, `found==0`->`-ENODEV`). A live boot is still the cheap final proof, but the case/namespace
worry that blocked this conclusion was unfounded. (mechanism detail CHILD, name SELF) |
| `0060-ACPI-thermal-bind-devfreq-cooling-devices-via-devfre.patch` | 7,988 B | Binds devfreq cooling devices into ACPI thermal zones — i.e. vendor-side plumbing for exactly the "trip fires but nothing throttles" gap in `bench/mali-tzgt-shim/README.md`. |
| `0063-DPTSW-16421-thermal-Register-the-GPU-Energy-Model-us.patch` | 13,252 B | GPU energy model for IPA (kbase's IPA init needs this class of thing). |
| `0053-DPTSW-25537-drm-cix-dptx-HPD-fast-replug-link-train-.patch` | 10,082 B | **DPTX HPD + link training on replug.** Our video root cause is HPD (`init hpd high is 0` on all five DPTX instances, `docs/platform/video-stack.md` §9) **but this is not that fix**: read in full it re-trains the link on hotplug *replug* while the pipeline is already enabled (`if (old_status != connector_status_disconnected) return;`, needs `DPTX_STATE_ENABLED` + `active_stream_cnt`), a state our board never reaches. Vendor 6.6 does not carry it — `linlon_dp` exposes only `enable_fb`, `trilin_dpsub` only `aux_timeout_ms`/`power_on_delay_ms`/`enable_fb`, never the `hpd_plug_link_train` param this patch adds. |
| `0011-drm-panthor-add-acpi-support-for-cix-p1.patch` | 43,138 B | panthor under ACPI: `CIXH5000` match + SCMI power-on + DVFS. On 7.3 this is split across `00111/00112/00116`. |
| `00100-drm-add-cix-linlon-dp-driver.patch` (+`00101` 26Q2 merge, +`00102` 64-bit plane mask) | 875,909 B | The whole `linlon-dp` display driver, as a patch against 6.18. Confirms display support is **not upstream** and the 6.18 route carries it in-tree-as-patch. |
| `0026-typec-add-rts5453-driver.patch` | ~800 lines | The RTS5453H PD driver with ACPI HID **`CIXH200D`**. CHILD fetched the source: it contains `dev_err_probe(dev, PTR_ERR(typec->role_sw), "USB role switch handle is error\n")` — **the literal string our board logs**. Our error is this driver failing `fwnode_usb_role_switch_get()`, i.e. the connector's fwnode exposes no role-switch provider. Name SELF, source quote CHILD. |
| `00063-reset-backport-fwnode-based-reset-core-from-v7.1.patch` | 48,465 B | Evidence that 6.18 is *actively maintained against newer kernels* (a v7.1 core backported downward) — the opposite of the 7.3 experience, which needed a 43-patch forward port (REPORTED-BY-USER). |
| ACPI foundation set: `0001` mailbox, `0003` arm_scmi, `0004` clk-scmi clkdev-for-ACPI, `0007` soc resource lookup, `0008` pmdomain, `0015` syscon, `0016` dma350, `0017` gpio-cadence, `0019` i2c-cadence, `0027` ACPI USB scan handler, `00485` pinctrl | 2–25 KB each | Every one of these corresponds to a driver **already bound on our vendor 6.6 kernel** (§4 map) — the strongest available signal that our firmware speaks this stack's dialect. |

## 3. Why LTS 6.18 rather than 7.x (the operator's instinct, evidenced)

1. **The 7.x landmines are 7.x-specific.** REPORTED-BY-USER (jbuck, 2026-11-29): kernel 7 had **no USB
   at all** until `cdns_core_init_role()` was restored (7.x stopped setting controller roles during
   init); CIX's own 7.3 USB fix set exists for it. On 6.18 the cdns3 init path still sets roles.
2. **7.x required a forward-port exercise; 6.18 does not.** 7.3.5 ran a 43→56-patch forward port of
   `patches-next` plus DRM-API re-ports (`0091–0093`) (REPORTED-BY-USER). `patches-6.18` is shipped
   as-maintained, `git am`-able per CIX's own build instructions.
3. **7.3.5 carried a 12–20 % CPU throughput regression** (scheduler parking work on the little cores;
   fixed upstream by Chen Yu's SIS_UTIL fix, board-checked 2026-11-30). 6.18 is the *baseline* that
   regression was measured against. For a box whose value is CPU inference, that alone justifies LTS.
4. **LTS cover:** 6.18 → Dec 2028 vs our 6.6 → Dec 2027. Only ~12 months of extra date; the real gain is
   that CIX is *patching* 6.18 and not 6.6 (SELF: no 6.6 patch dir exists in `cix-linux-main`).
5. **6.12 is not an option at all** (no vendor patch dir).

## 4. R1-specific feasibility: does our firmware describe the hardware this stack binds? — SELF, measured

This is the question every upstream/vendor document leaves open for non-Radxa boards, and it is
answerable from artifacts we already hold. Two independent probes:

### 4a. What the Q3 UEFI image *declares*

ACPI tables live inside LZMA-compressed FFS sections, so a byte-search of the raw image proves nothing
(we learned this the hard way — see `tools/uefi-acpi-scan.py` header). Decompressing the single stream
at `0x40b980` (9,129,424 B out; contains `DSDT`, `SSDT`s, `APIC`, `MCFG`, `FACP`) of
`firmware/ms-r1_2026Q3.bin` (md5 `a8706fdc373d6e48b623eaa6732a1ff3`, `DSDT declared_length=71269`):

* **66 distinct `CIXH*` device IDs** in the AML, including `CIXH5000` (Mali), `CIXH5001`, `CIXH5010`×5 +
  `CIXH5011`×5 (linlon), `CIXH502F`×5 + `CIXH503F`×10 (DPTX), `CIXH5040/5041/50C0` (panel/backlight),
  `CIXH2020`×5 (PCIe host), `CIXH2023` (PCIe PHY), `CIXH2030/2031/2032`×10 (USB), `CIXH2033`×4 (USBDP
  PHY), `CIXH200B/200C/200D/2001/2002` (i2c/i3c/**PD**/spi/qspi), `CIXH1002/1003/1006/1007`,
  `CIXH6060/6061/6062/6070` (audio), `CIXH7020` (macb), `CIXHA000…A026` (36 of them: SCMI shmem/mailbox/
  pdc/reset/pinctrl/optee/syscon/**fan** …).
* **`CLKT` ×79, `CLKA` ×1, `CLKD` ×5** — the CIX ACPI clock-description objects. Right next to one of the
  two `tzgt` occurrences the AML reads `thermal-zone` / `tzgt` / `CLKT` / `gpu_clk_core` in sequence.
* **`SCMI` ×19 and `mailbox` ×33** — the SCMI-over-ACPI plumbing the `0003/0004/0008` patches consume.
* `usb-role-switch` ×2 occurrences (so the property exists somewhere in the AML; which device is
  unresolved without decoding), `PPTT` ×6, `IORT` ×4, `MCFG` ×6, `TZGT` ×2, `SWIT`/`SSTP` ×5,
  `_PSV`/`_CRT` ×5.
* Absent from the same stream: `PPTT`-adjacent **`SRAT`/`HMAT` = 0** and `TPM2 = 0` (consistent with the
  "TPM2 table missing" firmware gap reported for O6).

Reproduce:

```
# stream inventory (counts of the objects the CIX ACPI patches bind)
python tools/uefi-acpi-scan.py firmware/ms-r1_2026Q3.bin
# full HID/object census: decompress the 0x40b980 LZMA-alone stream, then regex
#   rb"CIXH[0-9A-Fa-f]{4}"  plus a fixed list (CLKT,CLKA,CLKD,SCMI,mailbox,tzgt,usb-role-switch,...)
```

### 4b. What our live vendor kernel *enumerated and bound* from that description

Live, `/sys/bus/platform/devices` on the running 6.6.10-cix (this boot), driver = symlink target:

| ACPI device | Bound driver | Note |
|---|---|---|
| `CIXHA006:00` | **`arm-scmi`** | **SCMI-over-ACPI already works on this board** — the make-or-break primitive for the DVFS/power-domain stack is not hypothetical here. |
| `CIXHA001:00,01,04,05,06,07` | `cix_mbox` | mailbox channels |
| `CIXH2020:01..04` | `sky1-pcie` | PCIe hosts (a *vendor* host driver; on the open stack this is `00305-PCI-sky1…` + cadence HPA) |
| `CIXH2023:01,02` | `cix-pcie-phy` | |
| `CIXH2030:00..09` / `CIXH2031:00..09` | `cdnsp-sky1` / `cdns-usbssp` | 10 USB controllers each |
| `CIXH2033:00,01` | `cix-usbdp-phy` | the DP PHY in the video chain |
| **`CIXH5000:00`** | **`mali`** | our loaded `mali_kbase` (vendor r53) |
| `CIXH5010:00..04` / `CIXH502F:00..04` | `linlondp` / `trilin-dptx-cix` | the whole display chain, 5 each |
| `CIXH5040:00` / `CIXH5041:00` | `cix-edp-panel` / `pwm-backlight` | |
| `CIXHA016,017` | `sky1-pinctrl` | matches patch `00485` |
| `CIXHA019` / `CIXHA020,021` | `sky1-pdc` / `reset_sky1` | matches `0012`, `00059–0062` |
| `CIXHA018:00..04` | `syscon` | matches `0015` |
| `CIXH1002:00`, `CIXH1003:00..05` | `cdns-gpio` | matches `0017` |
| `CIXH1006:00`, `CIXHA014:00` | `arm-dma350` | matches `0016` |
| `CIXH1007:00` | `sky1_timer` | matches `0045` GPT timer |
| `CIXH2011:00` | `pwm-sky1` | matches `0028` |
| `CIXH200B:*` / `CIXH2001:00,01` | `cdns-i2c` / `cdns-spi` | matches `0019` |
| `CIXH6000/6020/6061/6062/6070`, `CIXH6011:02,03,05` | `cix-dsp-rproc`, `cix-ipbloq-hda`, `sky1-audss-clk`, `reset_sky1_audss`, `sky1-asoc-card`, `cdns-i2s-mc` | audio |
| `CIXHA012/013/022` | `simple_protected_memory_allocator`, `physical-memory-group-manager`, `optee` | |
| `i2c-CIXH200D:00,01` | `rts5453h` (built-in) | the PD chip; logs the role-switch error |
| **`CIXHA024:00`** | **NO-DRIVER** | **the fan device** — see §5.2 |
| `CIXH5001:00`, `CIXH5050:00`, `CIXH6060:00`, `CIXHA000/004/005/023/026` | NO-DRIVER | several SCMI-shmem/perf nodes among them (`CIXHA004/005` are SCMI shmem per the Sky1 HID map) |

ACPI tables present live in `/sys/firmware/acpi/tables/`: `APIC CSRT DBG2 DSDT FACP GTDT IORT MCFG PCCT
PPTT SDEI SSDT1 SSDT2` — i.e. **PPTT and IORT exist** (topology + SMMU/ITS mapping), `PCCT` exists
(cppc), and there is no `TPM2`.

`LNXTHERM` is **not** on the platform bus (so the ACPI thermal zones are registered via the `acpitz`
path, which is why they all read `acpitz`); zones live: `thermal_zone0..4 = acpitz`,
`thermal_zone5 = tzgt` (my shim). Cooling devices live include **`cooling_device12 = tzgt-gpu`** and
**`cooling_device13 = devfreq-CIXH5000:00`**, both at `cur_state 0`, plus 12 × `Processor`.

**Honest limits of §4.** A byte-count of a name inside the decompressed volume is *not* a bound device,
and "our vendor 6.6 kernel bound it" is *not* "a patched 6.18 will bind it". What is established is the
direction and the specific residual risks: (i) the reference CIX ACPI namespace, CLKT clock tables and
SCMI/mailbox objects are all present in *our* firmware, and (ii) the two known upstream/vendor failure
modes for firmware that diverges are documented and testable — CHILD read `2005`'s source: old firmware
describes the SCMI perf node `CIXHA008` **without `#power-domain-cells`**, `acpi_get_ref_args()` then
resolves the cell count to zero and **silently attaches every consumer to domain 0 (`gpu_core`)**; the
quirk injects the missing cell count. Our live tree shows `CIXHA004/005` unbound and `CIXHA006` bound —
whether that is the same shape as the quirked case is **UNVERIFIED**.

## 5. What changes in our own campaign if we go (three concrete wins, one big cost)

### 5.1 Thermal (`tzgt`) — the shim may be deletable, *if* the produced name matches
`0042` stops the collapse of every ACPI zone to `acpitz`. Our measured zone list (§4b) is precisely the
symptom it fixes. The name half is settled, so the shim's *name* workaround is not load-bearing once `0042` is in:
`thermal_zone_get_zone_by_name()` matches case-insensitively (`strncasecmp`, see §3), so the
`acpi_device_bid()`-shaped `"TZGT"` satisfies kbase's lookup for `"tzgt"`. What `0042` does **not** fix
is defect 2 (the `power_model_work_handler` NULL deref) or the unbound `devfreq-CIXH5000:00` cooling
device. Test on a trial boot: read `thermal_zone*/type` and confirm kbase logs a resolved zone. No upstream fix exists: lore search for
`thermal_zone_get_zone_by_name` (CHILD) and for `CIXH` (**0 hits — I verified this one myself**) shows the
ACPI thermal-naming problem has never been posted upstream.

### 5.2 The fan — an enumerated device with **no driver**, and the open stack is where its driver lives
`CIXHA024:00` is present on the platform bus with **NO-DRIVER** (SELF, §4b). The Sky1-Linux HID map
attributes `CIXHA024` to a **fan** (CHILD / attribution UNVERIFIED beyond that map). This is the mechanism
behind a gap I had documented as fact: `msr1-gpu-thermal-monitor.service` runs
`mali-thermal-gate.sh --fan`, and I recorded that **no fan is exposed to Linux**, so `--fan` can never
actuate. §4b refines that: the firmware *describes* a fan device; nothing binds it. So "the fan trigger
can never fire" is a **driver gap, not an absent-hardware gap** — the actionable step is to read the
`CIXHA024` node (`acpidump`/`/sys/bus/acpi/devices/…`) for its `_HID`/`_CRS`/`_DSD` and see whether a
driver exists in the CIX or Sky1 trees, not to keep writing the fan as unreachable.

### 5.3 GPU DVFS + throttling plumbing
`0060` (ACPI thermal ↔ devfreq cooling bind), `0063` (GPU energy model), `0011` (SCMI DVFS under ACPI)
are the vendor's own answers to the "trip fires, nothing throttles" gap. Our live tree already exposes a
`devfreq-CIXH5000:00` cooling device (§4b) — which is a clue I had not accounted for: devfreq *did*
register a cooling device, while my shim's `dev_pm_opp_get_opp_count()` on the `CIXH5000:00` **platform
device** returns `-ENODEV` (OPP table lives on the genpd/devfreq device, `genpd:0:CIXH5000:00`).
Hypothesis, **not verified**: binding the zone to the *devfreq* cooling device — the thing `0060` does —
reaches the ladder that my by-platform-device OPP lookup cannot. That is worth testing **on the current
kernel**, independent of any upgrade.

### 5.4 The cost: the GPU stack flips (userspace status measured on the live board, 2026-12-21)

Reproduce: `dpkg -l | grep -iE 'mesa|opencl'` · `vulkaninfo --summary` ·
`readlink -f /usr/lib/aarch64-linux-gnu/libEGL.so.1` · `apt-cache policy libgl1 mesa-opencl-icd`

* **Installed today:** `cix-mesa 24.0.4` (vendor package) alongside stock
  `libgl1-mesa-dri / libegl-mesa0 / libglx-mesa0 = 22.3.6-1+deb12u2`. Quoting only the stock Debian
  version, as an earlier draft of this file did, understates the userspace.
* **Vulkan already enumerates the Mali:** `vulkaninfo --summary` → `deviceName = Mali-G720-Immortalis`.
  So "no GL/Vulkan without 25.1" is false for the current r53/blob stack; the ≥ 25.1 number is the
  requirement for *panthor + panvk*, not for the box having a Vulkan device.
* **EGL is hijacked by the eGPU, not by the distro:** `libEGL.so.1 → libEGL.so.580.178.04` (NVIDIA
  580), which is why `glxinfo` prints nothing here. Wiring fact — see `mali-display-path.md` :30.
* **apt is one bookworm mirror** (mirrors.ustc.edu.cn), no trixie/backports entry, and
  `mesa-opencl-icd` candidate is 22.3.6. So ≥ 25.1 is not a `apt-get install` away *as configured*.
* `panthor` replaces `mali_kbase` (they cannot both claim the device). **Our r53 / "53.0.0" Vulkan blob
  stack goes away.** No report anywhere of vendor `libmali`/r53 kbase on ≥ 6.18 (searched; **ABSENT**).
* panthor needs **Mesa ≥ 25.1** (CIX README). Userspaces that clear it: **trixie-backports
  `26.1.6-1~bpo13+1`** (verified 2026-12-21 on tracker.debian.org/pkg/mesa; trixie itself is
  `25.0.7-2+deb13u1`, i.e. *below* the floor, so backports is mandatory, and bookworm-backports is
  `25.0.7-2~bpo12+1`, also below), or Ubuntu 26.04 + Mesa 26.0.8 → panvk Vulkan 1.4 / Panfrost
  GLES 3.1 (REPORTED-BY-USER, 2026-11-18). arm64 binaries expected (mesa is `arch:any`, backports
  builds release arches) — the arm64 package page itself was not fetched.
* **Route, not blocker:** ≥ 25.1 cannot be added to this bookworm image by editing a repo line
  (bookworm-backports caps at 25.0.7), so the userspace step is a **distro move**: trixie +
  trixie-backports enabled, or a newer base. **There is no prebuilt 6.18 OS image to flash**
  (searched 2026-12-21; CIX publishes kernel *patches*, not images — `github.com/cixtech/cix-linux-main`
  README gives the build flow: clone torvalds/linux at a tag, `git am patches-6.18/*.patch`, copy the
  defconfig, `make olddefconfig && make -j bindeb-pkg`). So "re-image" means *build then install*, and
  the kernel half of that is the same build.
  Sequencing, because this destroys the only board: (1) build and verify artifacts *before* touching
  the NVMe; (2) back up what the docs depend on: `/root/msr1/` (shim, usbdp-switch,
  build dirs), `/var/lib/msr1/`, `/etc/systemd/system/msr1-*`, `/root/mali-mod/mali_kbase.ko` + its
  md5, the llama fork and its build, and the flash/SPI backups; (3) keep the current NVMe image as a
  bit copy so the vendor stack is restorable; (4) re-image, then re-run the boot-enumeration checks in
  §4 before anything is called a regression.
* Also lost/regressing: DP audio (TODO even in CIX's own table), VPU-decoded video via GL glitches, our
  `msr1-*` systemd units (they hardcode zone/cdev names that `0042` changes), and the ability to use the
  thermal shim work as-is.
* NPU/VPU are **not** DKMS-blocked: `cix_opensource__npu_driver` / `__vpu_driver` carry
  `cix_mainline_dev` branches alongside `cix_k6.6.89_2025q4/2026q2/2026q3` (CHILD, branches API).

## 6. Field evidence (all REPORTED-BY-USER; single primary source unless noted)

Source: `github.com/jbuck2005/orangepi6` `HISTORY.md` — **Orange Pi 6 Plus**, same SoC family, ACPI boot,
dated 2026-11-18 → 2026-12-13. This is the closest analogue to R1 we have and the only dated, first-hand,
public log of this family on the open stack.

* 2026-11-18: GPU works **in ACPI mode** with the Sky1 patches ("the earlier belief that `acpi=off` + a
  device tree was required … does not hold here"); panthor 1.5.0, Mali-G720 MC10, CSF fw v3.13,
  Mesa 26.0.8 → panvk Vulkan 1.4 / Panfrost GLES 3.1; glmark2-es2-drm **1591**, vkmark **3460**
  (llvmpipe 741), vkpeak FP32 **~1.2 TFLOPS** / FP16 2.1 / INT8 4.86 TOPS. Vendor `cix-gpu-kmd`+`libmali`
  explicitly rejected (closed userspace).
* 2026-11-19: **"silent resets" were a PCIe AER interrupt storm, not RAM**; fixed by latching local
  errors + acking the LTSSM-transition bit (his `0045/0049/0053`). 1 h mixed load clean at 6000 &
  6400 MT/s afterwards.
* 2026-11-21/22: kernel-7 CPU throughput 12–20 % below 6.18 → thread placement / SIS_UTIL; stop-gap
  `0055`, then Chen Yu's upstream fix (board-check passed 2026-11-30).
* 2026-11-26/27: full-load crash is **not** DDR rate, PSU, heat, HDA, deep idle, or missing errata; it
  needs the **big A720 pairs above 2.4 GHz**; firmware `20261118` passes 28/28 uncapped. Independently
  reproduced by a **Radxa Orion O6N** owner on Radxa firmware 1.3.3 (cixtech/bios#7) → family-wide
  hardware/firmware class, not board-specific.
* 2026-11-29: kernel 7 had **no USB** until the role-init fix; display works on 6.18 and on 7.3.5 (HDMI
  via DP converter, 5 × `linlondp` cards); **USB-C DP output untested** on both tracks; NVMe probe timeout
  on ~1/40 warm reboots (open).
* 2026-11-22: NPU on the open stack (CIX driver 6.2.0 + `libaipudrv` 4.1.0), 655–692 runs/s MobileNetV2.
* 2026-11-20: ~17 W idle / 30–36 W under load at the wall (that board).
* llama.cpp data point on this family: Qwen2.5-1.5B Q4_K **124 pp / 36.6 tg tok/s** on 6.18.64 vs
  109.8 / 30.1 on 7.3.5 (pinned 121/34.6). Not comparable to our numbers (different model/flags) —
  recorded as the only public CPU-inference figure for this SoC.

**Cross-reference to our own two board deaths (2026-12-21 19:08, 19:24): AER excluded for these two.**
I first noted that jbuck's AER-storm symptom (silent loss, no console output) resembled ours, and wrote
that reading the dead boot was the cheap way to separate them. Done, and it settles it the other way:
journald for both dead boots carries explicit Oops signatures naming Mali/OPP/PM-QoS code paths, not
PCIe error handling, and live `pcie-aer-c`, `pcie-aer-f`, `pcie-aer-nf`, `pcie-local` IRQ counters are
all **0**. Full signatures + the doctrine change ("never `rmmod mali_kbase`") are in
`docs/platform/mali-kbase.md` §8c — including the method failure, which is that the evidence had been
sitting in journald the whole time while I recorded the mechanism as unprovable.
The AER class stays open and relevant for its own symptom (the V100 retest hangs), and we do **not**
have to wait on a vendor tree for it: `pcie/aer-port/4016-6.6.10-final.patch` is PR #103 already
back-ported to our exact 6.6.10 lineage — `git apply --check` clean, byte-identical to the reference
tree, and **never compiled or deployed** (`pcie/aer-port/README.md`; measured 2026-12-21 it does not
even apply to vanilla `v6.6.10` - it needs CIX's own `pci-sky1.c`, which upstream does not have, and no
public CIX 6.6 BSP exists). That makes a *fourth* route
available, which the §7 list was missing: see route **D** there.

## 7. Routes

**A — 6.18 LTS + CIX `patches-6.18`, installed as a *second* kernel with vendor fallback. Recommended
if the upgrade happens at all.** Effort **L** (userland dominates). Order that makes the risks cheap:
1. Decide the userland first (Debian 13 + backports Mesa vs keep bookworm and accept no panvk). This step
   is a packaging decision with a defined first step (§5.4 route: verify an image, back up /root/msr1 +
   /var/lib/msr1 + units + the llama fork, bit-copy the current NVMe, then re-image). R1's current
   stack does expose Vulkan (`Mali-G720-Immortalis`), so nothing is blocked on the *existing* setup.
2. Read out our `CIXHA004/005/008/009`-class nodes and the `CLKT` shape from the **live** machine
   (`acpidump`, `/sys/bus/acpi/devices/`) and compare against the `2003/2004/2005` quirk conditions
   before building anything. (Not done.)
3. Build 6.18.70 + `patches-6.18` + `config/config-6.18.defconfig` **on the board** (native arm64; CIX's
   documented flow is `git am` then `bindeb-pkg`), install as a new GRUB entry, keep `6.6.10-cix` default.
   `clk_ignore_unused` mandatory; BIOS `O/S Hardware Description = ACPI`.
4. Expect on first boot, per §4: unbound camera/ISP `CIXH302x` (harmless), possible SCMI timeouts,
   possible GPU power-domain mis-attachment, `rts5453` role-switch error persisting (§2).
5. Rollback = GRUB → vendor kernel. Never let it become the default until a full boot + workload pass.

**B — Sky1-Linux prebuilt `.debs`** (`sky1-linux.github.io/apt`, GPG fingerprint
`7D7E E7FC 3675 9E50 D5C2 3CB3 48A0 ABF1 0033 6ADB`): `linux-image-sky1` = 6.18.9-1 ("108 patches"),
`sky1-firmware`, `sky1-desktop`. Boards named: **Radxa Orion O6/O6N, Orange Pi 6 Plus** — not us. Fastest
way to get a 6.18 boot, but it is a third-party signed kernel from a `sid`-labelled suite on a bookworm
box, and the prebuilt LTS (6.18.9) lags the source track (6.18.64 in the field). Effort **S/M**, risk
**M** — acceptable only as a throwaway trial entry, never as the durable install.

**C — stay on vendor 6.6 + keep fixing locally.** Effort **S**, and it is not standing still: §5.3 says
the devfreq-cooling-device hypothesis is testable on the current kernel, §5.2 says the fan has a
driver-side answer we can look for without a kernel change, and the `0053` HPD patch has been read and ruled out for our
failure mode (table in §2). 6.6 is maintained to Dec 2027.

**Not a route:** vanilla 7.3/7.4 or any mainline without the vendor ACPI stack, and **any 6.12**. lore
search for `CIXH` returns **zero hits** (SELF) — every merged CIX/Sky1 kernel change is Device-Tree based
(`arch/arm64/boot/dts/cix/*`, `drivers/pinctrl/cix/*` merged at v7.4; `drivers/gpu/drm/cix`,
`drivers/phy/cix`, `drivers/usb/typec` CIX entries all **404/absent** at v7.4). R1 boots ACPI. A stock
mainline kernel would not see our GPU power, display, USB hosts, or PD.

## 8. Non-Radxa caveat, stated plainly

**Zero public reports of a Minisforum / MS-R1 / non-Radxa CIX P1 machine running the open stack**
(searched web + lore + GitHub; "Minisforum" returns only generic product hits — CHILD, and I found
nothing further). Our firmware matches the reference namespace closely (§4, measured), and CIX says
non-Radxa firmware "based on 2025Q3 SDK release should also work", but our image is a different vendor's
2026Q3 build. Someone is first here. That is an argument for the second-kernel trial route (A), not for
reassurance.

## 9. UNVERIFIED register (carried forward, not smoothed over)

Armbian-branded "cix-7.3" patch kit (the attribution in `docs/b60/REPORT.md:204` is **not supported** —
what exists is CIX `patches-6.18/7.0`, Sky1-Linux tracks, and jbuck's personal 7.3 forward-port);
R1-specific public mainline 7.3.9 attempt (only "files removed from ESP" in board history); exact
`patches-6.18` total is now measured at **105** (96 `0xxx` + 8 `1xxx` linlon-dp + 3 `2xxx`) and `0042`'s zone-type string is answered in §3 (yields `"TZGT"`, matched case-insensitively); `CIXHA024` fan driver existence; Ubuntu 24.04 Mesa version; vendor delta between
`6.6.10-cix-build-generic` and vanilla 6.6.10; whether our deaths were AER-class (§6); MAINTAINERS
entries for CIX; Radxa kernel repo branches; Sky1-Linux README known-issues section.

## 10. Sources

* SELF — `https://www.kernel.org/releases.json` (2026-12-21): release table + `patch-7.3.9-10.xz`.
* SELF — `https://lore.kernel.org/all/?q=CIXH` (2026-12-21): **"No results found"**.
* SELF — `https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/arch/arm64/boot/dts/cix?h=v7.4`:
  `Makefile`, `sky1.dtsi` (23,294 B), `sky1-orion-o6.dts`, `sky1-xcp.dts`, `sky1-pinfunc.h`, `sky1-power.h`.
* SELF — `https://raw.githubusercontent.com/cixtech/cix-linux-main/main/README.md` (ACPI requirement,
  `clk_ignore_unused`, support table, Mesa ≥ 25.1 / MR !34032, firmware-since-2025-08-08, build flow).
* SELF — `https://api.github.com/repos/cixtech/cix-linux-main/contents/patches-6.18` (88 names recovered;
  sizes for `0011` 43,138 / `00100` 875,909 / `00101` 163,082 / `00063` 48,465 / `0003` 24,473 /
  `0008` 23,714 / `00485` 109,778 / `0053` 10,082 / `0060` 7,988 / `0063` 13,252).
* SELF — local: `firmware/ms-r1_2026Q3.bin` LZMA-stream census (§4a) via `tools/uefi-acpi-scan.py`;
  live `/sys/bus/platform/devices`, `/sys/class/thermal/*`, `/sys/firmware/acpi/tables` on the board
  (§4b), 2026-12-21.
* CHILD — `github.com/Sky1-Linux/linux-sky1` README/CHANGELOG + `patches/` tree; `sky1-linux.github.io/apt`;
  `packages.debian.org` (Mesa 22.3.6 bookworm / 25.0.7 trixie); `docs.radxa.com/en/orion/o6` and
  `…/other-os/debian13` (2026-12-16 stamp, "Enable ACPI SCMI", trixie-backports Mesa instruction);
  `raw.githubusercontent.com/jbuck2005/orangepi6/main/HISTORY.md`; lore series: `cix_pd` v7 (2026-11-23),
  Mali-G720 panthor v6 (2026-12-18), CIX dts pull for v7.5-rc1 (2026-12-19), trilinear DPTX v11
  (2026-12-04), cdns3 Sky1 glue v6 (2026-11); LWN 1060271 + kernel.org-website `d04587da` (LTS windows);
  Wikipedia *Linux kernel version history* (feature/EOL tables).
