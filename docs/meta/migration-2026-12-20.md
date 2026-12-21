# Migration 2026-12-20 — repo consolidation & cleanup

One-shot restructure of the working tree after the Dec-18/19 firmware+campaign blitz:
`staging/` dissolved into a topical `docs/` tree, scratch/evidence separated, ~47 GB of
duplicated corpora removed, and the flash record corrected (`firmware/FLASH-HISTORY.md`).

## Layout moves (all content preserved; `git mv` for tracked files)

| Old | New |
|---|---|
| `docs/03-recovery-runbook.md` / `06-known-issues.md` | `docs/platform/recovery-runbook.md` / `known-issues.md` |
| `intel/2026-12-19-community-intel.md` | `docs/platform/community-intel-2026-12-19.md` |
| `pcie-bifurcation.md` (root) | `docs/pcie/bifurcation.md` |
| `staging/nvidia/FLASH-EVENT-2026-12-19.md`, `FIRMWARE-MENU-DIFF.md` | `docs/firmware/` (lowercased names) |
| `staging/nvidia/` the 15 V100/GPU docs | `docs/v100/` (lowercased names; `PCIe-TOPOLOGY` → `pcie-topology`) |
| `staging/nvidia/{CRASH-FORENSICS,OOPS-DECODE-DEC20,DEC18-RAMOOPS}` | `docs/platform/forensics/` |
| `staging/nvidia/package/`, `_ref/`, `usb4-tb/USB4-TB-EGPU.md` | `docs/v100/maintainer-package/`, `_ref/`, `docs/v100/usb4-egpu.md` |
| `staging/nvidia/` flash scripts + `shellaa64.efi` + armbian-preset | `bench/flash-kit/` (the deadman that parse-failed preserved as `startup-flash.FAILED-parse-error.nsh`) |
| `staging/dp/VIDEO-STACK-AUDIT.md` | `docs/platform/video-stack.md` |
| `staging/dp/` pstore captures + fb0 files | `evidence/pstore/` |
| `serve/*.md` (7 dossiers) | `docs/llama-cpp/` (lowercased) |
| `REPO-QA-2026-12-19.md` | `docs/meta/repo-qa-2026-12-19.md` |
| `port/` → `patches/msr1/` · `llama-patches/` → `patches/platform/` · `seppia-backports/` → `patches/seppia/` | |
| `Strata-ref/` → `reference/strata/` · `q3-research/` → `reference/q3-research/` · `msr1-fw/` → `reference/firmware-builds/` | |
| `b60-efficiency/` curated docs + audit + scripts | `docs/b60/` (+ `docs/b60/audit/`, `scripts/`) |
| `b60-efficiency/push/*.patch` (final 0001–0013 + TIP) | `patches/llama-fork/series/` |
| `b60-efficiency/{FlashUpdate-open.c/h,mc_*.h,FlashUpdate-0312.efi,fu-open/FlashUpdate.efi}` | `firmware/tools/open-flashupdate/` |
| `b60-efficiency/ms-r1_2026Q3.bin` | `firmware/` (gitignored) |
| root scratch harnesses | `bench/` (main), `bench/oc/` (6400+thermal), `bench/bootfix/` (boot-var probes), `serve/` (pshape trio), `evidence/video-audit/` (videostack probes) |
| root diaries / bench transcripts | `evidence/diaries/` / `evidence/bench/` |
| `usbdp-audit-20261218/` | `evidence/usbdp/` |

Path references swept across all `.md` (32 files updated) — `staging/` no longer appears anywhere.

## Content corrections applied

- **`firmware/FLASH-HISTORY.md` (NEW, ★)** — full flash ledger E0–E15 with evidence classes;
  separates the **verified successful flashes + exact working procedure** (surgical `-s pkg 7`
  per commit a94d18e/cd1d269, `-mem` 6400 flow, factory `-f` restore) from the failed/brick
 events (~14 manual recoveries — unrecorded ground truth). Poisoned-claims
  register + permanent flash rules.
- `docs/v100/boot-survival-kit.md` — retraction banner on the "SKU-gated OFF" §0 paragraph
  (link-status table, not SKU; Port0 default-enabled; commit fa386e0).
- `docs/firmware/flash-event-2026-12-19.md` — mojibake repaired to valid UTF-8; header points
  to the ledger; the "vendor shell accepts arguments" line marked **UNVERIFIED INFERENCE**.
- `docs/v100/armbian-session-pack.md` — board-state line updated to last-contact truth
  (Q3 + blacklist + V100 enumerated).
- `evidence/diaries/README.md` — warnings for `impl10_state.md`'s "intentional cycles /
  not bricked" mischaracterizations (kept unedited for provenance).
- `README.md` rewritten: current state per last contact; the old "State NOW = factory 1.0 /
  re-flashing routine" framing removed.

## Deleted (after proving no unique content)

- `llama-capstone/`, `llama-b60cap/` (~1.85 GB): every branch head + pre/post-sync tag
  verified live on **https://github.com/Yonneh0/llamap.cpp** (`git ls-remote` 2026-12-20,
  incl. `feat/b60-eff-t6a` = 5c62e8b56 pushed this session); working-tree diffs were 100 %
  755→644 file-mode noise, zero content lines. Canonical clone `C:\Projects\llama.cpp`
  (outside repo) kept; its stale linked worktree (`wt-rh`) pruned.
- `strata-src/` (246 MB shallow; same HEAD 1503ce9f3 as kept full clone `reference/strata`).
- `staging/` big corpora (~5.3 GB, all re-downloadable, fetch paths documented in
  driver-plan/q3-kernel-paths/ARMBIAN docs): cix-kernel-66, cix-linux-main, cuda-redist,
  nvdriver, nvidia-firmware, tarballs, `_research/` (edk2 clone — distilled into
  `reference/q3-research/`), Armbian ISO (1.34 GB).
- Root scratch with facts distilled into FACTS.md/FLASH-HISTORY: duplicate
  `upstream-{arg,llama-bench}.cpp` (md5-identical to `serve/research/` copies), zero-byte
  transfer logs, `llama-patched-*.tar.gz`, stager scripts, usbdp raw journal dumps (44 MB).
- `b60-efficiency/` remainder after curation (scratch, f16probe state dirs).

## Quarantined → deleted (2026-12-21)

`_msr1-quarantine-2026-12-20/` held `vendor-20260429/linux-fs-20260429.sdcard` (a 37.5 GB
extraction of the kept `ref/260419-UpdateNPUSupport/linux-fs-20260429-001.7z`; byte-identity was
never verified — no 7z reader on this host), plus `b5-work/`, `audit-3-watch/` and
`RESTORE-NOTES.txt`. Two facts the original notes got wrong and are recorded here so nobody
re-trusts them: the directory was **inside** the repo (`C:\Projects\MS-R1\…`, not
`C:\Projects\…`), and its re-extract path named a directory that does not exist
(`ref/20260419-…`; the real one has no leading `20`), so its own restore command would have
failed. Deleted 2026-12-21; the sdcard survives only as orphan git object
`0399946511a0c2477b1acd0d320b79443152f05d` until a prune. Details in
[consolidation-2026-12-21.md](consolidation-2026-12-21.md) §1.

## Known casualty (unrecoverable)

`staging/nvidia/ABI-GUARD-6610.md` (~21 KB; nv-driver-vs-6.6.10 ABI guard notes) was **never
committed** (untracked) and was removed with the staging tree before the loss was noticed.
Subject-matter coverage survives in `docs/v100/driver-plan.md`, `docs/v100/q3-kernel-paths.md`
and commits 514e79b/f2c403e. Recorded here as the migration's only content casualty.

## New top-level files

`FACTS.md` (consolidated factbook), `firmware/FLASH-HISTORY.md` (★ flash doctrine),
`docs/meta/migration-2026-12-20.md` (this file), README/notes for `evidence/`,
`evidence/diaries/`, `reference/`, `patches/llama-fork/`.
<!-- legacy-paths -->
Migration record: it lists **pre-migration paths** (`docs/03-recovery-runbook.md`,
`staging/nvidia/…`, `usb4-tb/…`) as the *from* side of each move. Those locations are gone by
design — that is what the record is for. Reported as legacy-declared, not missing.
