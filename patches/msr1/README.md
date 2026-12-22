# MS-R1 port — patch series README

Canonical patch dir for the MS-R1 (ARM, CIX P8180) llama.cpp port stack.
Reorganized + renumbered 2026-12-19 by impl4 (git/integration agent). MOVE-only: nothing deleted; superseded files live in `history\`.

> **2026-12-22:** references below to `docs/b60/`, `patches/seppia/`, and `patches/platform/b60/`
> are historical — those R9 / Intel-Arc-Pro-B60 campaign artifacts were removed from this repo
> (R9 contamination, unrelated to the MS-R1) and are recoverable only from git history (the commit
> that removed them). The MS-R1 series here (0001–0007) and its `git patch-id` verification against
> the R9 commits are unchanged.

## Series — TWO BASES, not one linear stack

0001–0007 apply to the **MS-R1 conversion base** (author Belokopytov); 0008–0014 apply to
**llama.cpp 79513e8fb** (author um780-agent) — applying the full 0001→0014 onto a single base will
fail at 0001 by design. `git am` each group on its own base.

| # | Patch | What it does |
|---|---|---|
| 0001 | convert-share-the-Qwen4-BPE-vocabulary-path | convert: share Qwen4 BPE vocab path with DFlash |
| 0002 | qwen4-scope-DFlash2-layer-capture-and-share-vocabula | qwen4: scope DFlash2 layer capture, share vocabulary |
| 0003 | dflash-honor-the-target-feature-source | dflash: honor target feature source declared by the target |
| 0004 | common-make-the-internal-header-search-path-private | common: make internal header search path private |
| 0005 | qwen4-keep-the-DFlash2-change-scoped-to-layer-capture | qwen4: keep DFlash2 change scoped to layer capture |
| 0006 | dflash-honor-the-draft-declared-target-layer-input | dflash: honor draft-declared target layer input |
| 0007 | qwen4-keep-the-original-condition-format | qwen4: keep original condition format for layer capture |
| 0008 | server-add-one-line-per-request-perf-summary | server: one-line per-request perf summary (= b60 series 0001) |
| 0009 | spec-dflash2-adaptive-draft-width | spec dflash2: adaptive draft width from acceptance EMA (= b60 series 0002) |
| 0010–0014 | docs-* (UM780 proof record, static-baseline grounding, prefill floor, graph spec-rounds, KV-lowbit/ngram/sm_70) | docs backports (= b60 series 0003–0007) |

- 0001–0007: the Qwen4/DFlash2 conversion port for MS-R1.
- 0008–0014: the B60 backport subset that also lives in `patches/seppia/series\` (full 11-patch stack there; this dir holds the first 7). **Regenerated 2026-12-19 from the FINAL pushed commits** (post-fixup, post-message-rewrite; pre-fixup versions moved to `history\b60-subset-2026-12-19\`). Source: `git format-patch` of `feat/b60-eff` tip bea2fad7d lineage on fork `Yonneh0/llamap.cpp`.

## Proof pointers
- B60 stack (11 patches, patch-id verified against R9 commits): `patches/seppia/series\0001..0011`.
- R9 repo (source of truth for commits): `~/llama.cpp` branches; rebased stack in `~/llama-work` (see `docs/b60\GIT-STATE.md`).
- Fork (verified-push-url, 2026-12-19): https://github.com/Yonneh0/llamap.cpp — measured: `Yonneh0/llama.cpp` = HTTP 404 (does not exist); `llamap.cpp` = HTTP 200 + git access OK (HEAD 8c0c0a61 at push time). Full evidence in `docs/b60\PUSH-MANIFEST.md`.
- Per-patch audits: `docs/b60\audit\PATCH-AUDIT-01..09.md`.

## history\ (moved 2026-12-19, never deleted)
- 9 stale `0001-*` variants: exact stable-patch-id duplicates of the series above (verified via `git patch-id --stable`), EXCEPT two uniques flagged below.
- `port-adaptive.patch` ≡ 0009 (e23a808b); `port-convert.patch` ≡ `history\0001-qwen4-convert-the-RadixArk-*` (e45f3e23, same diff, different header bytes).
- `branch-files.tar.gz`, `branch2.tar.gz`: archives of the sibling `branch\` / `branch2\` reference trees (left in place).
- **Flagged, provenance unclear (NOT duplicates of anything in the series):**
  - `history\0001-convert-load-generic-fast-tokenizer-with-Transformer.patch` (30e3c827) — convert: load generic fast tokenizer w/ Transformers 4.x.
  - `history\0001-qwen4-convert-the-RadixArk-DFlash2-source-checkpoint.patch` (e45f3e23) — RadixArk DFlash2 checkpoint conversion.
  If either was meant to be in the series, it can be re-inserted; it was moved out only because it broke the clean numbering.

## Related dirs
- `branch\`, `branch2\`: reference file snapshots (conversion scripts, speculative.cpp, qwen4exp.cpp) — not patches; left in place.
- `patches/platform\`: platform-specific patch sets (kleidiai flat line; the B60/SYCL `b60\` subdir was removed 2026-12-22 — see note above).
