# BIOS flash event log — 2026-12-19 (2026Q3 applied; boot-loop under diagnosis)

**Sequence (times ET):**
- 09:26 — flash kit staged & verified: `ms-r1_2026Q3.bin` sha256 `C91950DC…1917E` == community anchor (X1 + board copy); ESP backup.bin md5 anchor OK; deadman `startup.nsh` + `BootNext: 0002` armed.
- 09:2x — operator initiated a routine R1 reboot (mid needle-gate bench — fleet should have been quiescent; operator rule since recorded: no bench on R1 until V100 matter closed).
- Reboot consumed BootNext → UEFI Shell → **deadman script FAILED TO PARSE**: EDK2 shell rejects CMD-style `if exist … ( … ) else` blocks ("no matching endif"). Nothing executed except partial parse → board sat interactive at `FS0:\EFI\UPD>`. **TRAP (permanent): EDK2 Shell = single-line commands + `if exist <file> <cmd>` only; the proven kit scripts were all single-line for this reason.**
- 09:3x–09:5x — manual flash by operator from keyboard: `FU.efi -dump preflash.bin` → `FU.efi -s ms-r1_2026Q3.bin 7`.
- ~09:5x — **flash CONFIRMED APPLIED**: BIOS setup now reads **`2026Q3-w20261116-…`** (was factory `Beta2-W43M251025052445N`).

**Current failure state:** Linux boot-loops — GRUB (entry 2 = default, correct) loads, Debian splash appears, **immediate reset**; `systemd.unit=multi-user.target` GRUB-edit showed no effect before reset; network never answers. Loop is late-boot/OS-reach or firmware-reset class.

**Suspects (ranked):**
1. **Boot watchdog active in Q3 FW and unpets by our vendor 6.6.10 kernel path** (community boots = mostly newer Armbian stacks; we're first known vendor-kernel-on-Q3 combo). Fix = setup toggle (operator hunting) or kernel-side.
2. Q3 PM/VDD/PmConfigVar changes interacting with 6.6.10 driver.
3. Something in splash/KMS path specific to Q3 GOP.

**Recovery ladder:**
- Setup toggle watchdog off → boot → DONE.
- If no toggle: vendor-OS USB stick boot = discriminates firmware-vs-OS (community-proven to boot Q3).
- Worst case: SPI restore (`r1-spi-backup.bin` md5 `8f5ac387…` X1 + ESP `backup.bin` + fresh `preflash.bin` on ESP) via 1.8 V clip — full rollback path intact, nothing overwritten pre-flash.

**To record once resolved:** whether memconfig 6400 survived (setup memory readout / dmidecode post-boot), PCIe setup form contents (photos from operator), watchdog option existence/name — all feed ENABLE-OPTIONS + docs/06.
