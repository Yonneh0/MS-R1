> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# Q3-KERNEL-PATHS — kernel replacement / upgrade options for MS-R1 under HeyMeco 2026Q3 firmware

Date: 2026-12-19. Author: q3-kernel (delegated by lead). **Research-only document — nothing here has been
executed on the board.** Every claim carries a URL or a local `path:line` citation; anything guessed is
tagged `[INFERRED]`.

**Why this file exists.** The 2026-12-19 flash of `ms-r1_2026Q3.bin` (HeyMeco/edk2-cix-sky1 2026Q3,
image build date-matches commit `4b480f2` ('Merge PR #3', 2026-11-16; the 2026Q3 tag itself is `9b9b16d`) left the board in a boot loop: GRUB loads, Debian splash appears, **immediate
hard reset**, network never up (`firmware/FLASH-HISTORY.md` §7). Prime suspect H1 = kernel-generation
mismatch: our vendor kernel `6.6.10-cix-build-generic` (Debian 12) predates the 2026Q3 BSP by ~a year
(public CIX tree = 6.6.89), and Q3 enables PCIe SMMU in the IORT + new ASPM/boot-perf defaults
(`firmware/FLASH-HISTORY.md` §7; `V100-Q3-PLAYBOOK.md:262`). The standing decision: roll back to factory
BIOS, retry Q3 **only with a firmware-matched kernel and serial attached** (`firmware/FLASH-HISTORY.md` §7).
This doc answers: *which kernel, from where, installed how, rolled back how.*

---

## 1. Board facts that bind every option

| Fact | Value | Source |
|---|---|---|
| SoC / platform | CIX CP8180 ("P1"), codename **Sky1**; 12 cores (8×A720 + 4×A520), 62 GiB, no swap | `docs/hardware/R1.md:36-39`; `MS-R1/README.md:8` |
| Boot mode | **UEFI arm64, ACPI** ("CIXTEK SKY1EDK2" EDK2; DSDT declares all 5 RCs + 3 PHYs). DT boot exists but is the experimental path | `pcie-bifurcation.md:90-92`; `R1.md:58-68` |
| GRUB | Plain text on ESP: `/boot/efi/GRUB/GRUB.CFG`, `set default=1`, timeout 5, **3 entries**, all load `/Image` + `/initrd.img-6.6.10-cix-build-generic` from the ESP. Entry 0 = DT mode (`devicetree /sky1-evb.dtb`, `acpi=off`, ttyAMA2); entries 1/2 = ACPI (`acpi=force`, ttyAMA0); entry 2 adds `linlon_dp.enable_fb=1` | `R1.md:58-68`; `docs/platform/recovery-runbook.md:7-8` |
| Working cmdline (root UUID historical — live root `9b09cd6c-…` after the 2026-12-22 re-flash) | `console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 loglevel=4 arm-smmu-v3.disable_bypass=0 cma=640M acpi=force splash pcie_aspm=off root=PARTUUID=1733039a-… rootwait rw` | `R1.md:56` |
| Storage | Kingston NVMe `2646:502d` 953.9 G; `p1` 500 M vfat ESP, `p2` 953.4 G ext4 `/`. **Root is on NVMe** — never remove NVMe from a kernel's feature set | `R1.md:40`; `docs/platform/recovery-runbook.md:24-25` |
| NIC | 2× **Realtek RTL8127** (`10ec:8127`, multi-gig 10M–10G) on PRC3/PRC4 (x1 Gen4 each) → `enp1s0` (2.5 Gb link) / `enp49s0`. Vendor kernel driver = **`r8127` 11.015.00-NAPI** (Realtek NIC software team, 2025) — *not* r8125/r8168 | `pcie-bifurcation.md:101-102,113-114,147`; `evidence/pstore/pstore-oops-dec18.txt:13,53,233-235` |
| Wi-Fi | MediaTek MT7922 (`14c3:0616`) → `mt7921e` (in-tree) | `R1.md:43` |
| cpufreq | `cppc_cpufreq`, 5 policies, firmware-fixed ceilings (2600/2500/2300/2200/1800 MHz); `CONFIG_ARM_SCMI_CPUFREQ`/`ACPI_CPPC_CPUFREQ` in vendor config | `R1.md:38`; `q3-research/cix.config:282,288` |
| Display | Vendor `linlon_dp` DRM stack; `enable_fb=N` default → **black console is normal, not a fault**. Headless use does not need it | `R1.md:41,161-163`; `docs/platform/known-issues.md:10-13` |
| Kernel of record | `6.6.10-cix-build-generic` (Debian 12 vendor). Public CIX tree = **6.6.89** | `MS-R1/README.md:9`; `FLASH-EVENT:13` |
| Current world kernel line | mainline **7.3.x (edge)** / **6.18.x (LTS "current")**; Armbian 26.11.9 ships 7.3.9 edge + 6.18.68 current | armbian.com (fetched 2026-12-19); dl listing §2.1 |
| Never-do | `rmmod linlon_dp` → oops → CIX DST forced reboot; leaving an unproven kernel as GRUB default | `docs/platform/recovery-runbook.md:40-43`; `docs/platform/known-issues.md:11` |
| Prior mainline attempt | "7.3.9" (Dec 17) purged its own package on a **0-byte initrd** + orphaned dpkg entries — a packaging failure, not a kernel verdict | `docs/platform/known-issues.md:18`; `MS-R1/README.md:63` (Explored-table row 11) |

Boot-chain fact used throughout: the kernel is a raw arm64 `Image` loaded by GRUB's EFI stub from the
**ESP** (the ESP carries its own `Image` + `initrd.img-*` copies — rootfs `/boot` is *not* what boots,
`docs/platform/recovery-runbook.md:27`). ESP edits go through `msr1-esp-stage` whose payload names must be on
its stock list (`Image`, the initrd, `GRUB/GRUB.CFG` — `R1.md:176-181`). Any "add a kernel" plan must
respect that tooling or mount the ESP manually.

---

## 2. OPTION 1 — Armbian board family `cix-acpi` (CIX Sky1 ACPI boards, incl. MS-R1) — RECOMMENDED

### 2.1 Source / acquisition (exact)
- **Images:** `https://dl.armbian.com/cix-acpi/` (board dir `cix-acpi`; archive under `…/cix-acpi/archive/`).
  Verified live 2026-12-19 via the regional mirror `https://armbian.chi.auroradev.org/dl/cix-acpi/archive/`
  (dl.armbian.com 302-redirects there). Release **26.11.9**, built 2026-12-16, every file with `.sha` +
  `.asc` siblings:
  - `Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso` (1.41 GB) ← **primary pick**
  - `Armbian_26.11.9_Cix-acpi_resolute_current_6.18.68_minimal.iso` (1.11 GB)
  - `Armbian_26.11.9_Cix-acpi_resolute_current_6.18.68_gnome_desktop.iso` / `…kde-plasma…` (3.4/3.6 GB)
  - `Armbian_26.11.9_Cix-acpi_forky_edge_7.3.9_hyprland-crypt_desktop.iso` (2.88 GB) ← contingency (see §2.4)
- **Kernel patch family (source of truth for what's fixed):** `github.com/armbian/build` →
  `patch/kernel/archive/cix-6.18/` and `patch/kernel/archive/cix-7.3/` (both confirmed present via the
  GitHub contents API, 2026-12-19). The cix-7.3 tree (complete listing fetched) carries, among ~90 files:
  - `4016-PCI-sky1-cix-fix-AER-interrupt-storms.patch` — the cix-linux-main **PR #103** fix (AER/LTSSM
    storm → hard lockup on 7.x / silent reset on 6.18; `intel/2026-12-19-community-intel.md:19`)
  - `4022-PCI-sky1-shut-the-firmware-s-NVMe-down-at-the-ACPI-scan.patch` — kernel twin of edk2 **PR #18**
    / cix-linux-main **PR #106** (NVMe handoff; fixes ~2 % no-root-disk boots; `community-intel.md:21`)
  - `2003/2004/2005-firmware-arm_scpi(-mailbox)-clk-*backward-compatibility-to-old-CIX-firmware…` —
    runs against **old and new firmware** (SCMI cell-count compat)
  - `0058-firmware-arm_scpi-mailbox-set-max_rx_timeout_ms-…` (SCMI timeout; cf. jbuck's 30→300 ms,
    `community-intel.md:37`), `0055-watchdog-sbsa…` + `4033-watchdog-sbsa-restore-offset…`,
    `4026-serial-amba-pl011-keep-ACPI-SBSA-UART-names-stable`, `4031-ALSA-hda-cix-ipbloq-…DMA-pool…`
    (the corruption-class fix merged 2026-12-19, `docs/platform/known-issues.md:6`), `4046-PCI-sky1-don-t-use-
    unset-values-on-three-error-paths` + `4019/4035/4040/4047 rtc-rx8900` (issue #110 error-path batch),
    `00100/00101/1001-1008` linlon-DP driver + "merge updates from 26q2" + fixes up to v7.1,
    `0037-arm-smmu-v3-add-suspend-resume-support`, `0070-DPTSW-26437-iommu-arm-smmu-v3-fix-IRQ-setup-on-resum`.
- **Community repo / people:** armbian/build (above) + forum.armbian.com. Board pages at
  `armbian.com/ms-r1` and `armbian.com/cix-acpi` both 404 as of 2026-12-19 — the dl dir + build tree are
  the authoritative artifacts; treat "official" per our own README row 11 ("Armbian ships official MS-R1
  images (6.18/7.3 lineage incl. cix patches)", `MS-R1/README.md:63` — README row 11 = file line 63).

### 2.2 Kernel version
- `current` line: **6.18.68** (LTS) — the line the community itself prefers ("6.18 LTS preferred over
  7.0", `community-intel.md:36`; RandomLemon fork: "6.18 Kernel recommended", §5.2).
- `edge` line: **7.3.9** — same version as our failed Dec-17 attempt (packaging failure, not kernel —
  §1), and the line that definitely carries 4016.
- EvilOlaf's actual setup (HeyMeco **issue #4**, 2026-11-17): "Armbian **cix-acpi 7.3.4** kernel bump
  testing on **ms-r1**", run *on the new UEFI* — pastes `paste.armbian.com/4gX123WQ1905` (before) /
  `…/3Oo1FgS23932` (after); the linlondp errors he saw there he closed himself next day as "a driver
  issue" (comment 2026-11-18). Issue #5 comments add: EvilOlaf built HeyMeco firmware from `main` for
  ms-r1 and "flashed/booted it successfully. Works as intended" (2026-11-23). igorpecovnik (Armbian
  founder) owns an MS-R1; his brick was fixed by reflashing the HeyMeco image ("multiple unrelated
  factors"; HeyMeco comment 2026-11-28).
  → **Direct evidence: Armbian cix-acpi kernels boot and run on MS-R1 hardware behind HeyMeco 2026Qx
  firmware, Nov 2026.** That is exactly our target combination.

### 2.3 How it boots on UEFI arm64 MS-R1
- **ACPI mode, no DTB needed.** The firmware's ACPI tables (DSDT v02, AML 20241212) describe RCs/PHYs
  (`pcie-bifurcation.md:90-92`); the cix kernel family carries the ACPI-side enablement (SCMI-over-ACPI,
  cix clk/reset/pmdomain ACPI patches, `0007-soc-add-cix-acpi-resource-lookup-driver`,
  `0008-pmdomain-add-acpi-support-to-cix-soc`, …). The ESP's `SKY1-*.dtb` / `/sky1-evb.dtb` are only for
  the DT experiment (our GRUB entry 0) — not required.
- **GRUB deltas:** the Armbian installer writes its own boot config (UEFI GRUB on the ESP or a new ESP
  layout). If we keep our multi-entry `GRUB.CFG` instead, the delta is one `menuentry` per kernel
  pointing at the Armbian `Image`/initrd with our proven cmdline (`acpi=force`, `console=ttyAMA0,115200`,
  `earlycon=pl011,0x040d0000`, `arm-smmu-v3.disable_bypass=0`, `cma=640M`, `pcie_aspm=off`,
  `root=PARTUUID=1733039a-…`). Verify the installer's entry carries `acpi=force` — that flag is load-
  bearing on this board (`R1.md:64-68` — entry table; `acpi=force` on the default ACPI entry).
- UEFI Shell fallback for manual boot is unchanged (Rung 2, `docs/platform/recovery-runbook.md:16-22`).

### 2.4 Driver completeness for OUR stack
| Component | Status on cix-acpi | Evidence / caveat |
|---|---|---|
| NVMe root | Yes — family config keeps NVMe built-in (vendor `cix.config` has `NVME_CORE=y`, `BLK_DEV_NVME=y`, `q3-research/cix.config:355-356`) + 4022 handoff fix | verify `lspci` post-install |
| RTL8127 NIC | **Verify item.** No r8127 patch visible in the cix-7.3 listing; family is vendor-derived and the vendor tree carries `CONFIG_R8125/R8126/R8127=m` (`cix.config:71-75`); Sky1-Linux documents RTL8125/8126 coverage only (§5) | `lspci -k -s 01:00.0` after install; fallback = Realtek out-of-tree driver or the vendor `r8127` module. Note family NIC quirk: link retrain after warm reboot, random-MAC issue under sky1 ACPI → pin via systemd `.link` `Path=*pci-<addr>` (`community-intel.md:34`) |
| cpufreq/DVFS | Yes — SCMI + CPPC paths carried (clk-cix, scmi-acpi patches; vendor config `ARM_SCMI_CPUFREQ=y`/`ACPI_CPPC_CPUFREQ=y`) | ceilings stay firmware-set (`R1.md:38`) |
| linlon_dp / display | Carried + 26q2 updates + fixes to v7.1 (patches 00100/00101/1001-1008). **Not needed headless**; EvilOlaf saw linlondp errors on 7.3.4 + new UEFI — cosmetic for us, blacklist if noisy | `docs/platform/known-issues.md:10-13` |
| Watchdog / thermal / fan | SBSA watchdog patches (0055/4033); vendor `CIX_SYSCTL` fan sysfs is in the config (`cix.config:597-599`) | re-check `/sys/cix_fan/mode` post-install |
| NPU / GPU / VPU | Not in scope (CPU-only mission, `README.md:8`); panthor ACPI binding exists in family (0066) if ever wanted | — |

### 2.5 Install path WITHOUT reflashing
USB stick (dd the hybrid ISO) → boot → Armbian installer → NVMe. No BIOS/SPI touch; the 2026Q3 firmware
stays as-is (that is the point — we are testing the kernel against it). Two layouts:
1. **Fresh install** (simplest, one session): wipe `p2`, keep `p1` ESP or let the installer manage it.
   Backup first: `/root/b60` model list + hashes, `/etc`, ESP copy; vendor OS image already archived in
   `ref/MS-R1-2025101202-0003301.7z`.
2. **Side-by-side** (keeps the 6.6.10 world): manual partitioning — shrink `p2`, put Armbian root on the
   freed space, keep the vendor entry in GRUB. More installer fiddling, best rollback.
Kernel updates afterwards come from Armbian's APT (their repo channel), not from us hand-building.

### 2.6 Rollback story
- Side-by-side layout: vendor 6.6.10 GRUB entry survives untouched; `set default=1` stays; one-shot
  `grub-reboot` per `docs/platform/recovery-runbook.md:8`.
- Fresh layout: rollback = re-image vendor OS from `ref/` + ESP `backup.bin` (md5 anchor verified
  morning-of, `FLASH-EVENT:4`) + SPI dump `r1-spi-backup.bin` (md5 `8f5ac387…`). **Note:** an OS install
  does not touch the SPI CDCB, so the 6400 MT/s `mem6400.bin` profile survives an Armbian install
  (contrast: a *firmware* reflash wipes memconfig → re-apply, `community-intel.md:25`).

### 2.7 Risk — LOW-MEDIUM
Proven board lineage + maintainer channel + every fix from our incident list is in the tree. Residual
risks: full-OS replacement (mitigated above); r8127 driver coverage unverified (§2.4); Armbian userland
(trixie/forky/resolute) differs from our Debian 12 tooling (r1-power.sh, cix-fan-policy, msr1-esp tooling
must be ported — `[INFERRED]` small effort).

---

## 3. OPTION 2 — NCZ-OS (the "working MS-R1 distro" of cix_opensource__linux issue #3)

### 3.1 Source / acquisition
- Project: `gitlab.com/ncz-os/cix-installer` ("NCZ-OS: Debian for Arm64 (CIX Sky1) … with working GPU,
  VPU and NPU drivers"); downloads at `github.com/ncz-os/cix-installer/releases` (README header).
- **Issue #3** (`github.com/cixtech/cix_opensource__linux/issues/3`, perlowja, 2026-08-18) is the
  document that proves a working MS-R1 distro: "NCZ-OS 26.7 ships on Sky1 (Radxa Orion O6N and
  **Minisforum MS-R1**) using the **26Q2 SDK** — `cix-npu-driver-dkms 6.2.0`, `cix-vpu-driver`,
  `cix-gpu-kmd`. All three validated on hardware with real workloads." It also documents the NPU
  UMD/KMD version-mismatch gotcha (fix: `libnoe 3.1.3` / `noe_engine 3.0.0` against KMD 6.2.0) and the
  VPU firmware-staging requirement.
- **Kernel versions:** 26.7 "Maximilian" = **7.2.0-rc5/6-sky1-ncz** (default) + **7.0.12-cix-sky1-next**
  (fallback), kernels built from kernel.org stable git + the `meta-cix` patch layer under Yocto
  (`gitlab.com/ncz-os/meta-cix`, ~130-patch forward port of the CIX Sky1 BSP; `RELEASE-HISTORY.md`).
  Current **26.10 "Cygnus" Preview 5** (images 2026-12-12) = **7.3.8-sky1-ncz** (Server) +
  **7.4.0-rc6-sky1-ncz** (Desktop), both on every image; arm64 image sha256
  `b8fdff572a32428c7f5855269d3c7527695ee625b24ac2ff8f3a8eebc47c6279`.
- The underlying *CIX SDK* kernel line this all descends from: `cixtech/cix_opensource__linux` branch
  **`cix_k6.6.89_2026q2`** @ `2ec99ef` (6.6.89-based; the same commit issue #2 quotes for cix.config).
  Branch map (API, 2026-12-19): `cix_k6.6.89_2025q4` `3f32714`, `cix_k6.6.89_2026q2` `2ec99ef`,
  `cix_k6.6.89_2026q3` `9c2c8c5` = `cix_p1_k6.6_master` (default branch), + xenomai3/4 variants.

### 3.2 How it boots on MS-R1
UEFI arm64, **ACPI, no DTB** (issue #1 on the same repo: "boot via rEFInd/systemd-boot, no DTB"). The
installer is a d-i-style online installer: raw GPT `.img` on USB → picks Desktop/Server → **downloads
3.4–3.7 GB over wired Ethernet during install** → writes ESP + root (btrfs default, ext4 option) +
`NCZRESCUE` rescue partition; rEFInd on the ESP. SSH (port 22) and a telnet diagnostic shell are enabled
by default per its hardware-support notes; rescue system has auto-networking + remote diagnostics.

### 3.3 Driver completeness for our stack
- **MS-R1 tested matrix (README):** "Installed, desktop, video (VPU hardware decode) and audio playback"
  — MS-R1 is a first-class target alongside Orion O6N. The r195-era note lists NVMe/PCIe, USB,
  Ethernet/Wi-Fi, Audio, NPU (Zhouyi V3 `/dev/aipu`), GPU (Mali-G720 panthor), VPU all working.
- **RTL8127 explicitly handled:** the 7.2-port "corrects the **RTL8127** PCIe ASPM/ClockPM quirk (the
  ACPI hardware-revision match was wrong…)" (`RELEASE-HISTORY.md`) → NIC driver present and quirk-fixed.
- cpufreq/SCMI/thermal: carried by the same meta-cix patch layer (the 26Q2 SDK lineage).
- Accelerators via DKMS (`cix-npu-driver-dkms`, `cix-vpu-driver`, `cix-gpu-kmd`) — irrelevant to our
  CPU-only mission but available; UMD/KMD versions must be matched (issue #3 Finding 1).

### 3.4 Install without reflashing / rollback
USB install = full OS replacement (no in-place upgrade from earlier previews; "install Preview 5 fresh").
No BIOS reflash. Rollback: rescue partition + re-image; keep vendor image + SPI dump as ever. Kernel
updates via their APT registry (`packages.buildkite.com/ncz-os/ncz`; R2 backup) — `apt upgrade` moves
kernels cleanly per their history.

### 3.5 Risk — MEDIUM
Strongest *distro-level* MS-R1 evidence of the four options (tested matrix + RTL8127 quirk + rescue
partition), but: preview-stage releases ("expect to reinstall between previews", README), single
maintainer (perlowja), online installer depends on wired Ethernet working early (RTL8127 — circular
risk if the NIC driver misbehaves; mitigated by the quirk fix + rescue partition), and the 7.3/7.4
kernel line is younger than Armbian's 6.18 LTS channel.

---

## 4. OPTION 3 — build `cix_p1_k6.6_master` (6.6.89) ourselves against Debian 12

### 4.1 Source / version
- Repo: `github.com/cixtech/cix_opensource__linux`, **default branch `cix_p1_k6.6_master`** = commit
  `9c2c8c5` = identical to branch `cix_k6.6.89_2026q3` (API branches list, 2026-12-19). So this *is*
  the **2026Q3-generation BSP** — the generation that matches the firmware we flashed. Repo: pushed
  2026-10-09, language C, ~2 GB, 4 stars, license NOASSERTION.
- Defconfig: `arch/arm64/configs/cix.config` — we already hold a copy at
  `reference/q3-research\cix.config` (599 lines); its AMDGPU block matches the line numbers issue #2
  quotes from the `2026q2` branch (`cix_opensource__linux/issues/2`). `LOCALVERSION="-cix-build"`
  (line 41) → built kernel reports **`6.6.89-cix-build`**.

### 4.2 How it boots on MS-R1
ACPI mode, same as today: `CONFIG_CIX_SOC_ACPI=y`, `CIX_ACPI_CLK/POWER_DOMAIN=y`, SCMI DT+ACPI
(`cix.config:511` — ARM_SCMI_SUPPORT_DT_ACPI). **No DTB needed** (the ESP `sky1-evb.dtb` path is the DT experiment only).
GRUB delta = one new `menuentry` + new `Image`/initrd staged on the ESP (mind the `msr1-esp-stage`
stock-payload constraint, §1) with the vendor cmdline verbatim (`acpi=force …`). Boot policy unchanged:
additive entry, `set default=1` stays on 6.6.10, `grub-reboot` for the one-shot test.

### 4.3 Driver completeness for our stack (vs vendor 6.6.10 image)
| Component | In public 6.6.89 tree? | Note |
|---|---|---|
| NVMe | **Yes, built-in** (`NVME_CORE=y`, `BLK_DEV_NVME=y`, `cix.config:355-356`) | root-on-NVMe safe |
| RTL8127 NIC | **Yes** — `CONFIG_R8125=m`, `R8126=m`, **`R8127=m`**, `R8169=m`, `REALTEK_PHY=y` (`cix.config:71-79`) | the one option where the NIC driver is *in the tree by config* |
| cpufreq | Yes — `ARM_SCMI_CPUFREQ=y`, `ACPI_CPPC_CPUFREQ=y` (`cix.config:282,288`); `ARM_CIX_CPUFREQ` off | same cppc model as today |
| linlon_dp | **Yes** — `DRM_LINLONDP=m`, `DRM_TRILIN_DPSUB=m`, `DRM_CIX=y` (`cix.config:189,333,194` — DRM_LINLONDP/DRM_TRILIN_DPSUB/DRM_CIX) | corrects the task brief's worry: vendor display driver is *not* lost; and we don't need it headless anyway |
| Watchdog / RTC / thermal | Yes — `SKY1_WATCHDOG=y`, `RTC_DRV_RX8900=y`, `CIX_THERMAL=y` | |
| Fan sysfs | Yes — `CIX_SYSCTL`/`CIX_SYSCTL_DRIVER=y` (`cix.config:597-599`) | `/sys/cix_fan/mode` survives |
| **Lost vs vendor image** | `aipu` NPU (no AIPU symbol anywhere in cix.config; upstreaming stalled — `README.md:7`, cix-linux issue #24), `mali_kbase` blob (replaced by open `DRM_PANTHOR=m`), `amvx` VPU, TEE helpers (`memory_group_manager`, `protected_memory_allocator`), `rtl_wlan` | **All irrelevant to a headless CPU-inference box**; NPU was already "CPU-only mission stands" |

### 4.4 Install path WITHOUT reflashing (on-board build, gcc-12)
Debian 12's default toolchain is gcc-12 — fine for 6.6 (min GCC 5.1). Recipe `[INFERRED — standard
kernel build, untested on this board]`:
```
apt install build-essential bc bison flex libssl-dev libelf-dev cpio kmod rsync
git clone --branch cix_p1_k6.6_master --depth 1 https://github.com/cixtech/cix_opensource__linux.git linux-cix
cd linux-cix
cp arch/arm64/configs/cix.config .config && make ARCH=arm64 olddefconfig
make ARCH=arm64 -j$(nproc) Image modules dtbs
make ARCH=arm64 modules_install INSTALL_MOD_PATH=/
# kernel release will be 6.6.89-cix-build (LOCALVERSION) — stage Image+initrd to ESP, add GRUB entry
update-initramfs -c -k 6.6.89-cix        # after /lib/modules/6.6.89-cix exists
```
**Compile time on our cores:** 12 threads on 8×A720 (2.2–2.6 GHz) + 4×A520 (1.8 GHz) → roughly
**45–90 min** for Image+modules+install end-to-end on-board `[INFERRED]`; cross-building on X1
(aarch64 gcc) would be ~20–40 min `[INFERRED]`. Disk: ~15–20 GB build tree. No deb packaging involved —
manual Image/modules/initrd + GRUB entry (the 7.3.9 incident's lesson: **verify the initrd is non-zero
bytes before rebooting**, `docs/platform/known-issues.md:18`).

### 4.5 Rollback
**Best of all options:** fully additive. Vendor 6.6.10 entry untouched and stays default; new kernel is
a non-default entry; one power-cycle returns to known-good (Rung 1, `docs/platform/recovery-runbook.md:11-14`).
Nothing on the ESP is replaced, only added (`/etc/msr1/boot-policy.md` discipline).

### 4.6 Risk — MEDIUM-HIGH on boot probability, LOW on operational risk
Pro: firmware-generation match (branch *is* 2026Q3), NIC-in-tree, keeps Debian 12 + all vendor userspace,
trivially reversible. Con: **zero community validation of the public tree on MS-R1 under Q3 firmware** —
we would be the only testers; the SMMU/IORT interaction that broke 6.6.10 is unproven here too (the
2026q3 branch presumably fixes it, but nothing we found says so explicitly); no AER-storm fix in 6.6.89
(that lives in the 7.x patch line, PR #103); you own every wart. Use as **fallback** if Options 1–2 fail,
or when keeping the vendor userspace is non-negotiable.

---

## 5. OPTION 4 — mainline ≥6.13 arm64 + Sky1 patch sets (what "mainline" actually means here)

### 5.1 How broken is Sky1 on bare mainline? (the tree's own docs)
- Upstream mainline got **only the PCIe RC driver** for Sky1: patch `00305-PCI-sky1-Add-PCIe-host-support-
  for-CIX-Sky1` (Hans Zhang, Nov 2025) landed for **6.18**, signed off by Sadhasivam/Helgaas — and it
  "contains no PHY/strap/lane logic at all (that stays vendor-side), and nothing bifurcation-related"
  (`pcie-bifurcation.md:81-86`). The vendor PCIe driver remains out-of-tree (Armbian `linux-cix`,
  `CONFIG_PCI_SKY1`/`CONFIG_PCI_SKY1_HOST`, same file).
- Everything else the board needs to *boot usefully* is still patch-set material: the Sky1-Linux repo's
  own category list (`github.com/Sky1-Linux/linux-sky1` README) = ① DTS ② pci-cadence ③ SCMI/mailbox/
  pinctrl/clock/reset/hwspinlock/eFuse ④ USB-PD PHYs ⑤ linlon-dp/trilin display ⑥ panthor GPU ⑦ audio
  ⑧ **net: Realtek RTL8126/RTL8125** ⑨ Zhouyi NPU ⑩ amvx VPU ⑪ irqchip/iommu/perf ⑫ thermal/PWM/
  watchdog/DDR-LP/bus-DVFS/cpufreq. NCZ-OS describes its own tree as a "~130-patch forward port of the
  CIX Sky1 BSP" (`RELEASE-HISTORY.md`).
- Verdict: **bare mainline ≥6.13 does not boot this board into anything useful.** Every viable "newer
  kernel" path is mainline **plus** a CIX patch set. The three carriers: Armbian `cix-*` (§2), NCZ
  `meta-cix` (§3), Sky1-Linux (§5.2).

### 5.2 The Sky1-Linux / RandomLemon .deb path (kernel-swap on existing Debian)
- `github.com/Sky1-Linux/linux-sky1` — patches + configs for 4 tracks: **LTS 6.18.x** (`patches/`,
  `config.sky1`, APT component `main`), Latest 6.19.x, RC, Next. APT repo:
  `deb … https://sky1-linux.github.io/apt sid main` → `apt install linux-image-sky1 sky1-firmware`.
  34 stars, 42 open issues, last push 2026-02-28.
- `github.com/RandomLemon/linux-sky1` (the repo the intel digest calls *EntropyGenerator/linux-sky1*;
  API redirect confirms) — **MS-R1-specific fork**: "Linux kernel patches and configuration for CIX
  Sky1 SoC (Minisforum MS-R1)"; GitHub Actions builds `.deb`s; README: "verified on **Debian 13/14**",
  "**6.18 Kernel recommended**", install = `linux-image` + `linux-headers` debs + a custom GRUB
  `menuentry` (their example: `vmlinuz-7.0.1-sky1-msr1`, cmdline `… efi=noruntime acpi=force
  arm-smmu-v3.disable_bypass=0 … keep_bootcon panic=30 …`; note their `console=ttyAMA2` is copied from
  O6 docs — on MS-R1 keep `ttyAMA0` + `earlycon=pl011,0x040d0000`). 7 stars, last push 2026-05-06.
- **Fit for us:** this is the *minimal-change* path — keep Debian 12 rootfs, add the kernel beside
  6.6.10, GRUB entry additive, rollback trivial. Caveats: (a) fork verified on Debian 13/14, **ours is
  12** — kernel debs are usually distro-agnostic but unverified here `[INFERRED]`; (b) NIC category
  lists RTL8125/8126, **not 8127** — verify `lspci -k` post-install; (c) 7-month-stale fork, single
  author; (d) the AER-storm fix (PR #103/4016) is in the 7.3 line — on the 6.18 track check whether the
  cix-linux-main `patches-6.18` equivalent landed (jbuck tested "the guard and the latched-error clear
  alone, on 6.18.64", `pcie/aer-port/4016-6.6.10-attempt.patch:51-53`).

### 5.3 Version landscape note (for setting expectations)
Armbian releases: 26.02 (Mar) = 6.18 LTS, 26.05 (May) = 7.0, 26.08 (Aug) = 7.1, current 26.11.x =
edge 7.3.9 / current 6.18.68 (armbian.com, fetched 2026-12-19). Our Dec-17 "7.3.9 mainline attempt"
(`linux-image-7.3.9-cix-build-mainline73`, `linux-image-7.3.9-cix-r1`) died on a **0-byte initrd +
orphaned dpkg state** (`docs/platform/video-stack.md:14`; `docs/platform/known-issues.md:18`) — a
packaging failure. The 7.3.9 *line* is not discredited; it is now Armbian's edge.

### 5.4 Risk — MEDIUM
Least board-side change of all options, but thinnest MS-R1-specific evidence (fork author only), the
Debian-12 question, and the r8127 question all land on the next board visit as experiments.

---

## 6. Comparison matrix

| | 1 Armbian cix-acpi | 2 NCZ-OS 26.10 P5 | 3 self-build 6.6.89 | 4 Sky1-Linux 6.18 .deb |
|---|---|---|---|---|
| Kernel | 6.18.68 / 7.3.9 | 7.3.8 / 7.4.0-rc6 | 6.6.89-cix-build | 6.18.x (+6.19/7.x tracks) |
| MS-R1 evidence | EvilOlaf 7.3.4 on new UEFI; igorpecovnik's MS-R1; official board family | tested matrix: install+desktop+VPU+audio; RTL8127 quirk fixed | none (you are first) | fork author only |
| Boot mode | ACPI, no DTB | ACPI (rEFInd/systemd-boot), no DTB | ACPI, no DTB | ACPI, no DTB |
| NVMe | yes (+4022 handoff fix) | yes | yes, built-in | yes |
| RTL8127 | verify (vendor-derived family) | **yes, quirk-fixed** | **yes (R8127=m)** | verify (8125/8126 listed) |
| cpufreq/DVFS | yes | yes | yes | yes |
| Install | USB ISO → installer (fresh or side-by-side) | USB ISO → online installer (fresh) | on-board build + manual stage | apt .deb on existing Debian |
| BIOS reflash | no | no | no | no |
| Rollback | side-by-side keeps 6.6.10 entry; else re-image | rescue partition + re-image | **additive, default entry untouched** | **additive, default entry untouched** |
| Maintenance channel | Armbian APT | NCZ APT (Buildkite) | none (manual) | Sky1-Linux APT |
| Risk | LOW-MED | MED | MED-HIGH boot / LOW ops | MED |

---

## 7. RECOMMENDATION

**Primary: Option 1 — Armbian `cix-acpi` 26.11.9, `current` 6.18.68 minimal ISO
(`Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso`), installed fresh on the NVMe
(side-by-side if time allows), keeping the 2026Q3 firmware in place.**

Why this maximizes P(SSH-answerable board) with the fewest board-side experiments:
1. It is the only option with *official board-family support + a maintainer channel + direct, dated
   evidence of an MS-R1 booting behind HeyMeco UEFI* (EvilOlaf, issue #4, Nov 2026 — the same firmware
   generation as our 2026Q3 image).
2. It already carries every fix from our incident list: AER storm (4016), NVMe handoff (4022 ≟ edk2#18),
   SCMI timeout (0058), old/new firmware compat (2003-2005), UART-name stability (4026), SBSA watchdog
   (0055/4033), ipbloq DMA-pool corruption fix (4031), issue-#110 error-path batch (4046 et al.).
3. One USB session: boot ISO → install → SSH. No build, no packaging, no GRUB surgery beyond what the
   installer does. The 6.18 LTS line is the community-preferred one ("6.18 LTS preferred over 7.0").
4. Contingency inside the same option: if AER storms appear (they bit jbuck's OPi6 at boot — NVMe root
   port, which our board has too), switch to the **7.3.9 edge** image, which definitively carries 4016.
   The Dec-17 7.3.9 failure was packaging, not kernel.

**Secondary (if GPU/VPU/NPU userspace ever matters): Option 2 NCZ-OS 26.10 P5** — best distro-level
MS-R1 evidence, rescue partition, DKMS accelerators; but preview-stage, online installer, single
maintainer. **Minimal-change alternative: Option 4 Sky1-Linux/RandomLemon 6.18 .deb** on the existing
Debian 12 — verify Debian-12 compat + r8127 binding first. **Fallback / keep-vendor-userspace:
Option 3 self-built 6.6.89 (`cix_p1_k6.6_master` = 2026Q3 branch)** — fully additive rollback, NIC in
tree, but we would be the only MS-R1 testers of that tree under Q3 firmware. **Do not** attempt bare
mainline without a CIX patch set (§5.1).

Cross-cutting: whichever kernel wins, the board visit still needs **serial attached from first power-on**
(`FLASH-EVENT:20`) — it is the only forensic channel for a pre-OS hang — and the V100 card stays OUT for
the kernel-validation session (V100-Q3-PLAYBOOK precondition). The 6400 MT/s memconfig lives in the SPI
CDCB and survives any OS install; only a *firmware* reflash wipes it (re-apply `mem6400.bin`, proven
2-boot procedure, `community-intel.md:25`).

---

## 8. Pre-flight checklist — 10 steps, all from X1, zero board time

1. **Download + verify the Armbian image.** `wget https://dl.armbian.com/cix-acpi/archive/Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso{,.sha,.asc}`
   (mirror fallback: `armbian.chi.auroradev.org/dl/cix-acpi/archive/`). Check sha256 against `.sha`,
   verify `.asc` against the Armbian signing key. Re-check dl.armbian.com on the day — 26.11.9 may be
   superseded. Also grab the `resolute` minimal and the `forky_edge_7.3.9` ISO as contingencies.
2. **Download + verify the NCZ-OS backup image.** `ncz-os-arm64-20261212-5c4b67605-converged.img.zst`
   from `github.com/ncz-os/cix-installer/releases`; expected sha256
   `b8fdff572a32428c7f5855269d3c7527695ee625b24ac2ff8f3a8eebc47c6279` (README table). `zstd -d` when
   needed. (~10 GB free on X1 for all three.)
3. **Stage the fallback artifacts on a second USB (FAT32/exFAT):** Sky1-Linux APT repo line
   (`deb … https://sky1-linux.github.io/apt sid main` + key from `sky1-linux.github.io/apt/key.gpg`),
   the RandomLemon release debs if downloadable, `q3-research/cix.config` + a build script for Option 3,
   and a copy of this file + `FLASH-EVENT` + `V100-Q3-PLAYBOOK` (readable offline on the bench).
4. **Verify the rollback kit on X1:** `r1-spi-backup.bin` (md5 `8f5ac387…`), ESP `backup.bin`
   (md5 anchor from `FLASH-EVENT:4`), `mem6400.bin`, vendor OS image
   (`ref/MS-R1-2025101202-0003301.7z`), `FLASH-SPEC.md` command reference. Confirm the 1.8 V programmer
   + SOIC-8 clip are physically present (3.3 V CH341A kills the part — `docs/platform/recovery-runbook.md:34-38`).
5. **Build the serial rig:** USB-TTL adapter on the UART1 pads (back side, beside the BIOS-flash header;
   115200 8N1 — `R1.md:45`), loopback-test on X1, and a capture script (putty logging or
   `picocom --capture`) writing timestamped logs. This is the only witness for a pre-OS hang.
6. **Draft the GRUB artifacts (text files on the USB):** (a) side-by-side entry template for the Armbian
   kernel if we keep our `GRUB.CFG`; (b) Option-4 entry template using the *board-proven* cmdline
   (`console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 arm-smmu-v3.disable_bypass=0 cma=640M
   acpi=force pcie_aspm=off root=PARTUUID=1733039a-9fa3-41c3-944d-85420869d4a8 rootwait rw`); (c) Option-3
   entry template for `6.6.89-cix-build`. All additive; `set default=1` (vendor 6.6.10) never moves
   (`docs/platform/recovery-runbook.md:7-8`).
7. **Decide the SMMU posture for the visit (H1 test design):** card-out first. Variant A = Q3 firmware
   defaults (SMMU in IORT enabled) + new kernel — directly tests the generation-mismatch hypothesis;
   Variant B = IOMMU/SMMU disabled in UEFI setup (V100-Q3-PLAYBOOK §3.4 posture); Variant C =
   `iommu.passthrough=1` cmdline (known black-screen risk is display-only, irrelevant headless —
   `FLASH-EVENT:13`). Write the decision tree into the runbook before travelling.
8. **Write the one-session runbook** with success criteria (SSH at 10.255.0.2:22 or a DHCP lease on the
   10.255.0.0/24 segment; `uname -a`; `lspci -k` shows the NIC driver bound; `dmesg` free of SMMU
   C_BAD_STREAMID / AER storms; 30-min idle + load soak) and abort criteria (hard reset before splash
   with serial captured → stop, capture, roll back to factory BIOS per `FLASH-EVENT:20-26`).
   Order of attempts in one session: Armbian 6.18.68 → (fail) Armbian 7.3.9 edge → (fail) NCZ P5 →
   (fail) Option-3 build → (fail) factory-BIOS rollback + serial forensics.
9. **Backup plan for board data (decide now, execute if the board is reachable beforehand):** list +
   hash `/root/b60`, copy `/etc` and the ESP contents off-board; if unreachable, accept reinstall
   (models are re-stageable, sha-verified per `README.md:11`).
10. **Pack + smoke-test:** USB stick with the Armbian ISO dd'd (hybrid — verify it boots in a BIOS/UEFI
    test slot or an aarch64 VM/QEMU smoke boot if available `[INFERRED optional]`), second stick with
    step-3 artifacts, UART cable, 1.8 V programmer + clip, spare M.2 NVMe for a side-by-side install if
    we choose that layout, keyboard+HDMI for the UEFI-setup moments (SMMU toggle, boot-order).

---

## 9. Source list (everything cited above)

Local: `firmware/FLASH-HISTORY.md` · `ENABLE-OPTIONS.md` · `boot-survival-kit.md` ·
`PCIe-TOPOLOGY.md` · `V100-Q3-PLAYBOOK.md` · `DRIVER-PLAN.md` · `MS-R1/docs/platform/recovery-runbook.md` ·
`MS-R1/docs/platform/known-issues.md` · `MS-R1/README.md` · `MS-R1/pcie-bifurcation.md` ·
`MS-R1/intel/2026-12-19-community-intel.md` · `MS-R1/docs/platform/video-stack.md` ·
`MS-R1/evidence/pstore/pstore-oops-dec18.txt` · `MS-R1/pcie/aer-port/4016-6.6.10-attempt.patch` ·
`docs/hardware/R1.md` · `q3-research/cix.config` · `q3-research/edk2-cix-sky1/` (HeyMeco clone:
`docs/validation.md`, `docs/architecture.md`, `docs/closed-firmware.md`).

Web (fetched 2026-12-19):
- `https://github.com/HeyMeco/edk2-cix-sky1/issues/4` (+comment) — EvilOlaf, Armbian cix-acpi 7.3.4 on ms-r1, new UEFI; linlondp errors self-closed.
- `https://github.com/HeyMeco/edk2-cix-sky1/issues/5` (+4 comments) — igorpecovnik MS-R1 brick; EvilOlaf main-branch build boots; HeyMeco "board confirmed working again … reflash of the latest bios … fixed it".
- `https://github.com/HeyMeco/edk2-cix-sky1/issues/7` — PXE/r8126 UEFI-driver gap; `issues/16` — OPi6Plus memory-corruption thread (forum topic 63410); PRs #2 (SMMU-in-IORT), #14 (PPTT A520 L2), #17 (GPU `_CCA=0`), #18 (NvmExpress shutdown at EBS), #19 (PS185 bridge).
- `https://github.com/cixtech/cix_opensource__linux/issues/3` — NCZ-OS 26.7 on MS-R1/O6N, 26Q2 SDK drivers, NPU UMD/KMD mismatch, VPU firmware staging; `issues/1` — PPTT cache-info gap, "mainline v7.2-rc5 + NCZ/cixtech 2026q2 driver patch set", rEFInd/systemd-boot no-DTB; `issues/2` — AMDGPU USERPTR + cix.config line refs; branches API (cix_p1_k6.6_master = cix_k6.6.89_2026q3 @ 9c2c8c5; cix_k6.6.89_2026q2 @ 2ec99ef).
- `https://gitlab.com/ncz-os/cix-installer` (+ `-/raw/main/README.md`, `-/raw/main/docs/RELEASE-HISTORY.md`) — 26.10 Cygnus P5 images/kernels/sha256, MS-R1 tested matrix, r195 driver list, RTL8127 quirk, meta-cix Yocto layer, Buildkite apt registry.
- `https://github.com/armbian/build` — `patch/kernel/archive/cix-6.18/`, `patch/kernel/archive/cix-7.3/` (full cix-7.3 listing incl. 4016/4022/4031/4046/2003-2005/0055/0058/4026/0037/0070/00100-00101/1001-1008).
- `https://armbian.chi.auroradev.org/dl/cix-acpi/archive/` (mirror of `dl.armbian.com/cix-acpi/`) — 26.11.9 image filenames/sizes/dates; `https://armbian.com/` homepage (release-to-kernel map, 26.11.3 current).
- `https://github.com/Sky1-Linux/linux-sky1` + `https://github.com/RandomLemon/linux-sky1` (READMEs; API metadata: fork of Sky1-Linux, "Minisforum MS-R1", pushed 2026-05-06; parent 34★/42 issues, pushed 2026-02-28) — tracks, APT repo, patch categories, MS-R1 .deb recipe.
- `https://github.com/cixtech/cix-linux-main` PR #103 / #106 / #112, issues #70/#81/#103/#110 — via `MS-R1/intel/2026-12-19-community-intel.md` (URL-backed digest) and `pcie/aer-port/4016-6.6.10-attempt.patch` header.
