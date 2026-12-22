# MS-R1 — end states & repo ledger

Detail moved out of the root [`README.md`](../README.md) so the index stays short. **One place per
subject; a fact appears once, in the file that owns it.** Current live state is *not* here — read the
fleet card `C:\Projects\docs\hardware\R1.md` and [`FACTS.md`](../FACTS.md); this file is the record of
what each investigation concluded.

## The four questions, answered from artifacts

| Question | Answer | Evidence |
|---|---|---|
| **"The Mali fix — is there video yet?"** | **No — and it never was a video fix.** The `tzgt` shim closes one gap: the Q3 DSDT binds the GPU to thermal-zone name `tzgt`, Linux registers every AML zone as `acpitz`, so kbase's by-name lookup failed (−19 → −517 → IPA init fail → NULL-deref panic). With the shim, `mali_kbase` probes clean and `/dev/mali0` appears. Display is a **different stack** (`linlon_dp`) needing five further independent things: Type-C channel-equalization on cold attach, `enable_fb=1` (boot-time only — `rmmod linlon_dp` oopses), a compositor, the CIX EGL ICD registered, and a proven PRIME import into linlon. **No artifact in this repo shows a picture on any screen**; the one "framebuffer capture" cited, `evidence/pstore/fb0-shot.png`, is a corrupt 103-byte transfer that does decode nothing. **Root cause found 2026-12-21: HPD, upstream of all five items.** All five DPTX instances read `init hpd high is 0`; the one captured boot that brought DP-3 up reads `init hpd high is 1` on `CIXH502F:03` — and in that working capture the PD chip's `DP_CONNECTION` bit was **clear on both ports** (`05 71 00 01`), which **falsifies** the chain this repo asserted (HPD requires the PD chip's DP bit). No software lever is left: `linlon_dp`'s only parameter is `enable_fb`, `/sys/class/typec_mux/*-mux` has no writable mode, PD00 reads all-zero (empty socket), and the monitor's socket logs `Cannot enable. Maybe the USB cable is bad?` every ~4 s. Next step is a **physical change** (other USB-C socket or a known-good DP cable), then re-read `dmesg | grep 'init hpd high'`, then `grub-reboot 2` for fbcon. Never `rmmod linlon_dp` (pstore-proven oops) | `evidence/mali/task4-run-record-20261220.txt`, `docs/platform/mali-display-path.md` §5, `docs/platform/video-stack.md` §9 |
| **"20 hours on the V100 — what progress?"** | **The GV100 is owned and intended for use but currently disconnected** — re-attach is blocked on PCIe bifurcation on R1, which does not work yet (open workstream); `lspci` shows 8 devices, zero NVIDIA, `c1:00.0` empty; the installed firmware is Q3 (PMCF v3.1/3532, the BAR1-capable image — as it has been throughout), so the absent device is the disconnected card, not the firmware. When it was attached under Q3 it **enumerated and was characterised** (GV100 A1.0, `PMC_BOOT_0=0x140000a1`, BAR1 32 GiB firmware-assigned, Gen3×4); **16 explanations of the stage-8 failure are excluded by artifact**; the DMEM descriptor is excluded by word-for-word comparison against an in-repo vendor mmio-trace (healthy START→HALT 17.1 ms vs our ~4 s halt); the locus is the **BAR2 aperture data path** — writes echo through aperture reads and never land in VRAM/PRAMIN. What does **not** exist: a CUDA run, an NVML device, or one benchmark number from this card | `docs/v100/arm64-nvidia-bringup.md` §2–§4, `reports/` |
| **"Where are the Strata backports — patches? tests? benchmarks?"** | Patches: **9 files** in `patches/strata/series/0001–0009`, patch-id-identical to the `feat/strata-backport` series (tip `249fd1f82`, base `8c0c0a61a`) — they exist and are applied-clean on that base. Tested: builds clean on R1 **twice now** (2026-12-20 at `73af05c87`, 2026-12-21 at the tip with the documented b5 recipe), CPU pool policy behaves (8 workers on the 2.2–2.6 GHz band), correctness gate ran byte-identical though its transcript was never archived. Benchmarked: **yes, first A/B 2026-12-21 — and it is a null.** 3 paired arms pp512 base 171.38 vs fork 171.59 (+0.12 %), tg128 61.49 vs 61.44 (−0.09 %), both deltas **smaller than within-arm spread** (0.33 % / 0.18 %) → no measurable throughput effect for R1/R2/R5/R6/R7 on this workload; R2 was never exercised because it needs a calibrated spec-decode arm. Not `bq`-wrapped, so not citable as a bench row | `docs/llama-cpp/strata-portability.md` §5.4, `evidence/strata/strata-ab-20261221.tgz`, `bench/strata-ab.sh` |
| **"Is the Mali thermal monitor wired up?"** | **It was, and it is not now.** `bench/mali-thermal-gate.sh` was written and hardware-verified 2026-12-21 (stop path proven: `--warn 30 --stop 35 -- sleep 300` → *"STOP … SIGTERM"*, exit **124**; SIGKILL escalation after 5 s). It is **not deployed on the current image**: the DT boot has no `tzgt`/`acpitz` zone to guard (the GPU zone is `gpu0`), there is no `/sys/cix_fan` for a fan kick, and the dead `--fan` branch was removed from the script 2026-12-22 (it wrote to a node that cannot exist on a DT boot). The surviving thermal control is the firmware's own passive trip; if the Mali is used for sustained work, re-instantiate a gate against `gpu0` with **no** fan action | `bench/mali-thermal-gate.sh`, `docs/platform/cooling.md`, `FACTS.md` §6 |

## Explored — end states

| # | Rabbit hole | End state | Where |
|---|---|---|---|
| 1 | **Memory speed push** | **6400 MT/s is live — re-applied 2026-12-22 11:13 UTC (`FLASH-HISTORY.md` E18).** The **2026-12-22 whole-SPI recovery re-flash** (after the PMCF brick) had dropped the machine to the **stock 5500 profile** (DMI Speed/Configured `5500 MT/s` ×4, `ddrc*_dficlk` 687 / `ddrc*_aclk` 916 MHz); type 3 was re-applied the same day with byte-exact read-back (post-write `-r 3` sha256-identical to the blob; `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md`). History: the `-f` restore of 2026-12-19 wiped memconfig, and **four attempts on 2026-12-22 did nothing** because the repo's 896-byte blob is a **stale 14-block layout** while the live entry is **976 B / 16 blocks** — always `-r 3` the live image and patch that. Re-apply flow: `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md` (`FUQ.efi -mem mem6400b.bin`; the `0312` FlashUpdate build cannot read this flash and its `update success` text is meaningless). December's validation tiers (memtester 4G ×2, 12-min soak 0 errors, 49 °C peak, STREAM big8 44.22 from 42.68, aclk 1067) were measured on the earlier 6400 state and are **not yet re-run on this one**. Above 6400: forbidden — profiles end at 3200 MHz | `firmware/MEM-6400.md` |
| 2 | **ECC** | already OFF (IEcc/WrLEcc/RdLEcc=0 in the memconfig/EFCI settings); DMI type-16 is boilerplate and reports "Single-bit ECC" regardless, so it is not evidence either way (FACTS §4); enabling costs ~1/9 BW + 8 GiB → not a lever | FLASH-SPEC notes |
| 3 | **BIOS code update** | ✅ **DONE & REPEATEDLY PROVEN**: surgical `-s <pkg> 7` applies UEFI region only, keeps NVRAM — successful verified flash to 0429 (commit a94d18e), plus Q3 applies; the ONE working procedure + rules in `firmware/FLASH-HISTORY.md` ★. **Current install = Q3** (`dmidecode` 1.0 / 11-17-2026, **PMCF v3.1 / 3532**) — **the firmware generation has not changed at any point**; the 2026-12-22 whole-SPI recovery re-flash put that same Q3 image back after the PMCF brick (the old "PMCF v3.0 / factory-lineage install" text was read off stale PowerSAVE-era SPI backup artifacts, not off the board, and is retracted) — Q3 is the BAR1-capable image (FLASH-HISTORY §6); the GV100 is still disconnected pending PCIe bifurcation, so no NVIDIA device is on the bus. Mali now loads — the cmdline blacklist was removed 2026-12-22 after the factory reflash; `mali_kbase` binds on the DT-nicfix boot (`/dev/mali0`, `devfreq-15000000.gpu` cooling device present); see [mali-kbase.md](platform/mali-kbase.md) | `firmware/FLASH-HISTORY.md` |
| 4 | **BIOS setup knobs (no console)** | efivars: ZERO setup/MRC vars (config = raw SPI only); EFI-shell `startup.nsh` = proven headless control channel **if byte-exact + single-line dialect** (two corruption lessons logged); `dmpstore` can't write firmware globals | FLASH-HISTORY §2/§3 |
| 5 | **RAM corruption reports** | platform open issue (byte-18 slice); **this unit screened CLEAN**. First real upstream FIX: Armbian merged ipbloq RSVL-DMA patch; watch bios#5/#81 | `docs/platform/community-intel-2026-12-19.md` |
| 6 | **PCIe / V100** | **GV100 owned — currently disconnected**; re-attach is blocked on PCIe bifurcation on R1, which does not work yet (open workstream: `docs/pcie/bifurcation*.md`). It **enumerated under Q3** when seated (2026-12-19: `c1:00.0 GV100GL [Tesla PG500-216]`, PCIe V100S 32 GB in a Minisforum OCuLink dock, in predicted PRC0 range); `lspci` now shows zero NVIDIA — the installed firmware is Q3 (PMCF v3.1/3532, the BAR1-capable image — as it has been throughout), so the absent device is the disconnected card, not the firmware. PRC0 = link-status-gated (NOT SKU — retracted theory), Port0 default-enabled. **Window step DONE under Q3:** 64 G set, BAR1 measured 32 GiB @ `0x18_0000_0000`. **Re-attach path:** working bifurcation + Q3 firmware + 580.x driver. Measured link Gen3 **x4** (not the assumed x8). Pre-OS-hang era (Q3 playbook) documents the hunt | `docs/v100/` (q3-playbook ★, enable-options, pcie-topology) |
| 7 | **NPU** | `/dev/aipu` exists, upstreaming stalled → CPU+GPU mission stands | FACTS §1 |
| 8 | **KleidiAI on R1** | **CLOSED**: env flag is compile-time (±1 % no-op); SVE kernels gated 256-bit VL vs A720's 128-bit; IQ types uncovered. Build-fix patches still useful | `patches/platform/` + `docs/llama-cpp/gap-analysis.md` |
| 9 | **Qwen4/DFlash2 port** | sealed; final series on the fork (`patches/llama-fork/series/`); ⚠ R9's local shard-00001 stale HF rev — never LAN that file | `docs/llama-cpp/` + fork |
| 10 | **Small-core disable** | not needed: taskset big8 ≥ all12 everywhere (measured); setup visit = optional future core-clock work | FACTS §5 |
| 11 | **Generic/newer kernels** | 7.3.9 attempt once broke boot (0-byte initrd) → ESP tooling born; Armbian MS-R1 (6.18 `cix-acpi`) is the staged generation-matched OS path for Q3 | `docs/v100/q3-kernel-paths.md` |
| 12 | **Thermals/fans** | Fan is PM-firmware owned: **no `/sys/cix_fan` on this DT boot** and no fan-policy unit; 13 named zones (none `acpitz`); the GPU `devfreq` cooling device is absent on the current boot (mali cmdline-blacklisted). Sustained OC load 49 °C peak → cooling is not the constraint | `docs/platform/cooling.md` |
| 13 | **Firmware format RE** | solved end-to-end: 0x55AA55AA container @0x100000, typed entries, CDCB + `~sum` checksums, validated 15/15 vs live flash; open tool + rebuilt variants committed | `firmware/FLASH-SPEC.md` |
| 14 | **Qwen4-35B serving** | **Retired** — Qwen4/35B benchmarking is withdrawn (POST-REFLASH-LEDGER standing constraint); the go-forward record is MiniCPM5-1B only. The 35B numbers (base tg128 **11.31** / pp2048 **33.69**, bq-valid) and the spec-decode findings remain as historical, anchored fact | `docs/llama-cpp/bench-minicpm5-1b.md` + `gap-analysis.md` |
| 15 | **Bandwidth next lever: FABRIC clock** | ≈44 GB/s measured in one configuration (ci700 fabric @1.5 GHz was the limiter — **not** a universal ceiling; controller achievable bandwidth never measured); sibling data 1.7 GHz→48; ≥1.8 GHz watchdog resets under GPU load (CPU-only survived). PLAN: staged 1.6→1.7 GHz clk-debugfs steps, STREAM each step — staged, not blind | `docs/platform/community-intel-2026-12-19.md` |

## Bulk and cleanup record

"Temp file" means ours; a corpus we did not author is not temp no matter how big it is, and
deleting re-downloadable-at-4-GB costs bandwidth we are told to conserve.

| Path | Size | Disposition | Reason |
|---|---|---|---|
| `.git` | **436.5 MB** (887 loose objects, 1 pack 4.84 MiB) | **pruned 2026-12-21; re-measured 2026-12-22** | A 6.09 GB unreachable loose blob (a vendor image committed then removed) was pruned with reflog-expire + `gc --prune=now`; connectivity fsck clean, nothing reachable removed. Current store: 887 loose + 1 836 packed objects |
| `tools/__pycache__` | empty dir | **residue — gitignored** | Regenerable build residue; deleted 2026-12-21, recreated empty since. `__pycache__/` is in `.gitignore` |
| `ref/` | 57.0 GiB (80 files) | **kept in place** | The vendor/community corpus of record (BIOS zips, OS fs archives, live ACPI dumps, 27 CIX dtbs). Gitignored, sha anchors per directory. Re-obtaining it is a multi-GB download, so it is data, not litter — but it is *not* documentation, which is why it sits outside `docs/` |
| `reference/` | 561 MB | **kept** | Third-party clones (`q3-research` edk2 tree, `firmware-builds`, `cix-src`). Each keeps its own history; only `reference/README.md` is ours and committed |
| `nvdriver-msr1/` | 668 MB | **kept** | The closed-driver analysis clone, its own remote. Cited from `docs/v100/` — cites into it now name the tree explicitly |
| R1 `/root/msr1/log`, `/root/msr1/strata-ab` | ~1 MB | **kept on R1** | Working captures; the ones that back a claim were copied into `evidence/` so the claim resolves from this repo |

Not deleted, deliberately: any file under `evidence/` (even the **corrupt** 103-byte
`evidence/pstore/fb0-shot.png` — its corruption is the finding that disproved a "we captured a
framebuffer" claim), and the two dated audit files whose now-stale "does not exist" statements are
themselves the record of what the audits found.

## Kit inventory (never delete)

- **On R1** `/boot/efi/EFI/UPD/` (2026-12-22 post-reflash inventory): `FU.efi`, `FUQ.efi`, `mem6400b.bin`, `memcur.bin`. The older `backup.bin` / `memlive.bin` / `pmlive.bin` / `preflash.bin` / vendor `cix_flash_all2_…20260429.bin` are **no longer on the ESP** (`docs/POST-REFLASH-LEDGER.md`). The full-SPI rollback image stays off-repo here: `firmware/r1-spi-backup.bin` (8 MiB, md5 `8f5ac3871a99bf7a92f637f76f64d8e5`, gitignored)
- **Here** `firmware/`: our artifacts (memconfig pair + post-oc evidence + specs + open tool) + gitignored vendor binaries (anchors documented in `.gitignore`)
- **Flash kit** `bench/flash-kit/`: the ★ working re-arm flow (`rearm-flash.ps1` + `flash-uefi.nsh`), the preserved FAILED-parse edition (evidence), Armbian burn/provision scripts, genuine `shellaa64.efi`
- Board-side rollback = BootNext one-shot (`-mem`/`-s`); ultimate = SPI clip **1.8 V** (a 3.3 V CH341A kills the chip — never done, never needed)

## Community & vendor sources

`minisforum-docs/MS-R1-Docs` (playbooks; issues #11 flash howto, #14, #31 corruption) — **cloned locally
at `C:\Projects\MS-R1\minisforum-docs\MS-R1-Docs`** (Base Guide I/O tables, `Datasheet/` block diagram + 40-pin
GPIO pinout, NVIDIA-driver playbook); our distilled socket map is `docs/platform/connectors.md` ·
`cixtech/bios` (2026Q3 RC2.3; issues #1/#3/#5/#7/#81) · **`HeyMeco/edk2-cix-sky1`** (open Sky1 firmware:
FlashUpdate source/spec, MGP1WSB mem_config headers = *our format bible*, CI-built tool) · Armbian MS-R1 board page ·
`cixtech/tools__cix_binary` · community: R1.md lineage + forum harvests (URL-cited inside the digests).

## Detailed file tree (migrated 2026-12-20)

```
MS-R1/
├── README.md                      ← you are here (short index)
├── FACTS.md                       ★ consolidated factbook
├── LICENSE
├── docs/
│   ├── platform/                  recovery-runbook · known-issues · video-stack · **connectors** ·
│   │   └── forensics/             crash-2026-12-19 · oops-decode-dec20 · dec18-ramoops
│   ├── firmware/                  FLASH-HISTORY.md · firmware-menu-diff
│   ├── pcie/                      bifurcation.md · **bifurcation-impl.md (2nd-V100 plan)**
│   ├── v100/                      the GPU dossier shelf (BLOCKED pending PCIe bifurcation — see its README)
│   └── llama-cpp/                 **bench-minicpm5-1b (★ KNOWN-BAD BASELINE)** · gap-analysis · spec-decode-reference ·
│                                  upstream-delta-2026-12 · strata-portability
├── firmware/                      ★ FLASH-HISTORY.md · FLASH-SPEC · MEM-6400 · APPLY-ONE-SHOT-UEFI-SHELL.md
│   ├── post-oc/                   dated post-OC evidence
│   └── tools/                     memconfig-cdcb.ps1 · open-flashupdate/
├── bench/                         on-board harnesses: bq · postflash-check ·
│   ├── flash-kit/                 ★ working re-arm kit + FAILED-parse edition (evidence)
│   ├── oc/                        6400 OC + thermal harnesses · usbdp-switch/ · mali-tzgt-shim/
├── pcie/                          aer-port materials
├── patches/
│   ├── msr1/                      R1 patch series 0001–0007 (two bases — never apply serially)
│   ├── platform/                  KleidiAI build fix · SVE2 keep · runtime-switch · dflash typed-vocab
│   ├── llama-fork/series/         ★ canonical shipped 0001–0013 (+ TIP)
│   └── strata/series/             the 9 Strata-derived backports, tip 249fd1f82
├── evidence/                      raw captures kept as proof (pstore · bench · video-audit · usbdp · llama · mali · kernel · firmware)
├── ref/                           ⚠ 57.0 GiB (80 files) vendor/community corpus (gitignored)
└── reference/                     working reference trees (gitignored): q3-research/ · firmware-builds/
```
