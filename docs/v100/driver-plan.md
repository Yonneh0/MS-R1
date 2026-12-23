> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# DRIVER-PLAN — NVIDIA driver for TESLA V100 (GV100) on MS-R1 / CIX CP8180 (aarch64)

Status: RESEARCH COMPLETE 2026-12-19. Nothing installed, nothing downloaded to the board.
Board: Minisforum MS-R1, CIX CP8180 (Sky1), vendor kernel 6.6.10-cix-build-generic, Debian 12.
GPU: Tesla V100 (GV100, Volta, CC 7.0), PCIe 3.0, 16 or 32 GB HBM2, via OCuLink off the x8-electrical slot.

---

## 1. Branch truth (the crux)

- **R580 is the FINAL driver branch for Maxwell, Pascal, and Volta.** NVIDIA confirmed the end of
  support mid-2025. Tom's Hardware (Jeffrey Kampman, 2025-07-31):
  "Nvidia confirms end of Game Ready driver support for Maxwell and Pascal GPUs — affected products
  will get optimized drivers through October 2025"
  https://www.tomshardware.com/pc-components/gpus/nvidia-confirms-end-of-game-ready-driver-support-for-maxwell-and-pascal-gpus-affected-products-will-get-optimized-drivers-through-october-2025
- Wikipedia's Volta article records the support status as: **"Limited support until October 2025;
  security updates until October 2028"** (citing the Tom's Hardware piece above):
  https://en.wikipedia.org/wiki/Volta_(microarchitecture)
- Corroboration from live repo state (checked 2026-12-19): NVIDIA's current datacenter branches in
  the bookworm-sbsa apt repo are **590.x / 595.x / 610.x / 615.x / 620.x — no 580-series package at
  all**, and the open-gpu-kernel-modules README (main branch) references driver **620.85.02** as
  current. Everything after 580 is Turing+-only. **580.x is the ceiling for a V100. Period.**
- Practical reading for us: install the last 580.x build, expect no new features ever, security
  fixes nominally until Oct 2028 (verify NVIDIA's exact policy wording when convenient — the
  nvidia.com announcement pages are JS-gated and were not fetchable from this environment).

## 2. aarch64 (.run) availability — VERIFIED 2026-12-19 (HTTP HEAD probes)

Official datacenter .run family `NVIDIA-Linux-aarch64-<ver>.run` on NVIDIA's server (us.download):

| Version | URL | Status | Content-Length |
|---|---|---|---|
| **580.159.03 (PINNED)** | https://us.download.nvidia.com/tesla/580.159.03/NVIDIA-Linux-aarch64-580.159.03.run | 200 | 314,175,977 B |
| 580.126.09 | https://us.download.nvidia.com/tesla/580.126.09/NVIDIA-Linux-aarch64-580.126.09.run | 200 | 313,588,580 B |
| 580.105.08 | https://us.download.nvidia.com/tesla/580.105.08/NVIDIA-Linux-aarch64-580.105.08.run | 200 | 313,374,695 B |
| 580.95.05 | https://us.download.nvidia.com/tesla/580.95.05/NVIDIA-Linux-aarch64-580.95.05.run | 200 | 313,379,170 B |
| 580.82.07 | https://us.download.nvidia.com/tesla/580.82.07/NVIDIA-Linux-aarch64-580.82.07.run | 200 | 313,279,458 B |
| 580.65.06 | https://us.download.nvidia.com/tesla/580.65.06/NVIDIA-Linux-aarch64-580.65.06.run | 200 | 315,886,352 B |

404 (no aarch64 build): 580.76.05, 580.82.09, 580.119.02, 580.131.03, 580.134.04, 580.142.02,
580.153.02, 580.165.02. 580.159.03 is the newest aarch64 build verified to exist today; aarch64
builds are not published for every x86 release. Re-probe `us.download.nvidia.com/tesla/` at install
time in case a newer 580.x aarch64 build appeared.

**SHA256: not published by NVIDIA for these files and not downloadable here (300 MB, script-stage
only per mission). The download script computes and sidecar-pins it on first verified download;
record it in this file afterwards.** Size anchors above serve as interim integrity checks.

Historical precedent for ARM-server + V100 is real (server-ARM/V100 combos existed in HPC; NVIDIA
has shipped `NVIDIA-Linux-aarch64-*` datacenter drivers for SBSA servers for years) — the probe
table above is the direct proof the branch we need still has aarch64 binaries.

## 3. Debian repo situation — IMPORTANT FINDING

- `https://developer.download.nvidia.com/compute/cuda/repos/debian12/sbsa/` **exists** (valid apt
  repo: `Release` + `InRelease` present, index regenerated 2026-12-17; signing key 3bf863cc.pub).
  Repo line would be: `deb https://developer.download.nvidia.com/compute/cuda/repos/debian12/sbsa/ /`
- **But it carries ONLY branches 590.44.01 → 620.70.10 (arm64 .deb). No 580.x.** Those branches do
  not support Volta. So the apt route cannot deliver a working V100 driver on bookworm-sbsa.
- **=> The .run installer (section 2) is the only official path for this GPU on this board.**
- Ubuntu equivalents exist (`.../repos/ubuntu2204/sbsa/`, `.../ubuntu2404/sbsa/`) — same story:
  current branches only; do not chase them for Volta.

## 4. Open vs proprietary kernel modules — decision: PROPRIETARY (forced)

- open-gpu-kernel-modules README (fetched, kept at `_ref/open_gpu_README.md`): "The NVIDIA open
  kernel modules can be used on any **Turing or later** GPU" (line 183). GV100/Volta is pre-Turing
  and lacks GSP → **open modules cannot drive a V100**.
- The 580.x .run ships both module families; the installer selects proprietary for Volta. Verify in
  the install log that the proprietary `nvidia.ko` was built (not the `-open` variant).
- Kernel-version coverage (README lines 74-78): open and proprietary modules both support
  "Linux kernel **4.15 or newer**" → **6.6.10 is comfortably inside the window**; no 6.6-specific
  compat patch is expected for 580 (the branch was maintained against newer kernels; older LTS
  builds via the standard compat layer). DKMS headroom: any kernel ≥4.15 the vendor ships.

## 5. Install-vs-DKMS decision tree (vendor kernel 6.6.10-cix-build-generic)

1. **First controlled install (recommended): .run, plain (no DKMS).**
   - Needs: vendor kernel headers for `6.6.10-cix-build-generic` (vendor supplies them; note
     `ref/cix-genksyms.deb` — vendor kbuild helper — is already in the corpus), gcc/make matching
     the kernel's build toolchain, `bash`, standard build tools.
   - Why plain: one kernel, one shot, fully under our control; no DKMS state to corrupt the
     vendor kernel's module tree.
2. **Kernel-update resilience: .run with `--dkms`** only if/when we actually run multiple vendor
   kernels (e.g. Armbian 6.18/7.3 images per README row 11). Each new kernel needs matching
   headers + a DKMS rebuild.
3. **apt/distro driver: NOT viable** (section 3 — no 580 in any current NVIDIA repo for this
   platform; Debian bookworm's own nvidia packages are ≤535-era and wouldn't know GV100+arm64-sbsa
   quirks anyway).
4. Pre-checks before running the installer: `uname -r` matches installed headers; secure-boot state
   (section 6); no stale `nvidia*` packages/modules; free `/root/b60` space ~2 GB.

## 6. Secure Boot / module signing — TO-DO (state unknown)

- Check on board (later window): `mokutil --sb-state`, `bootctl status`/UEFI setup, and
  `dmesg | grep -iE 'lockdown|module verification|signature'`; also `/sys/kernel/security/lockdown`.
- If Secure Boot is ENABLED and vendor kernel enforces signatures: either (a) disable SB in UEFI,
  or (b) sign the built modules (DKMS/`--dkms` path eases this) and enroll the MOK.
- If the vendor kernel has module-signature enforcement or a symbol-whitelist mechanism (the
  presence of `cix-genksyms.deb` suggests CIX controls module symbol generation — verify what it
  whitelists), nvidia.ko/nvidia-uvm.ko may need allowlisting. The "FROSTBORN symbols" item from
  the mission was NOT found in any local doc — treat as vendor-internal jargon to confirm with
  CIX/vendor docs before the install window.

## 7. Vendor-kernel landmines checklist (nvidia.ko on 6.6.10-cix)

- CONFIG: `CONFIG_MODULES`, `CONFIG_PCI`, `CONFIG_PROC_FS`, `CONFIG_SYSFS`; `CONFIG_PCIEAER`
  optional (AER reporting; relevant to the hang forensics — see boot-survival-kit.md).
- Page size: NVIDIA SBSA drivers expect 4 KiB pages — confirm `CONFIG_ARM64_4K_PAGES=y` (not
  16K/64K) in the vendor kernel config.
- SMMU/IOMMU: `arm-smmu-v3` is active per-root on this platform; nvidia-uvm + SMMU stage-1 is the
  standard SBSA arrangement, but if UVM faults appear, fall back to `iommu.passthrough=1`.
- Symbol namespace: see section 6 (cix-genksyms).
- No DRM dependency for headless compute (nvidia-drm optional; skip modeset entirely).
- `nvidia-persistenced` recommended for headless (avoids re-init latency per client).

## 8. Rollback

- Installer rollback: `nvidia-uninstall` (or the .run's uninstall path); modules removed; kernel
  untouched.
- Keep the previous kernel as the GRUB fallback entry (already standard practice per boot-policy).
- Physical rollback: unplug the OCuLink card — board boots clean without it (proven baseline).
- Driver pin: once 580.159.03 sha256 is recorded in `downloads/`, treat it as immutable; do not
  silently move to another 580.x mid-investigation.

## 9. Sequencing note (important)

> **CORRECTION 2026-12-19 (authoritative override — PCIe-TOPOLOGY.md:81-82; ENABLE-OPTIONS.md:6-20):**
> the "SKU-gated OFF" premise below is RETRACTED. 0xFFFE000D is byte 0x0D of the RAM-side ARV/GPNV
> link-status table rebuilt every boot (0 = empty slot = normal), not a factory SKU byte; Port0 is
> enabled-by-default (`PcdPcieRootPort0Enable=TRUE`, x8) in both the retail and HeyMeco trees
> (MGP1WSB.dsc:371/381). The slot is enabled-by-default (link-status gated). ~~the real, sole blocker
> is the unexplained pre-OS hang with a card present~~ — **corrected 2026-12-20:** that "sole blocker"
> was fabricated provenance; the card-present boot failures were our own 2026-12-19 bifurcation /
> lane-training misconfiguration, and the card has since enumerated (`FACTS.md` §8). This document's
> sequencing is superseded regardless of the premise: the stock NVIDIA driver does not initialise on
> this host (it does not recognise the chipset); `nvdriver_rs` is the named, in-progress remedy
> (FACTS §Driver).

PRC0 (the x8 RC behind the OCuLink slot) is **enabled and the card enumerates** (`c1:00.0`,
`10de:1df0`); the earlier "SKU-gated OFF / GETV(0x0D)=0 / slot not exposed" reading was a misread of
the RP0 link-status byte (see the correction above and `FACTS.md` §2). Firmware exposure is therefore
not the gate — the remaining work is the driver: the stock NVIDIA driver does not initialise on this
host, and `nvdriver_rs` is the named, in-progress path (FACTS §Driver).

## Sources (fetched 2026-12-19)

- https://www.tomshardware.com/pc-components/gpus/nvidia-confirms-end-of-game-ready-driver-support-for-maxwell-and-pascal-gpus-affected-products-will-get-optimized-drivers-through-october-2025
- https://en.wikipedia.org/wiki/Volta_(microarchitecture) (infobox support status + citation)
- https://github.com/NVIDIA/open-gpu-kernel-modules (README, kept at _ref/open_gpu_README.md)
- https://developer.download.nvidia.com/compute/cuda/repos/debian12/sbsa/ (index + Release probe)
- https://us.download.nvidia.com/tesla/<ver>/NVIDIA-Linux-aarch64-<ver>.run (HEAD probes, table §2)
