# MS-R1 (CIX CP8180) on 2026Q3 firmware: Linux boot loop — hard SoC reset immediately after the Debian splash; vendor 6.6.10-cix kernel

> **Historical record — not a live draft.** This is the report as drafted while the board was in the boot loop and had no usable
> shell — kept for what it measured under those conditions. **Superseded for the asks by
> [`docs/platform/upstream-cix-mali.md`](../platform/upstream-cix-mali.md)**, which carries the now
> corrected mechanism (the `tzgt` zone *is* registered, as `thermal_zone4`/`acpitz`; only the *name*
> `kbase` looks up is unresolvable), the measured repro with the module recovered from the vendor
> package, and the shim built to close the naming gap (`bench/mali-tzgt-shim/`; its load test was not
> yet run when this note was written — see `docs/platform/mali-kbase.md` §8 for the measured state). Do not quote
> this file's "no thermal zone" framing. **Scope that superseding mechanism to an ACPI boot:** the
> `tzgt` story — zone registered as `acpitz`, name unresolvable — is what AML supplies, and this
> capture is one of the `acpi=force`/ACPI-enumerated boots. On the `acpi=off` DT boot this board
> normally runs, the GPU's thermal-zone name comes from the DTB (`gpu1-thermal`, in all 26 stock
> blobs) and that chain cannot start at all:
> [`docs/platform/mali-kbase.md`](../platform/mali-kbase.md) §2.1a. Nothing here has been re-read to
> separate ACPI-only observations from boot-mode-neutral ones, so treat the mode as unmarked
> wherever this file cites AML.

Filed per your `validation.md` → "Reporting results". One caveat up front: that section asks for
`dmesg | grep -iE 'acpi|error'` output, and we cannot provide it — the board never reaches a usable
OS shell in its current state. Everything below is either (a) measured on the board, (b) taken from
your repo at the 2026Q3 release, or (c) from our local inspection of the vendor kernel config;
inference is labelled as such.

## Environment

| Item | Value |
|---|---|
| Board | Minisforum MS-R1, CIX CP8180 ("Sky1"), UEFI arm64 / ACPI |
| OS | Vendor Debian 12 image (factory), kernel `6.6.10-cix-build-generic`, GRUB (EFI stub) |
| Firmware before | Factory `Beta2-W43M251025052445N` |
| Firmware after | `2026Q3-w20261116-…` (read in UEFI setup; the build date 20261116 matches commit `4b480f2` — "Merge PR #3", 2026-11-16 — which date-matches the 2026Q3-line image build; the repo's 2026Q3 tag itself points at `9b9b16d`) |
| Image flashed | `ms-r1_2026Q3.bin` (HeyMeco/edk2-cix-sky1 2026Q3); sha256 recorded as `C91950DC…1917E`, cross-checked against a second copy of the file before flashing |
| Flash method | UEFI shell on the board; in-firmware flash tool invoked as `FU.efi` |
| Storage / network | NVMe (ESP + ext4 root); 2× Realtek RTL8127; Wi-Fi MT7922 |

Flash commands, exactly as run from the UEFI shell (type 7 = the UEFI/bootloader3 entry only):

```text
FU.efi -dump preflash.bin
FU.efi -s ms-r1_2026Q3.bin 7
```

Context: an automated BootNext recovery script did not execute (the EDK2 shell rejected our
`if exist … ( … )` block — single-line commands only), so the flash was performed manually from
the keyboard. The `-dump` full-SPI backup was taken first and is kept.

## Symptom

After flashing, on every boot attempt:

1. UEFI POST and setup are normal and stable (F2/Del reaches setup; version string reads
   `2026Q3-w20261116-…`).
2. The GRUB menu renders; the default entry loads the kernel and initrd from the ESP.
3. The Debian splash appears.
4. Immediately afterwards: a hard SoC reset — no panic screen, no shutdown message, no chance to
   react. The board restarts into the same loop.
5. Network never initializes at any point (neither onboard NIC ever links or answers).

We did not test Windows on this board after the flash: Windows is not installed, and we make no
claim about it. Your `validation.md` records MS-R1 as booting Windows 11; we did not re-verify
that. What we observed is limited to the items above.

## Field-report items requested by your `validation.md`

| Requested item | Status on this board |
|---|---|
| NVMe | Boot media readable (GRUB + kernel load from the ESP on NVMe); root filesystem mount never reached |
| USB | Not observed / not tested |
| Network | Never initializes (both RTL8127 ports) |
| Display | No output on any connector. All 5 DP connectors `status=disconnected, enable=disabled` even after `echo detect`. GRUB/Debian splash visibility is EFI GOP only and does not survive into the kernel, which owns no framebuffer (`enable_fb=N`). |
| Audio | Not reached |
| Fan | Not observed |
| Reboot / power-off | The board resets on its own — this is the reported symptom |
| `dmesg …` output | Unavailable — no shell is reached |

## What we ruled out (negative results)

Kernel command-line tests, each applied at GRUB and rebooted; all produced no change — the same
reset at the same point:

| Test | Result |
|---|---|
| `iommu.passthrough=1` | no change |
| `iommu.passthrough=1` + arm-smmu `disable_bypass` variant | no change |
| `nomodeset` | no change |
| `panic=-1 nomodeset` | no change (no panic screen ever appears) |
| `systemd.unit=multi-user.target` (GRUB edit) | no effect before the reset |
| UEFI setup: "SMMU Enable" toggled both ways (System Manager → SoC Configuration), save, reboot | **no change** — identical reset in both states |

Caveat on the table: we have not independently photographed the GRUB menu to confirm which entry
booted, so the negative results assume the edits took effect.

Source-level exclusions (inspection of your repo, not testing):

- The global boot watchdog cannot explain a post-GRUB reset: patch 0004 raises its period from
  20 s to 90 s and disarms it at ReadyToBoot, i.e. before GRUB runs.
- We looked for a watchdog toggle in setup and found none. On MS-R1 the "Platform Configuration"
  menu that contains "SOC Watchdog Timer" is hidden (`suppressif TRUE` in
  `SetupManagerVfr.Vfr`), which matches "no watchdog item found by eye".

## UPDATE — root cause found in our journals (attach `CRASH-FORENSICS-2026-12-19.md`)
Every crash-era micro-boot (20+, each 2–4 s of journal lifetime) contains a kernel Oops: **NULL pointer dereference at 0x10 in the vendor power-model workqueue (`sky1_power_wq`)**, immediately preceded by `Error -19 getting thermal zone 'tzgt'` from Mali kbase (CIXH5000) and IPA power-model init failures. Factory-boot journals: zero occurrences. We read this as: the 2026Q3 ACPI tables on MS-R1 do not provide the thermal zone Mali kbase (vendor 6.6.10 build) expects; its init path proceeds after the -19 and later NULL-derefs, panicking ~2–4 s into userspace — exactly the "reset at Debian splash" symptom, and why neither nomodeset nor either SMMU state changed anything (Mali is a platform device; the SMMU table is orthogonal). Third-party Armbian boots are documented on HeyMeco UEFI (issue #4, cix-acpi 7.3.4); tolerance of the Q3 tables specifically is inferred from those reports, not measured here — confirm in the patched-kernel retest. **Question to maintainers: is a thermal-zone (tzgt) consumer mismatch in Mali kbase a known Q3-on-older-kernel breakage, and should the MS-R1 Q3 release document a kernel floor for Linux?** (We restored factory firmware meanwhile; happy to re-test Q3 with a patched kernel + serial console on request.) Addendum (2026-12-19 evening, full instruction-level decode in `docs/platform/forensics/oops-decode-dec20.md`): a second crash storm (2026-12-19 16:38-16:41 UTC = 2026-12-20 00:38-00:41 board-local CST, UTC+8) came from a Q3-generation **re-flash** (console banner: `BIOS 1.0 11/17/2026`), and its full pstore console shows the **same single fault class** as the afternoon loop — not a separate one: `-517` power-model recalc → `IPA init failed` → `Continuing without devfreq` → ~8 ms later `sky1_power_wq` runs `sky1_power_model_work_handler → kbase_get_real_power_locked+0xc8 [mali_kbase]`, faulting instruction `f9400ac2` = `LDR x2,[x22,#0x10]` with x22=0 (register dump) → VA 0x10 → Oops → panic → firmware blackbox reset (`reboot reason 0x61`); total ~4.5 s. The `console_flush_all/vt_ioctl` tail visible in journal tails is an NMI-backtrace bystander. Factory firmware (10/25/2025) shows no occurrence across 2026-12-18→19 (~2 h 20 m+ uptimes; hard-lockup detector -19, so any panic is instant-reset). Firmware matrix (all captures): factory `10/25/2025` = **no crash** (stable, 2 h 20 m+ uptime); intermediate `0429` (April 2026 build) = **flashed after this report was drafted: boots clean, Mali probe normal with no `-517`** (runtime stability under further validation; capture to follow); Q3-generation (`2026Q3` image, UEFI banner `11/17/2026`) = **crash loop**. Ask refined: (1) add the missing NULL guard in `kbase_get_real_power_locked` (the `-517` continue-path is dereferenced ~8 ms later); (2) explain what the newer BIOS builds change that makes the `-517` path reachable (see the firmware matrix above); (3) confirm whether `tzgt` is expected in MS-R1 tables at all — its consumer `CIXH5000_EN_G3` is declared in the 10/25/2025 DTS. Capture: `evidence/pstore/console-ramoops-dec20-microboot.txt`.

## Original hypothesis (retained for provenance — superseded by UPDATE above)

Primary hypothesis: the 2026Q3 image's IORT now places an SMMUv3 in front of PCIe, and our vendor
kernel does not match it. Supporting points, with their evidence grades:

- Measured (your repo): patch 0014 (`0014-Platform-CIX-Sky1-enable-PCIe-SMMU.patch`) flips
  `PCIE_SMMU_ENABLE` from 0 to 1; merged 2026-11-16 via PR #2.
- Our local inspection of the vendor kernel config: the CIX kernel-config overlay fragment we hold
  (`cix.config`, 599 lines) contains no `CONFIG_ARM_SMMU_V3` line at all — only
  `CONFIG_ARM_SMMU_PMU=y` (lines 429–430). Limits, stated plainly: this fragment is an overlay,
  not the built kernel's full config, and we could not read the running kernel's
  `/boot/config-6.6.10-cix-build-generic` because the board does not complete boot. So "the
  vendor kernel lacks arm-smmu-v3" is currently hypothesis-grade, not measurement-grade.
- Measured (our side): our kernel `6.6.10-cix` predates the 2026Q3 BSP by roughly a year (the
  public CIX tree is at 6.6.89).
- One observation that cuts the other way, flagged for honesty: the board's existing vendor
  cmdline already carries `arm-smmu-v3.disable_bypass=0`. Unknown boot parameters are ignored, so
  this is weak evidence either way; it is another reason we treat the missing-config claim as
  unconfirmed.

Timing note (inference, not measurement): the reset happens as the Debian splash appears — after
framebuffer/console handoff, before network comes up. That places the failure late in boot,
consistent with an IOMMU/DMA-path or graphics-handoff event, but we have no serial capture yet and
do not claim the exact instruction or subsystem.

Discriminating tests queued, in order:

1. Boot a Q3-matched kernel (e.g. the Armbian cix-acpi family) on the Q3 image — if it boots,
   kernel-generation mismatch is confirmed.
2. Vendor kernel with `SMMU Enable = Disabled` in setup — already run, no change (see negative
   results above); the IORT-SMMU path is not the trigger.
3. Serial/UART capture from power-on on the next attempt, to see the last words before reset.

## Artifacts available on request

- Full SPI dump taken immediately before the flash (`preflash.bin`, via the flash tool's `-dump`).
- The flashed image `ms-r1_2026Q3.bin` with its recorded sha256.
- An earlier SPI backup with recorded checksums.
- UEFI setup photos (we have requested them; they may exist).
- The two pstore console captures attached with this report (`console-ramoops-dec20-microboot.txt`, `pstore-oops-dec18.txt`). Still no serial capture and no `dmesg` — the crashing boot never reaches a shell; the pstore captures were copied from the board after the factory restore, when it does boot.

We hold a complete pre-flash backup and have already restored the factory firmware;
our plan is to retest Q3 with a matched kernel and a serial console attached.
Happy to provide any of the above — tell us what would help.

## Questions

1. **Kernel floor.** Your `validation.md` lists MS-R1 Linux as not-yet-tested. What kernel is
   expected to work with the 2026Q3 image on MS-R1 — is the vendor Debian 12 image's 6.6.10-cix
   supposed to boot at all, or is a Q3-matched kernel (public CIX 6.6.89, or the 6.18/7.3 cix-acpi
   family) required? We know from issue #4 that Armbian cix-acpi 7.3.4 has been run on this
   firmware line; has anyone booted Linux on MS-R1 with Q3 specifically, and with what?
2. **SMMU toggle.** Is setting Soc Configuration → "SMMU Enable" = Disabled the sanctioned
   workaround for kernels whose arm-smmu-v3 support does not match the Q3 IORT? (The menu help
   reads "When disabled, IORT without SMMU is exposed to OS.") We have already toggled it both ways — no change (see negative results above) — so we are asking
   whether it is nonetheless a supported setting.
3. **Watchdogs.** Does the "SOC Watchdog Timer" — or any firmware/PM watchdog — interact with
   early-OS resets? On MS-R1 we could not find any watchdog item in setup (the Platform
   Configuration menu containing it appears hidden). Is there a supported way to reach it, and can
   any WDT fire between ReadyToBoot and OS handoff?
4. **Known handoff resets.** Are there known reset-at-EBS / graphics-handoff issues with the
   vendor 6.6.10 kernel on this board? Our reset lands exactly where the splash appears. Do you
   want any of our artifacts (SPI dumps, the flashed image, photos, a serial capture)?

---

*Drafted 2026-12-19 from on-board observation and local source inspection (your repo at the 2026Q3
release, our board's config dumps). Inference is labelled as such above.*