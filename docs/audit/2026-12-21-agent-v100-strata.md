?# V100 + Strata-Backport Completion Audit — 2026-12-21 (agent: v100-strata-auditor, task-2)
<!-- legacy-paths -->
> **Path citations in this file are not trustworthy.** It is a point-in-time audit record, and
> several targets it names were never valid in this repo (there is no `lan.md`, no `scripts/`, no
> `_ref/` or `pstore/` here) - the auditor wrote them against an assumed layout and none were
> verified. `tools/md-link-check.py` reports them under `legacy-declared`, so they are visible,
> not excused. Do not treat a citation here as a location.

Scope: honest completion state of the two most expensive workstreams, from artifacts on disk only.
Read-only audit: no board access, no SSH, no new measurements. Everything below is either quoted
from an existing artifact (with file:line) or marked `[AUDIT-VERIFIED]` (I re-derived it from the
artifact during this audit).

---

## VERDICT (first)

**V100: diagnostic progress, zero functional progress.** The card enumerates and is fully
characterized at the PCI/config level, but the driver bring-up dies at stage 8 (ACR/SEC2) on every
one of 4+ configurations. The failure has been narrowed, with artifacts, to one defect: the BAR2
aperture **data plane** on this board does not reach the same memory as the PRAMIN/BAR1 planes
("echo chamber"). The surviving fix candidate (route `map_slot`/pattern writes via PRAMIN) is a
**proposal on paper — never implemented, never run**. A CUDA kernel has **never** run on this card;
NVML has **never** enumerated it; **not one benchmark number** from this card exists anywhere in the
repo. The "~16 exclusions" claim is real in substance (16 plain-Closed rows, 19 total rows in the
canonical table, each with an artifact pointer; ≥6 further exclusions documented outside the table),
but the round number undercounts the table it describes.

**Strata backports: code real, patches well-formed, benchmarks zero.** 8 git-format patches exist,
are correctly ordered, byte-faithful to 8 real commits on `feat/strata-backport` (tip `249fd1f82`,
confirmed live on the fork), apply cleanly in order onto base `8c0c0a61a`, and trace to a real
Strata clone (`reference/strata`, 12,696 commits, HEAD `1503ce9f` = the provenance commit cited in
the patches). What exists beyond code: a clean on-board build and a **prose-only** correctness gate
whose transcript is not archived. **No R-item (R1/R2/R5/R6/R7) has a single measured performance
number.** The repo says so itself: "Nothing in the Strata backport has been benchmarked on this box"
(`bench/perf-window-run-sheet.md:9`); "NOT verified: any performance claim (no board window yet)"
(`docs/llama-cpp/strata-portability.md:174`).

The operator's two questions, answered bluntly:
- *"20 hours on the V100 — what progress?"* → The failure was narrowed from "the driver is wrong"
  to one hardware/platform data-plane defect with ~16–25 alternative causes excluded by artifact.
  That is real diagnostic work (`docs/audit/2026-12-21-claims-audit.md:173-178` says exactly this),
  but **no functional GPU progress**: no CUDA, no NVML, no number.
- *"Status of the strata backports? I don't see patch files — what have you tested? Benchmarked?"*
  → Patch files now exist (`patches/strata/series/`, 8 files, committed `364a31b` 2026-12-21 00:47;
  the earlier claims-audit's "does not exist yet" note at `:231` is stale — the series was exported
  in the same commit that recorded that note). Tested: build + policy behavior + a correctness gate
  (prose only). Benchmarked: **nothing, for any R-item.**

---

## PART A — V100 (Tesla V100S 32 GB, `10de:1df0`, Minisforum OCuLink dock, PRC0, CIX P1 arm64)

### A.1 Status matrix — bring-up stages

| Stage | State | Evidence (artifact) |
|---|---|---|
| Enumerate | **PROVEN** | Card at `0000:c1:00.0`, `GV100GL [Tesla PG500-216]`, under Q3 firmware + mali blacklist: `FACTS.md:10-16`, `:380-383`; boot log `reports/dmesg-snapshot-20261220.txt`; every run capture names the BDF (`reports/acr-2201-run-20261220.md:5`). Stepping A1.0 from BAR0: `PMC_BOOT_0=0x140000a1`, `PMC_BOOT_42=0x140a1000` (`docs/v100/arm64-nvidia-bringup.md:19`; `claims-audit.md:118-120` points at `dmesg-snapshot:1442`). |
| BAR placement | **PROVEN** (assignment) / **was the bug** (driver-internal placement) | BAR1 32 GiB @ `0x18_0000_0000`, firmware-assigned at cold boot: `arm64-nvidia-bringup.md:22`, `FACTS.md:384-391,473-475` (`[MEASURED]`, `lspci` Region 1 size=32G; 64 GiB PRC0 window in `/proc/iomem` as `CIXH2020:00`). Link Gen3 ×4 = expected splitter topology, not a fault: `arm64-nvidia-bringup.md:21`, `q3-playbook.md:128`. The driver's *image placement* inside BAR was wrong: top-of-32GiB zone (`0x7_fdf79000`) aliases to host RAM (`7f0cd0000-7ffffffff reserved`) — root-caused 2026-12-20 (`docs/audit/2026-12-20-load-path-audit.md:9-26`, evidence `reports/evidence/dmesg-v4-bar1-20261220.txt`); low placement (`vram_limit_mb=4096` → `0xff779000`) verified clean VRAM via BAR1 (`load-path-audit.md:68-73`). |
| Reset | **PARTIAL** — engine-level proven, function-level unavailable | SEC2 engine reset pulses read back (bit0=1 after assert, 0 after deassert; scrub completes): `arm64-nvidia-bringup.md:80`. Traced three-beat reset cycle reproduced with byte-identical failure: `:82` (`.ko` md5 `72785069…`). FLR unavailable: `reset_method = bus` only (`:208` trap table). Stock-RM host init fails separately ("Chipset not recognized", `FACTS.md:392-398`) — that is the stock path, not this one. |
| PMU ("pmu/dmr") | **BLOCKED** (downstream of ACR) | PMU stage `STAGE_NOT_RUN`: note `504d0001 = ffff0003` in every failing run (`reports/stage3b-runtime-failure-20261220.md:35-36`); PMU requires completed ACR (`arm64-nvidia-bringup.md:45`); `pmu_bringup.rs:1797` → `Err(-95)`. GR family `4752xxxx`: 0 notes, never runs (`stage3b:37`). PMU window is also physically dangerous to read pre-ACR (bus-hang trap, `arm64-nvidia-bringup.md:213-221`). **Note:** no stage named "dmr" exists in any repo artifact (grep: zero hits) — the task's "pmu/dmr" maps to PMU (+GR) here; nothing else is documented. |
| ACR (stage-8) | **FAILING / root-caused, not fixed** | `41430030 = 0x65` (NV_ERR_TIMEOUT) after ~4.29–4.30 s, deterministic across module defaults, `#160` pair, cold boot w/ cooling, ~65-min idle, clean-state single attempt (`arm64-nvidia-bringup.md:38-57`; `stage3b:20-28,59-71`). Healthy anchor: vendor START→HALT = 17.119 ms vs our ~4 s ≈ 235× (`reports/acr-2201-run-20261220.md:54-59`). Root-cause chain v4→v21 in `docs/audit/2026-12-20-load-path-audit.md`; current locus = BAR2 aperture data plane (see A.3). Terminal: first open EIO, `41430001 = ffff0004` (`arm64-nvidia-bringup.md:44`). |
| flcn/sec2 | **PARTIALLY PROVEN** — starts, runs ~4 s, never completes | SEC2 powered at load entry: `PMC_ENABLE = 0x1fecdff1`, bit 14 set (`reports/acr-mmiotrace-20261220.md:29-31`). Start write lands: pre-write `CPUCTL=0x10`, `0x2`→`0x87100`, readback `0x0` (`arm64-nvidia-bringup.md:88`; diag `1A30–1A39`). Executes then halts non-OK: 3.70–3.81 M CPUCTL polls (~4 s) vs stock 5,923; halt-wait status non-OK (`1aa7=0`) (`acr-mmiotrace-20261220.md:42-46`; `acr-2201-run-20261220.md:14-18`). `REG_DC` frozen `0x00a6003f`; `IRQSTAT=0` throughout — genuine non-completion, not a missed signal (`reports/v100-sec2-mmiosnap-findings.md:21-33,93-97`). |
| DMA / RM | **BLOCKED** | RM never initializes → first open `EIO`, no `/dev/nvidia*` service, `nvidia-smi -L` lists no device (`arm64-nvidia-bringup.md:46`; `stage3b:22`). Session node errno 95 even with `bringup=7 runtime_engines=1` (`FACTS.md:339-341`). DMA-width hypothesis closed at **source/trace level only**: 32-bit mask at `kernel-open/nvidia/pci_adapter.c:1377`, traced descriptor addr ≈512 MiB, `41430014=0x1ffffe04` equals the working-trace value (`arm64-nvidia-bringup.md:78`) — that excludes a DMA-width cause, it is **not** proof runtime DMA/GMMU works (requires ACR completion, never achieved). |
| CUDA / NVML | **UNTESTED — blocked upstream; zero execution evidence** | See A.4. |

### A.2 The "~16 exclusions" claim — verified

Canonical table: `docs/v100/arm64-nvidia-bringup.md:68-88` ("Closed explanations"). `[AUDIT-VERIFIED]`
by row count: **19 data rows** (lines 70–88), of which **16 carry a plain "Closed" verdict** and 3
carry qualified verdicts ("Closed as irrelevant" :73, "Not our cause" :81, "Closed as a cause" :87).
So the repo's own "16" (`docs/audit/2026-12-21-claims-audit.md:137` "the 16-row closed-explanations
table", `:177` "16 alternative causes excluded by artifact") **matches the plain-Closed count but
undercounts the table (19 rows)**. Every row cites evidence. The 19:

1. Thermal throttling — fan restored; idle 52–53 °C over BAR0 `0x020460`; failure unchanged (:70).
2. Timeout too short — `acr_boot_timeout_us` → 60 s; identical (:71).
3. Wrong firmware variant — pack is 580.178.04's own embedded fw, extracted by
   `tools/extract_gv100_firmware.py`; zero hits for `/lib/firmware/nvidia/gv100` (:72).
4. Distro images "the good ones" — different builds (11,802/18,176 B differ), driver never loads
   them (:73).
5. Missing SEC2 companion images — `sec2/desc.bin` (656 B) + `sec2/sig.bin` (192 B) present,
   self-consistent (:74).
6. IOMMU domain — boot-time `iommu.passthrough=1`, identity verified, byte-identical failure (:75).
7. MSI/ITS — completion is pure MMIO poll; no interrupt primitive in `src/nvidia/src/gpu/` (:76).
8. MMIO width/vectorised stores — image path strictly 32-bit RMW (:77).
9. DMA address width — see matrix row above (:78).
10. SEC2 unpowered / gate skip — instrumented `PMC_ENABLE` read at load entry: `0x1fecdff1`,
    bit 14 set; gate did not skip (:79; corroborated `acr-mmiotrace-20261220.md:29-31`).
11. SEC2 dead/not decoding — reset pulse read-back works; block answers (:80).
12. Upstream clock-gating gap #1803 — the write belongs to LS SEC2 start (segment 71), downstream
    of the HS ACR that fails here (:81).
13. Needs full reset-and-reconfigure cycle — traced 3-beat patch: byte-identical failure (:82).
14. Falcon never told to start — `CPUCTL_STARTCPU` write confirmed at `acr_load.rs:1124-1127` (:83).
15. Different image transport — same falcon register interface as stock trace (:84).
16. IMEM placement/dest arithmetic — this chip's HWCFG `0x20420100` → dest `0xfe00`, vector
    `0xfd00`, all equal to stock; image reads back intact; no wrap fragmentation (:85).
17. Loaded image differs from vendor's — 512 B payload, words 0–7 byte-identical to source and
    stock stream; 128 IMEMD writes both sides (:86).
18. Firmware-pack container content — regenerated historically-validated container (`ff0f4eaa…`,
    81 records) as single variable: byte-identical failure (:87).
19. Start write never reaches block / note-offset mismatch — instrumented three-beat signature
    `R 0x10 / W 0x2 / R 0x0` matches stock trace lines 141315–141317; neighbours read back intact
    (:88).

**Exclusions documented outside that table** (each also artifacted):

- DMEM descriptor **layout** (+4 / E3): ruled out by direct word-for-word comparison vs the vendor
  stream, then E4 pushed the canonical layout and still timed out (3,789,069 polls) —
  `reports/v100-dmem-descriptor-diff.md:207-253`; `reports/acr-mmiotrace-20261220.md:130-153`
  (commit `661ae30`).
- DMEM **push misalignment**: transport probe (diag `.ko 264c393b…`) reads DMEM back word-for-word
  vs the pushed buffer — transport intact (`reports/v100-dmem-transport-probe.md:76-95`).
- "Write-bug vs read-bug cannot be separated from BAR2": superseded by diag v4 (address is not
  framebuffer) (`reports/acr-2201-run-20261220.md:70-72`).
- "0.02 ms / just slow" framing: retracted as ungrounded (`reports/acr-2201-run-20261220.md:48-63`;
  commit `051759a`).
- v17 "read-path race / flake" narrative: retracted by v20 — the walk read the **wrong page**
  (`entry & !0xfff` instead of `(entry << 4) & !0xfff`); PDE chain + leaf PTE are complete and
  correct in FB (`load-path-audit.md:171-222`; commit `387b5f2`).
- "Hidden VAs beyond the 32 MiB BAR" suspicion: refuted by geometry reconciliation
  (`load-path-audit.md:267-282`; commit `dfa1832`).
- Pre-driver WPR state: **closed as unobservable via BAR0** on this platform (sampling it reboots
  the host) (`arm64-nvidia-bringup.md:168-186`).
- "Firmware container wrong / RTX-2000-derived": never supported — container hash-verified
  `681b0cee…`; corruption is placement, not content (`load-path-audit.md:47-48`).
- Lane B's independent "six closed explanations" (`docs/v100/cuda-build-bench.md:664-676`) overlap
  the rows above (firmware source/provenance, DMA domain, interrupts, engine power, MMIO width).

**Verdict on the number:** "~16" is defensible only as the plain-Closed count of the canonical
table; the table has 19 rows and the corpus documents ≥25 distinct excluded explanations
(counting outside-table items and overlaps). Every exclusion I spot-checked has a resolvable
artifact pointer (e.g., `1fecdff1` in `acr-mmiotrace-20261220.md:29`; the 17.119 ms anchor derived
from the in-repo vendor trace `acr-2201-run-20261220.md:54-57`; E3/E4 runs
`v100-dmem-descriptor-diff.md:223-253`).

### A.3 The surviving claim (BAR2 "echo chamber"; PRAMIN-routing candidate) — measured or inferred?

**The phenomenon is measured and artifact-backed; the mechanism and the fix are not.**

Measured (dmesg note values, verified in-repo `[AUDIT-VERIFIED]`):

- v12 decisive test: valid PTE written via PRAMIN, marker `a5a51234` written via BAR2 at the mapped
  VA → BAR2 read-back sees it (`42320038 = a5a51234`) while VRAM via PRAMIN never does
  (`42320036 = abcdabdd`): `reports/evidence/dmesg-v12-echo-20261220.txt:11362-11363` (repeated in
  the v17/v20/v21 captures, e.g. `dmesg-v21-flag-test-20261220.txt:11548-11550` region).
- v15: BAR2 read of the root PDE slot returns a marker written **in an earlier module lifetime**
  (`42320043 = a5a51234`): `dmesg-v17-visibility-20261220.txt:9262`.
- v8: after BAR2 image upload, 4,509 of 4,544 words absent via BAR1 (`1C10 = 0x119d`); full BAR1
  rewrite verified the image in VRAM (`1C11=1`, `1C12=0x004000d0`) and SEC2 still halted —
  `load-path-audit.md:74-79`, evidence `reports/evidence/dmesg-v8-clamp-upload-20261220.txt`.
- Ground-truth plane independently established: BAR1 identity reads/writes behave as coherent RAM
  (v7, `load-path-audit.md:68-73`); PRAMIN writes land 100% (v16 page-table chain perfect,
  `:163-169`); v20 corrected walk reads a fully-valid chain (`:220-222`, evidence
  `dmesg-v20-walk-ok-20261220.txt`).
- v21: rewriting the four chain PDEs with the v2 VALID bit (bit 0) via PRAMIN + invalidate changed
  nothing — `42320058 = a5a51234`, `4232005a = abcdabdd` (`load-path-audit.md:243-253`;
  `dmesg-v21-flag-test-20261220.txt:11548-11550`). Commit `9d6fc0f`.

Inference / proposal (must not be quoted as measurement):

- The specific translation law — "hardware treats the aperture as a plain block window at a
  page-offset base, ignoring our PTE tree" (`NV_PBUS_BAR2_BLOCK c00fffa1` vs
  `RESERVED_BASE 0x000fffa0`) — is a **hypothesis** (`load-path-audit.md:128-131`). The v13 marker
  scan that would pin it was never run as such (superseded by v14–v21 work).
- The v21 VALID-bit mechanism was **tested and failed** ("bit0 alone is not the lever", `:243`).
- **v22** (re-read root PDE slot through PRAMIN after the rewrite, note `4232005b`) is defined at
  `:250-253` but **no result is recorded anywhere in the repo** — the record ends at v21
  (last ACR-related commit `9d6fc0f`; git log verified `[AUDIT-VERIFIED]`).
- The fix candidate "route `map_slot`/pattern writes (and data) through the PRAMIN window with
  `invalidate_bar` batches — the vendor's op class" (`load-path-audit.md:255-265`; commit message
  of `9d6fc0f`) is a **proposed production fix**, supported by the vendor-trace observation that
  every vendor page-table word goes through PRAMIN (`:255-258`) and by v16's 100%-landing result —
  but it is **not implemented and not tested**.

So: the echo-chamber *finding* rests on measured notes (supported); the *explanation* (block-window
law) and the *cure* (PRAMIN routing) rest on inference and remain open.

### A.4 CUDA / NVML / benchmark numbers — the three blunt questions

1. **Has a CUDA kernel ever run on this card? NO.**
   - `docs/v100/cuda-build-bench.md:3`: "build COMPLETE + verified; CPU control banked;
     **driver-blocked** on cuda:0 runs". `:90`: "Device-side verification (`devicequery`, real
     `cuda:0`) pending driver." `:491`: §5.2 "CUDA cuda:0 results — TABLE SKELETON … (fill on
     run)" — empty. `:714-716`: devicequery smoke / ECC capture / model-load measurement all
     unchecked `[ ]`.
   - Prepared tooling exists with **no run record**: `bench/deviceq.cu` (1,607 B),
     `bench/saxpy.cu` (3,771 B); `/root/b60/devicequery` referenced only as a future capture
     (`cuda-build-bench.md:577`).
   - Repo-wide search for execution transcripts (`reports/`, `evidence/`, `bench/`, all file
     types): no `nvidia-smi` output showing a device, no CUDA output, no devicequery result.
     The only `nvidia-smi` strings in evidence are command lists / a docs search-index hit
     (`evidence/video-audit/audit2.out:176-177`, `audit4.out:22`) — unrelated to the V100.
     `[AUDIT-VERIFIED]`
2. **Has NVML ever enumerated it? NO.**
   - `FACTS.md:339-344`: "`bringup=7 runtime_engines=1 compat_chardev_major=1`: engines arm, stock
     major-195 nodes register … but the session node also returns errno 95 and `nvidia-smi -L`
     reports **'No devices found'** … no configuration reaches NVML on this card today."
   - `docs/audit/2026-12-21-claims-audit.md:152-154` (independent re-verification): NVML device —
     none; `clinfo` enumerates no NVIDIA platform with `nvidia_rs` loaded.
   - No ACR-off/skip parameter exists among all 92 module params (`FACTS.md:342-343`;
     `arm64-nvidia-bringup.md:59-61`).
3. **Is there ONE benchmark number from this card? NO — zero.**
   - `FACTS.md:276-277`: "we have **never** put real load on this card, so **no sustained-load
     number exists yet at all**."
   - `FACTS.md:519-521`: the card "has never run under load (no driver → no NVML → no clock or
     temperature ever reported from it)".
   - `claims-audit.md:155-159`: "Any benchmark t/s from this card: none exist. §5.1/§5.1b are
     **CPU controls**; §5.2 is an empty skeleton."
   - Numbers that *look* like card numbers and are not: 1018 GB/s D2D = external upstream V100
     measurement, **never reproduced on this card** (`claims-audit.md:161-171` — also flags the
     bare word "measured" at `cuda-build-bench.md:373,550,630` as misleading); UM780's 1380 MHz SM
     / 1107 MHz mem clocks = a **different, same-model card** (`FACTS.md:446-451,519-523`);
     all t/s figures in the repo are CPU-side (e.g. `FACTS.md:187-189`: pp512 37.2 / tg128 11.31).
   - Card-derived measurements that DO exist (not benchmarks): idle temp 52–53 °C (BAR0
     `0x020460`, `arm64-nvidia-bringup.md:70`), stepping regs, `LnkSta` 8 GT/s ×4, BAR1 size,
     ACR timing ~4.3 s vs healthy 17.119 ms.

### A.5 What it would actually take to reach a CUDA run

Path (all downstream stages are gated by the first):

1. **Stage-8 ACR completion** — the single gate. Candidate routes on record, none implemented:
   (a) implement the PRAMIN-routing fix for `map_slot`/verify pattern writes + `invalidate_bar`
   batches (`load-path-audit.md:261-265`) — the surviving candidate; (b) diag-v9-style BAR1
   substitution of window data traffic during bring-up (`:91-93`); (c) run the outstanding v22
   discriminator, then a BAR1 marker scan to pin the aperture translation law if (a)/(b) stall.
2. PMU bring-up → GR → session open (all currently `STAGE_NOT_RUN`/errno 95 behind the gate).
3. Device-side verification that is already staged but never run: `devicequery` smoke, then the
   bench ladder (`/root/b60/bench-cuda-v100.sh`, preflight included) **behind the correctness
   gate** (CHECK-1..5, `cuda-build-bench.md` §4; run-sheet P0, `bench/perf-window-run-sheet.md`).

Outside software control — honest accounting:

- **Nothing proven.** No artifact identifies an ACR/PRI-permission or firmware blocker on the
  nvdriver path; the task's "firmware/ACR/PRI permissions" hypothesis finds **zero support** in
  the repo (stated plainly so nobody repeats it as fact).
- Platform-side behaviors that constrain but do not forbid progress: the top ~243 MiB of the BAR1
  window aliases to host RAM (`7f0cd0000-7ffffffff reserved`, `load-path-audit.md:19-22`) —
  worked around in software by low placement (v7/v8); whether the BAR2 aperture's block-window
  behavior is reprogrammable at all is **untested** (could be software-fixable, could be
  firmware-fixed — unknown).
- The stock NVIDIA path is structurally dead on this host (RM has no platform table for the CIX
  root complex: `vendor ID 0x1f6c` → `RmInitAdapter failed! (0x24:0x72:1603)`, deterministic ×4,
  `FACTS.md:392-398`) — outside our control, which is precisely why `nvidia_rs` is the path.

---

## PART B — Strata → llama.cpp backports

### B.1 Series inventory — `patches/strata/series/` (8 files, 87,896 B total)

All checks below `[AUDIT-VERIFIED]` this session unless noted. Format per file: `From <sha>` /
`From:` / `Date:` / `Subject: [PATCH n/8]` / body / diffstat / diff / `-- ` trailer
(git 2.56.0.windows.4). Author on all 8: `um780-agent <agent@um780.local>`, dated 2026-12-20.

| # | File (bytes) | From SHA | Subject (abridged) | Diffstat | R-item |
|---|---|---|---|---|---|
| 0001 | `0001-common-Strata-derived-CPU-pool-sizing-placement-poli.patch` (29,840) | `742e0d80c0bc12e88718ef9fc940f6546e340b77` | common: Strata-derived CPU pool sizing/placement policy (R1+R7+R6) | 3 files, +539 (`common/arg.cpp`, `common/common.cpp`, `common/common.h`) | **R1+R7+R6** |
| 0002 | `0002-tools-py-KV-cache-type-quality-gate-R5-methodology-a.patch` (13,738) | `1277ba732b9049a95a64378b6a2520ea1d6e09ca` | tools/py: KV-cache-type quality gate (R5 methodology adoption) | 1 file, +274 (new `tools/py/kv_quality_gate.py`) | **R5** (methodology only) |
| 0003 | `0003-common-fix-COM_INFO-COM_INF-macro-family-in-this-tre.patch` (1,538) | `8eaa893095becb08dbc1470cef43a72ecad851f8` | common: fix COM_INFO → COM_INF | 1 file, +2/−2 (`common/common.cpp`) | build fix (enables 0001) |
| 0004 | `0004-common-fix-mojibake-pwsh-5.1-ANSI-script-reading-em-.patch` (5,497) | `73b6ffb44ac325d5e2afdd1cb771c381faadc45f` | common: fix mojibake + pin-host fmt arg | 1 file, +9/−9 (`common/common.cpp`) | build fix (enables 0001) |
| 0005 | `0005-common-cost-model-driven-speculative-depth-choice-R2.patch` (18,220) | `f5ef60bea520ed2e1adc5b2dbeb550f5ed9ee506` | common: cost-model-driven speculative depth choice (R2) | 4 files, +274/−2 (`common/CMakeLists.txt`, new `spec_cost.cpp`, new `spec_cost.hpp`, `speculative.cpp`) | **R2** |
| 0006 | `0006-common-capacity-cluster-classification-for-the-pool-.patch` (10,729) | `499cd86e8a42cc359df4e008e2e73ef55ade0eb2` | common: capacity-cluster classification (board-gate fix) | 1 file, +70/−23 | R1/R7 board fix |
| 0007 | `0007-common-gap-based-capacity-clustering-2-tolerance-spl.patch` (5,441) | `73af05c8703a1793c7ee02007db506851cec9617` | common: gap-based capacity clustering | 1 file, +28/−27 | R1/R7 board fix |
| 0008 | `0008-common-correct-the-calibration-comment-five-capacity.patch` (2,893) | `249fd1f82c7b129397334e5e3ccab66487757709` | common: correct the calibration comment | 1 file, +12/−10 | R2 comment fix |

Diffstats match `docs/audit/2026-12-21-claims-audit.md:187-196` and
`docs/llama-cpp/strata-portability.md:157-166` exactly.

### B.2 Well-formedness, order, self-consistency

- **Git-format structure:** all 8 have `From:`/`Date:`/`Subject: [PATCH n/8]`/diffstat/`-- `
  trailer. `[AUDIT-VERIFIED]`
- **Ordering:** series order 0001→0008 equals git oldest→newest on
  `8c0c0a61a..feat/strata-backport` (verified via `rev-list --reverse`). `[AUDIT-VERIFIED]`
- **SHA fidelity:** every `From:` line equals the real commit SHA; and via byte-transparent
  `git patch-id --stable` comparison, **all 8 patch files are patch-id-identical to their
  commits** (the only delta vs a fresh `format-patch -1` is the `[PATCH n/8]` series prefix in the
  Subject — +4 bytes each). ⚠️ Method note: an initial PowerShell-piped comparison falsely showed
  5/8 mismatches; that was a pipeline encoding artifact, disproved by cmd-redirection
  byte-comparison. The files are faithful. `[AUDIT-VERIFIED]`
- **Applyability:** the full series applies cleanly in order onto base `8c0c0a61a`
  (`git apply --cached` chain on a throwaway index, 8/8 success, zero errors). `[AUDIT-VERIFIED]`
- **Self-consistency with target tree:** modified files all exist at base (`common/common.cpp`,
  `common/arg.cpp`, `common/common.h`, `common/CMakeLists.txt`, `common/speculative.cpp` —
  `ls-tree` verified); 3 files are creations (`tools/py/kv_quality_gate.py`,
  `common/spec_cost.cpp`, `common/spec_cost.hpp` — `new file mode` in the diffs; `tools/py/` did
  not exist at base). `[AUDIT-VERIFIED]`

### B.3 Cross-checks: tip, fork, reference clone

- **Claimed tip `249fd1f82`: EXISTS.** `git rev-parse feat/strata-backport` →
  `249fd1f82c7b129397334e5e3ccab66487757709` (full SHA, verbatim from tool output). The local
  remote-tracking ref `forkgh/feat/strata-backport` resolves to the same SHA.
- **Live network check WAS possible:** `git ls-remote` to
  `https://github.com/Yonneh0/llamap.cpp.git` succeeded and returned
  `249fd1f82c7b129397334e5e3ccab66487757709	refs/heads/feat/strata-backport` — i.e. the fork
  remote tip equals the local tip. The 8 patch SHAs are ancestors of that tip on the same branch,
  so all 8 exist on the fork as well.
- **All 8 SHAs are real commits** in `C:\Projects\llama\llama.cpp` (clone with `origin` =
  ggml-org/llama.cpp, `forkgh` = Yonneh0/llamap.cpp): verified by `rev-list`, full-SHA match to
  the `From:` lines, and patch-id match (B.2). They are llama.cpp commits — they do **not** and
  need not exist in the Strata tree.
- **`reference/strata`:** real clone of `https://github.com/Niko1221/Strata`, **12,696 commits**
  (≈ the claimed 12.7k), HEAD = `1503ce9f3b2b175c7b1feb74c1f2dd5cf58656e2` (2026-12-19) — exactly
  the provenance commit cited in patches 0001/0002/0005 ("Strata commit 1503ce9f"). The cited
  Strata sources exist at that commit with matching content:
  `engine/include/strata/kernels/cpu/pool_plan.hpp` (333 lines; cited range 26–146 valid),
  `engine/src/spec/controller.cpp` (lines 8–18 = `CostModel::step_ms`, as cited),
  `engine/tests/qwen4/kv/kvq4_report.py`. `[AUDIT-VERIFIED]`
- **Doc consistency:** `strata-portability.md:157` now reads "8 commits, tip `249fd1f82`" —
  consistent with the branch. The claims-audit's finding (c) (doc said 7, branch had 8) is
  resolved in the current tree. The claims-audit item (e) ("`patches/strata/` does not exist yet"
  + export command) is **stale**: the series was exported and committed in the same commit
  (`364a31b`, 2026-12-21 00:47) that added the audit file.

### B.4 R-items: what they are, patch mapping, tested/benchmarked status

Definitions from `docs/llama-cpp/strata-portability.md` §1 (master table, lines 38–48) and §2:

- **R1** — CPU pool worker-count policy (cap 32, core reserve, hybrid P/E rule, cgroup clamp,
  warn-never-force; Strata `pool_plan.hpp`). Verdict: PORT (policy).
- **R2** — MoE-aware speculative cost model (`controller.cpp` 73 lines: `step_ms` + `choose()`
  with min-gain off-switch). Verdict: PORT (2nd candidate).
- **R5** — KV k8v4 ladder + host-authoritative KV streaming. Verdict: **NO PORT** (ladder already
  in-tree as `-ctk/-ctv`); only the KL-vs-fp16 quality-gate **methodology** adopted.
- **R6** — host-thread pinning; Strata's 1.35× claim is x86+GPU-doorbell context; expected 0–10%
  here. Rides along inside the R1 patch.
- **R7** — `sched_getaffinity` ∩ topology ∩ capacity auto-derivation of the worker mask +
  placement ("make t8-best automatic"). Verdict: PORT.
- (R4 = expert-cache budget, R8 = `--spec-min-p`: explicitly **not ported**, §3 ¶2.)

Patch → R-item mapping: 0001 → R1+R7+R6; 0002 → R5 (methodology only); 0003/0004 → build fixes
for 0001; 0005 → R2; 0006/0007 → board-gate fixes to the R1/R7 classification (Strata's binary
P/E rule invalid on this 4-tier ARM SoC; replaced with capacity-gap clustering); 0008 → R2
calibration comment.

**Tested / Benchmarked per R-item** (the operative question):

| R-item | Tested? | Benchmarked? | Exact evidence |
|---|---|---|---|
| R1+R7+R6 (0001, 0006, 0007) | **Functionally yes, on-board** — clean build (gcc 12.2, explicit arch flags); policy behavior verified: pool = 8 workers on CPUs {0,1,6,7,8,9,10,11}, main pinned to CPU 2, placement line printed once, `--pool-cores`/`-t` honored, over-config warns-never-forces. Correctness gate: MiniCPM5-1B `-ngl 0`, greedy seed 42, two runs byte-identical, no crash — **but "raw transcript not archived"**. | **NO** | `strata-portability.md:170-173` (§5.2); `:174` "NOT verified: any performance claim (no board window yet)"; `bench/perf-window-run-sheet.md:9` "Nothing in the Strata backport has been benchmarked on this box"; `:120` "code present, unmeasured" |
| R2 (0005, 0008) | **NO runtime test** — "R2 at runtime (env unset by default → passthrough, by design)" (`:174`). Build compiled. Two latent defects on record: zero-initialized ratio arrays make a minimally-calibrated controller silently dead (S1-B, `common/spec_cost.hpp:41,45`); `choose()` wired only into the DFlash2 path, never MTP (S1-C) — `claims-audit.md:204-207`, `docs/llama-cpp/known-issues.md:7-15`. | **NO** — calibration (`LLAMA_SPEC_COST_*`) and gain measurement are open items (`strata-portability.md:179`) | same as left |
| R5 (0002) | **NO** — the gate script exists but has never been run: "run `tools/py/kv_quality_gate.py` for any `-ctk/-ctv` arm" is an open item (`:180`). | **NO** | same as left |

Repo-wide grep `[AUDIT-VERIFIED]`: `pool-cores|pin-host|spec_cost|SPEC_COST|kv_quality_gate`
matches only `bench/perf-window-run-sheet.md` (planned arms), the two audits,
`docs/llama-cpp/known-issues.md`, `docs/llama-cpp/strata-portability.md`, and the patch files
themselves. **No `evidence/` or `reports/` file mentions the backport build at all; no llama-bench
output, no tg/pp tables, no t/s number attributable to any R-item exists anywhere in the repo.**
The splice scripts named in the claims-audit (`_tmp/splice-strata*.ps1`) no longer exist on disk.

What *does* exist as evidence of life: the board build binary
(`/root/b60/build-strata/bin/llama-cli`, verified present by
`docs/audit/2026-12-20-msr1-docs-code-audit.md:122` — board-side, not in-repo) and the prose
correctness-gate description (`strata-portability.md:173`). The gate transcript is **not archived**
(`claims-audit.md:228-229`).

### B.5 Other patch directories — short inventory

| Dir | Contents | Well-formed? |
|---|---|---|
| `patches/llama-fork/series/` | 13 patches `0001–0013` (2,334 / 5,235 / 23,104 / 6,520 / 954 / 4,047 / 5,285 / 4,325 / 7,635 / 9,807 / 2,398 / 6,333 / 2,311 B) + `TIP_feat-b60-cap.txt` (41 B, contains `c897a7270c691e6bf5bd9f7097ba684dcb2ed96c` = the `From:` SHA of 0013) + `README.md` (842 B) | Yes — all 13 have `From:`/trailer/diffstat `[AUDIT-VERIFIED]`. README: canonical state is the fork, "verified live 2026-12-20 (`git ls-remote`)", branch tips listed (b60-cap `c897a7270`, b60-eff `bea2fad7d`, b60-eff-t6a `5c62e8b56`, gguf-sampling-defaults `e317985b`, review-hardening `fb18d220`, spec-suffix-graft `84fd33d0`, master `a9f1d81e`). |
| `patches/msr1/` | 7 patches `0001–0007` (6,178 / 24,334 / 21,543 / 2,368 / 38,748 / 10,720 / 1,743 B) + `README.md` (4,029 B) + `branch/` (7 conversion-script files) + `branch2/` (5 files) + `history/` (6 entries incl. 2 tarballs) | Patches present and numbered; **two dangling pointers**: README's table lists 0008–0014 and points to `patches/seppia/series\0001..0011`, but neither 0008–0014 in this dir nor a `seppia/series/` dir exists (seppia/ holds one .md). `FACTS.md:209` ("patches/msr1/ (0001–0007 … + 0008–0014 on 79513e8fb)") is likewise inconsistent with the dir contents. README also documents the two-bases design (0001–0007 on the MS-R1 conversion base; 0008–0014 on llama.cpp `79513e8fb` — `git am` each group separately). |
| `patches/platform/` | 4 patches `0001–0004` (2,657 / 6,188 / 2,178 / 2,467 B; kleidiai/ARM line) + `README.md` (1,886 B) + `b60/` (2 patches: `0001-sycl-per-device-graph-capture.patch` 2,392 B — pushed-state T6b; `0002-sycl-op-prof-diagnostic.patch` 4,535 B — **diagnostic only, explicitly NOT pushed**) | Yes per README provenance notes (final-as-of 2026-12-19, from pushed `feat/b60-eff` tip `bea2fad7d`). |
| `patches/seppia/` | `R9-B60-Qwen4-optimization.md` only (9,394 B) | Not a patch series — a notes/report doc. The `series\` it is referenced by (msr1 README) is missing (see above). |

---

## What must happen next (numbered, per workstream)

**V100 (to reach any CUDA number):**
1. Run/record the outstanding **v22** discriminator (root-PDE-slot PRAMIN re-read after the
   v2-bit rewrite, note `4232005b`) — defined at `load-path-audit.md:250-253`, no result on disk.
2. Implement and test the **surviving fix candidate**: route `map_slot`/verify pattern writes and
   data through the PRAMIN window with `invalidate_bar` batches (`load-path-audit.md:261-265`);
   fallback: BAR1 substitution of window traffic during bring-up (`:91-93`). Expect a board reboot
   between runs (stuck-refcount class, `upstream-issue-stuck-refcount.md`).
3. If the aperture law still blocks: BAR1 marker scan to pin the actual translation law (v13-style),
   then decide program-the-aperture vs keep-routing-around.
4. Only after stage 8 completes: PMU/GR/session; then `devicequery` smoke → NVML enumeration →
   the prepared bench ladder **behind** correctness gate CHECK-1..5; record clocks/temp/power with
   every row (standing rule, `FACTS.md:289-290`).
5. Upstream-facing: the two independent defects are documented and report-ready — load/unload
   `0x65` asymmetry (`acr_unload.rs:696-706` vs load path; `upstream-issue-stuck-refcount.md:105-109`)
   and the failed-open refcount leak (`:111-119`). Do **not** repeat the "clean-room" label
   (`FACTS.md:415-424`).

**Strata backports (to become more than code-on-a-branch):**
1. Archive the correctness-gate transcript (currently prose-only, `strata-portability.md:173`;
   `claims-audit.md:228-229`).
2. Fix the two latent defects before any perf window: S1-B zero-init ratio arrays
   (`spec_cost.hpp:41,45` — run-sheet D1 has the required change + post-fix check) and S1-C
   `choose()` DFlash2-only wiring (`known-issues.md`).
3. Execute the perf window per `bench/perf-window-run-sheet.md` (arms t4-top / t8-band / t12-all /
   explicit `--pool-cores` × `--pin-host on/off`; R2 on-board calibration then gain measurement;
   R5 gate run before any `-ctk/-ctv` number enters a table). Only `bq`-valid runs are citable
   (`run-sheet:7-8`).
4. Update the run sheet's stale base reference (says `73af05c87` / 7 commits; tip is `249fd1f82` /
   8 — the 8th is comment-only).
5. Resolve the `patches/msr1/README.md` dangling pointers (missing 0008–0014 files; missing
   `patches/seppia/series/`) or correct the README/FACTS to match what is on disk.

---

## Method / caveats

- Read-only audit: `git` queries, file reads, greps. No board contact, no SSH, no writes outside
  this report.
- One self-correction recorded for honesty: an early patch-fidelity check through a PowerShell
  pipeline falsely indicated 5/8 patch files diverged from their commits; byte-transparent
  (cmd-redirected) comparison showed all 8 are patch-id-identical. The pipeline artifact, not the
  files, was wrong.
- The echo-chamber *finding*, the exclusion *table*, and the absence of CUDA/NVML/benchmark data are
  each backed by the specific artifacts cited above; the aperture *mechanism* and the PRAMIN-routing
  *fix* are explicitly labeled inference/proposal wherever they appear.
