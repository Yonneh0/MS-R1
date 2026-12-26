# Kernel upgrade — MS-R1 (CIX Sky1 / CP8180 "P1")

> **Status: the 6.18 build is EXECUTED and clean; no start of it has ever produced output.** The
> board runs the vendor `6.6.10-cix-build-generic` kernel — NORMAL is untouched, and every 6.18
> attempt has self-reverted to it. `6.18.71` + CIX `patches-6.18` **builds and installs on the
> board** (§10, 240 s for `Image` with the config of §10.7). Seven attempts to *start* it have all
> died before `ramoops` registers, so there is no log on the board and never will be from that
> path: the only instrument that can see them is a physical tap on `uart@040d0000` / `ttyAMA2`.
> kexec is a **verified self-reverting one-shot for kernel command lines** and cannot carry a
> device tree (§10.4), which is what makes the next step — a GRUB boot of `IMAGE-618` with the PROD
> tree, plus that serial tap — the informative one. §1–9 remain the research record; §10 is what
> was actually run, with its measurements and its vendor defects.
> This file replaces `kernel-upgrade-6.18.md` and
> `v100/q3-kernel-paths.md`; the deep source-level detail lives in the cited audits.

---

## 1. Board facts that bound any kernel change

| Fact | Value |
|---|---|
| SoC / platform | CIX CP8180 ("P1"), codename **Sky1**; 12 cores (8×A720 + 4×A520), 62 GiB, no swap |
| Boot mode | UEFI arm64. **Currently DT (`acpi=off`)** on the CIX sky1 EVB DTB; ACPI (`acpi=force`) is the other GRUB entry |
| Kernel boot | raw arm64 `Image` + initrd loaded by GRUB's EFI stub **from the ESP** (text `GRUB/GRUB.CFG`, six slots, `set default=0`). Rootfs `/boot` is **not** what boots |
| Storage | Kingston NVMe `2646:502d` 953.9 G; `p1` 500 M vfat ESP, `p2` ext4 `/`. Root on NVMe — never drop NVMe from a kernel's feature set |
| NIC | 2× Realtek **RTL8127** (`10ec:8127`) multi-gig → `r8127` (Realtek, 11.015.00-NAPI), *not* r8125/r8168 |
| Wi-Fi | MediaTek MT7922 (`14c3:0616`) → `mt7921e` (in-tree) |
| GPU | ARM **Mali-G720 (Immortalis-G720) r0p0**, 10 CUs. Vendor `mali_kbase` (CIX DDK r53p0) is the driver of record — see §6 |
| cpufreq | `msr1-scmi` (our out-of-tree SCMI driver), 5 policies - one per SCMI perf domain. Measured 2026-12-25: `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver` = `msr1-scmi`, cpufreq dirs on all 12 CPUs. The vendor `scmi-cpufreq` is built into the kernel and **fails its probe** (`scmi_cpufreq_probe: registering cpufreq failed, err: -19`, 0.416 s, preceded by 12 × `cpu cpuN: failed to get sharing cpumask`), which is why our module is what serves DVFS. `cppc_cpufreq` belongs to the ACPI/BSP build, not to this DT boot. |
| Kernel of record | `6.6.10-cix-build-generic` (Debian 12 vendor). Public CIX tree = 6.6.89 |
| Firmware | **contested**: factory (this file's 2026-12-22 read; the 2026Q3 flash rolled back) vs Q3 (`FACTS.md` §3, root `README.md`); settle with `dmidecode -s bios-version -s bios-release-date` — see `mali-kbase.md` STATUS |

Working cmdline (historical root UUID; live root `9b09cd6c-…` after the 2026-12-22 re-flash):
`console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 loglevel=4 arm-smmu-v3.disable_bypass=0 cma=640M acpi=force splash pcie_aspm=off root=PARTUUID=… rootwait rw`

## 2. The verdict

**6.18 LTS + CIX `patches-6.18` is the only supported forward path for this SoC** — and it is an
*open-stack migration*, not a kernel bump: the GPU becomes `panthor`, whose userspace floor is
Mesa ≥ 25.1. Effort **L**, risk **M**. The board's firmware enumerates cleanly under it (measured),
so it is work with a first step, not a gate. **Nothing in §1–§9 has been executed; §10 records
what was run.**

## 3. The four routes that were researched

| # | Route | Kernel | Verdict |
|---|---|---|---|
| 1 | **Armbian cix-acpi** (`armbian.com`) | 6.18.68 (current) / 7.3.9 (edge) | **Recommended in the research.** Prebuilt, boots the Q3 firmware, NVMe/Wi-Fi/2.5G/GPU all work |
| 2 | NCZ-OS 26.10 P5 | 7.3.8 / 7.4.0-rc6 | Works, but edge-line risk; no 6.18 option |
| 3 | Self-build on CIX `cix_p1_k6.6_master` | 6.6.89 | Only *slight* bump (6.6.10→6.6.89); carries the AER-storm port; most work, least gain |
| 4 | Sky1-Linux / RandomLemon `.deb` | 6.18.9 | APT-installable, but untested on MS-R1 + no APT repo |

The Armbian "current" (6.18.68) line is the sane target; the "edge" (7.3.9) line is the one that
already burned us once (§4).

## 4. Why not the 7.x / edge line (the history that matters)

- **The 2026-12-17 "7.3.9 mainline attempt" failed on packaging, not kernel.** `linux-image-7.3.9-cix-build-mainline73` installed with a **0-byte initrd** (`/boot/initrd.img-7.3.9-…` = 0 B), then `linux-image-7.3.9-cix-r1` was removed but its postinst died mid-way, leaving `linux-image-cix-r1` half-installed. The box dropped to a ** BusyBox initramfs** — *not* a kernel panic. Lesson: **verify the initrd is non-zero bytes before rebooting.**
- 7.3.9 is now Armbian's **edge** line. The 7.x series carries real landmines for this SoC: no USB at all until `cdns_core_init_role()` was restored; a 12–20% CPU-throughput regression on 7.3.5 (scheduler parking on little cores); and it needed a 43→56-patch forward port of `patches-next` plus DRM-API re-ports.
- Current landscape (Wikipedia *Linux kernel version history*, fetched 2026-12-23): mainline **7.4**; **7.3** LTS (EOL Oct 2028); **6.18** LTS (released 30 Nov 2025, **EOL Dec 2028**, current point release **6.18.68**); **6.6** LTS (EOL **Dec 2027** — our running line).

## 5. The 6.18 LTS approach

**Substrate:** `linux-sky1` `6.18.1-sky1.1` — a community Debian packaging of the CIX tree
(`github.com/Sky1-Linux/linux-sky1`, branch `v6.18.1-1`; "Rebase to Linux 6.18.1 stable with 55
Sky1 patches"). A public CIX 6.6 BSP also exists (`cixtech/cix_opensource__linux`,
`cix_p1_k6.6_master`, Makefile = 6.6.89) — its `pci-sky1.{c,h}` are byte-identical to our
`pcie/aer-port/refs/6.6-pci-sky1.{c,h}`, so the AER-port route (route 3) is executable.

**Build recipe** (read from `debian/rules`, not assumed): drop kernel.org `linux-6.18.x.tar.xz`
beside the repo, `patch -p1` each `debian/patches/*.patch`, copy `debian/config/arm64/config`,
`localversion -sky1`, then `make ARCH=arm64 olddefconfig` + `-j$(nproc) Image modules dtbs`.
Build-Depends are all present on the R1 (debhelper, bc, bison, cpio, flex, kmod, libelf-dev, …).

Two packaging facts measured while building it (2026-12-21, on the R1):
1. `dpkg-buildpackage -us -uc -j12` fails at once on the tagged tree (native package with a
   revision). `dpkg-buildpackage -b -us -uc -j12` (binary only) is the invocation that builds.
2. **The patch loop cannot fail the build** — `override_dh_auto_configure` runs every patch in one
   shell without `set -e`, so a failed hunk mid-series does not stop it. Verify independently
   (`find … -name '*.rej'`, grep the log for `FAILED`); a clean `build_rc` is not evidence all 55
   patches landed.

**Patches:** CIX `patches-6.18` = **105** patches (94 numbered `<1000` + 8 `1xxx` linlon-dp + 3
`2xxx`; the numbering is mixed-width — 61 four-digit `0xxx` plus 33 five-digit `00xxx`, measured
on the checked-out dir 2026-12-25, superseding the earlier "96 `0xxx`").
Carries the ACPI/Sky1 enablement: SCMI/mailbox/pinctrl/clock/reset, the linlon-dp/trilin display
stack, PCIe (cadence sky1), the **AER-storm fix** (PR #103), thermal (IPA), and **panthor** (§6).
The GPU ones are `0011-drm-panthor-add-acpi-support-for-cix-p1` — which adds **both** the
`{ .compatible = "arm,mali-valhall" }` entry to panthor's `dt_match[]` and the `CIXH5000` ACPI id —
plus `0038-gpu-panthor-fix-suspend-resume-for-sky1` and
`0040-panthor-set-DPM_FLAG_NO_DIRECT_COMPLETE-for-STR-on-s…`. `0042` sets the ACPI thermal-zone type
from firmware; `0051` is the IPA thermal driver (`drivers/thermal/cix/`), not GPU work.

**Config:** `config-msr1-7.0.1` (= `config.sky1` with `CONFIG_ARMCHINA_NPU_SOC_SKY1` **off** — the
NPU must stay off or the kernel crashes, Sky1-Linux issue #12). Enables `DRM_PANTHOR=m`,
`ACPI_THERMAL`, `CPU_THERMAL`, `DEVFREQ_THERMAL`, the vendor display (`DRM_CIX`, `DRM_LINLONDP`,
`DRM_TRILIN_*`), `RTL8127`, `MT7921E`, NVMe, `ARM_SCMI_*`, `ARM_SMMU_V3`, `CADENCE_MAC`, etc.

## 6. The GPU migration — the real cost

- **Today:** vendor `mali_kbase` (CIX DDK r53p0) binds + enumerates the GPU (`Probed as mali0`,
  `/dev/mali0`, OpenCL up). On **factory** firmware it loads clean (the Q3 `tzgt` thermal-zone
  panic is gone — see `mali-kbase.md`). It is the driver of record for this SoC.
- **On 6.18:** the GPU becomes **panthor** (upstream Arm Mali CSF driver). It **cannot** coexist
  with `mali_kbase` (they'd both claim the device). panthor's Sky1 G720 match is
  `arm,mali-valhall` — which is exactly what our DTB already carries (`dtb/sky1-msr1.dts:3898`,
  `gpu@15010000`, regs `gpu_rcsu`@0x15000000 + `gpu`@0x15010000, IRQs JOB/MMU/GPU, SCMI power
  domain + 4 clocks). **Caveat:** upstream panthor's device table matches `arm,mali-valhall-csf` /
  `arm,mali-gen5-am`, *not* bare `arm,mali-valhall`; `0011` is what closes that gap, inserting
  `arm,mali-valhall` into `dt_match[]` immediately above `arm,mali-valhall-csf` and registering
  `MODULE_DEVICE_TABLE(of, dt_match)` (verified in the patch, `0011-…patch:1016-1022`). A stock
  6.18 without the CIX series therefore will not bind our node.
  **As staged, the 6.18 build has no GPU driver at all:** `/usr/src/linux-6.18.71/.config` carries
  `# CONFIG_DRM_PANTHOR is not set` (and `mali_kbase` has no 6.18 line to build from), so enabling
  panthor is a prerequisite for any GPU measurement on the new kernel — and it inherits the
  Mesa/firmware floor below.
- **Userspace floor:** panthor needs **Mesa ≥ 25.1** (CIX README: "panthor | mesa since v25.1")
  + **linux-firmware ≥ 2025-08-08** (the CSF firmware). The board is **bookworm** with
  `cix-mesa 24.0.4` + stock 22.3.6 → this is a **distro move (trixie + backports)**, not an
  `apt install`. This is the single biggest cost of the whole migration.
- The vendor `mali_kbase` has unfixed defects (unresolvable `tzgt` thermal zone on Q3 firmware;
  power-model NULL deref; DVFS never registers — no DTS for 6.6). On 6.18/panthor those specific
  defects don't apply the same way, but the GPU story changes wholesale. Detail:
  `mali-kbase.md`, `upstream-cix-mali.md`, `mali-display-path.md`.

## 7. Risks & caveats

- **rtl8127 NIC** was missing on 6.18.10 (Sky1-Linux issue #12) — verify/fix in whichever patch
  set is chosen.
- **NPU** must stay disabled in config (issue #12: kernel crashes with `ARMCHINA_NPU_SOC_SKY1`).
- **AER storm** — confirm the 4016 fix is present in the chosen 6.18 set (jbuck tested the guard +
  latched-error-clear on 6.18.64).
- **linlon_dp display** is carried ACPI-aware in the patch set, but EvilOlaf saw linlondp errors
  on 7.3.4 — cosmetic headless, blacklist if noisy.
- **panthor runtime-PM** → stray DMA corruption (cix-linux #70; GPU/HDA lack IOMMU groups;
  `power/control=on` is the workaround) — the reason a GPU benchmark needs the iommu/power path
  settled first, not just the driver enabled.
- **The vendor thermal path is ACPI-bound.** `drivers/thermal/cix/Kconfig`: `config CIX_THERMAL …
  depends on ACPI_CPPC_CPUFREQ` (verified in the applied tree), and we boot `acpi=off` — so the CIX
  IPA governor and the CPPC-sourced OPP tables (`0052`/`0064`) cannot run here no matter what the
  config says (`# CONFIG_CIX_THERMAL is not set` in our build, which is correct, not an omission).
  The kernel fan module therefore has to be built on OF/thermal-framework primitives, and the
  scheduler has no energy model from this path either.
  workaround `power/control=on`).
- **Our own drivers** (`drivers/msr1-*`: scmi-cpufreq, dpforce, usbc-pd, scmi-probe/perfctl) were
  written against the **6.6.10** tree and would need re-basing for 6.18; some may be moot there
  (the `patches/msr1/dvfs` fwnode fix is already in 6.6.89+, so 6.18 carries it).

## 8. Deploy mechanics (if ever executed)

- The board boots the kernel **from the ESP** (GRUB.CFG loads `/Image` + initrd), **not** rootfs
  `/boot`. `update-grub` inside the rootfs does nothing for boot. Stage `Image` + initrd on the
  ESP; reach the TEST entry once by arming `next_entry=5` - the block in `GRUB.CFG` consumes and
  clears it, and entry 5 carries `panic=20`. Never repoint `set default`: that is what loops the
  box ([recovery-runbook.md](recovery-runbook.md) Rung 1).
- **Verify the initrd is non-zero bytes before rebooting** — that is exactly what killed the
  2026-12-17 attempt.
- **Keep the kernel out of apt:** the current 6.6.10 kernel *is* dpkg-managed
  (`linux-image-6.6.10-cix-build-generic`, `linux-headers-…`, + the `cix-*-driver` packages own
  `/lib/modules/6.6.10-…`). A custom kernel lives outside dpkg — `apt-mark hold` the kernel +
  `cix-*` packages, install no kernel meta-package, and `make modules_install` into
  `/lib/modules/<ver>/`. apt then keeps working for everything *except* the kernel. Caveat: `dkms`
  is installed — DKMS modules rebuild against the running kernel's headers, so a custom kernel
  needs its own headers/source present.

## 9. Where the deep detail lives

- `docs/platform/mali-kbase.md` — the GPU canonical file (crash class, mitigation, vendor switch).
- `docs/platform/upstream-cix-mali.md` — the five CIX defects (defect report).
- `docs/v100/armbian-session-pack.md` — the Armbian image route.
- `docs/sources/cix-source-map.md` — which CIX repo is which.

---

## 10. Executed 2026-12-25 — building and booting `6.18.71-msr1+` on the board

All of §10 was run on the board by me, and everything stated as fact is a measurement taken there
(build tree `/usr/src/linux-6.18.71`, a git repo: base `v6.18.71` + 103 CIX commits + our own
fix commits). Where something is still inference it says **UNVERIFIED**.

### 10.1 The series must be applied in plain glob order

`git am /usr/src/cix-linux-main/patches-6.18/*.patch` — i.e. shell glob order, which is what the
vendor README tells you to do — applies **103 of 105**. Sorting by version instead (the tempting
"correct" order, `sort -V`) applies **94** and loses the Sky1 PCIe host series outright —
`0031-add-cix-vendor-pci-driver`, `0032-pci-cadence-sky1-cix-fix-sky1-cix-vendor-pcie-driver`,
`0035-pci-cadence-fix-clk-under-ACPI`, `0039-pci-cadence-add-PCI_SKY1_HOST_CIX-for-bsp-driver` — plus
`0043`/`0047`/`0053`/`0057` (linlon-dp AFBC, hdmi-str, dptx HPD, dptx null-check) and `0071`
(hda-realtek), because the `00xxx` and `0xxx` generations interleave. Both tallies are reproducible
with **`tools/cix-patch-series.py`** (board copy `/usr/local/bin/`): its default `--order glob` is the
measured-good one, and `--mode probe` re-runs the whole series in a throwaway `git worktree` off the
base commit, so this claim is re-checkable without touching the shipped tree. Rejects under glob
order, both analysed, both benign:

| Rejected patch | Why it fails | Cost of skipping |
|---|---|---|
| `00063-reset-backport-fwnode-based-reset-core-from-v7.1.patch` | v6.18.71 has no fwnode reset core to backport onto (pristine `struct reset_controller_dev` has no fwnode member) | Its only compile-consumer is `RESET_SKY1_AUDSS`, which we turned off — see 10.3 |
| `0017-gpio-add-acpi-support-to-cadence-driver.patch` | `gpio-cadence.c` already exists in 6.18 with `cdns,gpio-r1p02` + `of_match_table`; the patch only adds the ACPI HID + a Sky1-PDC wake refinement | Loses ACPI GPIO and suspend-wake. Our DT path is intact |

### 10.2 Config: derive it from *this board's* working kernel, not from CIX's defconfig

CIX's `config/config-6.18.defconfig` is a **fragment** (3894 lines, 3863 enabled, only 30 "not set")
— absence there does **not** mean off, so it cannot be diffed against a full config. What works:
`/boot/config-6.6.10-cix-build-generic` (the kernel this board boots successfully) → `olddefconfig`
→ then explicitly enable the **51 of the 76** Kconfig symbols the series adds that the running 6.6
kernel had on (`/usr/src/syms-66-on.txt`). `LOCALVERSION="-msr1"`, `DEBUG_INFO_NONE=y` → `uname`
would be `6.18.71-msr1+`. Result: `make -j12 Image dtbs modules` clean, `Image` 43 141 632 B,
md5 `7d510f5a3de1c56110e79263b4d3642a`; `modules_install` → `/lib/modules/6.18.71-msr1+/` (97 M).
Staged additively on the ESP as `IMAGE-618` + `INITRD-618.CPIO.GZ` (55 973 721 B, md5
`11738ecb55f11b12ff41c6fd66aabcb1`) — nothing in `GRUB.CFG` references them, so a power cycle still
boots NORMAL. That the staged copy is the built copy is a check, not a memory:
`md5sum /mnt/esp/IMAGE-618 /usr/src/linux-6.18.71/arch/arm64/boot/Image` → both
`7d510f5a3de1c56110e79263b4d3642a`. The ESP is `/dev/nvme0n1p1` and is not in `fstab`, so it is
unmounted by default: `fsck.vfat -n` gate → `mount -o ro /dev/nvme0n1p1 /mnt/esp` → `umount`
(`docs/platform/boot-chain.md`).

Boot-critical symbols confirmed `=y` in the built config: `PCI_SKY1_HOST`, `PCIE_CADENCE_HOST`,
`PCI_ECAM`, `PHY_CIX_PCIE`, `RESET_SKY1`, `PINCTRL_SKY1`, `MAILBOX`, `ARM_SCMI` + both transports +
`ARM_SCMI_POWER_DOMAIN`, `SERIAL_AMBA_PL011`, `BLK_DEV_NVME`, `EXT4_FS`, `CPUFREQ_DT`,
`ARM_SCMI_CPUFREQ`, `THERMAL_OF`, `PSTORE_RAM`, all `RD_*` initrd decompressors.

### 10.3 Four real defects in `patches-6.18` (each committed in-tree with its error line)

1. **Missing headers.** The series adds vendor `.c` files that include headers the series never
   ships. Ten `include/linux/soc/cix/*.h` had to be byte-carried from the 6.6 BSP tree:
   `cix_hibernate`, `dst_logger`, `cix_suspend`, `dsm_pub`, `dst_audio_timeout_error`, `dst_fdleak`,
   `hw_boottime`, `mntn_dump`, `printk_ext` (+ `drivers/soc/cix/Makefile` needs
   `subdir-ccflags-y += -I$(srctree)/include/linux/soc/cix`, because `kernel_dump.c` and
   `se_crash_monitor/*` include the `mntn_*.h` set unqualified — in the BSP tree those sat on the
   include path via `drivers/soc/cix/ap/platform/sky1`).
2. **`cix_dst` (vendor diagnostics) is not portable as shipped.** It calls into a BSP platform layer
   the series never carries (`drivers/soc/cix/ap/` absent; `plat_get_pt_regs` has no definition;
   `kimage_vaddr` no longer exists in 6.18). Rather than hand-port a crash-dump framework, the whole
   `PLAT_*` / `PM_EXCEPTION*` / `KERNELDUMP_RESERVED_DESC` family (26 symbols) is **off**.
   Consequence: no vendor DFD / kernel-dump / reboot-reason writer on 6.18 — see the caveat in 10.4.
3. **`CLK_SKY1_AUDSS` cannot link.** `clk-sky1-audss.c` needs
   `devm_clk_hw_register_composite_pdata`, which *does* exist in 6.18
   `drivers/clk/clk-composite.c` but has **no `EXPORT_SYMBOL`** (upstream only calls it from
   built-in code), so modpost fails: `ERROR: modpost: "devm_clk_hw_register_composite_pdata"
   [drivers/clk/cix/clk-sky1-audss.ko] undefined!`. Off. (Its DT compatible also mismatches our
   DTB, so it could not bind even if it linked.)
4. **No driver for `cix,sky1-wdt`.** Our live DT has `watchdog@16003000` `compatible =
   "cix,sky1-wdt"` `status = okay`, and 6.6 runs it (`sky1-wdt 16003000.watchdog: registeration
   successful`, `/sys/class/watchdog/watchdog0`: `state=active timeout=30`). `drivers/watchdog/` in
   the patched 6.18 tree contains **no sky1/cix watchdog driver at all** — the series omits it, and
   there is **nothing newer to cherry-pick**: verified at filename *and* content level across all
   **290** patches of `cix-linux-main@main` (`patches-6.18` 105 + `patches-7.0` 96 + `patches-7.3`
   89), the only watchdog patch anywhere is `0055-watchdog-sbsa`, an unrelated Arm SBSA IP. So a
   hand-port is the only route, and one is prepared and committed — **UNBUILT, R1 was down**:
   `patches/msr1/sky1-wdt-618/` (`sky1_wdt.c` + `Makefile` + `Kconfig.snippet`), analysis in
   its `ANALYSIS.md`. Against `gregkh/linux@v6.18.71` it needs **zero API changes**
   (every symbol it uses is identical — `struct watchdog_device`, `watchdog_ops` with `.owner` still
   present, `watchdog_init_timeout`, `devm_watchdog_register_device`, `devm_regmap_init_mmio_clk`),
   and it maps **its own two register regions** (`0x16003000` ctrl + `0x16008000` refresh, vendor
   `sky1.dtsi:3198-3204`) with **no `syscon` dependency**, so the `cix,sky1-srcsyscon` non-binding
   just below cannot block its probe. Until it lands (`=y`, or in the initrd), 6.18 has no watchdog
   for normal operation.

Also a binding-generation mismatch, **not** boot-blocking: 6.18 `reset-sky1.c` matches
`cix,sky1-system-control` / `cix,sky1-s5-system-control` (6.6 matched `cix,sky1-src` /
`cix,sky1-src-fch`), while our DTB providers are `cix,sky1-srcsyscon` (`reset-controller@16000000`,
phandle `0x51`) and `cix,sky1-src-fchsyscon` (`@04160000`, `0x1a`) → it will not bind. It does not
block the NVMe root because `pci-sky1.c` requests **no resets at all** (grep of the applied file
returns nothing), and the PCIe PHY does match (`cix,sky1-pcie-phy` on both sides). Needs
reconciling in the DT work regardless.

### 10.4 kexec is NOT a valid test vehicle on this board — measured, control included

Every attempt carried `panic=`. The empty pstore column below does **not** date the deaths. That
was argued here as a timing measurement - `ramoops` registers at ~0.02 s, so an empty store must mean
a death before 0.02 s - and the premise is gone: pstore on this machine registers a backend and then
never writes a record, at any timing, under either backend (measured 2026-12-26 with a real sysrq-c
panic and with a userspace `pmsg` write: [`dmesg-triage.md`](dmesg-triage.md) A3). What these rows
establish is that the vehicle left no on-board trace, and that journald is where a death with any
uptime does get written.

| # | what was started | result |
|---|---|---|
| 1 | 6.18 Image, `kexec -l --dtb=PROD` (loader warned: no `/proc/kcore`, so "can't get VA_BITS") | back on NORMAL ~2 min, pstore empty, fw word `0x143` |
| 2 | 6.18, `kexec -s` (kexec_file_load), no initrd | back ~2 min, pstore empty (word not recorded) |
| 3 | 6.18, `kexec -s` + a proper 6.18 initrd | back ~2 min, pstore empty, fw word `0x143` |
| 4 | 6.18, `kexec -s` + initrd + `clk_ignore_unused` | back ~2 min, pstore empty, fw word `0x10` |
| ctrl-A | self-kexec of 6.6 — the kernel that was running healthy + *its own* initrd, same cmdline, fired 23:44:57 UTC | **no SSH and no ICMP for 40+ min** → physical power cycle required |
| ctrl-B | `kexec -s -l /mnt/esp/Image --initrd=… --dtb=PROD --command-line="… panic=10 msr1kexec=ctrl …"` (2026-12-26 09:08) | **booted.** `/proc/cmdline` carried `msr1kexec=ctrl`, board answered immediately, nothing persistent changed |
| ctrl-C | legacy `kexec -l … --dtb=<fdtput-stamped PROD copy>` + `kexec -e` (09:11:54) | entered and died: journal gap 09:11:47 → 09:13:04, pstore empty, and the recovery boot was a **GRUB** one (`BOOT_IMAGE=`, no token). Whether the blob or the legacy handoff caused it is **UNPROVEN** |
| 5 | 6.18 Image + `INITRD-618.CPIO.GZ` over the ctrl-B vehicle, `panic=10 msr1kexec=618`, jump 09:23:49 | died the same way as 2-4. The whole detour cost **33 s and needed no hands**: previous journald record ends 09:23:42, the recovery boot's first record is 09:24:15 on `BOOT_IMAGE=/Image`, `uname` 6.6.10 |

What the vehicle is and is not, read off those rows rather than asserted:

- **Proven good:** a one-shot **kernel command-line** experiment on the running kernel — `kexec -s -l`
  honours `--command-line` (ctrl-B's token), touches nothing persistent, and self-reverts in ~33 s
  (row 5). This is the route for `clk_ignore_unused`, `nokaslr`, console and SMMU parameters, and it
  replaces the `set default` edit that put the board in a loop once
  ([`recovery-runbook.md`](recovery-runbook.md) Rung 1). Trust `/sys/kernel/kexec_loaded`, never `$?`
  after a pipeline.
- **`--dtb=` is a lie on this loader.** `kexec_file_load(2)` has **no DTB argument**, so `-s` silently
  drops it: ctrl-B reported `msr1-dtb-id: msr1-c5-pptt12` afterwards, i.e. the boot used the running
  kernel's live tree, not the blob handed to it. Consequence for rows 2-4 and 5: those four 6.18 boots
  were never "6.18 + PROD DTB" — they were 6.18 against the **live 6.6 tree**. The device-tree side of
  the 6.18 question is therefore **open, not answered**, and row 1 (`kexec -l`, which does take a DTB)
  is the only DTB-bearing kexec attempt on record, from the legacy handoff that ctrl-C shows is not
  trustworthy here.
- **A control failure is not a vehicle verdict.** ctrl-A died needing hands, ctrl-B succeeded minutes
  later with the same Image and initrd; so a silent kexec failure here is not deterministic, and one
  bad self-kexec does not condemn the mechanism — but it does mean an attempt must be expected to cost
  the difference between 33 s and someone walking to the machine.
- Row 5 is the first 6.18 death on a vehicle **proved minutes earlier on the same board with the same
  command-line shape**, which is the closest this machine has yet come to isolating the 6.18 image as
  the variable. Still not proof: 6.18 has `CONFIG_RANDOMIZE_BASE=y` and rows 2-4 + 5 all ran the live
  6.6 FDT, so `nokaslr` and a tree 6.18 is meant to use are both untried.
- The vendor reboot-reason word is laid out `reason | sub_reason<<8`, decoded from `EXEC_TYPE_DEF`
  in `/usr/src/linux-cix-6.6/drivers/soc/cix/ap/platform/sky1/mntn_public_interface.h`:
  reason `0x10 COLDBOOT`, `0x43 AP_AWDT`, `0x61 AP_PANIC`, with sub_reasons like hw `0x4 WARM
  RESET`. So `0x143` is an `AP_AWDT` record with sub_reason `0x01`, and `0x461` is an `AP_PANIC`
  with sub_reason `0x04` - a panic, not a clean reboot.
- `AP_AWDT` is the firmware's own watchdog word and there is **no 30-second fuse on the kexec
  path**: 6.6's `sky1_wdt_shutdown()` runs there (`kernel_kexec` -> `kernel_restart_prepare` ->
  device_shutdown -> platform shutdown) and reprograms the counter to its maximum (~3.26 days,
  `sky1_wdt.c:338-352`) before jumping. Whether `AP_AWDT` names the same block as DT
  `sky1-wdt@16003000` is **UNVERIFIED**, so a `0x43` word is evidence of a firmware watchdog
  record and nothing more.
- The word cannot describe a 6.18 boot: our 6.18 config has the whole `dst` / reboot-reason writer
  off (10.3(2)), so whatever it shows was recorded by 6.6 or by firmware.
- `earlycon=pl011,0x040d0000` is the correct mechanism for pre-ramoops output on arm64
  (`OF_EARLYCON_DECLARE(pl011, "arm,pl011", …)` is present in 6.18 `amba-pl011.c`; `CONFIG_DEBUG_LL`
  is ARM32-only), so there is **no software path** to see output before ramoops — only a physical
  tap on `uart@040d0000` / `ttyAMA2`. Until someone reads that, "no console output" stays an
  inference from empty pstore + reset code, not a measurement.

### 10.5 Strategic delta: our DT boot is validated by nobody

Every verifiable in-the-wild 6.18 Sky1 line boots via **ACPI**: CIX's own `cix-linux-main` README
requires `Device Manager -> O/S Hardware Description Selection = ACPI` and lists `clk_ignore_unused`
as a *necessary* boot parameter, and its defconfig enables `PCI_SKY1_HOST_CIX` (the ACPI-only scan
handler), not `PCI_SKY1_HOST`. `Sky1-Linux/linux-sky1` (the community 6.18.11/6.18.14 line) targets
Radxa Orion O6/O6N and its changelog is a catalogue of early-boot DT/config hangs on this SoC. Our
posture — **DT + `acpi=off` + the vendor 6.6 DTB + a 6.6-derived config** — is the configuration
this board needs (it is how NORMAL works today) and no upstream source validates it on 6.18.

One cpufreq finding from reading the applied tree (**UNVERIFIED until a boot happens**): 6.18
`scmi-cpufreq.c` resolves the perf domain from `of_node` `clocks` **first** (the 6.6 failure was
`fwnode == NULL`), and `perf.c` no longer exports `device_domain_id`. Decoding our DTB's `clocks`
through the real logical↔node map yields `{0,11}=dom4 {1,2,3,4}=dom2 {5,6}=dom5 {7,8}=dom6
{9,10}=dom3` — **identical to the live `msr1-scmi` policies**, so stock 6.18 `scmi-cpufreq` should
both probe and group correctly. If a boot confirms it, retire `drivers/msr1-scmi-cpufreq` and fix
its `README.md:41`, which calls the vendor DT `clocks` pairing incorrect — that claim is refuted by
this measurement.

### 10.6 What has to happen next (in order)

1. **`make modules_install` + `depmod` for 6.18 — done.** `/lib/modules/6.18.71-msr1+/` carries them
   and `modprobe --show-depends --set-version 6.18.71-msr1+` prints complete insmod sequences for both
   `panthor` and `rtw88_8822bu` (§10.7), so a first boot that reaches userspace has something to load.
   Nothing in `/usr/share` or `/lib/firmware` needed to move: the firmwares those modules ask for were
   already on disk.
2. **A GRUB boot of `IMAGE-618` + `INITRD-618.CPIO.GZ` + the PROD DTB, with a serial tap on
   `ttyAMA2`.** It has to be a GRUB boot because that is the only way 6.18 gets the tree it is meant
   to use: kexec cannot carry a DTB (10.4), and every kexec'd 6.18 attempt ran the **live 6.6 tree**.
   Reaching an entry once, without a permanent `set default` edit, is `tools/boot/GRUB.CFG.oneshot`
   + `tools/grub-env.py` — a `load_env`/`next_entry` block and a correct 1024-byte `grubenv`; the
   block clears the variable while GRUB parses its config, so an instant panic still lands on NORMAL.
   The block is installed and the round trip is proven: a written `next_entry` was consumed and the
   block emptied itself during config parsing (`grub-env.py verify` reported 0 variables after the
   boot), so an entry can be reached once from Linux. The serial tap remains the missing instrument:
   it is what turns several identical silences into one named mechanism.
3. Carry `sky1-wdt` to 6.18 (the 6.6 driver is small; as a built-in or initrd module) so the board
   has a watchdog *and* so the 30 s fuse is understood rather than tripped.
4. Verify in order on a successful boot: `sky1-pcie` → `nvme0n1` → root mount → NICs (RTL8127 was
   flagged missing on 6.18.10 by Sky1-Linux #12) → `scaling_driver` (10.5) → GPU stays parked (§6).
5. Rebuild our own `drivers/msr1-*` against `/usr/src/linux-6.18.71`, then DT `c8`.

### 10.7 Config the next build must carry — measured state, not a wish list

The requirement is now a tracked artifact rather than a hand-edit: `[patches/msr1/config-6.18/](../../patches/msr1/config-6.18/)`
carries a `merge_config.sh`-compatible fragment and `tools/kconfig-check.py` (`make check-kconfig`)
asserts it. That matters because the hand-edit form does not survive a reconfigure - `olddefconfig`
deletes an assignment for any symbol with no prompt, silently - and two of these four have no prompt.
They were originally applied with `scripts/config` + `make olddefconfig` to `/usr/src/linux-6.18.71/.config`
(previous config kept there as `.config.pre-cfg`). Re-measured 2026-12-26 with the checker: **9/9 OK on
the tree**, which is the tree plus five prerequisites the fragment also pins. The table below is the
'why', and the fragment is the 'what':

| symbol | required | measured after `olddefconfig` | why it is not optional |
|---|---|---|---|
| `CONFIG_OF_OVERLAY` | `y` | **`y`** (`CONFIG_OF_DYNAMIC=y` was already set) | without it there is no `/sys/kernel/config/device-tree/overlays`, so a device-tree change cannot be applied to a running kernel and **every** tree iteration costs a boot. On the vendor 6.6 it is `# … is not set` and `/sys/kernel/config/` holds only `pci_ep usb_gadget` — measured, and the reason the DT pipeline has no live route today |
| `CONFIG_DRM_PANTHOR` | `m` | **`m`** (`CONFIG_DRM_GEM_SHMEM_HELPER=m` selected itself) | with it off, 6.18 has **no GPU at all**: `mali_kbase` has no 6.18 line to build from (§6), so the scoreboard's Mali column could not be reproduced on the new kernel even in principle |
| `CONFIG_RTW88_USB` | `m` | **`m`** | the USB rtw88 transport. The internal Wi-Fi is MediaTek (`mt7921e` loaded), so this is not the primary WLAN: it is the USB fallback path documented in [`wifi-usb.md`](wifi-usb.md), kept as a console fallback for a box whose primary WLAN is the internal MediaTek card |
| `CONFIG_RTW88_8822BU` | `m` | **`m`** | the chip driver for the RTL8822BU dongle (`0bda:b812`). The symbol spelling trap (`rtw88_` vs rtw89's `rtw_`) is in `wifi-usb.md` §"symbol trap" |

Build state, measured: `make -j12 Image` on the board finished in **240 s, rc=0**, producing
`arch/arm64/boot/Image` md5 `f2b953c8b9986ba09b31d6188f8618f5` (43,207,168 B). The previously proven
Image (md5 `7d510f5a3de1c56110e79263b4d3642a`, 43,141,632 B) is kept at
`/usr/src/msr1-backups/Image-6.18.71-7d510f5a.bin`. **`IMAGE-618` on the ESP is still the old
`7d510f5a` build** — do not assume the ESP copy and the tree copy are the same bytes until one is
deliberately overwritten and the md5 read back. `make -j12 modules` has since finished: **240 s, rc=0,
no error lines**. What that build produced for the work this kernel is for:

| module | size | `depends` | firmware it declares |
|---|---|---|---|
| `rtw88_usb.ko` | 30,736 B | `rtw88_core,mac80211` | none |
| `rtw88_8822bu.ko` | 13,024 B | `rtw88_usb,rtw88_8822b` | **none** — the name comes from the chip module |
| `rtw88_8822b.ko` | — | `rtw88_core` | `rtw88/rtw8822b_fw.bin` → present, 150,984 B |
| `panthor.ko` | 249,744 B | `gpu-sched,drm_gpuvm,drm_shmem_helper,drm_exec` | six Mali CSF paths `arm/mali/arch*/mali_csffw.bin`, **all six on disk** (282,624 B for arch10.8/10.10/10.12/11.8/12.8, 311,296 B for arch13.8) |

All three carry `vermagic = 6.18.71-msr1+ SMP preempt mod_unload modversions aarch64`, and panthor's
four imports exist as `.ko` files in the same tree (`drivers/gpu/drm/scheduler/gpu-sched.ko`,
`drivers/gpu/drm/drm_{gpuvm,exec}.ko`, `drivers/gpu/drm/drm_shmem_helper.ko`). `make modules_install`
has since been run (11 s, rc=0): `/lib/modules/6.18.71-msr1+/` holds 97 M / 1,068 `.ko`, and
`modprobe --show-depends --set-version 6.18.71-msr1+` resolves both chains end to end —
`panthor` → gpu-sched, drm_exec, drm_shmem_helper, drm_gpuvm; `rtw88_8822bu` → cfg80211, mac80211,
rtw88_core, rtw88_usb — so dependency resolution is proven offline, without spending a boot on it. The
previous contents of that directory (1,064 `.ko`, installed 2026-12-25 from the config before §10.7's
symbols were added) were moved, not deleted:
`/usr/src/msr1-backups/modules-6.18.71-msr1+-pre-20261226T105233Z`. The running kernel's tree is
untouched.

**`/boot/config-6.18.71-msr1+` does not describe this build, and the reason is worth stating because
it inverts an obvious verification command.** Measured 2026-12-26: that file is dated 2026-12-25 23:27
and fails four of the nine symbols (`OF_OVERLAY=n`, `DRM_PANTHOR=n`, `RTW88_USB` absent, `RTW88_8822BU=n`),
while the tree's `.config` (2026-12-26 09:28) passes all nine and the installed `rtw88_8822bu.ko` is
dated 2026-12-26 10:52. `make install` is what writes `/boot/config-<ver>`, and it has not run since the
symbols were added - there is no `/boot/Image-6.18.71-msr1+` at all, and the ESP still carries the
`7d510f5a` build, as recorded above. So the ESP-vs-tree trap named two paragraphs back has a twin in
`/boot`: a `grep CONFIG_RTW88_USB /boot/config-$(uname -r)` on a booted 6.18 kernel can report the
driver missing while its module loads without complaint. Check the tree; refreshing `/boot` is a
boot-window action (it is a write to the boot partition), not a documentation fix.

What still does not follow from any of this: a module that loads is not a device that works
— the GPU row of the scoreboard is a DT-boot `mali_kbase` result (§6), and the Wi-Fi row needs the
dongle to actually bind. Note also the trap the table records: `modinfo -F firmware
rtw88_8822bu.ko` is **empty**, because the firmware string lives in the chip module — checking the bus
module alone tells you nothing.

Starting that new Image is not progress by itself: `kexec -s -l arch/arm64/boot/Image
--initrd=… --command-line="… panic=10 nokaslr msr1kexec=618b …"` at 09:39:41 died exactly like the
six attempts before it — journald's last record 09:39:41, recovery boot's first record 09:40:09,
`uname` back on 6.6. So `nokaslr` and the §10.7 config are **excluded as the difference**, and the
variable that has never been tested is the tree: 6.18 needs the PROD DTB through GRUB, plus a serial
tap to see what it says while dying.
