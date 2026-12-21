# MS-R1 — Minisforum MS-R1 (CIX CP8180) knowledge base

Everything we know, own, and have proven about the MS-R1 ARM workstation: firmware images, decoded
formats, board dumps, kernel/llama patches, and the end state of every investigation. **Start here.**

| | |
|---|---|
| Board | Minisforum **MS-R1**, CIX **CP8180** (Sky1): 8×A720 (CPU 0,1,6-11 @2.6/2.5/2.3/2.2 GHz) + 4×A520 (2-5 @1.8), SVE2+SVEi8mm+SVEBF16+I8MM+BF16 on **all** cores, Mali CIXH5000, NPU (idle, driver broken upstream), 2×RTL8127 10GbE, OCuLink slot = PCIe PRC0 x8, ARM SystemReady UEFI+ACPI |
| State (board **up, SSH-reachable** — TCP/22 connects and dynamic ARP entries for both `10.255.0.2` and `192.168.1.209`, measured 2026-12-21 from this host `10.255.0.3`; last full capture 2026-12-20) | **Q3 BIOS `2026Q3-w20261116` + `mali_kbase` neutralized → V100 ENUMERATED at `c1:00.0`** (Tesla PG500-216 = PCIe Tesla V100S 32 GB, Minisforum OCuLink dock); setup "PCIe 64-bit Window" = 64 G applied, **BAR1 measured 32 GiB @ `0x18_0000_0000`** ([docs/v100/q3-playbook.md](docs/v100/q3-playbook.md) §2.4/§5). **Driver: stage-8 ACR still fails; locus narrowed to the BAR2 aperture data path** ([docs/audit/2026-12-20-load-path-audit.md](docs/audit/2026-12-20-load-path-audit.md), [docs/v100/arm64-nvidia-bringup.md](docs/v100/arm64-nvidia-bringup.md)) — **no CUDA run has ever happened on this card.** iGPU: `tzgt` shim load-tested **clean** with default parameters, power model on — that is a compute probe, **not video: there is still no picture** ([docs/platform/mali-kbase.md](docs/platform/mali-kbase.md) §8, [docs/platform/video-stack.md](docs/platform/video-stack.md)). Mali thermal enforcement now exists as `bench/mali-thermal-gate.sh` — **written, not yet run**. Mem **5500 stock** (the 6400 OC profile was side-erased by an `-f` event; re-applying is `FU.efi -mem mem6400.bin`, ~90 s, next time the board is up — [firmware/MEM-6400.md](firmware/MEM-6400.md)); kernel 6.6.10-cix-build-generic (Debian 12 vendor); 62 GiB RAM. Board TZ **UTC**, NTP-synced, but `timedatectl` reports **`RTC in local TZ: yes`** — the intended `set-local-rtc 0` is **not in effect**; harmless while TZ is UTC, an 8 h trap if `Asia/Shanghai` is restored. Older captures are +8 (the "CST" earlier docs used): convert, never restamp ([firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md)). SSH `root@10.255.0.2` (key `id_ai`), Wi-Fi `192.168.1.209` fallback; PRC0 enumerates only while the dock link trains |
| ★ Flash doctrine | **READ [firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md) before touching firmware.** Ledger of every flash event with evidence classes (this board has needed manual recovery more than once — the exact count has no artifact behind it, and reflashing is NOT routine), the ★ verified surgical procedure (`-s pkg 7` + re-arm kit + post-flash read-only suite), and the failure taxonomy. Raw event log: [docs/firmware/flash-event-2026-12-19.md](docs/firmware/flash-event-2026-12-19.md) |
| Factbook | **[FACTS.md](FACTS.md)** — every consolidated fact (platform, PCIe, firmware, 6400 OC, llama.cpp perf numbers, kbase crash class, video, V100, B60, known issues) in one organized file, evidence-classed |
| Distinction | **First documented stable 6400 MT/s on MS-R1 with stock cooling** (49 °C sustained peak). The one other stable-6400 report adds a heatsink; nothing above 6400 exists (training tables end at 3200 MHz). Our thermal/OC data IS the public dataset |
| Work root on board | `/root/b60/` (never the home root); models staged sha-verified |
| ESP policy | `/etc/msr1/boot-policy.md` on board — read before touching boot files; tools `msr1-esp-rw/-ro/-stage/-check`; ESP mounted RO by default |
| Related repos | llama.cpp fork with all engine patches: **https://github.com/Yonneh0/llamap.cpp** — branch heads + pre/post-sync tags verified live 2026-12-20 (`feat/b60-cap`, `feat/b60-eff`, `feat/b60-eff-t6a`, `feat/gguf-sampling-defaults`, `feat/review-hardening`, `feat/spec-suffix-graft`, `master`) |

## The four questions, answered from artifacts

| Question | Answer | Evidence |
|---|---|---|
| **"The Mali fix — is there video yet?"** | **No — and it never was a video fix.** The `tzgt` shim closes one gap: the Q3 DSDT binds the GPU to thermal-zone name `tzgt`, Linux registers every AML zone as `acpitz`, so kbase's by-name lookup failed (−19 → −517 → IPA init fail → NULL-deref panic). With the shim, `mali_kbase` probes clean and `/dev/mali0` appears. Display is a **different stack** (`linlon_dp`) needing five further independent things: Type-C channel-equalization on cold attach, `enable_fb=1` (boot-time only — `rmmod linlon_dp` oopses), a compositor, the CIX EGL ICD registered, and a proven PRIME import into linlon. **No artifact in this repo shows a picture on any screen**; the one "framebuffer capture" cited, `evidence/pstore/fb0-shot.png`, is a corrupt 103-byte transfer that does not decode | `evidence/mali/task4-run-record-20261220.txt`, `docs/platform/mali-display-path.md` §5, `docs/platform/video-stack.md` §9 |
| **"20 hours on the V100 — what progress?"** | The card **enumerates** and is **characterised** (GV100 A1.0, `PMC_BOOT_0=0x140000a1`, BAR1 32 GiB firmware-assigned, Gen3×4); **16 explanations of the stage-8 failure are excluded by artifact**; the DMEM descriptor is excluded by word-for-word comparison against an in-repo vendor mmio-trace (healthy START→HALT 17.1 ms vs our ~4 s halt); the locus is the **BAR2 aperture data path** — writes echo through aperture reads and never land in VRAM/PRAMIN. What does **not** exist: a CUDA run, an NVML device, or one benchmark number from this card | `docs/v100/arm64-nvidia-bringup.md` §2–§4, `docs/audit/2026-12-20-load-path-audit.md`, `reports/` |
| **"Where are the Strata backports — patches? tests? benchmarks?"** | Code: **8 commits** on `feat/strata-backport`, tip `249fd1f82`, in sync with the fork; exported as `patches/strata/series/0001–0008`. Built clean on the board at `73af05c87`; a correctness gate (byte-identical generations) ran but its transcript was never archived. **Benchmarked: no** — zero measured performance numbers for R1/R2/R5/R6/R7 exist in the repo | `patches/strata/series/`, `docs/llama-cpp/strata-portability.md` §5, `bench/perf-window-run-sheet.md` |
| **"Is the Mali thermal monitor wired up?"** | **It was not** — "abort at 85 °C" described an intention; nothing sampled the GPU zone, killed a workload, or touched the fan. Now written: `bench/mali-thermal-gate.sh` resolves the zone by `type`, warns at 75 °C, SIGTERM→SIGKILL at 85 °C (matching the firmware trip), optional fan kick, CSV log. **Not yet run on hardware** — the board is unreachable, so its thresholds are defaults, not measurements | `bench/mali-thermal-gate.sh`, `FACTS.md` §6 |

## File tree (migrated 2026-12-20 — [docs/meta/migration-2026-12-20.md](docs/meta/migration-2026-12-20.md))

```
MS-R1/
├── README.md                      ← you are here (end-state hub)
├── FACTS.md                       ★ consolidated factbook (logs/diaries → organized facts)
├── LICENSE
├── docs/
│   ├── platform/                  recovery-runbook · known-issues · video-stack · **connectors** (every
│   │                              socket: shape, rating, which root complex it reaches) ·
│   │   └── forensics/             crash-2026-12-19 · oops-decode-dec20 · dec18-ramoops (kbase/crash dossiers)
│   ├── firmware/                  flash-event-2026-12-19 (raw log) · firmware-menu-diff (setup surface ×3 BIOSes)
│   ├── pcie/                      bifurcation.md (5 RCs, widths latched from platform data, DLUC, slot reality) · **bifurcation-impl.md (2nd-V100 plan)**
│   ├── v100/                      the GPU dossier shelf: pcie-topology · enable-options (★ PRC0 correction) ·
│   │                              q3-playbook · q3-kernel-paths · driver-plan · abi-guard-6610(pointer, see migration) ·
│   │                              volta-capability · blockers-mine · boot-survival-kit (retraction banner) ·
│   │                              armbian-session-pack · usb4-egpu · heymeco-field-report-draft ·
│   │                              package-ready-checklist · **vendor-nvidia-playbook** (Minisforum's own dGPU
│   │                              install procedure + what it proves/doesn't) · maintainer-package/ (HeyMeco submission) · _ref/
│   ├── llama-cpp/                 gap-analysis (master perf ledger) · corrections-2026-12-19 · spec-decode-reference ·
│   │                              upstream-delta-2026-12 · strata-portability · qwen4-gate · needle-mtp-checkpoint
│   ├── b60/                       Intel Arc Pro B60×2 (host R9) campaign: REPORT (master) · CAPSTONE-RUNBOOK ·
│   │   └── audit/                 FEASIBILITY-TP · IMPL-REPORT · RESEARCH-FINDINGS · 10 AUDITs (no AUDIT-3) · PATCH-AUDIT-01..10
│   └── meta/                      repo-qa-2026-12-19 · migration-2026-12-20
├── firmware/                      ★ FLASH-HISTORY.md (flash doctrine) · FLASH-SPEC (container+CDCB) · MEM-6400 (the OC)
│   │                              r1-memlive.bin + r1-mem-6400.bin (our artifacts) · ms-r1_2026Q3.bin (gitignored)
│   │                              r1-spi-backup.bin + r1-uefi-factory-entry.bin (gitignored recovery kit, anchors in .gitignore)
│   ├── post-oc/                   dated post-OC evidence (dmidecode 6400, clk_summary, BENCH1)
│   └── tools/                     memconfig-cdcb.ps1 · open-flashupdate/ (open FU v2.00 source + rebuilt EFI variants)
├── bench/                         on-board harnesses: bq (policy-enforced runner) · boardcheck · postflash-check ·
│   ├── flash-kit/                 rearm-flash.ps1 + flash-uefi.nsh (★ working kit) + FAILED-parse-edition (evidence) +
│   │                              Armbian preset/burn scripts + shellaa64.efi
│   ├── oc/                        6400 OC + thermal harnesses · bootfix/  boot-variable recovery probe battery
├── serve/                         llama.cpp serving ops on-board (scripts, research harvests)
├── pcie/                          aer-port materials (probeable artifacts for PR#103 class work)
├── patches/
│   ├── msr1/                      R1 patch series 0001–0014 (two bases — never apply serially) + archaeology
│   ├── platform/                  KleidiAI build fix · SVE2 keep · runtime-switch (+ SYCL graph pair)
│   ├── seppia/                    seppia backport series
│   ├── llama-fork/series/         ★ canonical shipped 0001–0013 (+ TIP) — all mirrored on the fork
│   └── strata/series/             the 8 Strata-derived backports (R1/R2/R5/R6/R7), tip 249fd1f82
├── evidence/                      raw captures kept as proof: pstore/ (oops+ramoops+fb0) · bench/ (6400 transcripts)
│                                  · diaries/ (impl10 etc. — read WITH FLASH-HISTORY §4 corrections)
│                                  · video-audit/ · usbdp/ (USB-DP forensics session)
├── ref/                           ⚠ 61.3 GiB (81 files) vendor/community corpus (gitignored): BIOS zips 1115/0312/0429 + OS fs
│                                  archives, live ACPI .dsl dumps, 27 CIX dtbs — sha anchors per dir
└── reference/                     working reference trees (gitignored, see reference/README.md):
    ├── strata/                    full Strata clone (12,696 commits; its docs/ = valuable NVIDIA/V100/intel corpus)
    ├── q3-research/               Q3 edk2 patches + cix.config + wdt-Kconfig extracts
    └── firmware-builds/           fw-20251115 / fw-20260312 / fw-20260429 vendor builds
```

## Explored — end states

| # | Rabbit hole | End state | Where |
|---|---|---|---|
| 1 | **Memory speed push** | ✅ **6400 MT/s achieved & validated — live config back to 5500** (the `-f` restore wiped memconfig; re-apply = `FU.efi -mem mem6400.bin`, 90 s, not run yet): 12-byte CDCB patch (MaxFreq 0x0ABE→0x0C80), memtester 4G clean ×2, 12-min soak 0 errors, 49 °C peak, STREAM big8 44.22 (from 42.68), dficlk 800 MHz, aclk 1067. Above 6400: forbidden — profiles end at 3200 MHz | [firmware/MEM-6400.md](firmware/MEM-6400.md) |
| 2 | **ECC** | already OFF (IEcc/WrLEcc/RdLEcc=0, DMI confirms); enabling costs ~1/9 BW + 8 GiB → not a lever | FLASH-SPEC notes |
| 3 | **BIOS code update** | ✅ **DONE & REPEATEDLY PROVEN**: surgical `-s <pkg> 7` applies UEFI region only, keeps NVRAM — successful verified flash to 0429 (commit a94d18e), plus Q3 applies; the ONE working procedure + rules in [firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md) ★. **Current GPU-capable baseline = Q3 + mali blacklist** (0429 = clean-for-CPU, wrong window for the V100) | firmware/FLASH-HISTORY.md |
| 4 | **BIOS setup knobs (no console)** | efivars: ZERO setup/MRC vars (config = raw SPI only); EFI-shell `startup.nsh` = proven headless control channel **if byte-exact + single-line dialect** (two corruption lessons logged); `dmpstore` can't write firmware globals | FLASH-HISTORY §2/§3 |
| 5 | **RAM corruption reports** | platform open issue (byte-18 slice); **this unit screened CLEAN**. First real upstream FIX: Armbian merged ipbloq RSVL-DMA patch; watch bios#5/#81 | [intel digest](docs/platform/community-intel-2026-12-19.md) |
| 6 | **PCIe / V100** | ✅ **V100 ENUMERATED** (Q3 + mali blacklist, 2026-12-19: `c1:00.0 GV100GL [Tesla PG500-216]`, PCIe V100S 32 GB in a Minisforum OCuLink dock, in predicted PRC0 range). PRC0 = link-status-gated (NOT SKU — retracted theory), Port0 default-enabled. **Window step DONE:** 64 G set, BAR1 measured 32 GiB @ `0x18_0000_0000`. **Next:** 580.x driver. Measured link Gen3 **x4** (not the assumed x8). Pre-OS-hang era (blockers mine, Q3 playbook) documents the hunt | docs/v100/ (q3-playbook ★, enable-options, pcie-topology) |
| 7 | **NPU** | `/dev/aipu` exists, upstreaming stalled → CPU+GPU mission stands | FACTS §1 |
| 8 | **KleidiAI on R1** | **CLOSED**: env flag is compile-time (±1 % no-op); SVE kernels gated 256-bit VL vs A720's 128-bit; IQ types uncovered. Build-fix patches still useful | patches/platform/ + [gap-analysis](docs/llama-cpp/gap-analysis.md) |
| 9 | **Qwen4/DFlash2 port** | sealed; final series on the fork (`patches/llama-fork/series/`); ⚠ R9's local shard-00001 stale HF rev — never LAN that file | docs/llama-cpp/ + fork |
| 10 | **Small-core disable** | not needed: taskset big8 ≥ all12 everywhere (measured); setup visit = optional future core-clock work | FACTS §5 |
| 11 | **Generic/newer kernels** | 7.3.9 attempt once broke boot (0-byte initrd) → ESP tooling born; Armbian MS-R1 (6.18 `cix-acpi`) is the staged generation-matched OS path for Q3 | [docs/v100/q3-kernel-paths.md](docs/v100/q3-kernel-paths.md) |
| 12 | **Thermals/fans** | `/sys/cix_fan/mode` {normal,performance}, 4× acpitz passive@85; sustained OC load 49 °C peak → cooling is not the constraint | firmware/post-oc/ |
| 13 | **Firmware format RE** | solved end-to-end: 0x55AA55AA container @0x100000, typed entries, CDCB + `~sum` checksums, validated 15/15 vs live flash; open tool + rebuilt variants committed | [firmware/FLASH-SPEC.md](firmware/FLASH-SPEC.md) |
| 14 | **Qwen4-35B serving (mission endgame)** | base tg128 **11.31** / pp2048 **33.69** (bq-valid); spec-decode workload-shaped: code/dflash-n3 +15-32 %, prose needs MTP-n3 +24 %; n3≫n7 (#34109); -32 % prose detour fully explained (#33695 present); serving posture t8 · q8-KV · cache off >40K; next: F1 quant-kernel A/B, ISA-flag forensics, V100 CUDA path — partial offload only (full offload does not fit: IQ4_XS ≈ 30 GiB leaves ~0 KV headroom, cuda-build-bench §4.7; ngl-ramp ~2–3× est, deferred) | [docs/llama-cpp/gap-analysis.md](docs/llama-cpp/gap-analysis.md) |
| 15 | **Bandwidth next lever: FABRIC clock** | ≈44 GB/s wall = ci700 fabric @1.5 GHz; sibling data 1.7 GHz→48; ≥1.8 GHz watchdog resets under GPU load (CPU-only survived). PLAN: staged 1.6→1.7 GHz clk-debugfs steps, STREAM each step — staged, not blind | [intel digest](docs/platform/community-intel-2026-12-19.md) |

## Kit inventory (never delete)

- **On board** `/boot/efi/EFI/UPD/`: `FU.efi` (open FlashUpdate v2.00), `backup.bin` (full 8 MiB SPI dump — ultimate rollback; off-repo, anchor `md5 8f5ac3871a99bf7a92f637f76f64d8e5`), `memlive.bin`, `mem6400.bin`, `pmlive.bin`, `preflash.bin` (Q3-state dump kept), vendor `cix_flash_all2_MGP1WSB_20260429.bin`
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

*Last sweep: 2026-12-20 (repo consolidation + flash-history correction). Keep this file honest — update the row, don't append the drama.*
