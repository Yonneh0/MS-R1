# MS-R1 — Minisforum MS-R1 (CIX CP8180) knowledge base

Everything we know, own, and have proven about the MS-R1 ARM workstation: firmware images, decoded
formats, board dumps, kernel/llama patches, and the end state of every investigation. **Start here.**

| | |
|---|---|
| Board | Minisforum **MS-R1**, CIX **CP8180** (Sky1): 4×A720 clusters + 4×A520 (Linux: big=CPU 0,1,6-11 @2.6/2.5/2.3/2.2 GHz, small=2-5 @1.8), SVE2+SVEi8mm+SVEBF16+I8MM+BF16 on **all** cores, NPU (idle, driver broken upstream), 2×RTL8127 10GbE, PCIe x16 slot (x8 elect.), ARM SystemReady UEFI |
| State NOW | **5500 MT/s stock** — the 6400 OC of 2026-12-19 was rolled back the same day (the `-f` restore wiped memconfig; re-apply pending operator go — [firmware/MEM-6400.md](firmware/MEM-6400.md)); BIOS **factory 1.0** `Beta2-W43M251025052445N` (release 10/25/2025) — re-confirmed 2026-12-19 evening after the failed `cix_flash_all2_MGP1WSB_20260429.bin` update attempt wiped NVRAM boot vars ([staging/nvidia/FLASH-EVENT-2026-12-19.md](staging/nvidia/FLASH-EVENT-2026-12-19.md) second event); kernel 6.6.10-cix-build-generic (Debian 12 vendor); 62 GiB RAM; SSH `root@10.255.0.2` (key `id_ai`; fleet-direct LAN is 10.255.0.0/24; wired SSH works whenever the OS is up — Wi-Fi 192.168.1.209 fallback) |
| Distinction | **First documented stable 6400 MT/s on MS-R1 with stock cooling** (49 °C sustained peak). The one other stable-6400 MS-R1 report known adds a heatsink; nothing above 6400 reported anywhere. Our thermal/oc data IS the public dataset; long-run validation ongoing |
| Work root on board | `/root/b60/` (never the home root); models staged sha-verified |
| ESP policy | `/etc/msr1/boot-policy.md` on board — read before touching boot files; tools `msr1-esp-rw/-ro/-stage/-check`; ESP mounted RO by default |
| Work discipline | live box: verify before any restart; log temps/screens before trusting results; durable tooling over disposable scripts; nothing on the ESP is replaced, only added alongside |
| Related repos | llama.cpp fork with all engine patches: https://github.com/Yonneh0/llamap.cpp (branches `feat/b60-cap`, `review-hardening`) |

## File tree

```
MS-R1/
├── README.md                      ← you are here (end-state hub)
├── pcie-bifurcation.md            PCIe dossier: 5 RCs, strap-only widths, DLUC, R1 slot reality
├── firmware/                      🔬 reverse-engineered firmware layer (NEW)
│   ├── FLASH-SPEC.md              CIX flash container + CDCB memconfig format (full spec + commands)
│   ├── MEM-6400.md                memory overclock end-state: the 12-byte patch, validation, rollback
│   ├── r1-memlive.bin             live memory_config entry @0x3F8000 (stock-trained, 5500 — rollback source)
│   ├── r1-mem-6400.bin            patched entry (6400 — flashed 2026-12-19, rolled back to stock same day; re-apply source; 12 bytes differ)
│   ├── post-oc/                   dated post-OC evidence: dmidecode(6400), clk_summary, BENCH1.txt
│   └── tools/memconfig-cdcb.ps1   verify/patch tool for CDCB blobs (checksums per FLASH-SPEC)
├── serve/                         Qwen4-35B first-trial gate: QWEN4-GATE.md, gate-qwen4.sh, gen-needle.sh
├── intel/                         dated community-intel digests, URL-backed: 2026-12-19 (fabric wall, AER patch, ipbloq fix)
├── llama-patches/                 R1-side llama.cpp work: KleidiAI build fix, SVE2 keep,
│   │                              runtime-switch flag (+ b60/ SYCL graph-capture/prof pair)
│   └── b60/ (+history/)           B60-flavored SYCL patches, historical revisions preserved
├── port/                          B60/Qwen4-DFlash2 port artifacts: canonical patch series 0001-0014,
│   ├── branch/, branch2/          conversion/headers snapshots of the R9 branch stack
│   └── history/ (+b60-subset/)    superseded patch generations (kept for archaeology)
└── ref/                           vendor/community reference corpus (⚠ several GB, do not git-pack carelessly)
    ├── MS-R1-2025101202-0003301.7z            vendor OS image (factory, mini/mini creds)
    ├── 2025101202-0003301 Image.zip           same image, zip form
    ├── 2025-11-15-PowerSAVE/                  idle-power BIOS (1115) + OS fs
    ├── 20250312-ARM-SystemReady/              SystemReady BIOS (20260312) + generic fs
    ├── 20260419-UpdateNPUSupport/             ⭐ BIOS 20260429 (sha256-verified vs community post) + fs
    ├── extract/                               unpacked: 1115 kit (FlashUpdate.efi+bin+README), 0429 bin
    ├── cix-genksyms.deb                       vendor kbuild helper
    ├── acpi/                                  all live ACPI tables decompiled (.dsl, from board)
    └── dtbs/                                  27 CIX EVB device trees + dumps + PCIe variant summaries
```

## Explored — end states

| # | Rabbit hole | End state | Where |
|---|---|---|---|
| 1 | **Memory speed push** | ✅ **6400 MT/s achieved & validated — rolled back to 5500 stock 2026-12-19** (the `-f` restore wiped memconfig; re-apply = `FU.efi -mem mem6400.bin`, pending operator go): 12-byte CDCB patch (CONF `MaxFreq` 0x0ABE→0x0C80), first-boot, memtester 4G clean ×2, 12-min sustained soak = **0 errors, 49 °C peak, zero throttling (2.6 GHz held)**, STREAM big8 44.22 (from 42.68). dficlk re-trained 687.5→**800 MHz**, aclk 916→1067. Above 6400: NO — firmware profiles (BCL5/PADC) end at 3200 MHz; inventing electricals = corruption roulette | [firmware/MEM-6400.md](firmware/MEM-6400.md) |
| 2 | **ECC** | already **OFF** (IEcc/WrLEcc/RdLEcc = 0, DMI confirms; capacity unclipped). No bandwidth to reclaim; enabling costs ~1/9 BW + 8 GiB → not a lever | FLASH-SPEC notes |
| 3 | **BIOS code update** | fully feasible headless (`-s pkg 7` = UEFI-only, keeps NVRAM; rollback entry built) — **deferred**: factory 1.0 trains 6400 fine; revisit if V100 fix needs it | firmware/FLASH-SPEC.md |
| 4 | **BIOS setup knobs (no console)** | efivars: ZERO setup/MRC vars (config = raw SPI only); EFI-shell `startup.nsh` automation = proven headless control channel (7+ boot cycles); `dmpstore` cannot write firmware globals (BootNext re-arm dead → OS-side re-arm) | REPORT §21 |
| 5 | **RAM corruption reports** | platform open issue (byte-18 slice, ECC→SEA panic) documented; **this unit screened CLEAN** (pre-OC memtester+stress gate, post-OC pass, soak). 2026-12-19: first real upstream FIX exists — Armbian merged the ipbloq RSVL-DMA-pool patch (root cause: driver DMA pool on unreserved "usable" RAM); watch bios#5/#81 | [intel digest](intel/2026-12-19-community-intel.md) |
| 6 | **PCIe bifurcation / V100 hang** | dossier complete: widths strap-only, Gen4 port + Gen3 device; AER storm named (PR#103 portable, PR#112 strap guard, PR#106 NVMe handoff); Slot-RC mapping **RESOLVED = PRC0** (5 numbered local-dump evidence items, PCIe-TOPOLOGY.md; no SKU gate — `0xFFFE000D` is link-status). OPEN: the pre-OS hang with card in — fix package identified (HeyMeco 2026Q3: 16 GB BAR window + I/O placeholder + SMMU-in-IORT + `_CCA=0`), staged, card-out flash armed → in-slot test LIVE 2026-12-19 | pcie-bifurcation.md + staging/nvidia/ENABLE-OPTIONS.md + [intel digest](intel/2026-12-19-community-intel.md) |
| 7 | **NPU** | `/dev/aipu` exists, driver upstreaming stalled (issue #24, no CP8180 dtb path) → CPU-only mission stands | REPORT |
| 8 | **KleidiAI on R1** | **CLOSED**: env-var `GGML_CPU_KLEIDIAI=0/1` is a measured no-op (±1% full matrix — flag is compile-time); community big.LITTLE reports regress; SVE kernels gated to 256-bit VL (A720 = 128-bit), IQ types uncovered. Build-fix patches remain useful | llama-patches/ + serve/GAP-ANALYSIS.md matrix |
| 9 | **Qwen4/DFlash2 port** | B60 lineage sealed; **push-verified = 0008–0014 only** (B60 subset) — 0001–0014 span two incompatible bases, never apply serially; superseded on the mission line by b-class builds + upstream spec-decode; ⚠ R9's local shard-00001 is a stale HF rev vs board — never LAN that file | port/ + REPORT §22 |
| 10 | **Small-core disable** | vendor-documented perf knob (BIOS setup, BaseGuide) — **not needed blind**: we taskset big-8 instead (big8 ≥ all12 at each rate: 42.68 vs 41.85 @5500, 44.22 vs 43.59 @6400; the 42.68→44.22 delta itself is the 5500→6400 OC gain); physical setup visit = optional future +core-clock | ref + playbook |
| 11 | **Generic/newer kernels** | 7.3.9 attempt once broke boot (0-byte initrd) → ESP tooling born; Armbian ships official MS-R1 images (6.18/7.3 lineage incl. `cix` patches) when vendor kernel blocks us | boot-policy.md |
| 12 | **Thermals/fans** | `/sys/cix_fan/mode` {normal,performance}, 4× acpitz passive@85; sustained combined OC load = **49 °C peak** (46 °C was memtester-only) → cooling is NOT our constraint (other unit's 6400-cook was that unit's problem) | BENCH1.txt temp logs |
| 13 | **Firmware format RE** | solved end-to-end: 0x55AA55AA container @0x100000, typed entries, CDCB block format + `~sum` checksums — validated 15/15 against live flash; open tool (v2.00, CI-built) + C sources in kit | firmware/FLASH-SPEC.md |
| 14 | **Qwen4-35B-A3B serving (mission endgame)** | **measured 2026-12-19:** base tg128 **11.31** / pp2048 **33.69** (k0t8, 3-run medians; t12 = dead-end −42%); **spec-decode WORKS and is workload-shaped**: json+`dflash2 n3` **14.9 (+32%)**, code+`dflash n3` +15%, story+`MTP n3` +24%; **n3 ≫ n7 everywhere** (#34109 confirmed); the n7 −32% detour fully explained (low prose accept × CPU verify cost — tap fix #33695 CONFIRMED present in-tree, no missing-patch story). MTP temp-0 identity diff → needle gate in progress (upstream #31472: breaks temp-0 identity on qwen35moe targets, GDN recurrent-state suspect). Engram-Q8 = plain `--ple` flag (the `--ple-*` sub-flags do NOT exist in b1; `--fit off` + `-ot per_layer_token_embd=CPU` traps documented). Serving posture: **t8 · KV F16 · cache_prompt off for >40K (#34331) · spec chosen per workload shape (dflash-n3 structured / MTP-n3 prose, pending needle)**; next levers: F1 quant-kernel A/B (IQ4_XS lacks ARM SVE kernels), F3 ISA-flag forensics, build-b5 (master-tip) | serve/GAP-ANALYSIS.md |
| 15 | **Bandwidth, next lever: FABRIC clock** | the ≈44 GB/s STREAM wall is the **ci700 fabric** (`ci700_gclk0 = 1.5 GHz` — measured on this board; clk_summary artifact NOT yet archived — re-grab into firmware/post-oc/ before re-quoting; DRAM at 6400 is above it; corrects the earlier "86% efficiency" note). Sibling OPi6 (cixtech/bios#3): 1.7 GHz fabric → **48 GB/s**; ≥1.8 GHz → watchdog resets **under GPU load** (CPU-only survived 1.8 GHz — our case is CPU-only, extra headroom). PLAN (after Qwen4 gate): staged 1.6→1.7 GHz via clk debugfs, STREAM re-measure each step, restore on any anomaly — nobody re-explore blindly | [intel digest](intel/2026-12-19-community-intel.md) |

## Kit inventory (never delete)

- **On board** `/boot/efi/EFI/UPD/`: `FU.efi` (open FlashUpdate v2.00), `backup.bin` (full 8 MiB SPI dump — the ultimate rollback, kept off-repo: contains vendor firmware + this board's NVRAM; integrity anchor `md5 8f5ac3871a99bf7a92f637f76f64d8e5`), `memlive.bin` (stock), `mem6400.bin` (current), `pmlive.bin`, vendor `cix_flash_all2_MGP1WSB_20260429.bin`
- **Here** `firmware/`: our own artifacts (memconfig pair + evidence + spec + tool); vendor-derived binaries intentionally not published (`.gitignore` documents anchors)
- Board-side rollback = 2 reboots (BootNext one-shot → `-mem`/`-s`); ultimate = reprogram the SPI dump via 1.8 V clip (never needed)

## Community & vendor sources

`minisforum-docs/MS-R1-Docs` (playbooks; issues #11 flash howto, #14, #31 corruption) ·
`cixtech/bios` (2026Q3 RC2.3) · **`HeyMeco/edk2-cix-sky1`** (open Sky1 firmware: FlashUpdate source/spec,
MGP1WSB mem_config headers = *our format bible*, CI-built tool) · Armbian MS-R1 board page ·
`cixtech/tools__cix_binary` (Q4-2025 release parts).

*Last sweep: 2026-12-19 (post-rollback + evening firmware event). Keep this file honest — update the row, don't append the drama.*
