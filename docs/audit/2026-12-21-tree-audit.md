<!-- legacy-paths -->
> **Path citations in this file are not trustworthy.** Point-in-time audit record: several targets it names were never valid in this repo (no `lan.md`, no `scripts/`, no `_ref/` or `pstore/` here) - they were written against an assumed layout and none were verified. The instrument reports them as `legacy-declared`, so they stay visible. Disposition of every finding is in `docs/meta/consolidation-2026-12-21.md`.
<!-- STATUS 2026-12-21: findings verified and acted on. Disposition of every item, including the errors found in this very file, is in ../meta/consolidation-2026-12-21.md. Several "does not exist" statements here are now stale (patches/strata/, mali-thermal-gate.sh, the deleted temp trees). Do not re-run this audit; read the consolidation record. -->

# Tree audit — 2026-12-21 (pre-consolidation)

Scope: `C:\Projects\MS-R1` file/doc tree + the inbound pointers from `C:\Projects\docs\hardware\R1.md`.
Method: `Get-ChildItem -Recurse -Force`, `Get-FileHash`, `git ls-files`, regex link/backtick extraction over
119 repo markdown files (excluding `ref/`, `reference/strata|q3-research/`, `nvdriver-msr1/`,
`minisforum-docs/` internals). Every finding below was verified on disk; byte counts are exact.
This file is the only artifact written by this audit.

Repo state at audit time: 460 tracked files; untracked top-level dirs: `_msr1-quarantine-2026-12-20/`,
`_scratch/`, `_tmp/`, `minisforum-docs/`, `nvdriver-msr1/`, `v100-research/`; `ref/` + `reference/*` ignored.

---

## 1. Broken / wrong cross-references

Status key: **missing** = target exists nowhere · **moved** = renamed/relocated · **wrong-case** = historical
UPPERCASE name vs lowercase actual · **wrong-base** = path resolves against repo root but the file lives
under an untracked clone inside the repo · **outside-repo** = board-side/fleet-doc target (not a defect).

### 1a. `C:\Projects\docs\hardware\R1.md` → pointers into this repo (resolve from `C:\Projects\docs\hardware\`)

| Containing file:line | Target as written | Status | Correct current target |
|---|---|---|---|
| R1.md:21 | `[lan.md](lan.md)` | missing (resolves to `hardware\lan.md`) | `../lan.md` → `C:\Projects\docs\lan.md` |
| R1.md:22 | `[lan.md](lan.md)` | missing | `../lan.md` |
| R1.md:29 | `[lan.md](lan.md)` | missing | `../lan.md` |
| R1.md:43 | `[lan.md](lan.md)` | missing | `../lan.md` |
| R1.md:130 | `[lan.md](lan.md)` | missing | `../lan.md` |
| R1.md:85 | `[MS-R1/docs/03-recovery-runbook.md](../../MS-R1/docs/03-recovery-runbook.md)` | moved | `../../MS-R1/docs/platform/recovery-runbook.md` |
| R1.md:142 | `[MS-R1/docs/06-known-issues.md](../../MS-R1/docs/06-known-issues.md)` | moved | `../../MS-R1/docs/platform/known-issues.md` |
| R1.md:157 | prose `MS-R1/bench staging/dp/pstore-oops-dec18.txt` | moved | `MS-R1/evidence/pstore/pstore-oops-dec18.txt` |
| R1.md:45 | `../../MS-R1/README.md` | OK | — |
| R1.md:166,176,182 | `MS-R1/docs/platform/forensics/`, `MS-R1/bench/mali-tzgt-shim/`, `MS-R1/docs/platform/upstream-cix-mali.md` | OK | — |

### 1b. README.md / FACTS.md factual drift (not links, but wrong pointers-as-claims)

| Containing file:line | Target as written | Status | Correct value |
|---|---|---|---|
| README.md:97-98 | "cloned locally at `C:\Projects\minisforum-docs\MS-R1-Docs`" | wrong path | actual: `C:\Projects\MS-R1\minisforum-docs\MS-R1-Docs` (inside repo, untracked, has own `.git`) |
| README.md:60 | `ref/` "⚠ 21.9 GB" | stale size | actual 65,831,678,784 B = 61.3 GiB (80 files) |
| FACTS.md:144-145 | "`ref/` vendor corpus … 21.9 GB" | stale size | same as above |
| README.md:39 | "11 AUDITs" | wrong count | 10 on disk (`AUDIT-1,2,4,5,6,7,8,9,10,11`; **no AUDIT-3 exists**) |
| FACTS.md:475 | "11 AUDITs" | wrong count | 10 (same) |
| FACTS.md:500 | quarantine "outside repo: `C:\Projects\_msr1-quarantine-2026-12-20\`" | wrong location | actual: `C:\Projects\MS-R1\_msr1-quarantine-2026-12-20\` (INSIDE repo, untracked, 35.7 GB) |
| docs/meta/migration-2026-12-20.md:72 | same "outside the repo" claim | wrong location | same correction |
| .gitignore:16 | `!reference/README.mdREADME.md)` | dead typo | line 18 `!reference/README.md` is the live rule; delete line 16 |

### 1c. Wrong-base pointers — files cited repo-root-relative that actually live in the `nvdriver-msr1/` clone

All of these resolve to nothing at repo root; the real file is `nvdriver-msr1/nvdriver/…` (untracked clone,
668 MB, own `.git`). Fix = prefix `nvdriver-msr1/nvdriver/` (or move the cited artifacts into `reports/`).

| Containing file:line | Target as written | Real location |
|---|---|---|
| FACTS.md:278; docs/v100/arm64-nvidia-bringup.md:231; driver-adapt.md:27; upstream-issue-stuck-refcount.md:52 | `reports/hardware-first-open-b3-20261120T074603Z.json` | `nvdriver-msr1/nvdriver/reports/hardware-first-open-b3-20261120T074603Z.json` |
| FACTS.md:316; arm64-nvidia-bringup.md:88; upstream-issue-stuck-refcount.md:76; reports/acr-mmiotrace-20261220.md:201 | `b3-bar0.txt` | `nvdriver-msr1/nvdriver/reports/original-mmiotrace-b3-first/b3-bar0.txt` |
| arm64-nvidia-bringup.md:106,230; driver-adapt.md:26; reports/acr-2201-run-20261220.md:55 | `reports/original-mmiotrace-b3-first/b3-bar0.txt` | same, under `nvdriver-msr1/nvdriver/` |
| arm64-nvidia-bringup.md:232; driver-adapt.md:28 | `reports/gv100-firmware-pack.json` | `nvdriver-msr1/nvdriver/reports/gv100-firmware-pack.json` |
| docs/audit/2026-12-20-msr1-docs-code-audit.md:108; arm64-nvidia-bringup.md:230; driver-adapt.md:26 | `reports/original-trace-b3-segment-map.json` | `nvdriver-msr1/nvdriver/reports/original-trace-b3-segment-map.json` |
| FACTS.md:401 | `reports/nvidia-580-artificial-restrictions-rea.md` | `nvdriver-msr1/nvdriver/reports/nvidia-580-artificial-restrictions-rea.md` |
| docs/v100/upstream-issue-stuck-refcount.md:141 | `reports/gpu-acr-bootstrap.txt` | `nvdriver-msr1/nvdriver/reports/gpu-acr-bootstrap.txt` |
| docs/audit/2026-12-20-load-path-audit.md:90 | `reports/gpu-acr-bootstrap-rea/` | `nvdriver-msr1/nvdriver/reports/gpu-acr-bootstrap-rea/` |
| arm64-nvidia-bringup.md:72,87 | `tools/extract_gv100_firmware.py` | `nvdriver-msr1/nvdriver/tools/extract_gv100_firmware.py` |
| arm64-nvidia-bringup.md:207; acr-mmiotrace-20261220.md:289 | `tools/run_hardware_first_open.py` | `nvdriver-msr1/nvdriver/tools/run_hardware_first_open.py` |
| reports/v100-sec2-mmiosnap-findings.md:22 | `tools/analyze_acr_bootstrap.py` | `nvdriver-msr1/nvdriver/tools/analyze_acr_bootstrap.py` |
| docs/v100/upstream-issue-stuck-refcount.md:136; firmware/FLASH-HISTORY.md:172 | `GPU_BRINGUP_GUIDE.md` | `nvdriver-msr1/nvdriver/docs/GPU_BRINGUP_GUIDE.md` |
| docs/v100/enable-options.md:76 | `scripts/extract/ifr.py` | `reference/q3-research/edk2-cix-sky1/scripts/extract/ifr.py` |

### 1d. Missing artifacts — cited scripts/files that exist nowhere in the tree

| Containing file:line | Target as written | Status | Note |
|---|---|---|---|
| bench/perf-window-run-sheet.md:88; docs/audit/2026-12-20-msr1-docs-code-audit.md:7,130 | `bench-cuda-v100.sh` | missing | never created / deleted untracked |
| docs/audit/…docs-audit.md:7,128; docs/v100/cuda-build-bench.md:258 | `pcie-tunables.sh` | missing | |
| docs/audit/…docs-audit.md:7,129,130 | `v100-correctness-gate.sh` | missing | |
| docs/audit/…docs-audit.md:7,131,212 | `ngl-ramp-35b.sh` | missing | |
| docs/audit/…docs-audit.md:7 | `load-probe.sh`, `ggparse.py` | missing | |
| docs/pcie/bifurcation.md:5,6,198 | `scripts/dtb_dump.py`, `scripts/dtb_pcie_summary.py` | missing | no `scripts/` dir exists at repo root |
| docs/b60/CAPSTONE-RUNBOOK.md:429 | `scripts/moe-cache-tune.py` | missing | |
| docs/b60/CAPSTONE-RUNBOOK.md:78; T6a-IMPL.md:6,34 | `scratch/t6a-v1.diff` | missing | `scratch/` deleted in migration |
| docs/b60/REPORT.md:72 | `perf-raw-impl3.txt` | missing | |
| reports/stage3b-runtime-failure-20261220.md:78 | `stage3b_check.sh`, `stage3b-analysis.txt`, `stage3b-state.txt` | missing | report cites its own evidence; none kept |
| docs/llama-cpp/qwen4-gate.md:43,45 | `gate-report.txt`, `gate-logs/`, `gate-needle/` | missing | gate outputs not archived |

### 1e. Stale / wrong-name pointers (doc renamed, citation not updated)

| Containing file:line | Target as written | Status | Correct current target |
|---|---|---|---|
| docs/b60/CAPSTONE-RUNBOOK.md:5 | `RANKED-BURN-DOWN.md` | moved/wrong-name | `docs/b60/audit/RANKED-BACKPORTS.md` |
| docs/v100/heymeco-field-report-draft.md:95; package-ready-checklist.md:64 | `CRASH-FORENSICS-2026-12-19.md` | wrong-name | `docs/v100/maintainer-package/crash-forensics.md` |
| docs/platform/forensics/dec18-ramoops.md:18,182 | `VIDEO-STACK-AUDIT.md` | moved (pre-migration name) | `docs/platform/video-stack.md` |
| docs/firmware/firmware-menu-diff.md:3; docs/v100/armbian-session-pack.md:5,32; q3-kernel-paths.md:414 | `V100-Q3-PLAYBOOK.md` | wrong-case + bare | `docs/v100/q3-playbook.md` |
| firmware-menu-diff.md:103; mali-kbase.md:224; dec18-ramoops.md:5; forensics/mali-kbase-blacklist-audit-2026-12-20.md:116; package-ready-checklist.md:72 | `OOPS-DECODE-DEC20.md` | wrong-case + bare | `docs/platform/forensics/oops-decode-dec20.md` |
| docs/pcie/bifurcation-impl.md:85; migration-2026-12-20.md:14 | `FIRMWARE-MENU-DIFF.md` | wrong-case + bare | `docs/firmware/firmware-menu-diff.md` |
| armbian-session-pack.md:5,32; q3-playbook.md:19 | `FLASH-EVENT-2026-12-19.md` | wrong-case + bare | `firmware/FLASH-HISTORY.md` |
| docs/meta/migration-2026-12-20.md:11 | `docs/03-recovery-runbook.md` / `06-known-issues.md` | moved (historical, in old→new table) | fine as history; only R1.md:85,142 still link them live (see 1a) |
| FACTS.md:497 | `ABI-GUARD-6610.md` | missing (documented) | never committed; migration doc records the loss — keep the note, no file to fix |

### 1f. Bare-name ambiguity class (summary — ~40 instances)

`docs/audit/2026-12-20-msr1-docs-code-audit.md` and `docs/audit/2026-12-20-attribution-census.md` cite
sibling docs by bare filename only (`gap-analysis.md`, `q3-playbook.md`, `enable-options.md`,
`driver-plan.md`, `REPORT.md`, `known-issues.md`, `mali-kbase.md`, …). None resolve from repo root or
from `docs/audit/`; they are guessable but not linked. `known-issues.md` is actively ambiguous — two
files carry that name (§3c). Fix: give every citation a repo-relative path.

### 1g. Vendored file

`docs/v100/_ref/open_gpu_README.md:127` links `SECURITY.md` — missing, but this is a vendored copy of
NVIDIA's open-gpu-kernel-modules README; not our doc, leave as-is (or note in `_ref/SOURCES.md`).

**Clean results:** every markdown link inside the repo's own docs resolves except 1g above; README.md and
FACTS.md contain no broken links — their defects are factual drift (1b) and wrong-base citations (1c).

---

## 2. Temporary / scratch residue

| Item | Size (exact) | Git-tracked? | Cited by docs? | Re-creatable from | Recommendation |
|---|---|---|---|---|---|
| `_tmp/` (17 files) | 60,430 B | no (untracked) | 1 indirect (attribution-census.md:45 notes it was skipped; wrap-msg.txt says repair tooling parked here) | commit drafts: work already landed in git | **DELETE** 12 commit-message drafts (`audit-msg`, `cm-audit`, `cm-diag-v4`, `cm-diag-v4b`, `cm-healthy-timing`, `fix-msg`, `msg-artifacts`, `msg-attribution`, `msg-audit`, `r2-msg`, `v912`, `wrap-msg`) + `debug-runs.py` + `splice-strata.ps1` (29,251 B) + `splice-strata-r2.ps1` (4,157 B) — one-shot apply scripts for external `C:\Projects\llama\llama.cpp`, work landed. **RESOLVE** `repair-mojibake.py` (2,163 B) + `mojibake-log.txt` (10,126 B): tracked `tools/repair-mojibake.py` (3,272 B, 80 lines) already exists and diverges (55-line `_tmp` copy) — keep one, delete the other. |
| `_scratch/` (30 files) | 80,953,127 B | no | **none** | blobs: `firmware/r1-spi-backup.bin` (factory), `firmware/ms-r1_2026Q3.bin` (Q3), `ref/extract/…20260429…bin` (0429) | **DELETE.** 3 blobs = 79,809,653 B (blob_factory 26,180,833 / blob_0429 26,189,823 / blob_q3 27,438,997), re-extractable. 9 `fw*.py` scripts: 4 import `C:\Projects\MS-R1\staging\nvidia\_research\edk2-cix-sky1\scripts\extract` — **path deleted in the 2026-12-20 migration; scripts cannot run** (live copy now `reference/q3-research/edk2-cix-sky1/scripts/extract/`). JSON/txt reports (fwattr-report 349,811 B, fwfinal-report 229,917 B, fwsetup-report 127,472 B, pool2_*, setuppool_*) are the working data behind `docs/firmware/firmware-menu-diff.md`; the doc stands alone and cites `reference/q3-research`, not `_scratch`. `fwattr-err.txt` = 0 B. If the maintainer wants the menu-diff reproduction recipe preserved, fix the import path on `fwscan.py`/`fwsetup.py`/`fwfinal.py` and move those 3 to `firmware/tools/`; otherwise delete all. |
| `bench/__pycache__/` | 7,226 B (1 file) | ignored (`__pycache__/` in .gitignore) | no | regenerates from `bench/crc-delta.py` | **DELETE** |
| `docs/b60/audit/_tmp_llama_arch.cpp` | 122,936 B | yes | no | llama.cpp fork source | **DELETE** — unannotated source snapshot in a docs dir |
| `docs/b60/audit/_tmp_qwen4exp_review.cpp` | 89,345 B | yes | no | llama.cpp fork source | **DELETE** |
| `docs/b60/audit/auditor7-tp/` (5 files) | 1,089,757 B | yes | no | llama.cpp fork source (`-rh` reviewer copies) | **DELETE** |
| `docs/v100/_ref/` (10 files) | ~1.3 MB | yes | yes (q3-playbook.md:15; census:46; docs-audit:7,179) | upstream sources, provenance in `SOURCES.md` | **KEEP** — declared reference material. Dedupe only: `arg_tmp.cpp` ≡ `serve/research/arg.cpp` (MD5 `301BAB190E80E7D76EBB6C570A26F556`, 234,314 B both) — keep one, point the other at it |
| `serve/research/` (20 files) | ~2.8 MB | yes | yes (gap-analysis.md:148; upstream-delta:83; migration:66; repo-qa:58; census:313) | GitHub harvests re-fetchable | **KEEP** (README declares "research harvests"); optionally note re-fetchability |
| `v100-research/` (5 files) | ~305 KB | **no** | **none** | vendor material | **MOVE→ `docs/v100/_ref/v100-research/`** (or delete if superseded): `PciBus.c` 13,484 / `PciBus.h` 14,164 / `upstream-PciOptionRomSupport.c` 24,721 / `V100_7820_fix.pdf` 245,479 / `V100_7820_fix.txt` 23,512. Uncited + untracked = orphan; `_ref/` is the established home |
| `pcie/aer-port/` (12 files) | ~200 KB | yes | yes (q3-kernel-paths.md:295,417,430) | — | **KEEP** — declared in README tree, cited |
| `minisforum-docs/` (54 files) | 1.2 MB | **no** (clone w/ own `.git`) | yes (README:97-98 wrong path; bifurcation:167; community-intel:15,26,39) | re-clone from GitHub | **GITIGNORE in place + fix README.md:97-98 path** (or MOVE→`reference/minisforum-docs/` to join the other ignored clones; then update reference/README.md + the 5 citations) |
| `nvdriver-msr1/` (8,504 files) | 668 MB | **no** (`nvdriver/` clone w/ own `.git` + `msr1-acr-optional.bundle`) | 1 direct (acr-mmiotrace:274) + ~13 wrong-base citations (§1c) | re-clone | **GITIGNORE** (same doctrine as `reference/*`: third-party tree with own history) + fix the §1c citations to the `nvdriver-msr1/nvdriver/` prefix |
| `firmware/*.bin` | ms-r1_2026Q3 8,388,608 / r1-spi-backup 8,388,608 / r1-uefi-factory-entry 2,101,950 | ignored via .gitignore:11-13 ✓ | yes (FLASH-HISTORY, flash-event, README kit list) | vendor sources + anchors in .gitignore | **KEEP as-is** — correctly ignored, anchors documented. `r1-mem-6400.bin` + `r1-memlive.bin` (896 B each) tracked ✓ = our artifacts, keep |
| `_msr1-quarantine-2026-12-20/` (8 files) | 35.7 GB (sdcard 37,501,272,064 B + RESTORE-NOTES 1,030 B + b5-work 5 scripts + audit-3-watch/watch.log 3,082 B) | **no — untracked INSIDE repo** | FACTS:500, migration:70,72 (both misplace it outside), package-ready-checklist:14,76 | sdcard = extraction of `ref/20260419-UpdateNPUSupport/linux-fs-20260429-001.7z` (RESTORE-NOTES: re-extract anytime) | **DELETE per RESTORE-NOTES.txt** ("safe to delete once the repo proves out") after confirming the 7z is intact; or MOVE outside repo to the path FACTS/migration already claim + gitignore. 35.7 GB untracked in-repo is an accidental-`git add -A` / backup hazard either way. b5-work scripts + watch.log = scratch, delete with it |
| `ref/` (80 files) | 65,831,678,784 B (61.3 GiB) | ignored (`ref/`) ✓ | README:60, FACTS:144 (both say 21.9 GB — stale) | vendor downloads | **KEEP**; fix the 21.9 GB figure. Extracted-vs-archive: `MS-R1-2025101202-0003301\MS-R1-2025101202-0003301.img` (37,101,764,608 B) extracted from `MS-R1-2025101202-0003301.7z` (4,461,048,282 B) / `2025101202-0003301 Image.zip` (5,100,279,015 B); `2025101202-0003301 Image\…\linux-fs.sdcard.zst` (5,110,187,240 B) from the same zip; `extract\` 2 BIOS bins (6,288,062 B each) from the BIOS zips. If disk pressure matters, the 37.1 GB `.img` is re-extractable — optional DELETE |
| `reference/` (19,844 files) | 878.9 MB | only `README.md` tracked ✓ | many | re-clone/re-extract | **KEEP.** strata/ 9,891 files 374.3 MB **has .git** (full clone, as documented); q3-research/ 9,949 files 486.6 MB **no .git** (extracted tree — reference/README.md undersells it as "patches + extracts"; it is a full edk2-cix-sky1 tree + cix.config + wdt-Kconfig); firmware-builds/ 3 files 18 MB no .git ✓ |
| `evidence/pstore/fb0-shot.png` | 103 B | yes | FACTS:247, evidence/README.md ("framebuffer probe script + shot") | re-capture on board | **flag** — valid PNG headers but effectively blank (IHDR+empty IDAT+IEND). Cited as evidence; re-capture or annotate as "blank framebuffer" |

---

## 3. Duplication

### 3a. Patch series — SHA256-verified

Canonical series: **`patches/llama-fork/series/` (0001–0013 + TIP)** — README:56 ("final shipped … all
mirrored on the fork") and FACTS §5 agree. 76 patch files total; 16 byte-identical duplicate groups.

**Byte-identical (SHA256 match):**

| Canonical-side file | Redundant copies |
|---|---|
| `patches/seppia/series/0001` … `0007` | ≡ `patches/msr1/0008` … `0014` (7 pairs, byte-identical) |
| `patches/msr1/0001`…`0007` (Qwen4/DFlash2 port) | ≡ `patches/msr1/history/0001-convert-share…`, `0001-qwen4-scope…`, `0001-dflash-honor-the-target…`, `0001-common-make…`, `0001-qwen4-keep-the-DFlash2…`, `0001-dflash-honor-the-draft…`, `0001-qwen4-keep-the-original…` (7 pairs) |
| `patches/msr1/history/0001-spec-dflash2-adaptive…` | ≡ `patches/msr1/history/port-adaptive.patch` ≡ `patches/msr1/history/b60-subset-2026-12-19/0009-spec-dflash2-adaptive…` (triple) |
| `patches/platform/b60/0002-sycl-op-prof-diagnostic.patch` | ≡ `patches/platform/b60/history-2026-12-19/0002-sycl-op-prof-diagnostic.patch` |

**Near-identical (same content, different series-depth in the `Subject:` line):** `llama-fork/series/0001–0011`
vs `seppia/series/0001–0011` differ only in `[PATCH xx/13]` vs `[PATCH xx/11]` (verified on 0001). Combined
with 3a row 1: `llama-fork 0001–0007` ≡ `seppia 0001–0007` ≡ `msr1 0008–0014` in content.

**Superseded snapshots (older, smaller versions of the same patches — not identical, but dead):**
`patches/msr1/history/b60-subset-2026-12-19/0008,0010,0011,0012,0013,0014` (1,996–22,028 B vs current
2,334–23,104 B); `patches/seppia/series/history-2026-12-19/0001–0011`; `patches/platform/b60/history-2026-12-19/0001`
(1,740 B vs current 2,392 B).

**Redundant, delete list (exact):**
- `patches/seppia/series/0001–0011` + `patches/seppia/series/history-2026-12-19/` (stale renumbering; content lives in llama-fork/series and msr1)
- `patches/msr1/0008–0014` (byte-identical to seppia 0001–0007; content-duplicate of llama-fork 0001–0007)
- `patches/msr1/history/` 7 `0001-*` files that byte-duplicate msr1 0001–0007, plus `port-adaptive.patch` (triple-duplicate)
- `patches/msr1/history/b60-subset-2026-12-19/` (superseded snapshot)
- `patches/platform/b60/history-2026-12-19/0002` (byte-duplicate); `…/0001` superseded by current 0001
- **KEEP:** `patches/msr1/0001–0007` + `README.md` (the Qwen4/DFlash2 port archaeology — not in llama-fork series; README:31-36 documents the two bases), `patches/llama-fork/series/` (canonical), `patches/platform/0001–0004` + `b60/0001–0002` current + `README.md`, `patches/seppia/R9-B60-Qwen4-optimization.md` (prose; consider MERGE→`docs/b60/`).
- Link fixes if deleted: `FACTS.md:201-203` (describes msr1 0001–0014 split), `patches/msr1/README.md:29,32,36`, `docs/b60/PUSH-MANIFEST.md:49-51`, `docs/b60/BRIEF.md:23`, `docs/b60/audit/PATCH-READINESS.md:3,38`, `docs/llama-cpp/upstream-delta-2026-12.md:27` — update or annotate as historical.

### 3b. Prose pairs

| Pair | Verdict | Detail |
|---|---|---|
| README "Explored — end states" vs FACTS.md vs `docs/llama-cpp/gap-analysis.md` | **Layered, not duplicated — but drift risk** | README = index/status (15 rabbit-hole rows), FACTS = consolidated facts (§1–11), gap-analysis = working ledger. Headline numbers (tg128 11.31, pp2048 33.69/33.7, pp512 37.2) appear in all three by design; README row 14 and FACTS §5 both point at gap-analysis as master. **One inconsistency:** README row 2 says ECC "already OFF (IEcc/WrLEcc/RdLEcc=0, **DMI confirms**)" while FACTS §4 (lines 149-151) says DMI's ECC field is *unreliable* (reports Single-bit ECC on ECC-less LPDDR5). Fix README row 2 wording — drop "DMI confirms", cite the setup knobs instead. |
| `docs/platform/forensics/oops-decode-dec20.md` (24,014 B) vs `docs/v100/maintainer-package/oops-decode.md` (24,207 B) | **Overlapping — declared duplicate** | The maintainer-package copy self-declares: "This file is the internal evidence copy of `docs/platform/forensics/oops-decode-dec20.md`" + a 3-line banner pointing at `upstream-cix-mali.md` as canonical asks. Identical section structure (§0–§8), 193 B apart = the banner. Drift risk is real (two files, one truth). Acceptable *only* because the maintainer package is a self-contained vendor bundle; recommend keeping forensics/ as canonical and adding a sync-warning line, or replacing the package copy with a pointer if the bundle may grow a manifest. |
| `docs/platform/forensics/crash-2026-12-19.md` (6,306 B) vs `firmware/FLASH-HISTORY.md` (14,977 B) | **Distinct — both justified** | crash-2026 = crash-class forensics (per-boot table, mechanism, dec20 decode, correction of the "second crash class" read). flash-event = raw contemporaneous flash-event log (Q3 flash → deadman parse failure → rollback → 0429 → V100 breakthrough) with its own RESOLUTION sections. They cross-reference rather than duplicate: flash-event:73-75 explicitly delegates the line-cited storm breakdown to crash-2026. Overlap = the dec20 micro-boot storm narrative (~15 lines in flash-event §"Second event (b)" vs crash-2026 "Second crash class") — acceptable summary+pointer. **KEEP both.** |
| `evidence/pstore/console-ramoops-dec20-microboot.txt` (52,848 B) vs `docs/v100/maintainer-package/console-ramoops-dec20-microboot.txt` (52,853 B) | Near-duplicate (5 B apart, different MD5) | package copy for the vendor bundle; same drift-risk pattern as oops-decode. Note only. |
| `serve/research/arg.cpp` vs `docs/v100/_ref/arg_tmp.cpp` | **Identical** (MD5 `301BAB190E80E7D76EBB6C570A26F556`, 234,314 B both) | dedupe: keep `serve/research/arg.cpp` (cited home), make `_ref` a pointer or delete. |

### 3c. Name collision

Two `known-issues.md`: `docs/platform/known-issues.md` (board catalog — canonical per FACTS §10, titled
"# 06 — Known issues" with stale pre-migration numbering) and `docs/llama-cpp/known-issues.md` (fork-side
defects from the 2026-12-20 code audit). Different scopes, confusing same name. Recommend rename
`docs/llama-cpp/known-issues.md` → `fork-known-issues.md` (and fix the "# 06" title in the platform one),
or merge the llama-cpp file into the platform catalog as a section.

---

## 4. Orphans and gaps

### 4a. Docs not referenced from README.md or FACTS.md (stem-match; ref-count = other docs citing them)

Truly unindexed **and** unreferenced anywhere: `docs/audit/2026-12-20-attribution-census.md` (0 refs).
Unindexed but cross-referenced (reachable only by browsing): `docs/audit/2026-12-20-msr1-docs-code-audit.md`
(1); `docs/b60/`: BRIEF (26), CANARY-PROTOCOL (4), GIT-STATE (2), hc-investigation (4), MSR1-BRIEF (2),
REPORT-SKELETON (1), PUSH-MANIFEST (4), spike-c2-result (2), survey-sycl (3), T6a-IMPL (4);
`docs/b60/audit/`: AUDIT-1,2,4,5,6,7,8,10 (0 each), AUDIT-9,11 (1), FIX-0009-0010-oob (2),
FIX-35122-extras-lifetime (1), needle-harness (0), PATCH-AUDIT-02..10 (0–4), PATCH-READINESS (3),
SWEEP-2-ADDITIONAL-WINS (1); `docs/platform/mali-display-path.md` (1 — mali-kbase.md:328);
`docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md` (5);
`docs/v100/upstream-issue-arm64-memcpy-gate.md` (2), `upstream-issue-stuck-refcount.md` (2),
`maintainer-package/crash-forensics.md` (10), `_ref/open_gpu_README.md` (2).

README's tree covers only `docs/b60/{REPORT,CAPSTONE-RUNBOOK}` + "11 AUDITs · PATCH-AUDIT-01..10" by
description; the other ~35 files are invisible from the two index files. Minimal fix: add a
`docs/b60/README.md` shelf index (or extend README's tree) and index `docs/audit/`,
`mali-display-path.md`, `mali-kbase-blacklist-audit`, the two `upstream-issue-*` drafts.

### 4b. Zero-byte files (complete sweep, excl. .git/ref/reference/clones/quarantine)

1. `docs/v100/maintainer-package/boot-evidence-0429.txt` — **confirmed 0 B**. Placeholder in a shipped
   vendor package; either fill with the 0429 boot evidence or delete it from the package.
2. `_scratch/fwattr-err.txt` — 0 B (goes with the `_scratch/` DELETE above).

No others. (`evidence/pstore/fb0-shot.png` is 103 B — not zero, but effectively blank; see §2.)

### 4c. Superseded / stale

- `docs/platform/known-issues.md` title "# 06 — Known issues" — leftover numbering from the pre-migration
  `06-known-issues.md` scheme; retitle.
- `docs/b60/REPORT-SKELETON.md` — template from the attribution (unsourced) era that FACTS §0
  retired; 1 ref; candidate for deletion.
- `docs/v100/heymeco-field-report-draft.md` — "draft" field report; superseded in practice by
  `upstream-issue-stuck-refcount.md` + `upstream-issue-arm64-memcpy-gate.md` + `maintainer-package/`;
  confirm and fold or keep explicitly as the HeyMeco submission draft.
- The three `docs/audit/2026-12-20-*.md` are process records (attribution census, docs-code audit,
  load-path audit). Per FACTS §0 "consolidate on the way out", `attribution-census` (0 refs) is the
  retirement candidate; `load-path-audit` is live (FACTS §8 cites it as the diag-v4 resolution);
  `msr1-docs-code-audit` feeds `docs/llama-cpp/known-issues.md`.

### 4d. Subjects with no declared canonical home

- `docs/audit/` — not in FACTS §0's canonical-homes list; holds 3 docs, one cited by FACTS §8.
- `reports/` — heavily cited (FACTS §8, 9 docs) but absent from README's tree and §0's list.
- `tools/` (top-level: repair-mojibake.py, v100-pre-driver-bar-read.py) — absent from README tree and §0.
- `v100-research/`, `minisforum-docs/`, `nvdriver-msr1/` — undeclared clones/scratch at top level.
- `evidence/mali/`, `evidence/minisforum/` + top-level `evidence/acr-*`, `mmio*` files — README tree lists
  only pstore/bench/diaries/video-audit/usbdp.
- `bench/mali-tzgt-shim/` — cited by FACTS §6 + R1.md:176 but missing from README's bench/ line.

### 4e. Recommended single canonical entry-point per subject

| Subject | Canonical entry-point | Why |
|---|---|---|
| V100 GPU work | `docs/v100/arm64-nvidia-bringup.md` | FACTS §0 names it canonical (state, failure locus, closed explanations, reproduction, traps); satellites: `cuda-build-bench.md` (measurements), `driver-plan.md` (strategy). Gap: no `docs/v100/` index — README's tree is the de facto shelf; add one. |
| llama.cpp performance | `docs/llama-cpp/gap-analysis.md` | README row 14 + FACTS §5 both call it "the master ledger". |
| Mali iGPU | `docs/platform/mali-kbase.md` | FACTS §6: "canonical doc lives in docs/platform/mali-kbase.md". |
| Display / video | `docs/platform/video-stack.md` | FACTS §7 audit pointer. Note overlap with `mali-display-path.md` (Mali→linlon_dp scanout question) — cross-link them. |
| Firmware / flash | `firmware/FLASH-HISTORY.md` | README ★ doctrine + FACTS §3 "Everything about flashing →". |
| PCIe topology | `docs/pcie/bifurcation.md` | §0 lists `docs/pcie/` as a canonical home; bifurcation.md = SoC lane/PHY/strap truth. `docs/v100/pcie-topology.md` (correction banner) = V100-scoped view; `docs/pcie/bifurcation-impl.md` = 2nd-GPU plan. |

---

## 5. Refactor map

Layout kept close to FACTS §0 canonical homes + the declared tree. Actions are executable now; the
link-fix list under the table covers every move/rename that breaks a pointer.

| Current path | Action | Reason |
|---|---|---|
| `README.md` | KEEP + fix 3 facts | 21.9 GB→61.3 GiB (line 60); "11 AUDITs"→10 (line 39); minisforum-docs path (lines 97-98) |
| `FACTS.md` | KEEP + fix 4 facts | 21.9 GB (line 145); "11 AUDITs" (line 475); quarantine location (line 500); §0 canonical list should gain `docs/audit/`, `reports/`, `tools/` if those stay |
| `.gitignore` | FIX | delete dead line 16 (`!reference/README.mdREADME.md)`); add `nvdriver-msr1/`, `minisforum-docs/`, `v100-research/` (if kept in place), `_scratch/`, `_tmp/`, `_msr1-quarantine-2026-12-20/` (if kept in place) |
| `docs/platform/` | KEEP | §0 canonical |
| `docs/platform/known-issues.md` | KEEP + retitle | drop stale "# 06" prefix |
| `docs/platform/mali-display-path.md` | KEEP + index | referenced once; belongs under platform (Mali) |
| `docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md` | KEEP + index | 5 refs, unindexed |
| `docs/firmware/`, `docs/pcie/`, `docs/meta/` | KEEP | §0 canonical / declared |
| `docs/v100/` | KEEP + add `docs/v100/README.md` index | 20+ docs, no shelf index; README tree omits arm64-nvidia-bringup, cuda-build-bench, driver-adapt, both upstream-issue drafts |
| `docs/v100/_ref/` | KEEP, dedupe `arg_tmp.cpp` | ≡ `serve/research/arg.cpp` (MD5 match) |
| `docs/v100/maintainer-package/boot-evidence-0429.txt` | DELETE or fill | 0 B placeholder in a vendor bundle |
| `docs/llama-cpp/known-issues.md` | RENAME→`fork-known-issues.md` (or MERGE-INTO platform catalog) | name collision with `docs/platform/known-issues.md` |
| `docs/b60/` | KEEP + add `docs/b60/README.md` shelf index | 10 campaign docs unindexed from README/FACTS |
| `docs/b60/audit/_tmp_*.cpp`, `auditor7-tp/` | DELETE | 1,302,038 B of uncited source snapshots in a docs dir |
| `docs/b60/REPORT-SKELETON.md` | DELETE candidate | retired attribution (unsourced) era |
| `docs/audit/` | KEEP + declare home in §0 (or MERGE-INTO `docs/meta/`) | 3 audit docs; `attribution-census` unreferenced → retire to git history per §0 |
| `firmware/` | KEEP | bins correctly gitignored with anchors |
| `bench/` | KEEP; DELETE `__pycache__/` | regenerable |
| `serve/`, `serve/research/` | KEEP | cited harvests |
| `pcie/aer-port/` | KEEP | cited, declared |
| `patches/msr1/` | KEEP 0001–0007 + README; DELETE 0008–0014, `history/` dupes + `b60-subset-2026-12-19/` | canonical series = llama-fork; see §3a |
| `patches/llama-fork/series/` | KEEP ★ | canonical shipped series |
| `patches/platform/` | KEEP 0001–0004 + b60/0001–0002 + README; DELETE `b60/history-2026-12-19/` | superseded snapshot |
| `patches/seppia/` | DELETE `series/` + `series/history-2026-12-19/`; KEEP `R9-B60-Qwen4-optimization.md` (or MERGE-INTO `docs/b60/`) | stale renumbering of llama-fork 0001–0011 |
| `evidence/` | KEEP + update README tree (add `mali/`, `minisforum/`, top-level acr/mmio files); re-capture or annotate `pstore/fb0-shot.png` | tree under-declares contents; 103 B "evidence" PNG |
| `reports/` | KEEP + declare in README tree + §0 | heavily cited, undeclared |
| `tools/` | KEEP + declare; resolve `repair-mojibake.py` vs `_tmp/` copy | 2 tracked files, undeclared home, divergent duplicate |
| `reference/` | KEEP | correctly gitignored except README.md |
| `ref/` | KEEP + fix size figure | 61.3 GiB actual vs 21.9 GB claimed; optional: delete extracted 37.1 GB `.img` (re-extractable from the 7z) |
| `_tmp/` | DELETE (drafts + splice scripts); keep-or-delete mojibake pair after dedup vs `tools/` | process residue; work landed in git |
| `_scratch/` | DELETE (or MOVE 3 fw*.py to `firmware/tools/` with import path fixed) | 80.9 MB; blobs re-extractable; scripts broken (dead `staging/` import); zero citations |
| `v100-research/` | MOVE→`docs/v100/_ref/v100-research/` | untracked, uncited orphan; `_ref/` is the established home |
| `minisforum-docs/` | GITIGNORE in place + fix README path (alt: MOVE→`reference/`) | third-party clone w/ own .git |
| `nvdriver-msr1/` | GITIGNORE | third-party clone w/ own .git, 668 MB; fix §1c citations to prefix `nvdriver-msr1/nvdriver/` |
| `_msr1-quarantine-2026-12-20/` | DELETE per RESTORE-NOTES (verify 7z intact first) or MOVE outside repo + gitignore | 35.7 GB untracked inside repo; misdescribed as outside-repo in FACTS:500 + migration:72 |

### Link fixes required by the moves/renames above

1. `R1.md:21,22,29,43,130` → `lan.md` becomes `../lan.md`
2. `R1.md:85` → `../../MS-R1/docs/platform/recovery-runbook.md`
3. `R1.md:142` → `../../MS-R1/docs/platform/known-issues.md`
4. `R1.md:157` → `MS-R1/evidence/pstore/pstore-oops-dec18.txt`
5. `README.md:97-98` → `C:\Projects\MS-R1\minisforum-docs\MS-R1-Docs` (or new home if moved)
6. `README.md:60` + `FACTS.md:144-145` → `61.3 GiB` (65,831,678,784 B)
7. `README.md:39` + `FACTS.md:475` → `10 AUDITs` (or restore AUDIT-3 if it exists upstream)
8. `FACTS.md:500` + `docs/meta/migration-2026-12-20.md:72` → actual quarantine path (or keep text if dir is moved to match)
9. §1c's 13 rows → prefix `nvdriver-msr1/nvdriver/` (or copy the cited artifacts into `reports/`)
10. `docs/v100/enable-options.md:76` → `reference/q3-research/edk2-cix-sky1/scripts/extract/ifr.py`
11. `docs/b60/CAPSTONE-RUNBOOK.md:5` → `RANKED-BACKPORTS.md`
12. `docs/v100/heymeco-field-report-draft.md:95` + `package-ready-checklist.md:64` → `crash-forensics.md`
13. `docs/platform/forensics/dec18-ramoops.md:18,182` → `docs/platform/video-stack.md`
14. `firmware-menu-diff.md:3`, `armbian-session-pack.md:5,32`, `q3-kernel-paths.md:414` → `docs/v100/q3-playbook.md`
15. `firmware-menu-diff.md:103`, `mali-kbase.md:224`, `dec18-ramoops.md:5`, `mali-kbase-blacklist-audit-2026-12-20.md:116`, `package-ready-checklist.md:72` → `docs/platform/forensics/oops-decode-dec20.md`
16. `bifurcation-impl.md:85` + `migration-2026-12-20.md:14` → `docs/firmware/firmware-menu-diff.md`
17. `armbian-session-pack.md:5,32` + `q3-playbook.md:19` → `firmware/FLASH-HISTORY.md`
18. If `docs/llama-cpp/known-issues.md` is renamed: update its 1 in-bound citation context (docs-audit.md:175 area) and any `q3-kernel-paths.md` / `perf-window-run-sheet.md` bare `known-issues.md` cites that mean the platform catalog.
19. If patch deletes in §3a proceed: update `FACTS.md:201-203`, `patches/msr1/README.md:29,32,36`, `docs/b60/PUSH-MANIFEST.md:49-51`, `docs/b60/BRIEF.md:23`, `docs/b60/audit/PATCH-READINESS.md:3,38`, `docs/llama-cpp/upstream-delta-2026-12.md:27`.

---

## Could not determine

- **Whether AUDIT-3 ever existed.** 10 AUDIT files on disk; README/FACTS claim 11. No file, no citation
  of an AUDIT-3 doc anywhere (the only "audit-3" string is the quarantine's `audit-3-watch/` scratch dir).
  Either the count is wrong or the file was lost uncommitted — git history would settle it; out of scope
  for a disk-only audit.
- **Byte-identity of the quarantine sdcard vs its source 7z.** RESTORE-NOTES.txt says it could not be
  verified without a 7z reader; this audit did not extract the 4.8 GB archive. The DELETE recommendation
  rests on the notes + re-extractability, not on a verified hash match.
- **Intent behind `_scratch/fw*.py` retention.** They are broken-as-written (dead `staging/` import) and
  uncited, but they are the only reproduction tooling for `docs/firmware/firmware-menu-diff.md`'s
  three-image token analysis. Whether the maintainer wants them repaired-and-kept or dropped is a
  judgment call this audit flags rather than makes.
- **Whether `nvdriver-msr1/` and `minisforum-docs/` should be ignored vs moved out.** Both are defensible;
  the map picks GITIGNORE-in-place as the lower-churn option and notes the alternative.
Tree audit of 2026-12-21. Citations are `file:line` as they stood at audit time, and several
pointed at paths that were wrong **then** (the `../../MS-R1/…` family, which assumes this repo
sits beside a checkout of itself) — that wrongness was among the findings. Reported as
legacy-declared so the finding text stays intact.
