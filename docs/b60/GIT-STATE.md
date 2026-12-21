# GIT-STATE.md — B60 backport campaign, R9 git state map (M1)
Date: 2026-12-18/19 (fetched 2026-12-19 ~04:40 UTC+ zone; R9 local) · Author: impl4

## Remotes
- `origin` = https://github.com/ggml-org/llama.cpp (fetch+push) — ONLY remote on R9. No fork remote configured yet.
- Fork (not yet a remote): https://github.com/Yonneh0/llamap.cpp — verified via ls-remote, see §6.

## Upstream position
- Our base: `3740a6b60` (still an ancestor of origin/master — YES).
- origin/master HEAD after fetch: `79513e8fb` ("models : apply the attention output gate to the strided view, drop the cont (#35118)").
- **Gap = 16 commits** (`git rev-list --count 3740a6b60..origin/master` = 16). Small; under the <40 threshold.

## Branch map (all since base 3740a6b60)
| Branch | Tip | Commits since base | Notes |
|---|---|---|---|
| master | 4068b226f | 7 | docs+2 spec commits; tracks origin/master, was "ahead 7" pre-fetch |
| feat/gguf-sampling-defaults | 8cd2b6b3e | 8 | master + GGUF sampling defaults |
| feat/spec-suffix-graft | e8b8d54c7 | 9 | + n-gram suffix graft |
| feat/review-hardening | edfdc4ac5 | 10 | + review hardening; **CHECKED OUT in ~/llama.cpp, pristine, prod binary built from it** |
| feat/b60-eff | 04898b1bf | 11 | review-hardening + T6b per-device graph capture (sycl) |

Linear chain: master(7) → +8cd2b6b3e → +e8b8d54c7 → +edfdc4ac5 → +04898b1bf. No divergence between branches; each is a strict extension of the previous.

## X1 patch series ↔ commit reconciliation (patch-id --stable verified)
All 10 files in patches/seppia/series\ map 1:1 onto the 10 commits of feat/review-hardening (stable patch-ids identical; uploaded copies at R9:/tmp/series-x1/):

| Patch file | Commit | patch-id (first 8) |
|---|---|---|
| 0001-server-perf-summary | cb19d2d35 | ce1a00d3 |
| 0002-spec-adaptive-draft-width | ad404400a | e23a808b |
| 0003-docs-um780-proof-record | 603107556 | 199ed1e3 |
| 0004-docs-static-baseline | 984c2c9e3 | bce0db5d |
| 0005-docs-prefill-floor | 39d8daeef | 0b9222b1 |
| 0006-docs-graph-spec-rounds | d407e812f | c71a97d9 |
| 0007-docs-kv-lowbit-ngram | 4068b226f | 2f4b0457 |
| 0008-common-gguf-sampling-defaults | 8cd2b6b3e | 5085949a |
| 0009-spec-suffix-graft | e8b8d54c7 | 7e4ce095 |
| 0010-spec-sampling-review-hardening | edfdc4ac5 | 1c19a275 |

- **No patch file lacks a branch commit. No surprise duplicates.**
- **1 commit has NO patch file**: `04898b1bf` "sycl: per-device graph capture for multi-device hosts (b60-eff T6b, AUDIT-9)" — exists only on feat/b60-eff (R9/X1 mirrors), patch-id 57b5c5af. If the series should be complete on X1, this needs an 0011 patch generated from the commit (trivial; done on request).

## Files touched
- Our stack (base→b60-eff): common/arg.cpp, common/common.h, common/sampling.cpp, common/speculative.cpp, docs/um780-backports.md, docs/um780-bench/*.py, ggml/src/ggml-sycl/ggml-sycl.cpp, include/llama.h, src/llama-model.cpp, tools/server/server-context.cpp.
- Upstream 16 commits: CI yml, opencl, cuda fattn, mtmd, vocab regex, webgpu, sycl bf16/COMMu_FAST, llama-model create_memory refactor, Glimmer vision, docs.
- **Intersection (only conflict surface): `ggml/src/ggml-sycl/ggml-sycl.cpp` and `src/llama-model.cpp`.**
  - Upstream on ggml-sycl.cpp: 4f883fdd5 (bf16 GEMV + permuted tensors), e06355a36 (GGML_SYCL_ENABLE_COMMU_FAST) — 123 lines total. Our T6b (04898b1bf) touches graph-capture machinery.
  - Upstream on llama-model.cpp: b8cf501a3 "move create_memory into the model classes" — 763-line churn (631 del). Our 8cd2b6b3e adds 23 lines after `llama_model_meta_val_str` (~L4115) + 3 lines in include/llama.h + 20 in common/sampling.cpp. include/llama.h and common/sampling.cpp are NOT touched upstream.
  - llama-sampler / speculative.cpp / server-context.cpp (lead's worry list): **NOT touched by the 16 upstream commits.**

## Fork state (ls-remote, read-only)
https://github.com/Yonneh0/llamap.cpp currently has:
- HEAD/docs-um780 @ 8c0c0a61 ("convert dflash : run the target vocab handler on a typed instance") — separate line, NOT an ancestor of review-hardening; leave alone.
- feat/gguf-sampling-defaults @ 8cd2b6b3e — matches local exactly.
- feat/spec-suffix-graft @ e8b8d54c7 — matches local exactly.
- feat/review-hardening @ edfdc4ac5 — matches local exactly.
- master @ a105b192 ("qwen4exp : MTP eh_proj as one matmul…") — IS an ancestor of local master 4068b226f → pushing master later is a **fast-forward, no force needed**.
- r9-port-stack @ 4068b226f — matches local master.
- feat/b60-eff: **absent** from fork.

## M2 risk assessment
Gap 16 < 40; only 2 overlapping files; upstream llama-model.cpp churn is a refactor in a different region than our 23-line addition; sycl overlap is moderate. → Proceed with rebase in clone `~/llama-work` after tagging pre-sync refs. Conflict inventory to lead only if rebase stalls.

## M2 RESULT (completed 2026-12-19)
- Clone: `~/llama-work` (R9). Prod `~/llama.cpp` UNTOUCHED (still feat/review-hardening @ edfdc4ac5, pristine, prod binary intact).
- Pre-sync safety tags created in clone: `pre-sync-master`(4068b226f), `pre-sync-gguf-sampling-defaults`(8cd2b6b3e), `pre-sync-spec-suffix-graft`(e8b8d54c7), `pre-sync-review-hardening`(edfdc4ac5), `pre-sync-b60-eff`(04898b1bf).
- **Rebase: 11/11 commits replayed onto origin/master 79513e8fb with ZERO conflicts.** Both predicted overlap files resolved cleanly (T6b hunks vs bf16-GEMV/COMMU_FAST; meta_val addition vs create_memory refactor).
- New branch map (all on 79513e8fb): master=979eefdf0 (7 ahead) · feat/gguf-sampling-defaults=a5a22afaf (8) · feat/spec-suffix-graft=41fda0eaf (9) · feat/review-hardening=eea8d2a5c (10) · feat/b60-eff=9b5837805 (11).
- Integrity: T6b rebased patch-id 57b5c5af == original 04898b1bf (byte-identical diff, no re-anchoring needed); stack diffstat identical old-vs-new (11 files, +712/−4).
- T6b new line numbers in ggml-sycl.cpp (79513e8fb base): graph-capture hunk @@ -7406,9 +7406,13 @@ (was ~7408-7514 on old base). For auditor3 + docs.
- HIGHEST-RISK upstream change flag (per lead): b8cf501a3 "move create_memory into the model classes" (763-line churn in src/llama-model.cpp). Our stack rebased over it cleanly, but prod runtime is edfdc4ac5@old-base; prod rebuild on the rebased stack = separate mushroom fueled hallucination trip decision. ~/build and prod branches NOT touched.
- PR #35122 (buffer reset hook): NOT in the 16-commit gap (grep 0 hits); bug live in our base (#34202 in history, ggml_vbuffer_has_reset ×2 in ggml-alloc.c); applies clean onto rebased b60-eff (hunks L1266/1293 vs our T6b L7406 — disjoint). → TOP cherry-pick candidate, NOT picked (open PR, needs lead GO). Details: audit/PATCH-AUDIT-10.md. `pr-35122` ref kept in ~/llama-work.
- Fork URL (FINAL, measured 2026-12-19): canonical push target = https://github.com/Yonneh0/llamap.cpp. The scope-addition's "correction" to Yonneh0/llama.cpp was WRONG: that URL returns HTTP 404 (repo does not exist); llamap.cpp returns 200 + git access OK (HEAD 8c0c0a61). Lead confirmed and reversed the correction; evidence in PUSH-MANIFEST.md (verified-push-url row).
- X1 mirror config fix: C:\Projects\llama.cpp remote `forkgh` was pointing at the dead Yonneh0/llama.cpp.git; fixed to Yonneh0/llamap.cpp.git on 2026-12-19 (noted in manifest).

## M3/M4 RESULT (completed 2026-12-19)
- Fixes applied per auditor3's canonical set (audit/FIX-0009-0010-oob.md): suffix clamp min=1/max=LLAMA_NGRAM_MAX + 3-line comment; short-prompt guard; GGML_ASSERT in common_ngram_cache_draft; FNV-1a first-8-tokens fingerprint + clear/rebuild stale-cache guard; commit-message length claims corrected. Nits: seppia/UM780/AUDIT-9 jargon scrubbed (0001 comment, 0002 comment, 0009 header, T6b comment+log); T6b per-call log INFO→DEBUG; 0003 doc provenance corrected (§1 note, drafter-row, ref-6).
- Style gate: all 11 commit messages + code comments ASCII-clean (docs prose typography left as-is per lead decision); trailers use "Assisted-by: impl4" on the 6 content-changed commits.
- Full stack rebuilt on origin/master 79513e8fb (~/llama-work branch `rebuild`, then branches re-pointed): final tips master=a9f1d81e0, gguf=e317985b7, graft=84fd33d07, hardening=fb18d220e, b60-eff=bea2fad7d. Code content proven identical to the compile-gated tree (diff of code paths byte-identical; only docs §1 text enriched).
- Compile gate: ~/build-sync-check (Release, icx/icpx 2026.3, GGML_SYCL=ON, CPU=ON, NATIVE=ON, VULKAN=OFF), targets common + ggml-sycl, EXIT=0, zero errors. Prod ~/llama.cpp + ~/build untouched throughout.
- PUSHED to Yonneh0/llamap.cpp 2026-12-19: master (FF a105b1924..a9f1d81e0), feat/b60-eff (new, bea2fad7d), 3 feat branches --force-with-lease (lead-approved), 5 pre-sync + 5 post-sync-2026-12-19 tags. Every ref verified local==remote twice (X1 push-side + R9 ls-remote): 15/15 OK. See PUSH-MANIFEST.md.
- Artifacts finalized: seppia-backports\series\0001-0011 (final); MS-R1\port\0001-0014 (b60 subset 0008-0014 regenerated from final commits; pre-fixup versions in port\history\b60-subset-2026-12-19\); MS-R1\patches/platform/b60\0001 (final) + 0002 op-prof (DIAGNOSTIC, NOT pushed, available on request).
- X1 mirror C:\Projects\llama.cpp: fetched R9 refs (branches now at final SHAs), docs-um780 checkout untouched, forkgh URL fixed.
- Artifacts: 0011 patch → patches/seppia/series\; T6b + op-prof diagnostic → patches/platform/b60\ (+README); MS-R1\port renumbered 0001-0014 clean (+README, history\ holds 13 superseded files, move-only).