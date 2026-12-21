# PATCH-READINESS — B60 backport campaign audit (auditor3, 2026-12-18/19)

Scope: 10-patch series (`seppia-backports/series/0001..0010`), branches on the X1 mirror
(`C:\Projects\llama.cpp`), R9 items (T6b `04898b1bf`, op-prof `~/b60eff/perf/op-prof.patch`),
full `ggml/src/ggml-sycl` sweep, upstream sync scan `3740a6b60 → 79513e8f`.
Method: read-only. Patch pre/post image blob hashes verified against branch trees; all code claims
checked against the **series lineage** (`edfdc4ac5`), not the checked-out worktree (see §2).

## 1. Verdicts

| # | Patch | Verdict |
|---|-------|---------|
| 01 | server one-line perf summary | **RELEASE-READY** (comment scrub for upstream) |
| 02 | spec dflash2 adaptive draft width | **RELEASE-READY** (ship with 0010; log-text nit) |
| 03 | docs UM780 proof record | **NEEDS-REWORK** — §1/§2/§9 describe a different tree (§3) |
| 04 | docs static-baseline grounding | **RELEASE-READY** (content) |
| 05 | docs prefill floor 1866 | **RELEASE-READY** |
| 06 | docs graph-captured spec rounds closed | **RELEASE-READY** (file:line refs drift) |
| 07 | docs KV-lowbit/ngram/sm_70 closed | **RELEASE-READY** (file:line refs drift) |
| 08 | common GGUF sampling defaults | **RELEASE-READY** (stoi hardening recommended) |
| 09 | spec dflash2 n-gram suffix graft | **NEEDS-REWORK** — UB/OOB + stale-cache (§4) |
| 10 | review hardening | **NEEDS-REWORK** — fixes real bugs; R1/R2 from 0009 remain (§4) |
| R9 | T6b per-device graph capture (`04898b1bf`) | **RELEASE-READY** internal; 2 nits before upstream PR (§5) |
| R9 | op-prof (`~/b60eff/perf/op-prof.patch`) | **DIAGNOSTIC-ONLY** — do not push; keep in b60eff (§5) |

Series integrity: 0001/0002/0008/0009/0010 pre- and post-image blob hashes all match the branch
trees; the series applies cleanly on upstream `3740a6b60`. Docs patches 0004–0007 are content-clean;
their shared document carries 0003's staleness.

## 2. Lineage & branch state (action needed from lead/impl4)

- X1 mirror has **`docs-um780` checked out**, not `feat/review-hardening` (brief said the latter).
- Two parallel lineages exist:
  - **Old** (`docs-um780`): base `a105b1924` + `dflash2-qwen4` (`a64a7caf7`); carries an extra commit
    `8c0c0a61a` "convert dflash: run the target vocab handler on a typed instance" (conversion/qwen.py,
    +15/-1) that is **not in the 10-patch series** and not an ancestor of the series tip.
  - **Shipped series** (`feat/gguf-sampling-defaults` → `feat/spec-suffix-graft` → `feat/review-hardening`
    = `edfdc4ac5`): based on upstream **`3740a6b60`**; matches `series/0001..0010.patch` exactly.
- Consequences: (a) patch 0003's §1 branch table and §9.6 base-commit claim are stale (they cite
  `a105b1924`/`a64a7caf7`/`2a22c587c`/`17d09d8a0`); (b) 0003 §2's drafter-conversion provenance
  (commits `ec6b4ca5a`, `263d5a192`, `243040a2f`) references commits **absent from the shipped
  lineage** — `conversion/` at the series tip contains only `qwen4exp.py`; (c) decide whether
  `8c0c0a61a` (qwen.py vocab-handler fix) must be carried into the series lineage if the DFlash2
  conversion path is still used.
- R9 `~/llama.cpp`: HEAD = `edfdc4ac5`; T6b lives on branch `feat/b60-eff` (`04898b1bf`, parent
  `edfdc4ac5` — clean base); R9 has the `79513e8f` object locally.

## 3. Docs rework list (0003)

1. Update §1 + §9.6 to the actual base (`3740a6b60`) and actual commit hashes, or label the old
   hashes explicitly as historical ("original proof on a105b1924 + dflash2-qwen4; series rebased").
2. Fix §2 conversion provenance (carry the commits, point at the branch, or mark the drafter GGUF a
   non-reproducible build artifact).
3. Minor: `words = text.split( " ")` stray space in `qwen4_verify.py`; internal refs (UM780,
   switch.sh, q4kv.service, "seppia") are fine internally, scrub for any public destination.

## 4. Code blockers (0009/0010) — must fix before release

- **R1 (UB/OOB read):** `suffix_min=6, suffix_max=10` vs `LLAMA_NGRAM_MAX=4`
  (`common/ngram-cache.h`). `common_ngram` truncates 6..10-grams to 4-gram prefixes (documented
  behavior false), and `common_ngram_cache_draft` builds 5 `ngrams_cd` entries while
  `try_draft` indexes the 4-element `draft_min_sample_size_*`/`draft_min_percent_*` arrays at i=4
  (`common/ngram-cache.cpp:60-63,146-200`). Fix: clamp to `[1, LLAMA_NGRAM_MAX]` or extend the
  structure + threshold arrays; correct the commit message either way.
- **R2 (stale state):** graft n-gram cache persists per slot; 0010 resets only on shrink. A reused
  slot with a *longer* new prompt appends to the previous conversation's cache (stale suggestions,
  unbounded growth). Fix: prefix-mismatch detection (hash of first K tokens) → rebuild.
- Fixed-by-0010 (verified): per-seq EMA (0002 cross-slot contamination), self-validation of the graft
  (empty nc_dynamic/nc_static still drafts — `count_static` falls back to 1, neutral), log accuracy.
- Minor: plain DFlash v1 silently ignores `--spec-draft-suffix` (only DFlash2 ctor sets the flag);
  `unused_dynamic/unused_static` naming misleading (they are passed as the dyn/stat args).

## 5. R9 items

### T6b — `04898b1bf` "sycl: per-device graph capture for multi-device hosts" (7+/3-, ggml-sycl.cpp)
Replaces the unconditional multi-device bail in `check_graph_compatibility` with a log + comment; the
per-node locality scan (`graph_node_is_in_local_device`) still rejects foreign/split-buffer nodes, so
each `sycl_ex::command_graph` remains single-device. Field-verified: 339 per-device captures, 2× prefill
in combo with F16. Memory safety: no new allocations/lifetimes; removal of an early-return only.
- Nit 1: `GGML_LOG_INFO` fires on **every** call for multi-device hosts (original was DEBUG) — if this
  predicate runs per graph submission it spams logs; use DEBUG or log once.
- Nit 2: comment carries internal campaign refs ("b60-eff (AUDIT-9 T6b)") — scrub for an upstream PR.
- Nit 3: message says "capture enabled" but the function only declines to veto — wording.
- Verdict: **RELEASE-READY** internally; upstream-PR-viable after nits 1–2 (multi-device SYCL graphs is
  a genuine feature gap upstream fills).

### op-prof — `~/b60eff/perf/op-prof.patch` (97 lines, same base blob `e58957ccf` as T6b, no hunk overlap)
Env-gated (`GGML_SYCL_PROFILE_OPS=1`) host-side per-op dispatch timing + MUL_MAT_ID element counts,
`atexit` dump. Correct as a diagnostic; documented single-thread assumption (globals would race if
graph compute ever parallelizes); minor per-op ms truncation in totals; banner prints at static-init.
- Verdict: **DIAGNOSTIC-ONLY**. Do not push upstream; keep under `b60eff/perf`. If it must live in-tree,
  document it in `docs/backend/SYCL.md` or gate behind a CMake option — it does not belong in the
  release stack.

## 6. SYCL interface sweep (series lineage `edfdc4ac5`; ranked)

**TOP cherry-pick candidate — PR #35122 "sycl: remove the buffer reset hook" (open, not in 79513e8f).**
Verified present in our base: `ggml_backend_sycl_buffer_reset` wired at `ggml-sycl.cpp:1269/1296`;
`ggml_vbuffer_has_reset` at `ggml-alloc.c:465`; pool-generation bump at `ggml-alloc.c:1161` ("the reset
also freed the state of the tensors of the other allocators"); and #34202 (`d316259b1`, share compute
buffers draft↔target) is in our history. Net effect: every graph-allocator reserve bumps `pool->gen` →
target/draft graph capture reuse is blocked on the DFlash2 spec path. Lead-verified measurement: **+9.41%
spec-decode tok/s** on Arc Pro B70, Qwen4-35B-A3B + MTP (our exact model). Caution before applying: our
hook releases `tensor_extras` (reordered-weight/MMID metadata) — check the PR diff handles extras
lifetime (no leak / no stale extras) and test with XMX/MMID paths enabled. **Mark: #1 cherry-pick.**

- **[quick-win]** `ggml-sycl.cpp:2041` — "TODO: this function is unused and is a temporary hack to
  avoid breaking changes": dead code; remove or finish the refactor. Same class of cheap cleanup as T6b.
- **[quick-win]** `ggml-sycl.cpp:1893` — "FIXME: this is not thread safe": identify the shared state;
  multi-backend / `-ot` split configs are exactly where our lazy/-ot setup could hit it. Hardening.
- **[medium]** `GGML_OP_OFFLOAD_MIN_BATCH` default 32 (`ggml-sycl.cpp:8662`, used at `:8205` via
  `op_offload_min_batch_size`, field at `:1933`): ops below the batch threshold take a different
  (host/slow) path — decode batch=1 on B60 falls under it. Verify which path small-batch ops take;
  consider a lower default or document the trade for decode-heavy B60 service.
- **[medium]** MoE device scheduler gating (`ggml-sycl.cpp:5877` `ggml_sycl_mul_mat_id_device_sched_eligible`):
  requires F32 src1/dst, `src1->ne[2] != 1`, contiguous src0, i32 ids — batch=1 decode and F16-activation
  paths never take the device-scheduled grouped GEMM (matches the campaign note "F16 OFF = device-sched
  MoE disabled"). Investigate an F16/decode-eligible variant for B60 MoE decode.
- **[medium]** Graph gating stack for B60 boxes: CMake `GGML_SYCL_GRAPH` + env `GGML_SYCL_ENABLE_GRAPH`
  (default **0** per docs/backend/SYCL.md) + (pre-T6b) the multi-device bail T6b removes. Document the
  required build+env pair in the B60 runbook. Related: `GGML_SYCL_USE_ASYNC_MEM_OP` (`ggml-sycl.cpp:651`,
  default 1; auto-on with graphs at `:689`, capability-checked at `:693`) — confirm it stays on for B60.
- **[medium]** New upstream knob `GGML_SYCL_ENABLE_COMMU_FAST` (commit `e06355a36` in the sync range,
  default 0): fast GPU↔GPU comm for `-sm tensor` when GPUs share a SYCL context; driver-failure caveat.
  Evaluate on 2×B60. Also `GGML_SYCL_DEV2DEV_MEMCPY=2` (host-forward) is the documented stability
  workaround for multi-GPU garbled output — add both to the B60 runbook.
- **[medium]** `common.cpp:156` — "TODO: remove once zeMemAllocDevice refuses allocations beyond VRAM
  on BMG": Battlemage-specific allocation workaround. Verify against current B60 drivers; if the driver
  now refuses over-VRAM allocations, the workaround can be deleted (quick-win after verification).
- **[medium]** `ggml-sycl.cpp:4432` — "TODO: accuracy issues in MMQ": run the quality gate
  (`qwen4_verify.py` needle/agentic) on B60 to confirm Q4_K MMQ has no accuracy regression; keep as a
  known-issue note until then.
- **[moonshot]** `ggml-sycl.cpp:8150` — Mamba-1 not ported to SYCL (CPU fallback/error); feature gap,
  not a B60-Qwen4 blocker.
- **Quant-choice implication (lead-verified feed):** the Oct-2026 MXFP4 wave pre-dates our base and is
  in it: #29809 MXFP4 MoE took B60 gpt-oss-20b decode 30.88 → 77.49 t/s (2.51×) with +38–44% prefill;
  #29375 Q5_K multi-token gave +12% on Battlemage with spec-dec. B60's XMX fast paths are proven
  spectacular for MXFP4 MoE — our UD-IQ4_XS may not ride them. MXFP4-expert quants are a future
  candidate for the B60 service (measure before switching; quant change is a quality decision, not just
  perf).
- **2-card strategy (lead-verified feed):** #35165 shows upstream doing `-sm tensor` parallel on 2×B70
  SYCL (+6.2% prefill; decode *halved* by host-staged allreduce). Not an adopt-today for us, but the
  host-staged-allreduce decode cost strengthens the T6b per-device-graphs narrative (keep comm on-device;
  evaluate `GGML_SYCL_ENABLE_COMMU_FAST` if/when we go tensor-parallel).

## 7. AOT vs JIT on B60 (lead item 2)

- Prod build `~/llama.cpp/build` (R9): `GGML_SYCL_DEVICE_ARCH:STRING=` **empty** → JIT; Release.
  `ocloc` present (26.44.40734.8). Other build dirs exist (`build-f16`, `build-prof`, `build-graph`).
- In-tree AOT support is real: `CMakeLists.txt:256-309` — `GGML_SYCL_DEVICE_ARCH=bmg` matches
  Battlemage (XMX sub-group 16 group), with `-ze-intel-greater-than-4GB-buffer-required` +
  `-ze-opt-enable-auto-large-GRF-mode`.
- **Caution (in-tree comment, same file):** oneAPI 2026.2 AOT ignores `grf_size<256>` on ESIMD kernels
  → 128-register builds → ESIMD MoE GEMM measured **1.7–3.9× slower than JIT**; a `-doubleGRF` variant
  **hung a server on its first request**. Current options rely on IGC per-kernel register-pressure
  picking. So AOT is *not* a drop-in win today.
- PR #35186 (today 04:20 UTC) adds a pragma to suppress a compiler warning and its body admits an
  "apparent bug relating to invoking ESIMD from SYCL when compiled using JIT (ocloc) run-time compiler"
  — our JIT prod build is squarely in the affected configuration; known first-launch anomalies may
  relate.
- Recommendation **[medium]**: build an AOT variant (`-DGGML_SYCL_DEVICE_ARCH=bmg`) on R9, compare
  first-launch behavior + MoE GEMM throughput vs the JIT build before any prod switch; do **not** use
  `-doubleGRF`. Check #34895/#35109 for the arch-string discussion before filing anything upstream.

## 8. Upstream sync scan `3740a6b60 → 79513e8f` (16 commits; read from R9's object store)

- Only 3 commits touch `ggml/src/ggml-sycl`: `e0605ff11` (binbcast.cpp add() ut f16_fp32 crash fix),
  `4f883fdd5` (ggml-sycl.cpp, 118 lines: bf16 GEMV + permuted fp16/bf16; hunks at 2478–2731,
  4156–4229, 5412–5490), `e06355a36` (+5 lines: `GGML_SYCL_ENABLE_COMMU_FAST` + docs table).
- **No overlap** with T6b (`check_graph_compatibility`, ~7323) or op-prof (7035–7213): both apply
  cleanly on `79513e8f`. `4f883fdd5`'s GEMV changes do not touch our regions.
- Our stack's other files: only `b8cf501a3` (#35070 "move create_memory into the model classes")
  overlaps — it rewrites `src/llama-model.cpp` (763 lines). Patch 0008 inserts
  `llama_model_meta_val_f32/i32` right after `llama_model_meta_val_str` (~:4115 base) → **expect a
  merge conflict there on sync**; resolve by re-adding the two accessors at their new home.
- No upstream commit in the range touches `common/speculative.cpp`, `common/sampling.cpp`,
  `common/arg.cpp`, `common/common.h`, `tools/server/server-context.cpp`, or `docs/` → patches
  0001/0002/0009/0010 and the docs sync clean.
- Recommended sync order for impl4: rebase series onto `79513e8f` → resolve the `src/llama-model.cpp`
  conflict manually → re-apply T6b (and op-prof if kept in-tree) on top → cherry-pick #35122 →
  re-run the quality gate (`qwen4_verify.py`) + a spec-decode A/B for #35122.

## 9. Suggested action order for impl4

1. Fix R1/R2 (0009/0010 n-gram clamp + prefix-mismatch reset) — the only true code blockers.
2. Cherry-pick #35122 (buffer-reset hook removal) and A/B it on the DFlash2 path (+9.41% expected).
3. Update 0003 §1/§2/§9 (base/hashes/provenance); decide on `8c0c0a61a` and the dflash2-qwen4
   conversion commits.
4. Nit fixes: 0001 comment scrub, 0002 log-text wording, T6b log level + comment scrub.
5. Runbook: document the B60 graph-knob stack (CMake GGML_SYCL_GRAPH + GGML_SYCL_ENABLE_GRAPH=1 +
   T6b), DEV2DEV_MEMCPY=2 fallback, COMMU_FAST evaluation.
6. Optional experiments (non-blocking): AOT `bmg` build comparison; GGML_OP_OFFLOAD_MIN_BATCH tuning;
   MoE device-sched F16/decode variant investigation.

## 10. W1 follow-up: `-b 4096` MoE-prefill claim — source-level mechanism check (auditor3)

Claim (lead feed; sanmai blog 2026-05-08): default `-b 2048 -ub 512` leaves 25–30% of MoE prefill
throughput on the table on B60 SYCL; fix `-b 4096`. Prod runs exactly `-b 2048 -ub 512`.

**Source findings (series lineage `edfdc4ac5`):**
- **No 2048 boundary exists in the MoE/GEMM dispatch path.** Literal `2048` in ggml-sycl appears only
  at `fwht.cpp:383-384` (Walsh–Hadamard launch widths), `softmax.cpp:279` (kernel-size list), and
  `xmx.hpp:263` (a heuristic scoring constant) — none on the MUL_MAT_ID/prefill path.
- MoE tile constants (`fused-gemm.hpp:23-28`): `GGML_SYCL_FG_BN = 32` (N tile), `FG_KSPLIT = 4`,
  `GGML_SYCL_MMID_SCHED_MAX_EXPERTS = 4096` (expert-count cap, **not** tokens), `GGML_SYCL_FG_MAX_N = 64`.
  No token-count threshold, no head_dim/tile-count rounding boundary found.
- Dispatch structure (`ggml-sycl.cpp` `ggml_sycl_mul_mat_id`, ~:5905-5980): `MMVQ_MAX_BATCH_SIZE`
  gates the fused MMVQ path (decode, `ne12 <= max`); prefill goes to the device-sched grouped GEMM
  (`device_sched_eligible`: `src1->ne[2] != 1`, F32 src1/dst) or the per-expert loop. The only
  `-b`-dependent knobs found: `GGML_SYCL_PEER_MAX_BATCH_SIZE` (multi-GPU peer-access gate — gates
  OFF above the limit, wrong direction for this claim) and `common_moe_cache_fit`
  (`common/common.cpp:1242`, opt-in auto-fit; `moe_cache_fit_keep` protects explicit `-b`/`-ub`;
  not implicated by the prod cmdline).
- **Mechanism that does exist:** grouped-GEMM efficiency scales with M = rows per expert per ubatch
  (tokens × top_k / experts). At `-ub 512` on a 128-expert top-8 MoE that is ~32 rows/expert average
  → with BN=32 tiles most experts occupy ~1 tile row and routing skew leaves partial tiles;
  `-ub 2048/4096` gives 128–256 rows/expert → full tiles + amortized per-group setup. That is a
  plausible 25–30% MoE-prefill win — but it is a **`-ub` effect, not a `-b` effect**: with `-ub`
  fixed at 512, raising `-b` alone changes nothing per ubatch (identical per-ubatch work; only
  scheduler granularity changes).

**Verdict on W1:** the blog's "`-b 4096`" is likely a proxy for a larger ubatch (or their build's
default ub differs). Keep the planned A/B — `-b 2048 -ub 512` (baseline) vs `-b 4096 -ub 512`
(isolate -b) vs `-b 4096 -ub 2048` (isolate -ub). If the win appears only with -ub 2048, the prod
change is `-ub`, not `-b`.

**Memory risk:** scratch/compute buffers scale with **n_ubatch**, not n_batch → `-b 4096 -ub 512`
adds ~nothing; `-ub 2048/4096` multiplies per-ubatch scratch (attn mask, MoE routing buffers,
grouped-GEMM workspace) roughly linearly. 24 GB card, ~19.3 GB model → ~4–5 GB headroom; KV sized
separately. Measure at `-ub 1024` first if headroom is tight; do not jump straight to `-ub 4096`.
