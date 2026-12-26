# MS-R1 FLASH HISTORY & PROCEDURE — the corrected record

**Read this before touching firmware. It is the authoritative reconstruction of every
flash/reflash/brick on this board through 2026-12-19 evening EST (board-local Dec 20 CST).**

Written 2026-12-20 during repo consolidation. Two things drove it:

1. **Unverified agent-recorded claim (no primary record):** the board was bricked and manually
   recovered on the order of **~14 times** during the Dec-18/19 firmware campaign. This was
 framed as ground truth; the attribution audit (2026-12-20) found no primary record
 for it; the count is an agent-side tally, not an attested one. **The discipline it
   enforced is kept regardless** — flash caution is justified independently by the
   `[MEASURED]` events E6/E7 (NVRAM-wiping failures with artifacts) alone. Every agent-authored
   account of "routine", "failed harmlessly", or "intentional cycles" stays subordinate to caution.
2. A repo audit found **poisoned claims** about flashing scattered through the docs (several
   actively dangerous). They are registered and corrected below.

**Evidence classes used in every row:**
- `[MEASURED]` — verified by a command output, dmidecode string, pstore capture, or commit-anchored artifact.
- ~~`[OPERATOR-TRUTH]`~~ — **class retired 2026-12-20.** It had no verifiable definition, so it
  could not be falsified; every surviving use is suspect. Re-tag with `[MEASURED]`/`[SOURCE]`
 when an artifact exists, `[UNVERIFIED]` when it does not. Actor attributions ("at keyboard/console/bench") in the ledger below are agent-written
  prose — nobody attests them; the measured outcomes in those rows (BIOS banner strings,
  SPI dumps, commit anchors) stand on their own.
- `[AGENT-CLAIM]` — written by an agent mid-campaign; NOT independently verified; kept for provenance only.
- `[UNDOCUMENTED]` — happened; the exact steps were never recorded. Do not reconstruct them by guesswork.

---

## 0. One-paragraph truth

Over ~2026-12-18/19 the board went through: a **successful, verified memconfig (6400) flash**;
a **successful-but-poisoned Q3 UEFI flash** (applied fine, the *OS* crash-looped on a mali
kbase firmware-generation bug — repeatedly mistaken for flash failures); a **console-driven
factory restore** whose exact steps were never written down; a **failed 0429 update attempt
that wiped NVRAM boot variables** (a boot-brick requiring recovery); several
recovery probe/deadman cycles and micro-boot storms; one fully successful, fully documented
**surgical 0429 flash** (the exact working procedure — §2); a runtime death 36 min later;
and finally a **Q3 re-flash + `mali_kbase` blacklist that made the V100 enumerate and left the
board stable at last contact.** The successful procedure is §2; the failure taxonomy is §3;
the poisoned-claims register is §4.

---

## 1. Event ledger

Times below are local (America/New_York, EST). Board logs from that period were `Asia/Shanghai`
(UTC+8, i.e. +13 h) — the board was switched to **UTC on 2026-12-20**, so captures after that are UTC.
Convert, never restamp.
Every `[MEASURED]` claim cites a repo artifact or commit.

| # | When (EST) | Transition / action | Flash applied? | Board outcome | Evidence |
|---|---|---|---|---|---|
| E0 | Dec 18 | Baseline: **factory 1.0** `Beta2-W43M251025052445N` (10/25/2025), mem 5500 stock | — | healthy | `[MEASURED]` dmidecode throughout BENCH1 era |
| E1 | Dec 18 20:24 CST | `rmmod linlon_dp` (video) → guaranteed oops (`__clk_put` double-put) → `dst` force-reboot | no flash | forced reboot, NOT a flash event | `[MEASURED]` pstore: `evidence/pstore/` + docs/platform/forensics/dec18-ramoops.md |
| E2 | Dec 18/19 | **memconfig 6400 flash** via `FU.efi -mem r1-mem-6400.bin` (type-3 CDCB), ~90 s, 2 reboots | **YES — verified** | 6400 MT/s live (dmidecode), stable | `[MEASURED]` firmware/MEM-6400.md + `firmware/post-oc/` |
| E3 | Dec 19 ~06:0x | First deadman attempt with **CMD-dialect `startup.nsh`** (`if exist (…) else` block) → EDK2 Shell parse error → one-shot never ran; board sat at shell prompt until intervened | no | stall → manual boot | `[MEASURED]` commit 66f7119 (trap recorded); failed file preserved: `bench/flash-kit/startup-flash.FAILED-parse-error.nsh` |
| E4 | Dec 19 ~09:4x | **Q3 UEFI flash applied manually** (console session): `FU.efi -dump preflash.bin` then `FU.efi -s ms-r1_2026Q3.bin 7` | **YES — applied** | BIOS banner → `2026Q3-w20261116` (11/17/2026); then **100 % OS crash-loop** (mali kbase `tzgt`→−517→NULL-deref→panic→`dst` reboot; ~2–4 s micro-boot cycles). **This is a flash that SUCCEEDED and an OS that then failed — do not conflate** | `[MEASURED]` commit 66f7119; root cause + full decode: docs/platform/forensics/crash-2026-12-19.md, oops-decode-dec20.md |
| E5 | Dec 19 ~09:5x–10:2x | Crash-loop survival attempts from agent side: cmdline arms (`iommu=off` ×2, `nomodeset`, `panic=-1`) — all no-change; a BootNext-armed window overlapped a routine reboot (actor unrecorded — no primary record), making it an unsupervised flash (post-mortem mistake #2, flash-event doc) | no | still looping | `[MEASURED]` commit 21a4e59 |
| E6 | Dec 19 10:43 | **Factory restore `-f backup.bin` executed by console session** → BIOS back to factory `1.0`; memconfig side-erased → 5500 | **YES — applied** | healthy, verified over SSH; `preflash.bin` (Q3-state SPI dump) kept as second restore point | `[MEASURED]` commit 4a7f2ff + boardcheck output. **HOWEVER:** the exact console keystrokes/paths used were never recorded — `[UNDOCUMENTED]` — and the doc's spin "the vendor 'shell' apparently accepts arguments after all, contrary to our read" is an **agent guess, UNVERIFIED**. The open question "does bare `FU.efi` accept interactive args?" was never re-tested. Do not rely on it. |
| E7 | Dec 19 ~11:0x | **FAILED 0429 update attempt** (driven): `cix_flash_all2_MGP1WSB_20260429.bin` (6,288,062 B, md5 `717e935f433bc8633a6039a82401858f`) + FU.efi v2.00 (md5 `e8a53756d9e31046262272aea1268b51`) staged at `/boot/efi/EFI/UPD/`. Attempt failed and **wiped NVRAM boot variables** (BootOrder → `0000,0002,0001`, USB entry lost) — boot-brick class. SPI image survived on factory (flash did NOT land) | **NO** | boot vars destroyed → manual recovery | `[MEASURED]` `efibootmgr` capture of the reverted BootOrder; cause class = `-f`-style default rewrite (firmware/FLASH-SPEC.md:19). The narrative anchor "Second event" lived in the raw log, deleted 2026-12-21 (commit d1510e5) — see §7 for recovery path |
| E8 | Dec 19 ~11:38 | Micro-boot storm 16:38–16:41 UTC: vendor-kernel **console-deadlock** deaths (boot −1 ends `console_flush_all → vt_ioctl(in irq) → stopping CPUs`). Distinct bug class from E4; hard-lockup detector dead (−19) so `dst`, not watchdog | no flash | storm → survived | `[MEASURED]` `evidence/pstore/console-ramoops-dec20-microboot.txt` (568 lines); classification = lead/was done |
| E9 | Dec 19 11:4x | Boot-var forensics + recovery (bootfix probe battery, since removed); deadman V2 armed via the forensics2 script (since removed; correct single-line nsh + `BootNext=0002`) | no | re-bootable | `[MEASURED]` commits 6d22695/4a0cbf6 |
| E10 | Dec 19 ~12:0x | Boot repair via `efibootmgr` (BootOrder 0001-exclusive, shell OUT of boot order — the fix that makes BootNext one-shot safe) | no | bootable, NVMe-only order | `[MEASURED]` bench/boardcheck.sh + rearm kit (cd1d269) |
| E11 | Dec 19 12:04 | First surgical attempt **printf-corrupted the nsh** (`cd FI\UPD` — pwsh escaping ate the `c`) → never found FU, no flash, no park (rm-self prevented loop). Lesson: **scp byte-exact files, never printf** | **NO** (failed harmlessly) | harmless | `[MEASURED]` commit cd1d269 |
| E12 | Dec 19 12:44 (= Dec 20 01:44 CST) | **★ SUCCESSFUL SURGICAL FLASH — 0429.** Full documented procedure (§2 below): boot-var fixup → `scp` byte-exact `bench/flash-uefi.nsh` (md5 verified across 3 hops, `d0549ea1…`) → `BootNext=0002` one-shot → reboot → `FU.efi -s cix_flash_all2_MGP1WSB_20260429.bin 7` (type-7 UEFI region only) | **YES — applied AND verified healthy** | BIOS `W18M260429…` live; mali probe CLEAN (full OPP ladder, zero −517/NULL-deref); `postflash-check.sh` PASS after false-positive fix; `startup.nsh` self-deleted; BootNext absent | `[MEASURED]` commit **a94d18e** "FIRMWARE FIXED: 0429 flashed surgical (-s type-7) + verified healthy" + kit commit cd1d269 (the anchor "RESOLUTION 2026-12-20 01:44 CST" lived in the raw log, deleted 2026-12-21 — see §7) |
| E13 | Dec 19 ~13:20 | **Runtime death ~36 min after the successful flash** — both network faces 100 % loss mid-session. Boot-path evidence for 0429-clean stayed solid; the "incident closed" claim was withdrawn pending decode; lesson recorded: *clean-boot ≠ runtime-clean* — runtime soak is now a required verification tier | — | offline → recovered | `[MEASURED]` both faces at 100 % loss during the session; cause not fully resolved |
| E14 | Dec 19 ~13:4x–14:1x | **Q3 re-flash for the V100** (console session; 0429 was wrong-BIOS-for-purpose: its 16 GiB hard-wired window can't host the V100's 32 GiB BAR1). First Q3-present boots re-looped the kbase crash; `mali_kbase` neutralized (measured 2026-12-20: `/etc/modprobe.d` `blacklist` + `install … /bin/false`, `.ko` deleted from the tree, no `modules-load.d` entry, package now hold + `dpkg-divert`; **the claimed ESP `module_blacklist` cmdline layer was never applied** — `mali-recover.sh`'s sed was a no-op, fixed in the mali-recover script (since removed), see `docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md`) → **boot SURVIVED with card present** | **YES — applied** | **`c1:00.0 NVIDIA GV100GL [Tesla PG500-216]` enumerated** in predicted PRC0 range; BAR1 (32 GiB) unallocated **at that instant — window step SINCE APPLIED: measured 64 GiB window `0x18_0000_0000–0x27_FFFF_FFFF` + `Region 1 … [size=32G]` on 2026-12-20** (link measured Gen3 **x4**, not x8). | `[MEASURED]` commits **f2c403e** (V100 ALIVE, 14:12) + ce7d7df + **56a16f6** (mali-recover.sh rollback-proof hardening, 15:24) |
| E15 | Dec 19 late | **Last-contact state: Q3 + `mali_kbase` blacklist, V100 enumerated, mem 5500, board stable ≥ hours.** (Re-contacted 2026-12-20 over Wi-Fi `192.168.1.209`: board up and healthy, mali layers audited, window confirmed 64 G — see `docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md` and FACTS §1/§8.) | — | stable at last contact; audited clean 2026-12-20 | `[MEASURED]` f2c403e/56a16f6 |

**The "~14 bricks" count is an unverified agent attribution** and spans the crash-loop micro-reboots
(E4/E5), the deadman stall (E3), the boot-var wipe (E7), the storms (E8/E9), and the
E13–E14 Q3 re-loop cycles. Individual micro-boot cycles were not each journaled as a
distinct event; the honest count is "on the order of fourteen power/recovery interventions",
not fourteen distinct flash failures. **Of everything applied by `FU.efi`, none was a
corrupt-flash brick: the SPI image always survived** (a `dump` + `backup.bin` restore point
existed before each apply). The bricks were NVRAM/boot-variable and OS-level — recoverable
only by hands on the console.

**Corrections to agent prose from the per-boot diaries.** Those files (`evidence/diaries/`, 4 of them)
were deleted in `5a3ef3c`; they are not in the tree, and the corrections below are what survives. Read
any one of them back with `git show 5a3ef3c^:evidence/diaries/<name>`:
- impl10's "intentional BIOS cycles, NOT crashes" is **wrong as a characterization** — they were
  crash-loop/micro-boot events; some reboots during the campaign were intentional, they were not the majority.
- "failed harmlessly" (E7) was only harmless to the SPI image; it **boot-bricked NVRAM** and cost a
 manual recovery session.

---

## 2. ★ The verified SUCCESSFUL flash procedure (surgical type-7)

This is the flow that took 0429 from a boot-variable-wiped board to "flashed + verified
healthy" in one shot (E12). It worked **because** of the discipline below, not luck.
Artifacts: `bench/rearm-flash.ps1` (gated X1 driver), `bench/flash-uefi.nsh` (the
self-locating one-shot), the boardcheck script (since removed), `bench/postflash-check.sh` (read-only verify),
kit commit `cd1d269`.

**Preconditions (ALL mandatory — from the E3–E13 lessons):**
1. **One firmware event per session, physically present, serial console attached**
   (ttyAMA0 115200). No unattended flashes. Never arm a deadman while benches run.
2. **Restore points first:** `FU.efi -dump <date>.bin` of current SPI state lands on ESP/X1
   BEFORE any apply (`preflash.bin` precedent). Keep `r1-spi-backup.bin` (md5
   `8f5ac3871a99bf7a92f637f76f64d8e5`) off-board.
3. **OS path staged first:** the kernel/OS that matches the target firmware generation is
   booted-and-known, and a physical recovery stick is built, BEFORE the flash (standing rule
   from the E4 post-mortem — Q3 was flashed one kernel-generation ahead and that is what
   turned a clean apply into a brick-shaped experience).
4. **Back up boot variables:** `efibootmgr -v` output archived to X1.

**The procedure:**
1. **Fix NVRAM first.** BootOrder must be NVMe-only (`efibootmgr -o 0001`); shell entry 0002
   present but **out of** BootOrder — this is what makes `BootNext` a safe one-shot (E10).
2. **Push the one-shot script byte-exact.** `scp bench/flash-uefi.nsh` → `tr -d '\r'` → ESP.
   Verify **md5 identical across all three hops** (local, /tmp, ESP). The nsh is single-line
   EDK2 dialect only: `echo -off` / `if exist fs0:…` probe / `rm startup.nsh` (self-delete) /
   `cd EFI\UPD` / `FU.efi -s <image> 7` / `reset`. **NEVER `printf`-generate UEFI scripts from
   PowerShell** (E11: it ate a character and silently corrupted `cd`).
3. **Arm + reboot atomically:** `efibootmgr -b 0002 -a && efibootmgr -n 0002 && sync && reboot`.
4. **Let it run.** One boot, flash ~10–90 s per region, auto-reset, nsh self-deletes.
5. **Verify read-only before declaring anything:** `bench/postflash-check.sh` — BIOS string +
   release date, crash-signature grep of boot 0, boot vars (`startup.nsh` gone, BootNext
   absent), faces up, backup files intact. Then **runtime-soak ≥ the tier learned from E13**
   before any word "fixed" is used. (0429's first postflash verdict was a FALSE POSITIVE in
   both directions that day — trust the suite, not vibes.)
6. Identify firmware by the **full version string from the source of truth** (`Beta2-W18M260429…`
   vs factory `Beta2-W43M251025052445N` vs Q3 `2026Q3-w20261116`); "Beta2" alone identifies nothing (E7 lesson).

**The surgical `-s <pkg> 7` form applies the type-7 BL33/UEFI region ONLY** — NVRAM, memconfig,
BL1/BL2 untouched. That is what made E12 safe. The region table is `firmware/FLASH-SPEC.md`.

**Never do: bare `FU.efi -f <backup>`** — it rewrites **NVRAM defaults + memconfig** (wiped the
6400 profile; boot-bricked once). It is a last-resort factory nuke only, attended at the console
with eyes open, boot vars re-established afterward. **Never open the case for SPI-clip work**
without an explicit decision to do so: the flash chip is **1.8 V — a 3.3 V CH341A clip kills the
board.**

## 2b. The verified successful memconfig flow (`-mem`)

`FU.efi -mem r1-mem-6400.bin` — type-3 CDCB profile, ~90 s, 2 reboots, reproducible in ~10 min
(commit-cited in `firmware/MEM-6400.md`; verified live via dmidecode, `firmware/post-oc/`).
Rollback = `-mem r1-memlive.bin` (stock-trained capture committed in `firmware/`). The 6400
patch is the 12-byte CDCB edit documented there; the profile wall is 6400 — **7500/8533 do not
exist in the BCL tables and are forbidden attempts.** Current live config: **6400 MT/s** (6400 was
side-erased by the E6/E7 `-f` events; restored the same day by the same flow - see E18, with pre/post byte-exact read-backs).

---

## 3. What actually bricks this board (failure taxonomy)

1. **OS-generation mismatch after a real flash** (E4: Q3 + vendor 6.6.10 → kbase −517 →
   NULL-deref → panic → `dst` reboots at ~2–4 s cadence). Looks exactly like a bad flash; is
   not. Cure: blacklist `mali_kbase` (commits 56a16f6, f2c403e) or run the generation-matched kernel.
2. **NVRAM boot-variable destruction** via `-f`-class operations (E6 side-effect, E7 brick).
   Cure: fix BootOrder/BootNext discipline; archive `efibootmgr -v` pre-flash.
3. **Shell-dialect corruption** of deadman scripts (E3 CMD-blocks, E11 printf mangling) →
   board parks at shell or skips the one-shot. Cure: byte-exact scp + md5, single-line dialect.
4. **`rmmod linlon_dp`** — guaranteed kernel oops → force-reboot (E1). Never.
5. Console-deadlock micro-boot storms (E8) and unexplained runtime death (E13) — vendor-kernel
   classes, watchdog can't help (detector dead −19); pstore/ramoops is the only witness.
6. **Hardware-level brick paths known:** 3.3 V SPI clip on a 1.8 V chip; power loss mid-apply
   (avoid by the 2-reboot flows being short + console-watched). No POST codes/speaker on this
   board; EC won't auto-power after AC loss — after any AC event, someone presses the button.

## 4. Poisoned-claims register (agent-authored, corrected or flagged)

| Claim (where) | Status | Correction |
|---|---|---|
| "Re-flashing a bricked MS-R1 is routine, no hardware work on board" (older README framing) | **POISON** | Reflashing is *possible* with the §2 kit, but this board was bricks-and-manual-recovered ~14×; every flash is an attended console event. |
| "not bricked" / "intentional BIOS cycles, NOT crashes" (the deleted `evidence/diaries/impl10_state.md`, read it with `git show 5a3ef3c^:evidence/diaries/impl10_state.md`) | **POISON** | Mischaracterized crash-loops; see E4/E5. The diaries were deleted in `5a3ef3c`, so this table row and git history are the only provenance left. |
| 0429 event "failed harmlessly" (early prose) | **HALF-POISON** | Harmless to SPI; destroyed boot vars → needed recovery (E7). |
| "the vendor 'shell' apparently accepts arguments after all, contrary to our read" raw log §RESOLUTION, deleted 2026-12-21 (see §7) | **UNVERIFIED INFERENCE** | the factory image was restored in a console session; what was actually typed was never recorded. The console path remains `[UNDOCUMENTED]`. |
| boot-survival-kit §0 "PRC0 is SKU-gated OFF" paragraph | **RETRACTED** | `0xFFFE000D` is a link-STATUS table, not a SKU byte; Port0 is default-ENABLED. Authority: docs/v100/enable-options.md (source-verified correction, commit fa386e0). Banner added. |
| "FIRMWARE FIXED: 0429" scoped as the endpoint | **SCOPE-CORRECTED** | True for the flash itself and CPU work; **wrong BIOS for the V100** (16 GiB window). GPU-capable config = Q3 + blacklist (E14). |
| `GPU_BRINGUP_GUIDE.md` (upstream nvdriver repo; not vendored in this tree) "No permanent bricking risk" | **SCOPE NOTE** | That guarantee is for GPU-register bring-up scope only; board-level flashing follows the rules in this file. |
| Any "exact path … recorded next session" gap | **HONEST UNKNOWN** | Treat as undocumented until left unset (E6). |

## 5. Standing rules (condensed, permanent)

- One flash event per session, attended in person, with the serial console attached.
- Dump first (`-dump`), restore point off-board, recovery stick built, OS path staged.
- Surgical `-s <pkg> <type>` only; **`-f` is a last-resort factory nuke** (wipes NVRAM+memconfig).
- EDK2 Shell = single-line scripts only; scripts are scp'd byte-exact with md5 triple-check; never printf'd.
- BootOrder NVMe-only + shell-out-of-order before any BootNext arming; never arm while benches run.
- After flash: `postflash-check.sh` (read-only) + runtime soak before any "clean/fixed" claim.
- Firmware identity = full version string, cross-checked against the images on disk (`ref/firmware-builds/`, `firmware/ms-r1_2026Q3.bin`).
- 1.8 V SPI (no 3.3 V clips). No memory clocks above 6400 (tables end there). No `rmmod linlon_dp`.
- Memory OC state lives in `firmware/MEM-6400.md`; crash classes in `docs/platform/forensics/`. The
  contemporaneous raw event log (99 lines, 2026-12-19) was **deleted 2026-12-21 in commit d1510e5**
  and is NOT preserved in the tree — recover it with
  `git show d1510e5^:docs/firmware/flash-event-2026-12-19.md`. §7 records which of its facts were
  folded into this ledger and which citations therefore no longer resolve to a file. (The path is
  given only in git-object form on purpose: it names a blob, not a file in the tree, so the citation
  checker does not count it as a broken link.)

## 6. Firmware matrix (probe behaviour + PCIe window arithmetic)

| image | version string | `mali_kbase` probe | PCIe 64-bit window | serves |
|---|---|---|---|---|
| factory | `Beta2-W43M251025052445N` (10/25/2025) | clean: `Probed as mali0`, full OPP ladder, zero `-517`/IPA-fail/NULL-deref; the missing thermal zone degrades benignly (`default 55000`) | too small for 32 GiB BAR1 | CPU work; no V100 |
| 0429 | `Beta2-W18M260429130207N` (04/29/2026) | clean at probe level | 16 GiB hard-wired — **cannot host 32 GiB BAR1** | CPU work; wrong for GPU |
| 2026Q3 | `2026Q3-W20261116` | `-517` poison with the vendor kernel (DOA) **unless `mali_kbase` is blacklisted** | window arithmetic supports 32 GiB BAR1 | the only V100-capable image on this board |

- Every vendor build is branded `Beta2-<build>`; only the tail discriminates. The string is published
  by `FwVersionDxe` (setup/HII only) and never appears in the journal, so firmware identity must be
  read from the full string, not inferred from DMI or from the `Beta2` prefix.
- **PMCF version is a second identity discriminator, and it needs no boot.** The PM-config blob
  carries a version + length that separates the generations: both Q3-generation images
  (`ref/firmware-builds/fw-20260312.bin`, `fw-20260429.bin`) are **v3.1, length 3532**; the
  factory build `fw-20251115.bin` is **v3.0, length 3516**. So "which firmware is installed" is
  decidable from the PMCF marker alone: **v3.1 ⇒ Q3-generation, v3.0 ⇒ factory/PowerSAVE lineage.**
  The live flash is now **v3.1 / 3532 (Q3 lineage)** — the 2026-12-22 whole-SPI recovery re-flash
  (after the PMCF brick) installed the Q3 image, byte-reproducible from the board generator
  (`docs/platform/dvfs-pm-config.md` §4). Consistent with `dmidecode` reading BIOS `1.0` /
   release `11/17/2026`; §6's rule that only a Q3 image hosts the V100's 32 GiB BAR1 is now satisfied
   by the installed firmware, so the absent NVIDIA device on the bus is the disconnected card
   (PCIe bifurcation open), not the firmware. *(superseded 2026-12-25: the card has been docked and
   enumerated since 2026-12-22 — `FACTS.md` §8; the absent device was an RM-init failure, not a
   disconnected card.)*
- Images held locally: `firmware/r1-spi-backup.bin` (factory), `firmware/ms-r1_2026Q3.bin`,
  `ref/firmware-builds/{fw-20251115,fw-20260312,fw-20260429}.bin`.
- `FU.efi -s <image> 7` writes the type-7 UEFI region only; NVRAM, memconfig and BL are untouched. This
  is the verified surgical path. `FU.efi -f <image>` is a full restore and **rewrites NVRAM to
  defaults**: BootOrder reverts, the USB boot entry is lost, and memconfig reverts to 5500.
- After any `-f`: re-establish boot entries before trusting the board, then re-apply memconfig with
  `FU.efi -mem mem6400.bin` (~90 s).
- EDK2 Shell accepts single-line commands only. CMD-style `if exist … ( … ) else` blocks fail to parse
  ("no matching endif"), which is why every staged script is single-line.
- `mali_kbase` blacklisting is the deliberate crash kill-switch on Q3, not an accident: Q3 + blacklist
  is the GPU-capable configuration, and it is why Mali reads as "not loaded" there.
- In that configuration the accelerator is `c1:00.0` NVIDIA GV100GL [Tesla PG500-216] = PCIe Tesla
  V100S, 32 GB HBM2, device id `10de:1df0` — not an SXM2 module. BAR1 (32 GiB) requires a ≥64 G PCIe
  window; there is no ReBAR on GV100, so `Auto` cannot size it and the setup value must be set.
- **Interaction that governs any firmware decision:** restoring factory or staying on 0429 removes the
  32 GiB BAR1 window and therefore the V100 path; Q3 is the only image that hosts the card and it is
  also the only image carrying the `tzgt` name gap and the kbase `-517` behaviour. State which
  objective a firmware choice serves before making it.

## 7. Disposition of the deleted raw log (2026-12-21, commit d1510e5)

The raw flash-event log of 2026-12-19 (99 lines; blob
`d1510e5^:docs/firmware/flash-event-2026-12-19.md`) was a dated contemporaneous log: narrative,
mid-campaign inference and actor attribution mixed with measurements, and several of its claims had
already been shown wrong by the §4 register. It was deleted and its durable content folded into this
ledger.
It was the only primary record for a few details, so those are restated here as facts rather than
left pointing at a missing file:

- **2026 Q3 image hash anchor** (raw log 09:26 line): `ms-r1_2026Q3.bin` sha256 beginning `C91950DC`
  and ending `1917E` matched the community anchor, verified on X1 and on the board copy before the
  flash. Referenced by `docs/firmware/firmware-menu-diff.md` as the flash anchor.
- **UEFI Shell prompt observed:** the board sat interactive at `FS0:\EFI\UPD>` after the deadman
  script failed to parse (E3) — the fact that a UEFI Shell is reachable and was used, not an inference.
- **Setup reachable via F2/Del during POST on the Q3 image**, with the version line reading
  `2026Q3-w20261116` (E4 era). This is what makes the playbook's setup steps possible at all.
- **Suspect H1 (rated HIGH at the time): kernel-generation mismatch** — Q3 enables PCIe SMMU in IORT
  plus new ASPM/boot-perf defaults, while the installed 6.6.10-cix kernel predates the Q3 BSP by
  about a year. This section is where the disposed log's material landed; it was never confirmed as the cause of the Dec-19 boot loop.
- **Standing decision from that event:** roll back to factory, and retry Q3 only with a
  firmware-matched kernel and the serial console attached — §2 preconditions 1 and 3.
- **Memconfig casualty of `-f`:** the 6400 MT/s profile was erased by the restore, leaving 5500
  (E6/E7, `firmware/MEM-6400.md`).

Two consequences to keep honest:

1. Citations that pointed at line numbers inside that file (`:6`, `:10`, `:13`, `:18`, `:20`, `:28`)
   no longer resolve. They are being repointed to the sections above; a bare line-number cite to a
   deleted file is worse than no cite, because it looks verifiable and is not.
2. One such cite was already wrong before the deletion: `docs/v100/q3-playbook.md:311` describes the
   deleted file's line 28 as a "To record once resolved" list, but line 28 is the rollback decision
   paragraph. Treat that pointer as a pointer to this section, not to a list.

- **Boot-loop recovery ladder** (from the disposed log, `d1510e5^:docs/firmware/flash-event-2026-12-19.md:31-34`;
  the only surviving copy — `recovery-runbook.md` Rung 5 is a different, generic ladder):
   **Recovery ladder:**
   - Setup toggle watchdog off — boot — DONE.
   - If no toggle: vendor-OS USB stick boot = discriminates firmware-vs-OS (community-proven to boot Q3).
   - Worst case: SPI restore (`r1-spi-backup.bin` md5 `8f5ac387—¦` X1 + ESP `backup.bin` + fresh `preflash.bin` on ESP) via 1.8 V clip — full rollback path intact, nothing overwritten pre-flash.
   Step 3 is the 1.8 V clip path (§5, §3.6): a 3.3 V clip kills the part.
- **Setup watchdog item** (restated from the disposed log, `d1510e5^:…flash-event-2026-12-19.md:26`): real name `SOC Watchdog Timer` (SetupManagerDxe), default ON — not visible under a
  `watchdog` label, so Setup-diving for that word finds nothing.
- **Passthrough precedent** (restated from the disposed log, `d1510e5^:…flash-event-2026-12-19.md:21`, H1 suspects): an OrangePi6-class board with PCIe passthrough went to a black screen —
  corroboration for the H1 suspect above (SMMU/stream-ID).

---

## 8. Ledger addendum — 2026-12-22 (E16–E17): the stale-layout failure class

| # | When (EST) | Transition / action | Flash applied? | Board outcome | Evidence |
|---|---|---|---|---|---|
| E16 | Dec 22 ~20:5x–21:1x | **Four memconfig write attempts, all no-ops.** (a) `startup.nsh` using one-line `if exist … goto` → EDK2 parse error, script never ran, board parked at the shell prompt; (b) `FS0:`–`FS4:` volume probe → `fs1: is not a valid mapping` **aborts the script**; (c) kit-dir pattern with `FlashUpdate-0312.efi` → printed `status 1 raw entry type 9 update success`, while its own `-r 3`/`-dump` answered `read firmware header fail` / `status unsupported`; (d) same blob again with `reset -cold` → still 5500. | **NO effect** — writes were accepted and discarded | 5500 throughout, board unharmed | `[MEASURED]` `dmidecode` 4×5500 + `ddrc*_dficlk = 687000000` after each attempt; console text transcribed at the shell. Root cause in E17 |
| E17 | Dec 22 ~21:1x | **6400 restored — root cause: layout mismatch, not a corrupt blob.** The live type-3 entry is **976 B / 16 blocks** (`BlockCount 0x10 @header+0x0E`, `TotalSize 0x3B0`) after the E6 `-f` factory restore; every artifact and doc in the repo described the older **896 B / 14-block** image. Read the live entry with `FlashUpdate-Q3.efi -r 3` (`504b0082…`), patched 12 bytes (4× `MaxFreq` `0x0ABE`→`0x0C80` + 4 block `cks = ~sum`), verified 16/16, applied `FUQ.efi -mem mem6400b.bin` + `reset -cold` via a `BootNext=0003` one-shot | **YES — applied AND read-back verified** | `dmidecode` 4×`6400 MT/s`; `ddrc0..3_dficlk = 799999999`; post-write `-r 3` returned sha256 **identical** to the blob written | `[MEASURED]` `firmware/r1-memlive-2026-12-22.bin` `f7cc2d1a…`, `firmware/r1-mem-6400-2026-12-22.bin` `01b58add…`, `firmware/post-oc/mem-pre-2026-12-22.bin` + `mem-post-2026-12-22.bin`; procedure `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md` |

**Addendum — PM-config (PMCF) write, 2026-12-22 ~09:15 UTC.** A PMCF write landed via a UEFI Shell pass at 09:15:26 UTC. Intended blob `firmware/pmconfig/pmcf-dvfs-cpu1800-dsu1300.bin`, sha256 `747ae2b19e3e55200925d6ef531ff4a044523fdd39a217f060b0b075d53f7307`. ESP read-backs: `pmafter.bin` == the intended blob; `pmcur.bin` == `bd9c1fc8e81b1c98728d09a9937642a7683112b527fe6945eb69516728e8e84a`. Our live-PMCF extraction `live-pmcf-20261222.bin` == `ffe4d11f…`. **`pmcur.bin` (`bd9c1fc8…`) ≠ the live extraction (`ffe4d11f…`)** — why that sector differed from the SPI extraction is unexplained and under investigation; **no explanation is asserted here.**

**What E16 actually teaches (three separate traps, each independently sufficient to waste a cycle):**

1. **Tool build, not flags.** The `0312` build cannot read this board's flash at all yet reports
   `update success` on writes. Only `FlashUpdate-Q3.efi` performs reads. A tool's success line is
   never evidence; read the region back.
2. **Image size/layout is firmware-generation dependent.** A structurally valid, correctly
   checksummed blob of the wrong length is written, reported as success, and then ignored by the SE.
   Read `-r 3` first, patch *that* image.
3. **EDK2 shell scripting.** `if` needs `then`/`endif`; a nonexistent `FSx:` mapping *aborts* the
   script rather than skipping; `echo … > file` redirection is unreliable — let the tool write files
   and read them from the booted OS.

Two of the misdiagnoses above were made by *this* record's own tooling and are fixed: `tools/memconfig-cdcb.ps1`
read `BlockCount` from `0x28` (correct: `0x2E`) and computed block addresses as `table + Offset`
(correct: `0x20 + Offset`), so it validated one block and reported "9 bad" on untouched stock data;
its non-ASCII literals also broke parsing under Windows PowerShell 5.1.

**Not yet re-done for the E17 state:** memtester / sustained soak / thermal (December's validation
tiers). E17 is verified by rate + clocks + byte-exact read-back only. `[UNVERIFIED]` whether a warm
reset adopts a correct memconfig — the verified path used `reset -cold`.
**Post-op hygiene recorded:** `startup.nsh` deleted from the ESP, stale 896-byte `mem6400.bin` /
`memlive.bin` deleted from `EFI/UPD/`, `GRUB.CFG` back to `set default=0` with 2 entries, `BootNext`
absent.

---

## E18 - 2026-12-22 11:13 UTC - memconfig (type 3) restored to 6400 MT/s after the E16/E17 recovery

**Why:** the 2026-12-22 whole-SPI recovery (`-f ms-r1_2026Q3.bin`) that fixed the bad PMCF write also
reset the memory config to the stock profile - DMI `Speed: 5500 MT/s`, `ddrc*_dficlk` 687 MHz,
`ddrc*_aclk` 916 MHz. Restoring it was explicitly tasked.

**What was written:** `EFI/UPD/mem6400b.bin`, 976 B, sha256 `01b58add547837f7...de9a935a` - the
976-byte / 16-block CDCB image already proven on this unit (see MEM-6400.md FORMAT WARNING). Not the
stale 896-byte artifacts. Tool: `FUQ.efi` = FlashUpdate-Q3 build, sha256
`504b0082d7d7fe69...39cf0` (the only build that can read this board's flash header).

**Procedure:** the documented three-reboot one-shot (APPLY-ONE-SHOT-UEFI-SHELL.md) - normal boot ->
temporary `efi=runtime` GRUB entry -> `BootNext` -> UEFI Shell -> `startup.nsh`. The script ran
three tool commands in one pass so the write arrived bracketed by proof:

``
@echo off / FS0: / cd EFI\UPD
FUQ.efi -r 3 pre3.bin
FUQ.efi -mem mem6400b.bin
FUQ.efi -r 3 post3.bin
reset -cold
reset
``

**Evidence (all three required; tool success text was not used as evidence):**
`pre3.bin` sha256 `f7cc2d1a...fc7e7f` - identical to the staged 5500 rollback image, so the read
path is trustworthy and the pre-write state is captured byte-exactly. `post3.bin` sha256
`01b58add...de9a935a` - **byte-identical to the blob written**. Independently: `dmidecode -t 17` ->
4x `Speed: 6400 MT/s` + 4x `Configured Memory Speed: 6400 MT/s`; `clk_summary` -> `ddrc0..3_dficlk`
799999999 (x8 = 6400), `ddrc0_aclk` 1066666666. Idle thermals after boot 39-40 C on all 13 zones.

**Two lessons, both corrections to this file's own instructions:**
1. **NVRAM is not stable across a `-f` recovery flash.** This file's Phase-B note said BootOrder is
   `0000 0002 0003` with `Boot0003` the UEFI Shell. After the recovery flash the firmware
   regenerated its defaults; `efibootmgr` had to be installed first (`apt-get install -y efibootmgr`
   succeeds on this image - it was previously recorded as simply absent). Shell entry `Boot0003` does
   exist (`FvFile(7c04a583-9e3e-4f1c-ad65-e05268d0b4d1)`) **but with LOAD_OPTION_ACTIVE cleared**, i.e.
   disabled - a `BootNext` pointing at a disabled entry is ignored, which would have made the whole
   cycle silently boot Linux and write nothing. `efibootmgr -b 0003 -a` first.
2. **Verify the boot mode you are in before trusting any EFI-variable step.** With the normal entry
   (`efi=noruntime`) efivarfs mount fails with `Operation not supported` and efibootmgr says
   `EFI variables are not supported on this system` - not "no permissions", not "no entries".

**Post-op hygiene:** `startup.nsh` deleted from ESP (verified absent). `GRUB.CFG` restored **byte-exact**
from the pre-cycle backup - sha256 `ab8b09d93590493df383d18ef6798e101eadacf81789da07edfaee46edee2164`,
5 entries, `set default=2`, no grubenv. `BootNext` absent (self-consumed). Rollback image
`memcur.bin` kept beside the tool.

**Residue, recorded rather than hidden:** `Boot0003` was enabled for this cycle and could **not** be
disabled again afterwards, because the machine came back on the normal `efi=noruntime` entry. Effect:
a UEFI Shell now appears as an active firmware boot option - inert unless something selects it. Fix on
any future runtime boot: `efibootmgr -b 0003 -A`.

**Not yet re-done for the 6400 state:** memtester / sustained soak / thermal validation tiers (December's
validation was done before the recovery). E18 is verified by rate + clocks + byte-exact read-back only.
