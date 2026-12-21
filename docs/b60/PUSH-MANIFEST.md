# PUSH-MANIFEST — B60 backport campaign, fork push record
Date: 2026-12-19 (UTC) · Author: impl4 (git/integration agent) · Status: PUSHED + VERIFIED

## Verified push URL (do not re-litigate; measured evidence below)
| URL probe | Result |
|---|---|
| `https://github.com/Yonneh0/llama.cpp` | **HTTP 404** — repo does not exist (git ls-remote from X1: "Repository not found"; curl -I from R9: 404) |
| `https://github.com/Yonneh0/llamap.cpp` | **HTTP 200** — curl -I from R9: 200; anonymous `git ls-remote` OK; HEAD `8c0c0a61` = expected fork HEAD; all six pre-push branches matched the local state map |

**Canonical push target: `https://github.com/Yonneh0/llamap.cpp`.** The scope-addition's "correction" to `Yonneh0/llama.cpp` was inverted (lead confirmed 2026-12-19 after seeing this evidence; the X1 mirror's `forkgh` remote carried the dead URL — fixed, see Fixed-config note). Original hard rule (verify `Yonneh0/llamap.cpp` before every push) stands and was honored.

## Branch push record (all 2026-12-19; every ref verified local==remote twice: X1 push-side + R9 `git ls-remote`, 15/15 OK)
| Branch | SHA | Push mode | What it is | Proof / verification | Fork confirm |
|---|---|---|---|---|---|
| **feat/b60-cap** | `c897a7270c691e6bf5bd9f7097ba684dcb2ed96c` | normal (new branch, pushed from X1 08:35 UTC) | CAPSTONE = feat/b60-eff tip + T6a device-sched MoE (5c62e8b56) + #35122 buffer-reset removal cherry-pick (c897a7270). T6a test matrix satisfied post-hold: 4 capstone gauntlets + T4 tuning control runs green; 35122 in prod = final config (32K needle 18.7s, decode acc 2.65, CAT=0). This is the RUNNING production code. | ls-remote X1 post-push: refs/heads/feat/b60-cap == SHA ✓ | ✓ |
| master | `a9f1d81e0af406daad134cddad8864e93622c061` | normal (FF from `a105b1924`) | Upstream 79513e8fb + 7 backports: server per-request perf summary, DFlash2 adaptive draft width, 5 docs commits (UM780 proof record et al.) | patch-audited (PATCH-AUDIT-01..10); compile gate EXIT=0 (below); docs in-tree `docs/um780-backports.md` | `refs/heads/master` == SHA ✓ |
| feat/gguf-sampling-defaults | `e317985b7e7c3eecce54f6d4a99cab97a30060fc` | --force-with-lease (lead-approved; fork held pre-rebase `8cd2b6b3e`) | + GGUF-embedded sampling defaults (`general.sampling.*`, typed meta accessors, default-only precedence) | review-hardened in fb18d220e; rebased over upstream create_memory refactor cleanly | ✓ |
| feat/spec-suffix-graft | `84fd33d07e6f3535aba0becfd2f346635eda000d` | --force-with-lease (pre-rebase `e8b8d54c7`) | + DFlash2 suffix graft — **with the OOB/safety fix baked in** (suffix clamp 1..LLAMA_NGRAM_MAX, short-prompt guard, per FIX-0009-0010-oob.md) | graft-on 152 t/s rep-probe decode (BRIEF); default-off unchanged; compile gate | ✓ |
| feat/review-hardening | `fb18d220e193f365932373cbf49a12a7db6084c9` | --force-with-lease (pre-rebase `edfdc4ac5`) | + review hardening: per-seq EMA, graft validation-cache separation, FNV-1a stale-cache guard, sampling-log precision | compile gate; FIX-0009-0010 test plan | ✓ — **NOTE: prod :8081 still runs the OLD base build (edfdc4ac5 lineage); prod rebuild is a separate mushroom fueled hallucination trip decision, not taken** |
| feat/b60-eff | `bea2fad7db8461cee5b50a08f0c4032c6882bf35` | normal (new branch) | + T6b per-device SYCL graph capture (~10 LOC, ggml-sycl.cpp ~L7406) | Measured: 339x per-device capture lines, 0 multi-device declines, no crash; F32 prefill neutral (46 gate-(c) declines expected); F16+graphs combo 937.2 vs 474.3 t/s prefill ~2.0x on prod config (IMPL-REPORT §8/§11) | ✓ |

## Tags pushed (annotated; 10/10 verified)
- Recovery net (pre-rebase state, R9 clone): `pre-sync-master` 4068b226f, `pre-sync-gguf-sampling-defaults` 8cd2b6b3e, `pre-sync-spec-suffix-graft` e8b8d54c7, `pre-sync-review-hardening` edfdc4ac5, `pre-sync-b60-eff` 04898b1bf.
- Post-push state: `post-sync-2026-12-19-{master,gguf-sampling-defaults,spec-suffix-graft,review-hardening,b60-eff}` (tag objects 469212fca, 958047710, 28e52c80c, b4bfac4e9, bfe1685f5; peeled = branch SHAs above).
- The 0003 docs commit cites pre-rebase hashes (cb19d2d35/ad404400a/603107556); they remain resolvable via the pre-sync tags — noted in the doc itself.

## Compile gate (evidence for "release-ready" code)
`~/build-sync-check` on R9 (clone `~/llama-work`), Release, icx/icpx oneAPI 2026.3, GGML_SYCL=ON GGML_CPU=ON GGML_NATIVE=ON GGML_VULKAN=OFF, targets `common` + `ggml-sycl`, -j8: **EXIT=0, zero errors** (log R9:~/sync-check-build2.log). Rebuilt-tree code paths proven byte-identical to the gated tree (docs-text-only delta). Prod `~/llama.cpp` + its binary: untouched throughout (still feat/review-hardening @ edfdc4ac5 lineage).

## PR #35122 "sycl: remove the buffer reset hook" — RESOLVED: cherry-picked + shipped
- HELD stance discharged: the B60 test matrix = capstone deploy gauntlets (32K/128K needles + decode + CAT, four runs) — all green, decode benefit consistent (final prod runs acc 2.65, decode 66). Cherry-pick = commit c897a7270 on feat/b60-cap, pushed 2026-12-19. Details history: `audit/PATCH-AUDIT-10.md`.

## Orphan commit note
X1 `forkgh`/`docs-um780` carries orphan `8c0c0a61a` (qwen.py vocab fix, "convert dflash: run the target vocab handler on a typed instance"; also = patches/platform/0004). NOT carried into the shipped series: it touches `conversion/qwen.py` while the shipped series uses `qwen4exp.py`. Preserved on that branch; not applicable to the shipped stack (lead decision).

## op-prof diagnostic — NOT pushed, available on request
`GGML_SYCL_PROFILE_OPS=1` host-side per-op dispatch timer + node counters (~64 LOC, ggml-sycl.cpp). Used for the per-op breakdown (REPORT.md §11: pp2048 517.8 t/s, tg128 40.1 cold; MUL_MAT_ID fan-out 4,070 ~= 512x top_k 8). Kept at `patches/platform/b60\0002-sycl-op-prof-diagnostic.patch` (R9 source: `~/b60eff/perf/op-prof.patch`). Explicitly excluded from the push set per lead.

## AOT finding — investigated, negative result (do NOT act)
In-tree comment evidence: AOT ESIMD MoE GEMM measured 1.7-3.9x SLOWER than JIT, and `-doubleGRF` hung a server. Prod stays on JIT. Recorded here so it is not re-investigated.

## W1 note (for the eventual scratch A/B, not acted on)
The W1 mechanism is `-ub`-driven, not `-b` (rows/expert, FG_BN=32). When a scratch A/B is run: try `-ub 1024` first, not `-b 4096` alone.

## Fixed-config note
X1 mirror `C:\Projects\llama.cpp` remote `forkgh` pointed at the dead `Yonneh0/llama.cpp.git`; fixed to `Yonneh0/llamap.cpp.git` on 2026-12-19 (required for the mirror fetch step; mirror branches then updated to the pushed state; `docs-um780` checkout left untouched).

## Patch artifact inventory (final, from pushed commits)
- `patches/seppia/series\0001..0011` — full 11-patch stack, regenerated from final tips (pre-fixup versions in `series\history-2026-12-19\`).
- `C:\Projects\MS-R1\port\0001..0014` — port series; b60 subset (0008-0014) regenerated from final commits (pre-fixup in `port\history\b60-subset-2026-12-19\`); README.md documents map/apply-order/proof pointers.
- `patches/platform/b60\0001` — T6b from pushed tip bea2fad7d; `0002` = op-prof DIAGNOSTIC (not pushed); README.md.
- Reconstruct the pushed state at any time: `git fetch` the fork (branches + tags) or `git am` the series onto 79513e8fb.

## Process notes
- Rebases done in clone `~/llama-work` only; prod tree never mutated. Pre-sync tags pin the pre-rebase state.
- Commit messages rewritten self-documenting (what/why/verified + campaign numbers); ASCII-only code/comments/messages; trailers `Assisted-by: impl4` on the 6 content-changed commits.
- T6b rebased byte-identical pre/post upstream-sync (patch-id 57b5c5af at rebase time; post-polish content = same logic, DEBUG-level log, jargon scrubbed).