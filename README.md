# MS-R1 — Minisforum MS-R1 (CIX CP8180) knowledge base

Everything we know, own, and have proven about the MS-R1 ARM workstation: firmware images, decoded
formats, board dumps, kernel/llama patches, and the end state of every investigation. **Start here.**

| | |
|---|---|
| Board | Minisforum **MS-R1** — a **USD 900-class production arm64 mini-PC**, not a development board; CIX **CP8180** (Sky1): 8×A720 (CPU 0,1,6-11 @2.6/2.5/2.3/2.2 GHz) + 4×A520 (2-5 @1.8), SVE2+SVEi8mm+SVEBF16+I8MM+BF16 on **all** cores, Mali CIXH5000, NPU (idle, driver broken upstream), 2×RTL8127 10GbE, OCuLink slot = PCIe PRC0 x8, ARM SystemReady UEFI+ACPI |
| State (board **up, wired `10.255.0.2` verified working at 2.5 GbE (2026-12-22) and Wi-Fi `192.168.1.124` static** — both RTL8127 ports now enumerate on the Device Tree build after a one-property device-tree fix ([docs/platform/ec-supply-chain.md](docs/platform/ec-supply-chain.md)); the older "wired answers only on the vendor BSP build / Wi-Fi `192.168.1.209`" note is superseded | **Q3 BIOS `2026Q3-w20261116` + `mali_kbase` neutralized → V100 ENUMERATED at `c1:00.0`** (Tesla PG500-216 = PCIe Tesla V100S 32 GB, Minisforum OCuLink dock); setup "PCIe 64-bit Window" = 64 G applied, **BAR1 measured 32 GiB @ `0x18_0000_0000`** ([docs/v100/q3-playbook.md](docs/v100/q3-playbook.md) §2.4/§5). **Driver: stage-8 ACR still fails; locus narrowed to the BAR2 aperture data path** ([docs/audit/2026-12-20-load-path-audit.md](docs/audit/2026-12-20-load-path-audit.md), [docs/v100/arm64-nvidia-bringup.md](docs/v100/arm64-nvidia-bringup.md)) — **no CUDA run has ever happened on this card.** iGPU: **arm-once enablement exists and has been boot-proven** — `msr1-mali-enable.sh` (panic-safe: the flag is consumed before `insmod`) loads the `tzgt` shim + vendor `mali_kbase` on **default parameters**. Read current state, do not trust prose: `cat /var/lib/msr1/mali-state` · `lsmod | grep -E 'mali|tzgt'` · `ls /dev/mali0` · `systemctl is-enabled msr1-mali-enable msr1-gpu-thermal-monitor` · `clinfo | grep -c 'Platform Version'` (as of 2026-12-21 21:26 UTC: not loaded at boot, both units disabled, `/dev/mali0` absent — a manual `insmod mali_kbase` blocked in D behind the shim's own stuck `act_lock` holder - self-deadlock fixed in shim v2.6, `evidence/mali/kbase-probe-deadlock-20261221.txt`); that is a compute device, **not video: there is still no picture** ([docs/platform/mali-kbase.md](docs/platform/mali-kbase.md) §8, [docs/platform/video-stack.md](docs/platform/video-stack.md)). Mali thermal enforcement ships as `msr1-gpu-thermal-monitor.service` — read with `systemctl is-active msr1-gpu-thermal-monitor.service`; stop/kill verified on hardware, and the fan kick now holds through `/run/msr1-fan-demand` — `cix-fan-policy` is the single writer of `/sys/cix_fan/mode`, so writing `mode` directly loses the race and reverts within one policy pass. Mem **6400 MT/s live** — re-verified 2026-12-21: `dmidecode -t 17` reads `Configured Memory Speed: 6400` on all four rows AND the clock tree agrees (`ddrc0..3_dficlk = 800 MHz`, `ddrc0_aclk = 1066 MHz`). It was side-erased by an `-f` event on 2026-12-19 and **what re-applied it is not recorded anywhere** ([FACTS.md §4](FACTS.md), [firmware/MEM-6400.md](firmware/MEM-6400.md)); kernel 6.6.10-cix-build-generic (Debian 12 vendor); 62 GiB RAM. Board TZ **UTC**, NTP-synced, but `timedatectl` reports **`RTC in local TZ: yes`** — the intended `set-local-rtc 0` is **not in effect**; harmless while TZ is UTC, an 8 h trap if `Asia/Shanghai` is restored. Older captures are +8 (the "CST" earlier docs used): convert, never restamp ([firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md)). SSH `root@10.255.0.2` (key `id_ai`), Wi-Fi `192.168.1.209` fallback; PRC0 enumerates only while the dock link trains |
| ★ Flash doctrine | **READ [firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md) before touching firmware.** Ledger of every flash event with evidence classes (this board has needed manual recovery more than once — the exact count has no artifact behind it, and reflashing is NOT routine), the ★ verified surgical procedure (`-s pkg 7` + re-arm kit + post-flash read-only suite), and the failure taxonomy. Raw event log: [firmware/FLASH-HISTORY.md](firmware/FLASH-HISTORY.md) |
| Factbook | **[FACTS.md](FACTS.md)** — every consolidated fact (platform, PCIe, firmware, 6400 OC, llama.cpp perf numbers, kbase crash class, video, V100, B60, known issues) in one organized file, evidence-classed |
| What we measured (not a priority claim) | This board **trained and ran 6400 MT/s on stock cooling**, 49 °C sustained peak, STREAM 42.68 → 44.22 GB/s ([firmware/MEM-6400.md](firmware/MEM-6400.md)). Earlier wording ("first documented", "nothing above 6400 reported anywhere") was a reading of the public record with **no survey behind it** — kept out of the headline until sourced. What IS settled: vendor BCL5/PADC training tables end at 3200 MHz, so 6400 is the wall for this part |
| Work root on board | `/root/b60/` (never the home root); models staged sha-verified |
| ESP policy | `/etc/msr1/boot-policy.md` on board — read before touching boot files; tools `msr1-esp-rw/-ro/-stage/-check`; ESP mounted RO by default |
| Related repos | llama.cpp fork with all engine patches: **https://github.com/Yonneh0/llamap.cpp** — branch heads + pre/post-sync tags verified live 2026-12-20 (`feat/b60-cap`, `feat/b60-eff`, `feat/b60-eff-t6a`, `feat/gguf-sampling-defaults`, `feat/review-hardening`, `feat/spec-suffix-graft`, `master`) |

## The four questions, answered from artifacts

| Question | Answer | Evidence |
|---|---|---|
| **"The Mali fix — is there video yet?"** | **No — and it never was a video fix.** The `tzgt` shim closes one gap: the Q3 DSDT binds the GPU to thermal-zone name `tzgt`, Linux registers every AML zone as `acpitz`, so kbase's by-name lookup failed (−19 → −517 → IPA init fail → NULL-deref panic). With the shim, `mali_kbase` probes clean and `/dev/mali0` appears. Display is a **different stack** (`linlon_dp`) needing five further independent things: Type-C channel-equalization on cold attach, `enable_fb=1` (boot-time only — `rmmod linlon_dp` oopses), a compositor, the CIX EGL ICD registered, and a proven PRIME import into linlon. **No artifact in this repo shows a picture on any screen**; the one "framebuffer capture" cited, `evidence/pstore/fb0-shot.png`, is a corrupt 103-byte transfer that does decode nothing. **Root cause found 2026-12-21: HPD, upstream of all five items.** All five DPTX instances read `init hpd high is 0`; the one captured boot that brought DP-3 up reads `init hpd high is 1` on `CIXH502F:03` — and in that working capture the PD chip's `DP_CONNECTION` bit was **clear on both ports** (`05 71 00 01`), which **falsifies** the chain this repo asserted (HPD requires the PD chip's DP bit). No software lever is left: `linlon_dp`'s only parameter is `enable_fb`, `/sys/class/typec_mux/*-mux` has no writable mode, PD00 reads all-zero (empty socket), and the monitor's socket logs `Cannot enable. Maybe the USB cable is bad?` every ~4 s. Next step is a **physical change** (other USB-C socket or a known-good DP cable), then re-read `dmesg | grep 'init hpd high'`, then `grub-reboot 2` for fbcon. Never `rmmod linlon_dp` (pstore-proven oops) | `evidence/mali/task4-run-record-20261220.txt`, `docs/platform/mali-display-path.md` §5, `docs/platform/video-stack.md` §9 |
| **"20 hours on the V100 — what progress?"** | The card **enumerates** and is **characterised** (GV100 A1.0, `PMC_BOOT_0=0x140000a1`, BAR1 32 GiB firmware-assigned, Gen3×4); **16 explanations of the stage-8 failure are excluded by artifact**; the DMEM descriptor is excluded by word-for-word comparison against an in-repo vendor mmio-trace (healthy START→HALT 17.1 ms vs our ~4 s halt); the locus is the **BAR2 aperture data path** — writes echo through aperture reads and never land in VRAM/PRAMIN. What does **not** exist: a CUDA run, an NVML device, or one benchmark number from this card | `docs/v100/arm64-nvidia-bringup.md` §2–§4, `docs/audit/2026-12-20-load-path-audit.md`, `reports/` |
| **"Where are the Strata backports — patches? tests? benchmarks?"** | Patches: **8 files** in `patches/strata/series/0001–0008`, patch-id-identical to the 8 commits on `feat/strata-backport` (tip `249fd1f82`, base `8c0c0a61a`) — they exist and are applied-clean on that base. Tested: builds clean on the board **twice now** (2026-12-20 at `73af05c87`, 2026-12-21 at the tip with the documented b5 recipe), CPU pool policy behaves (8 workers on the 2.2–2.6 GHz band), correctness gate ran byte-identical though its transcript was never archived. Benchmarked: **yes, first A/B 2026-12-21 — and it is a null.** 3 paired arms pp512 base 171.38 vs fork 171.59 (+0.12 %), tg128 61.49 vs 61.44 (−0.09 %), both deltas **smaller than within-arm spread** (0.33 % / 0.18 %) → no measurable throughput effect for R1/R2/R5/R6/R7 on this workload; R2 was never exercised because it needs a calibrated spec-decode arm. Not `bq`-wrapped, so not citable as a bench row | `docs/llama-cpp/strata-portability.md` §5.4, `evidence/strata/strata-ab-20261221.tgz`, `bench/strata-ab.sh` |
| **"Is the Mali thermal monitor wired up?"** | **It was not** — "abort at 85 °C" described an intention; nothing sampled the GPU zone, killed a workload, or touched the fan. Now written: `bench/mali-thermal-gate.sh` resolves the zone by `type`, warns at 75 °C, SIGTERM→SIGKILL at 85 °C (matching the firmware trip), optional fan kick, CSV log. **Now written, deployed, running, and hardware-verified** (2026-12-21). Deployed as `/usr/local/sbin/mali-thermal-gate.sh` + `msr1-gpu-thermal-monitor.service` (samples `tzgt` every 5 s, CSV to `/var/log/msr1-gpu-thermal.csv`). Kill path proven on the board: `--warn 30 --stop 35 -- sleep 300` → *"STOP: thermal_zone5 at 41 C >= stop 35 C — SIGTERM"*, exit **124**; a workload trapping SIGTERM was escalated **SIGKILL** after 5 s. Two real bugs found and fixed by running it: (a) `--type auto` lost every tie to an `acpitz` board zone (the shim zone enumerates last) and would have watched the wrong sensor; (b) the **fan kick never held** — a direct write of `performance` read back `normal` inside one `cix-fan-policy` pass, so the demand-file handshake replaced it. Also fixed: the gate ignored SIGTERM, so stopping the unit hung until systemd's 90 s timeout (stop is now instant) | `bench/mali-thermal-gate.sh`, `FACTS.md` §6 |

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
│   ├── firmware/                  FLASH-HISTORY.md (corrected record; raw log disposed — see §7) (raw log) · firmware-menu-diff (setup surface ×3 BIOSes)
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
│   │                              r1-memlive-2026-12-22.bin + r1-mem-6400-2026-12-22.bin (CURRENT 976 B / 16-block artifacts) · r1-memlive.bin + r1-mem-6400.bin (STALE 896 B / 14-block layout, provenance only — never flash) · APPLY-ONE-SHOT-UEFI-SHELL.md (how to arm + run + verify) · ms-r1_2026Q3.bin (gitignored)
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
│   ├── msr1/                      R1 patch series 0001–0007 (two bases — never apply serially) + archaeology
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

## Bulk and cleanup — what was removed, what was kept, and why

Measured 2026-12-21. "Temp file" means ours; a corpus we did not author is not temp no matter how
big it is, and deleting re-downloadable-at-4-GB costs bandwidth we are told to conserve.

| Path | Size | Disposition | Reason |
|---|---|---|---|
| `.git` | **6.3 GB → 5.2 MB** | **pruned** | Zero packs, 2 057 loose objects, one **6.09 GB loose blob** that `git log --all --find-object` proved **unreachable** (a vendor image committed then removed). Reflog-expired + `gc --prune=now`. All 196 commits still reachable, connectivity fsck clean, 440 tracked files. Nothing reachable was removed |
| `tools/__pycache__` | 46 KB | **deleted** | Regenerable build residue; already gitignored |
| `ref/` | 61.3 GiB (81 files) | **kept in place** | The vendor/community corpus of record (BIOS zips, OS fs archives, live ACPI dumps, 27 CIX dtbs). Gitignored, sha anchors per directory. Re-obtaining it is a multi-GB download, so it is data, not litter — but it is *not* documentation, which is why it sits outside `docs/` |
| `reference/` | 880 MB | **kept** | Third-party clones (`strata` 12,696 commits, `q3-research`, `firmware-builds`). Each keeps its own history; only `reference/README.md` is ours and committed |
| `nvdriver-msr1/` | 668 MB | **kept** | The closed-driver analysis clone, its own remote. Cited from `docs/v100/` — cites into it now name the tree explicitly |
| board `/root/msr1/log`, `/root/msr1/strata-ab` | ~1 MB | **kept on board** | Working captures; the ones that back a claim were copied into `evidence/` so the claim resolves from this repo |

Not deleted, deliberately: any file under `evidence/` (even the **corrupt** 103-byte
`evidence/pstore/fb0-shot.png` — its corruption is the finding that disproved a "we captured a
framebuffer" claim), and the two dated audit files whose now-stale "does not exist" statements are
themselves the record of what the audits found.

## What the documentation tree is for

Three pillars, one hub. If you are adding a document, it belongs in exactly one of them:

| Pillar | Canonical files | Question it answers |
|---|---|---|
| **MS-R1 platform RE** | [`docs/platform/`](docs/platform) (mali-kbase · video-stack · connectors · known-issues · recovery-runbook · upstream-cix-mali · forensics/), [`firmware/`](firmware) (FLASH-HISTORY ★ · FLASH-SPEC · MEM-6400), [`docs/pcie/`](docs/pcie) | How does this board actually work — boot chain, firmware, PCIe, thermal, display, iGPU, every socket |
| **Tesla V100 32G RE** | [`docs/v100/`](docs/v100) + [`reports/`](reports) | What does an OCuLink Volta card need on a CIX host, what was proven, and exactly where the driver load dies |
| **llama.cpp performance** | [`docs/llama-cpp/`](docs/llama-cpp) + [`docs/b60/`](docs/b60) + [`patches/`](patches) + [`bench/`](bench) | What makes inference faster here, which patches shipped, and which numbers are real |

Cross-cutting: [`FACTS.md`](FACTS.md) (evidence-classed factbook), [`docs/audit/`](docs/audit)
(point-in-time audits — read with their banners), [`docs/meta/`](docs/meta) (migration,
consolidation, [citation integrity](docs/meta/citation-integrity-2026-12-21.md)).

The fleet-wide static card for this board is `C:\Projects\docs\hardware\R1.md` — reference facts
only, commands never answers; live state belongs here.

## Explored — end states

| # | Rabbit hole | End state | Where |
|---|---|---|---|
| 1 | **Memory speed push** | ✅ **6400 MT/s LIVE — applied and read-back verified 2026-12-22** (DMI 4×`6400 MT/s` **and** `ddrc0..3_dficlk` 800 MHz; post-write `-r 3` returned sha256 identical to the blob). The `-f` restore of 2026-12-19 wiped memconfig, and **four attempts on 2026-12-22 did nothing** because the repo's 896-byte blob is a **stale 14-block layout** while the live entry is **976 B / 16 blocks** — always `-r 3` the live image and patch that. Re-apply flow: [firmware/APPLY-ONE-SHOT-UEFI-SHELL.md](firmware/APPLY-ONE-SHOT-UEFI-SHELL.md) (`FUQ.efi -mem mem6400b.bin`; the `0312` FlashUpdate build cannot read this flash and its `update success` text is meaningless). December's validation tiers (memtester 4G ×2, 12-min soak 0 errors, 49 °C peak, STREAM big8 44.22 from 42.68, aclk 1067) were measured on the earlier 6400 state and are **not yet re-run on this one**. Above 6400: forbidden — profiles end at 3200 MHz | [firmware/MEM-6400.md](firmware/MEM-6400.md) |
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
