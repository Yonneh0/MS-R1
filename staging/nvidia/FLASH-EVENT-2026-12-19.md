# BIOS flash event log — 2026-12-19 (2026Q3 applied; boot-loop under diagnosis)

**Sequence (times ET):**
- 09:26 — flash kit staged & verified: `ms-r1_2026Q3.bin` sha256 `C91950DC…1917E` == community anchor (X1 + board copy); ESP backup.bin md5 anchor OK; deadman `startup.nsh` + `BootNext: 0002` armed.
- 09:2x — operator initiated a routine R1 reboot (mid needle-gate bench — fleet should have been quiescent; operator rule since recorded: no bench on R1 until V100 matter closed).
- Reboot consumed BootNext → UEFI Shell → **deadman script FAILED TO PARSE**: EDK2 shell rejects CMD-style `if exist … ( … ) else` blocks ("no matching endif"). Nothing executed except partial parse → board sat interactive at `FS0:\EFI\UPD>`. **TRAP (permanent): EDK2 Shell = single-line commands + `if exist <file> <cmd>` only; the proven kit scripts were all single-line for this reason.**
- 09:3x–09:5x — manual flash by operator from keyboard: `FU.efi -dump preflash.bin` → `FU.efi -s ms-r1_2026Q3.bin 7`.
- ~09:5x — **flash CONFIRMED APPLIED**: BIOS setup now reads **`2026Q3-w20261116-…`** (was factory `Beta2-W43M251025052445N`).

**Current failure state:** Linux boot-loops — GRUB (entry 2 = default, correct) loads, Debian splash appears, **immediate reset**; `systemd.unit=multi-user.target` GRUB-edit showed no effect before reset; network never answers. Loop is late-boot/OS-reach or firmware-reset class.

**Suspects (post-research — q3-mine full sweep, sources in `C:\Projects\q3-research\`):**
1. **H1 HIGH — kernel-generation mismatch:** 2026Q3 (release = commit 4b480f2, Nov-16) is boot-validated on **Windows only for MS-R1** (repo docs/validation.md: "Linux not yet"). Q3 enables PCIe SMMU in IORT + new ASPM/boot-perf defaults + PciBusDxe root-bridge-skip fragility (patch 0009). Our 6.6.10-cix predates the 2026Q3 BSP by ~a year (public CIX tree = 6.6.89). SMMU event-storm on this SoC documented broken elsewhere (Neol00 issue #2: C_BAD_STREAMID flood; orangepi-6plus-cix-sky1-smmu-fix: `iommu.passthrough=1` → black screen — GPU also behind SMMU).
2. Kernel panic→auto-reboot class (would be caught by `panic=-1` — **operator tested: no change**) / PM-firmware 5 s WDT (semantics undocumented, factory had same) — weak.
3. Global boot WDT: **exonerated** (disarmed at ReadyToBoot = pre-GRUB; patch 0004 20→90 s is anti-false-reset).
**Operator tests already done (all no-change):** `iommu.passthrough=1` (×2 variants), `nomodeset`, `panic=-1 nomodeset`. Reset unaffected by any cmdline → either edits not reaching kernel (menu identity unconfirmed — asked for photo) or reset source below kernel reach.

**Setup notes:** setup reachable (F2/Del) = `2026Q3-w20261116`; no watchdog item found by eye — the real name from source = **"SOC Watchdog Timer"** (SetupManagerDxe, default ON, feeds PM config; also vendor "Force to recovery" string exists in MGP1WSB menu).

**Decision (recommended to operator):** roll back to factory via `FU.efi -f backup.bin` (documented restore path, FlashUpdate README:33 + tool's own error text; md5 anchors verified morning-of) → restore known-good serving board; **Q3 retry only with a firmware-matched kernel** (see Q3-KERNEL-PATHS.md by q3-kernel agent) **and serial console attached**; first card-in V100 test per V100-Q3-PLAYBOOK.md. Post-rollback: memconfig re-apply = `FU.efi -mem mem6400.bin` deadman flow (MEM-6400.md:46), ~90 s.


**Recovery ladder:**
- Setup toggle watchdog off → boot → DONE.
- If no toggle: vendor-OS USB stick boot = discriminates firmware-vs-OS (community-proven to boot Q3).
- Worst case: SPI restore (`r1-spi-backup.bin` md5 `8f5ac387…` X1 + ESP `backup.bin` + fresh `preflash.bin` on ESP) via 1.8 V clip — full rollback path intact, nothing overwritten pre-flash.

**To record once resolved:** whether memconfig 6400 survived (setup memory readout / dmidecode post-boot), PCIe setup form contents (photos from operator), watchdog option existence/name — all feed ENABLE-OPTIONS + docs/06.
