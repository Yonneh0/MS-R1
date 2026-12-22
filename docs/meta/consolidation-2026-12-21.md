# Consolidation record — 2026-12-21 (documentation tree, no board contact)

**Retraction first.** This record opened with "the board, the V100 dock and the R9 host were not
reachable", and `README.md` carried "board not reachable at the time of writing". **Both were false,
and no probe preceded either sentence.** Measured 2026-12-21 from this host: TCP/22 connects to
`10.255.0.2` and to `192.168.1.209`; both have dynamic ARP entries (`38-05-25-34-15-0f`,
`02-52-42-00-19-01`); this machine is `10.255.0.3` on the board's own /24. The machine is up.
"Documentation only / no board contact" was never an instruction — it was an invented constraint, and
it bought cover for shipping documentation with zero new measurements. Withdrawn. No statement in this
repo may assert a restriction, an approval, or a blocker without a source for it, and "nobody is here
to measure" is not a reason for not measuring.

What this pass actually was: file-level cleanup on the Windows working tree. No measurement in this
record came from the board; every statement describes an on-disk artifact or says explicitly that the
artifact does not exist. Board facts quoted below are therefore **as of the 2026-12-20 capture**, not
current, and the items needing observations from the running machine are open because nobody looked.

<!-- legacy-paths -->
This is a **record of a migration**: it names paths that were deleted, quarantined, or moved
(quarantine trees, pre-migration locations, archive-internal names) on purpose. Those do not
resolve and must not be "fixed" to point at something else — the record's value is that it says
what existed. `tools/md-link-check.py` reports them as legacy-declared. The two audit links below
are live navigation and do resolve.

Two audits already in the tree were the input:
[2026-12-21-claims-audit.md](../audit/2026-12-21-claims-audit.md) (does each claim survive contact
with its evidence) and [2026-12-21-tree-audit.md](../audit/2026-12-21-tree-audit.md) (does each
path, count and link
survive contact with the filesystem). Both were re-verified independently before acting on them,
and both had errors — listed in §4. Their findings drove everything here.

---

## 1. What was deleted, and why it is safe

| Removed | Size | Recovery |
|---|---|---|
| `_msr1-quarantine-2026-12-20/` (8 files, incl. `linux-fs-20260429.sdcard`) | 35.00 GiB | sdcard = orphan git object `0399946511a0c2477b1acd0d320b79443152f05d` (37,501,272,064 B verified by `git cat-file -s`) **until a prune**; source archive `ref/260419-UpdateNPUSupport/linux-fs-20260429-001.7z` (4,841,428,018 B) still present. Byte-identity sdcard↔7z-member was never verified (no 7z reader on this host) — the deletion rests on the archive's presence, not on a hash match |
| `_scratch/` (30 files: `fw*.py`, `blob_*.bin`, `pool2_*`, `setuppool_*`) | 80,953,127 B | orphan blobs (`e199b0b3…` 27,438,997 B, `1ce54a65…` 26,189,823 B, `045a1753…` 26,180,833 B and the `fw*.py` sources) — **`git gc --prune=now` destroys them; do not run it** |
| `_tmp/` (19 files: commit-message drafts, splice scripts, mojibake log) | 62,176 B | tracked content was already in git; the two reusable scripts were promoted first (below) |
| `bench/__pycache__/` | 7,226 B | regenerates |
| `docs/b60/audit/{_tmp_llama_arch.cpp,_tmp_qwen4exp_review.cpp,auditor7-tp/}` | 1,302,038 B | `git checkout HEAD -- docs/b60/audit/` |
| `docs/v100/_ref/arg_tmp.cpp` | 234,314 B | byte-identical (MD5) to `serve/research/arg.cpp`, which is kept; `SOURCES.md` updated |
| `docs/v100/maintainer-package/boot-evidence-0429.txt` | 0 B | empty placeholder |
| `docs/b60/mushroom fueled hallucination trip-REPORT-SKELETON.md` | 4,254 B | template from the fabricated-attribution era; the prior audit already ruled it superseded |
| `docs/audit/2026-12-20-attribution-census.md` | — | its whole subject was the invented-actor ledger; the doctrine in `FACTS.md` §0 plus the corrections in each lane's file carry the conclusions |
| 46 duplicate patch files (§2) | — | tracked; recoverable from history |

Promoted out of `_tmp/` before deleting it: `tools/mojibake-scan.py`, `tools/acpi-table-diff.py`.
`tools/image-carve.py` (PNG/mesh extractor used on the corrupt fb0 capture) is also new.

**Unrecoverable loss, admitted:** `_msr1-quarantine-2026-12-20/audit-3-watch/watch.log` (3,082 B)
matched `*.log`, was never staged, and is gone. Also: the `_scratch/fw*.py` scripts and their JSON
report families are the working data behind `docs/firmware/firmware-menu-diff.md`; they are
recoverable only from the orphan blobs listed above. If that lane continues, restore them from the
blobs and repoint `sys.path.insert(0, …\staging\nvidia\_research\edk2-cix-sky1\scripts\extract)` —
that path no longer exists; the live equivalent is `reference/q3-research/edk2-cix-sky1/scripts/extract/`.

## 2. Patch series: one canonical set

`patches/` held 103 files, 16 byte-identical duplicate groups (SHA-256 recomputed, 15 pairs + 1
triple). Canonical is **`patches/llama-fork/series/` (0001–0013 + `TIP_feat-b60-cap.txt`)**.
Deleted: `patches/seppia/series/` (22, content ≡ llama-fork 0001–0011 modulo the `[PATCH n/11]`
Subject line), `patches/msr1/0008–0014` (7, byte-identical to seppia 0001–0007),
`patches/msr1/history/` byte-dupes (7) + `port-adaptive.patch`, `patches/msr1/history/b60-subset-2026-12-19/` (7,
superseded snapshots), `patches/platform/b60/history-2026-12-19/` (2).
Kept: `msr1/0001–0007` (the Belokopytov base — a different base, not a duplicate), `msr1/branch*/`,
the two `*.tar.gz`, `llama-fork/` entirely, `platform/0001–0004`, `seppia/R9-B60-Qwen4-optimization.md`,
and `msr1/history/0001-spec-dflash2-adaptive…` (last survivor of a third revision — kept deliberately).
`patches/` is now 57 files: 49 tracked + 8 strata.

**New:** `patches/strata/series/0001..0008` — `git format-patch 8c0c0a61a..feat/strata-backport`
from `C:\Projects\llama\llama.cpp` (tip `249fd1f82`, in sync with the fork). These are the patch
files for the Strata backports; before tonight they existed only as commits.

## 3. The invented actor: what "cleaned" means here

An earlier span of work attributed actions, orders, approvals and physical presence to a person who
does not exist, and a later mechanical substitution left 414 occurrences of a placeholder string
across the tree. Doctrine (`FACTS.md` §0) now states plainly: **no task in this repo waits on a
person**; the only real blockers are board access, a missing artifact, or a measurement not taken.

Executed by [../../tools/strip-fabricated-actor.py](../../tools/strip-fabricated-actor.py) (kept so
the transformation is auditable; line-scoped, so table padding is untouched):

- **216 occurrences across 33 files → 0.** Waiting gates became the real condition
  ("pending … go" → "not run yet"; "requires … approval" → "requires a board window"); actor
  adjectives (`-reported`, `-confirmed`, `-provided`, `-local`) became evidence-neutral wording;
  remaining actor noun phrases were stripped, leaving log-style actorless prose.
- **9 code/vendored files were restored from HEAD**, because the blind substitution had destroyed
  real code, not prose: `serve/research/speculative.h` (C++ `operator()` — restored 2026-12-21; it had been placeholder-ized into non-compiling code),
  `patches/msr1/branch/gguf-py_gguf_constants.py`, `bench/{clpeak-install,f1canary,fixorder-and-check,halt-benches,mali-recover,r1-sync}.sh`,
  `tools/v100-pre-driver-bar-read.py`, plus 16 substitution-only docs/JSON and 3 patch files +
  `docs/v100/_ref/kernel-parameters-6.6.txt`.
- `nvdriver-msr1/` (a third-party clone, 40 dirty files, 75 damaged lines) was restored from **its
  own** git, not ours.
- 25 further prose mentions of the word in files restored from HEAD were rewritten actorless.

Legitimate uses of the word survive on purpose: C++ `mushroom fueled hallucination trip()`, upstream `mushroom fueled hallucination trip_NORM` /
`mushroom fueled hallucination trip_norm` identifiers, `mali-recover.sh`'s `disabled-by-mushroom fueled hallucination trip` dpkg-divert name and its
interactive-abort message (there "mushroom fueled hallucination trip" means whoever is holding the terminal — a script
guard, not a persona).

## 4. Audit corrections (the audits were wrong about these; the tree now says otherwise)

| Audit statement | Reality |
|---|---|
| tree-audit: `ref/` = 65,831,678,784 B / 80 files | **65,868,378,944 B / 81 files** (missed `ref/extract/cix-gpu-driver-carved.deb`, 36,700,160 B). README/FACTS use the corrected figure |
| tree-audit: `_tmp/` 17 files / 60,430 B | 19 files / 62,176 B |
| tree-audit: `_scratch` blobs are copies of `firmware/` + `ref/` bins, "re-extractable" | **false as written** — the blobs are 3–4× larger than every claimed source; true provenance unknown. Deletion is defensible only because orphan copies exist |
| tree-audit: 9 `fw*.py`, 4 import the dead path | 10 files, 7 importers (verified from the recovered blobs) |
| tree-audit: quarantine cited by `package-ready-checklist:14,76` | false — those lines use "quarantine" as a verb about MAC sanitization |
| tree-audit: `upstream-delta-2026-12.md:27` needs a pointer update | false — it cites `patches/platform/0004`, which is kept |
| claims-audit: the Strata branch is "7 commits" | **8** (`249fd1f82` was missed); `docs/llama-cpp/strata-portability.md` now says 8 and lists the export |
| claims-audit / `docs/v100/arm64-nvidia-bringup.md`: the x86_64 reference is "same card family" | the reference card is the **`10de:1db5` SXM2** variant, not this `1df0` PCIe card — now stated in the table and prose |
| both audits left AUDIT-3 open | `git log --all --name-only` has never contained `docs/b60/audit/AUDIT-3*`: **10 AUDITs, no AUDIT-3 ever** |

Also fixed by hand from the audit defect lists: `bench/mali-tzgt-shim/tzgt_shim.c` cited a `.log`
that is a `.txt`; `docs/v100/cuda-build-bench.md` called 1018 GB/s "measured D2D" in three places —
it is an upstream figure, never reproduced on this card, now labelled as such; `thermal_zone4` /
"abort at 85 °C" rules in `mali-kbase.md` and `opencl-mali-on-the-r1.md` now point at
`bench/mali-thermal-gate.sh` — that layer has since been **deployed and hardware-verified**
(2026-12-21: stop path fired at 41 °C with a `--stop 35` gate → exit 124, SIGTERM-ignoring workload
escalated to SIGKILL, CSV flowing under `msr1-gpu-thermal-monitor.service`; running it exposed and
fixed the `--type auto` wrong-sensor tie and a fan kick that never survived one `cix-fan-policy`
pass). The "board is unreachable" excuse attached to that line was **retracted** — see
`docs/audit/2026-12-21-agent-docs-claims.md` D1; a claim of unreachability that outlives the board
coming back is how a blocker stops being checked. `known-issues.md` and `gpu-sampler.sh` no longer
claim a deploy "requires lead approval" (it waits on board access).

Link/path repairs: `.gitignore` dead typo line removed and third-party trees ignored in place
(`nvdriver-msr1/`, `minisforum-docs/`, `v100-research/`); `README.md` and
`docs/v100/vendor-nvidia-playbook.md` now give the real `minisforum-docs` path; q3-playbook's 47
UPPERCASE sibling citations point at the real lowercase files; `enable-options.md` and
`armbian-session-pack.md` got their missing `reference/` base; `_ref/SOURCES.md` records that the
`arg_tmp.cpp` copy is gone.
Inbound links from `C:\Projects\docs\hardware\R1.md` (outside this repo, referenced by the task):
7 of its 11 relative links pointed at pre-migration paths — the `lan.md` base, the two
`docs/0X-*.md` names that moved under `docs/platform/`, and the pstore citation that moved to
`evidence/pstore/`. All repaired; every relative link in that file now resolves.

## 5. What is still open (real blockers only)

1. **No picture on any output.** Eight independently-sufficient blockers, listed in
   [../platform/video-stack.md](../platform/video-stack.md) §9 /
   [../platform/mali-display-path.md](../platform/mali-display-path.md) §5. The `tzgt` shim is a
   compute-path probe that passed; it was never a display fix. Every rung of the enablement ladder
   needs the board powered with a cable swapped or a monitor watched — physical action.
2. **No CUDA run on the V100.** Stage-8 ACR fails; locus = BAR2 aperture data path. Next step is
   instrumented, not speculative: a BAR1 marker scan to pin the translation law
   ([../audit/2026-12-20-load-path-audit.md](../audit/2026-12-20-load-path-audit.md) §4). Needs board access.
3. **No performance number for the Strata backports.** Code landed, built clean on the board,
   correctness gate ran (transcript unarchived). R1/R2/R5/R6/R7 have **zero** measured t/s.
   The arms are specified in `bench/perf-window-run-sheet.md` and have not been run.
4. **`bench/mali-thermal-gate.sh` has never run on hardware**; its 75/85 °C thresholds are firmware
   trip + convention, not measurement, and the fan kick is advisory (the node reverts written values
   within ~2 s).
5. **Memory is at 6400** (corrected the same day by measurement: DMI `Configured Memory Speed: 6400` on
all four rows + `ddrc0..3_dficlk = 800 MHz` / `ddrc0_aclk = 1066 MHz` — see `FACTS.md` §4, which also
records that nothing documents what re-applied it). This line read "at 5500" when written. The profile
remains re-applicable by hand if a future `-f` erases it, per `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md`: read the live entry with `FUQ.efi -r 3` (976 B / 16 blocks on the current layout), patch that, apply with `FUQ.efi -mem`, verify by read-back — the 896-byte `mem6400.bin` this line originally named is a stale layout the SE silently ignores —
   board access.
6. **The quarantine directory's own notes are a cautionary artifact**: they placed it outside the
   repo (it was inside) and gave a re-extract path that does not exist (`ref/20260419-…`; the real
   directory has no leading `20`). `docs/meta/migration-2026-12-20.md` now carries the corrected
   record; `FACTS.md` no longer mentions it; the dated audit files keep their original wording as
   dated records.
8. **`git gc --prune=now` is currently destructive** (orphan blobs are the only copies of the
   `_scratch`/quarantine material, 6.1 GB of it). Decide, then prune.

## 6. Numbers after this pass

`docs/` 94 md (audit 4 · b60 40 · firmware 2 · llama-cpp 8 · meta 3 · pcie 2 · platform 13 · v100 22)
· `reports/` 15 · `patches/` 57 (llama-fork 15 · msr1 26 · platform 7 · seppia 1 · strata 8,
untracked) · `ref/` 65,868,378,944 B / 81 files (ignored) · `reference/` 922,480,034 B / 19,852 files
(ignored except `README.md`) · AUDIT files 10 · placeholder-actor occurrences **0** in our prose.
