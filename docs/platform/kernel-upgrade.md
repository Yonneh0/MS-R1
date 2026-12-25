# Kernel upgrade — MS-R1 (CIX Sky1 / CP8180 "P1")

> **Status (2026-12-23): researched, NOT executed.** The board stays on the vendor
> `6.6.10-cix-build-generic` kernel — it is hardened and well-tested, and there is no plan to
> move it. Everything below is the research record for a *possible* future migration; **nothing
> here has been run on the board.** This file replaces `kernel-upgrade-6.18.md` and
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
| cpufreq | `cppc_cpufreq`, 5 policies, firmware-fixed ceilings (2600/2500/2300/2200/1800 MHz) |
| Kernel of record | `6.6.10-cix-build-generic` (Debian 12 vendor). Public CIX tree = 6.6.89 |
| Firmware | **factory** image as of 2026-12-22 (the 2026Q3 flash was rolled back); see `mali-kbase.md` §Firmware provenance |

Working cmdline (historical root UUID; live root `9b09cd6c-…` after the 2026-12-22 re-flash):
`console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 loglevel=4 arm-smmu-v3.disable_bypass=0 cma=640M acpi=force splash pcie_aspm=off root=PARTUUID=… rootwait rw`

## 2. The verdict

**6.18 LTS + CIX `patches-6.18` is the only supported forward path for this SoC** — and it is an
*open-stack migration*, not a kernel bump: the GPU becomes `panthor`, whose userspace floor is
Mesa ≥ 25.1. Effort **L**, risk **M**. The board's firmware enumerates cleanly under it (measured),
so it is work with a first step, not a gate. **Nothing here has been executed.**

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

- **The 2026-12-17 "7.3.9 mainline attempt" failed on packaging, not kernel.** `linux-image-7.3.9-cix-build-mainline73` installed with a **0-byte initrd** (`/boot/initrd.img-7.3.9-…` = 0 B), then `linux-image-7.3.9-cix-r1` was removed but its postinst died mid-way, leaving `linux-image-cix-r1` half-installed. The box dropped to a ** BusyBox initramfs** — *not* a kernel panic. Lesson: **verify the initrd is non-zero bytes before rebooting.** (`evidence/kernel/linux-image-7.3.9-cix-r1-postinst.log`, `…-initramfs-tools.log`.)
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

**Patches:** CIX `patches-6.18` = **105** patches (96 `0xxx` + 8 `1xxx` linlon-dp + 3 `2xxx`).
Carries the ACPI/Sky1 enablement: SCMI/mailbox/pinctrl/clock/reset, the linlon-dp/trilin display
stack, PCIe (cadence sky1), the **AER-storm fix** (PR #103), thermal (IPA), and **panthor** (§6).
Key ones: `0011` panthor-ACPI (CIXH5000 match + SCMI power-on + DVFS), `0042` thermal
`thermal_zone` type-from-firmware, `0051/0053/0018/0020/0021/0043` panthor Sky1 G720.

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
  domain + 4 clocks). **Caveat:** upstream panthor's device table matches
  `arm,mali-valhall-csf` / `arm,mali-gen5-am`, *not* bare `arm,mali-valhall` — the CIX patches
  reconcile this; a stock kernel would need the compatible aligned.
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
  workaround `power/control=on`).
- **Our own drivers** (`drivers/msr1-*`: scmi-cpufreq, dpforce, usbc-pd, scmi-probe/perfctl) were
  written against the **6.6.10** tree and would need re-basing for 6.18; some may be moot there
  (the `patches/msr1/dvfs` fwnode fix is already in 6.6.89+, so 6.18 carries it).

## 8. Deploy mechanics (if ever executed)

- The board boots the kernel **from the ESP** (GRUB.CFG loads `/Image` + initrd), **not** rootfs
  `/boot`. `update-grub` inside the rootfs does nothing for boot. Stage `Image` + initrd on the
  ESP; run the one-shot test from the TEST entry (`set default=5` in a maintenance window;
  `panic=20` returns to NORMAL, which is never repointed away from — `grub-reboot`/grubenv are
  inert in this build, see [boot-chain.md](boot-chain.md)).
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

- `reports/cix-source-audit-T4T5T6-20261221.md` — patches-6.18/7.0/7.3 inventory, the AER fix,
  the 0042 thermal patch, what's missing per track.
- `reports/cix-source-audit-T7T8-20261221.md` — the MS-R1 6.18 tree (RandomLemon/Sky1-Linux),
  `config-msr1-7.0.1`, the mali power-model guard.
- `reports/cix-source-audit-T9-20261221.md`, `…-T10T11-20261221.md` — mali_kbase thermal/ACPI.
- `docs/platform/mali-kbase.md` — the GPU canonical file (crash class, mitigation, vendor switch).
- `docs/platform/upstream-cix-mali.md` — the five CIX defects (defect report).
- `docs/v100/armbian-session-pack.md` — the Armbian image route.
- `docs/sources/cix-source-map.md` — which CIX repo is which.
