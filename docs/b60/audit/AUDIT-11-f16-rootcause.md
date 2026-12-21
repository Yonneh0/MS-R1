# AUDIT-11 — F16 correctness-gate root cause (PARTIAL — stopped early on lead STOP order)

Date: 2026-12-19, agent `auditor4` (read-only). Source: `C:\Projects\llama.cpp` @ feat/review-hardening lineage.
Status: **PARTIAL**. Sections 1-4 done at source level; section 5 (upstream posture) and several
verifications remain — listed in §7. All findings below are from reading current source, not from
memory of AUDIT-6.

## 0. Question recap

Stock prod build = F32 (GGML_SYCL_F16=OFF, DYNAMIC_PRECISION default F32). Greedy gate (temp 0,
seed 42, 3 prompts) FAILED on the full-F16 build: all 3 prompts diverged vs F32 (code prompt
3900 vs 2119 chars). Separately, `GGML_SYCL_DYNAMIC_PRECISION=F16/BF16` env on the STOCK build gave
+50% prefill and was NEVER gated. Task: explain at source level why F16 changes outputs, rank
hypotheses, design discriminating experiments.

## 1. What GGML_SYCL_F16=ON actually changes (build-flag mechanism map)

Compile-time definition: `ggml/CMakeLists.txt:255` -> `ggml-sycl/CMakeLists.txt:211-212`
(`add_compile_definitions(GGML_SYCL_F16)`).

| # | Change | File:line | Numeric effect |
|---|--------|-----------|----------------|
| 1 | `dfloat`/`dfloat2` = `sycl::half`/`sycl::half2` (vs float/float2) | common.hpp:252-258 | dequantize math in MMVQ/DMMV/dequantize.hpp runs in f16 (e.g. dequantize.hpp:43-49, 63-72) |
| 2 | Dynamic-precision default F32 -> F16 | common.hpp:141-145 (`GGML_SYCL_DYNAMIC_PRECISION_DEFAULT`) | XMX dequant-GEMM operand type flips to f16 unless env overrides |
| 3 | `ggml_sycl_mad(float& acc, half2, half2)`: product computed in f16 then widened | common.hpp:1043-1046 | FA vec-dot KQ: f16*f16->f16 product, f32 accumulate (F32 build: f32*f32) |
| 4 | `ggml_sycl_mad(half2& acc, half2, half2)`: pure half2 accumulate | common.hpp:1055-1057 | **NO CALLERS FOUND** in ggml-sycl tree (grep `ggml_sycl_mad(` -> only fattn-tile.hpp:386 with float acc, fattn-common.hpp:88 with float acc). Dead code. |
| 5 | DMMV partial sums become `sycl::half2` | dmmv.cpp:60-64, 87-95, 107-112 (and reorder variant 138-142, 163-171, 213-218) | **REAL half accumulation across K** — but see §2: DMMV does not handle IQ4_XS |
| 6 | oneMKL/oneDNN GEMM `use_fp16=true` (carries `TODO(Yu) SYCL capability check`) | ggml-sycl.cpp:3326-3330 | library GEMM runs half operands; f32 out |
| 7 | F16 GEMM branch: dequant src0 -> f16 (`to_fp16_sycl`), convert src1 -> f16, `dpct::gemm real_half` or oneDNN half GEMM | ggml-sycl.cpp:3372-3419; gated by `ggml_sycl_src1_f16_ok` (common.hpp:158-162) | quantized-weight prefill via half GEMM instead of f32 |
| 8 | DMMV eligibility requires `ggml_sycl_src1_f16_ok(dst)` | ggml-sycl.cpp:5326-5329 | compile-time-F16-build only gate |
| 9 | `mul_mat_uses_onednn`: F16 build + (F16 or quantized contiguous src0, no acc-prec request) -> oneDNN | ggml-sycl.cpp:7187-7192 | graph-compat classification change |
| 10 | FA tile: the 4x Q downscale (overflow guard for missing `v_dot2_f32_f16`) applies ONLY when `SYCL_FAST_FP16 && !GGML_SYCL_F16` | fattn-tile.hpp:481-485 | F16 build skips the downscale+rescale -> different KQ rounding |
| 11 | fattn-common vec-dot: F16 build multiplies half2 K x half2 Q (f32 acc); F32 build widens both to f32 first | fattn-common.hpp:86-91 | operand rounding on Q |

Note: `SYCL_FAST_FP16` is unconditionally defined (common.hpp:57) — Q-side f16 staging in fattn-tile
exists in BOTH builds; items 10-11 are the F16-build deltas.

## 2. Accumulation dtype chain — the bug-vs-rounding discriminator (VERDICT: f32 everywhere on the IQ4_XS path)

| Path | Accumulator | Evidence |
|------|-------------|----------|
| XMX fused dequant GEMM (joint_matrix) | **f32** | fused-gemm.cpp:1033 `mx::joint_matrix<..., float, use::accumulator, ...>`; header comment fused-gemm.hpp:143-144 "the accumulator is f32, which meets any request" |
| ESIMD grouped GEMM (device-sched MoE) | **f32** | fused-gemm-esimd.cpp:1478 `simd<float, RC*NW> acc`, :1590 `xmx::dpas<8, RC, float, float>`, :1602 `total[g][nt] += acc[g][nt]` (f32) |
| MMVQ (decode GEMV, vecdotq.hpp) | int dp4a (exact) + f32 scale | vecdotq.hpp:907-934; the ONLY F16-build delta: scale product `dm4*ds8` computed in f16 then converted (:919-923) vs f32 product (:925-930) -> ~2^-11 relative error on the scale, not on the sum |
| MMQ (batch<=32 quantized GEMM) | int dp4a + f32; **no GGML_SYCL_F16 ifdefs at all** | mmq.cpp — half2 appears only as quant-format scales (inherent), kernel numerics identical across builds |
| DMMV | **half2** (dmmv.cpp:61) — the one true half accumulator | BUT dmmv.cpp type dispatch (lines 1990-2184) covers Q2_K..Q8_0, Q1_0, Q4_0/1, Q5_0/1, F16, BF16 — **NOT IQ4_XS** (grep: zero iq4_xs hits in dmmv.cpp) |
| FA tile (KQ_acc) | f32 | fattn-tile.hpp:457 |
| FA DPAS (q4_0/q8_0 KV) | f32 S + f32 softmax; P rounded to f16 for the second dpas **in both builds**; no F16 ifdefs | fattn-dpas.cpp:227-231, 397-426, 468, 526 |

**Consequence for our model (UD-IQ4_XS):** there is NO half/half2 accumulation on any IQ4_XS path at
current source. AUDIT-6 T2b's "half2-accumulation risk ... real for IQ4_XS dots" is **REFUTED** for
the fused/grouped-GEMM and MMVQ paths; the only half accumulator (DMMV, dmmv.cpp:61) serves the
Q*_K/Q4_0/Q5_0/Q8_0/F16/BF16 weight types we do not use. The F16 delta on IQ4_XS is **operand
rounding** (weights dequantized/staged to f16, activations converted to f16, FA Q to f16, scale
products in f16) with f32/int accumulation underneath. Expected logit delta: O(1e-3..1e-2) relative,
not O(1) blowup — unless a genuine bug exists in one of the unvalidated half paths (see H3).

Caveat (honest flag): this is a static-read verdict. Runtime confirmation that the gate runs actually
took these paths (especially: which FA kernel ran, and whether decode IQ4_XS went MMVQ vs ESIMD
fused) was NOT done — that needs log/trace evidence from impl6.

## 3. DYNAMIC_PRECISION=F16 env on the STOCK F32 build — consumers, and is it "only MoE"?

Parsed: ggml-sycl.cpp:474-477 via `ggml_sycl_get_env_precision` (names F16/BF16/TF32/F32 at :131-148;
warn+fallback on unknown at :148); logged at :608-611. Global at :129 (default F32 in F32 builds).

Consumers (complete grep of `g_ggml_sycl_dynamic_precision`):
1. fused-gemm.cpp:1365 (dense fused dequant GEMM gate), :1432 (grouped host-sched), :1631 (grouped
   device-sched): all return false when == F32. So the env turns ON **both** the dense MUL_MAT fused
   GEMM (called from ggml-sycl.cpp:3366-3370) **and** the MoE grouped GEMM (device path :5914-5943,
   fallback :6076-6091). NOT MoE-only.
2. ggml-sycl.cpp:5915, :6080, :7229: when != F32 and type is XMX-gather-enabled (IQ4_XS qualifies,
   fused-gemm.hpp:115), trigger `opt_for_reorder_id` — the SoA weight repack. So the env also changes
   the weight LAYOUT for IQ4_XS (reorder extras).
3. common.hpp:158-162 `ggml_sycl_src1_f16_ok` feeds the DMMV gate — but that gate is compiled only
   under `#ifdef GGML_SYCL_F16` (ggml-sycl.cpp:5326-5329), so on a STOCK build the env does NOT
   enable DMMV src1-f16 conversion.

So: the env's effect on the stock build = XMX f16-operand dequant GEMMs (dense + MoE) + IQ4_XS
reorder activation. Accumulation stays f32 (§2). This is consistent with the measured signature
(+50% prefill, tg unchanged): prefill GEMMs switch to XMX f16 operands; decode batch=1 goes through
the MMVQ-fused path (ggml-sycl.cpp:5902-5906) which the env does not touch.

**AUDIT-6 T2b verification result: the suspicion "DYNAMIC_PRECISION accumulates half2" is REFUTED at
current source.** What remains true: operand f16 rounding + the unvalidated MKL/oneDNN-half paths
only matter in the F16 *build*, not in the env path (stock build keeps use_fp16=false at
ggml-sycl.cpp:3326-3330 since that is `#ifdef GGML_SYCL_F16`).

Important nuance re the "both fail" claim (REPORT §8): the env path was never gate-tested, and per
§2-3 it shares the operand-rounding mechanism with the build path but NOT its compile-time changes
(dfloat=half dequant math, mad-f16 products, MKL-fp16, FA 4x-scale skip). They can therefore diverge
in behavior; each needs its own gate. Do not infer one from the other.

## 4. Ranked hypotheses + discriminating measurements (for impl6)

- **H1 (leading): benign f16 operand rounding amplified by greedy chaos.** Mechanism: f16 staging of
  weights/activations/Q (items 1,3,6,7,10,11 above + env-path operand rounding) gives per-logit
  deltas ~1e-3..1e-2; at temp 0 any top-2 logit near-tie flips, and one flipped token rewrites the
  KV cache -> divergence cascades. 3/3 prompts diverging over long generations is the EXPECTED shape
  of chaos amplification, not evidence of a bug.
  Discriminators: (a) `--probabilities` first-token top-k: expect small absolute deltas (<~0.05) and
  mostly-identical top-3; (b) ppl A/B (F32 vs F16 on fixed corpus): expect within ~1%; (c) divergence
  point per prompt: expect variable, late, prompt-dependent first-differing token; (d) needle at
  depth: expect pass.
- **H2: genuine half2-accumulation precision loss.** REFUTED at source for IQ4_XS (§2). Would only
  apply if weights were Q4_K/Q5_K/Q6_K/Q4_0/Q5_0/Q8_0 (DMMV half2 acc, dmmv.cpp:61) — they are not.
  Keep as residual only if impl6's runtime trace shows DMMV kernels executing (it should not for
  IQ4_XS). Discriminator: kernel-level trace/`GGML_SYCL_DEBUG` showing which mul_mat kernels ran.
- **H3: wrong-kernel-selection / genuine bug in an unvalidated half path.** Candidates: the
  `TODO(Yu) SYCL capability check` on MKL/oneDNN use_fp16 (ggml-sycl.cpp:3327); the oneDNN half GEMM
  branch (:3404-3409); FA 4x-scale skip interaction (fattn-tile.hpp:481-485); reorder-repack
  correctness for IQ4_XS under the env (losslessness NOT yet verified — see §7).
  Discriminators: NaN/Inf in outputs/logits; divergence at token 0-1 (structured, not chaotic);
  identical divergence across seeds; BF16/TF32 env runs matching F32 while F16 env does not.
- **H4: FA-kernel delta.** The gate ran `-fa 1`; which FA kernel served it (oneDNN vs MKL vs tile vs
  vec) is unknown. fattn.cpp:159-208, 258-259 dispatch order: oneDNN (>=32 Q tokens, supported),
  MKL (mask, gqa>=2, n_kv>=1024, standard shape), DPAS (q4_0/q8_0 KV only — NOT our case), tile/vec.
  If MKL-FA or oneDNN-SDPA served prefill, the F16 build's fp16 conversion of K/V/Q there is a
  separate numeric surface. Discriminator: FA env knobs (below) A/B on the greedy gate.

## 5. Upstream posture — REMAINING (not done before STOP order)

Planned: docs/backend/SYCL.md F16 wording; tests/test-backend-ops tolerance regime for SYCL; upstream
issues/PRs on GGML_SYCL_F16 accuracy (AUDIT-6's unverified lead: issue #22413); how CUDA/Vulkan F16
builds are treated in CI. NOT DONE — do not cite anything here as upstream evidence yet.

## 6. Rebuild-free A/B bisection ladder (env knobs, all from ggml-sycl.cpp:440-508)

Minimum set for impl6, all runnable on BOTH the stock F32 build (env-only) and build-f16:

Ladder A — stock build, isolate the env path (no rebuilds):
1. Baseline greedy gate, no env (= reference outputs we already have).
2. `GGML_SYCL_DYNAMIC_PRECISION=F16` (reproduce the +50% config) -> greedy gate. THIS IS THE
   MISSING GATE TEST. If it matches F32 baseline, the env path is behaviorally safe.
3. `GGML_SYCL_DYNAMIC_PRECISION=BF16` and `=TF32` -> greedy gate. BF16-vs-F16 split isolates
   mantissa/range effects; TF32 isolates the XMX-operand mechanism from f16 specifically.
4. `GGML_SYCL_DYNAMIC_PRECISION=F16 GGML_SYCL_MMID_SCHED=0` -> kills device-sched MoE grouped GEMM
   (bit0; common.hpp:115-117, ggml-sycl.cpp:5881) -> isolates MoE grouped GEMM from dense fused GEMM.
5. `GGML_SYCL_DYNAMIC_PRECISION=F16 GGML_SYCL_XMX_GATHER_TYPES=0` (ggml-sycl.cpp:464; type mask,
   fused-gemm.hpp:111-140) -> disables XMX fused/grouped GEMM entirely for all types -> isolates
   "f16 operands" from "this kernel family"; falls back to library GEMM.
6. `GGML_SYCL_ENABLE_OPT=0` (ggml-sycl.cpp:443) -> disables the reorder/opt pipeline (layout change
   from §3.2) -> separates layout-repack effects from precision effects.

Ladder B — build-f16, isolate compile-time changes:
7. build-f16 + `GGML_SYCL_DYNAMIC_PRECISION=F32` (AUDIT-6 guidance (b)): keeps dfloat=half dequant,
   mad-f16, MKL-fp16, FA-scale-skip, but turns OFF the XMX f16-operand GEMMs. B vs A2 vs stock
   triangulates runtime-precision vs compile-time changes.
8. build-f16 + FA knobs: `GGML_SYCL_FA_ONEDNN=0` / `GGML_SYCL_ENABLE_MKL_FA=0` /
   `GGML_SYCL_ENABLE_FLASH_ATTN=0` (all default 1; ggml-sycl.cpp:446-449, 492) -> tests H4.
9. build-f16 + `GGML_SYCL_MMID_SCHED=0`, `GGML_SYCL_ENABLE_ESIMD=0`, `GGML_SYCL_MMID_ESIMD=0`,
   `GGML_SYCL_ENABLE_XMX_ESIMD=0` (defaults 1; :455-458) -> kernel-family isolation for MoE.

Measurement protocol per rung (impl6): same 3-prompt greedy gate + `--probabilities` first-token
top-k diff vs F32 baseline + ppl on a fixed slice + needle-at-depth; record first-differing token
index per prompt. Divergence-at-token-0/NaN => H3; chaotic late divergence + small logit deltas =>
H1; ppl degradation beyond noise => escalate.

## 7. Remaining work (for a resumed agent)

1. §5 upstream posture survey (docs, tests, issues/PRs incl. #22413 lead).
2. Verify IQ4_XS reorder (SoA repack, `opt_for_reorder_id` / reorder_qw family) is bit-lossless
   (layout-only) — not yet read.
3. Runtime confirmation of which kernels the gate actually exercised (FA kernel choice; decode IQ4_XS
   MMVQ-vs-ESIMD; whether any DMMV kernel ran) — needs R9 logs or GGML_SYCL_DEBUG capture.
4. git log/blame on dmmv.cpp:60-64 half2 accumulator and the F16 default flip (common.hpp:141-145)
   for upstream intent context.
5. Read convert.cpp:614, gemm.hpp:66, dmmv.cpp:2027-2057, dequantize.hpp:727-798 F16 sections
   (queued, not read).
6. Recommendation tree (was to be the final section): draft in §8 below, to be finalized after §5.

## 8. Recommendation tree (DRAFT — finalize after remaining items)

- Evidence shape A: first-token logit deltas small, ppl within noise, needle passes, divergence
  chaotic/late across all 3 prompts (H1) -> **ship F16 behind a quality eval**: prod candidate
  `GGML_SYCL_DYNAMIC_PRECISION=F16` (env-only, +50% prefill) after ppl+needle+agentic suite passes;
  full-F16 build (2.1x standalone) as opt-in eval build. Document as approximate-fast mode.
- Evidence shape B: divergence at token 0-1, NaN/Inf, or F16-env diverges while BF16/TF32 match F32
  (H3) -> **fix X first**: isolate via ladder A rungs 3-6; suspect MKL/oneDNN-half unvalidated path
  (ggml-sycl.cpp:3327 TODO) or FA-scale interaction; do not ship any F16 variant.
- Evidence shape C: build-f16 diverges but env-F16 on stock does not -> compile-time changes are the
  cause; bisect with rung 7 + FA knobs; likely FA 4x-scale skip or dfloat dequant; decide per-kernel.
- Evidence shape D: ppl/needle degrade beyond noise in any rung -> **abandon** prod F16; keep
  standalone-only, file upstream issue with the repro.