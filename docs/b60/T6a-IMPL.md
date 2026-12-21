# T6a-IMPL — mul_mat_id host-wait removal / F32 device-scheduled MoE GEMM

Date: 2026-12-19 · Agent: impl7 (ENGINE-PATCH) · Branch: `feat/b60-eff-t6a` off `feat/b60-eff` @ `bea2fad7d`
Clone: R9 `~/llama-work-t6a` · Build: R9 `~/build-t6a` (flags mirrored from `~/build-graph` cache, VULKAN=OFF — build-time only, no SYCL-path impact per REPORT §11)
Spec: `audit/AUDIT-9-structural-blueprints.md` §T6a. Status: **patch v1 applied, compile check running.**
Diff artifact: `scratch/t6a-v1.diff` (also R9 `~/b60eff/impl7-t6a/t6a-v1.diff`).

## 1. Mechanism — what actually blocks F32 (verified in the rebased tree, line numbers current)

Chain for prefill `MUL_MAT_ID` in the prod F32-centric build (`GGML_SYCL_F16=OFF` ⇒ dynamic-precision default F32, common.hpp:141-145):

1. `ggml_sycl_mul_mat_id_device_sched_eligible()` (ggml-sycl.cpp:6024-6032) returns **true**: `MMID_SCHED_DEVICE` bit default-on (:132, env parse :475), `src1->ne[2] != 1` (prefill), contiguous src0, I32 ids, F32 src1/dst. The eligibility fn does **not** check dynamic precision.
2. The device branch is **entered** (:6061) and calls `ggml_sycl_grouped_dequant_gemm_device()` (:6069).
3. Inside, `ggml_sycl_grouped_dequant_gemm_device_supported()` (fused-gemm.cpp:1326) **declines at :1335**: `dynamic_precision == F32 → false`. IQ4_XS itself is fine everywhere else: gather-enabled by default (`GGML_SYCL_XMX_GATHER_TYPES_DEFAULT = ~0`, common.hpp:112; IQ4_XS bit = 1<<2), `fg_visit_type` covers `block_iq4_xs` (fused-gemm.cpp:91), shape gates pass — proven by the §8 F16 build running this exact path on this exact model.
4. Falls through to the host-wait fallback: ids D2H memcpy + `stream->wait()` (:6097-6103, site **S1**), host counting sort (:6170), per-expert library-GEMM loop (:6240-6267); second `stream->wait()` after the skip-zero kernel (:6198, site **S2**).
5. Graph side: `check_graph_compatibility` (:7407) → `ggml_sycl_mul_mat_id_needs_sync` (:7362) = `!eligible || !device_supported(...)` → **true** → whole cgraph declined (:7449-7453). This is BRIEF gate (c); §8 T6b measured 46 declined cgraphs from it.

## 2. WHY F32 is excluded — policy, not a missing kernel, not an unfinished path

- common.hpp:133-134: *"GGML_SYCL_DYNAMIC_PRECISION: operand type of the XMX dequant-GEMM paths. F32 turns them off and keeps the library GEMM in f32."*
- The XMX combo table (xmx.hpp:119-131) has **8 combos: fp16×5, tf32×1, bf16×2 — no fp32-operand combo exists**. Intel DPAS has no fp32 mode. So "F32 dynamic precision" is a deliberate policy: never run XMX fused GEMMs; use the (oneDNN/MKL) library GEMM in true f32.
- Provenance: the gate arrived with #29245 (grouped MoE XMX GEMM) / #30156 (device-side MoE scheduler). #30156's commit message shows the graph-compat integration was done carefully (BN==FG_BN check, reorder-ahead-of-recording). Nothing in-tree suggests an unfinished F32 path — the exclusion **is** the precision-fidelity policy, inherited.
- Consequence: in the F32 build the device path is attempted and declined at the last moment; the node still pays S1+S2 and poisons graph capture for the whole cgraph.

## 3. Proof of scope — what a TRUE-F32 device-scheduled GEMM would need

- No fp32 XMX combo exists (hardware fact). A true-f32 fused dequant GEMM would be a **new non-XMX kernel family** (SIMD/FMA-based, no joint_matrix DPAS): est. **600-1,000 LOC + validation**, and expected performance ≈ the library GEMM it would replace (dequant-fusion saves a memory pass; the GEMM itself dominates and the library sgemm is already tuned). **Verdict: not worth it.** The prize is the sync-free schedule + graph capture, not the GEMM arithmetic.
- The existing kernels (fp16/bf16/tf32 operands, fp32 accumulate, fp32 dst) already run this model's IQ4_XS `mul_mat_id` on B60 — proven by the §8 F16 build (2.1× prefill) and upstream tests. Only the policy gate keeps them out of an F32 build.

## 4. Patch v1 — opt-in device-scheduled MoE GEMM for F32 builds

Design principle (lead's preference): **enable the existing-but-gated path**, behind an opt-in bit, because the operand precision (bf16/tf32 per the combo picker) is a behavior change — same class as `GGML_SYCL_F16`, which §8 showed is prod-ineligible without a quality gate.

Diff: 3 files, **+18/−5** (full diff: `scratch/t6a-v1.diff`):

| # | File:site | Change |
|---|-----------|--------|
| 1 | common.hpp:115-122 | new bit `GGML_SYCL_MMID_SCHED_F32 = 1 << 2` in the mmid_sched mask + comment |
| 2 | common.hpp:151-158 | helper `ggml_sycl_mmid_device_path_allowed()` = `dynamic != F32 ∥ bit set` |
| 3 | fused-gemm.cpp:1334-1339 | `device_supported` F32 clause → `!ggml_sycl_mmid_device_path_allowed()` |
| 4 | ggml-sycl.cpp:475 | env mask `& 3` → `& 7` (`GGML_SYCL_MMID_SCHED` now accepts the bit) |
| 5 | ggml-sycl.cpp:6062-6064 | device-branch reorder install uses the helper |
| 6 | ggml-sycl.cpp:7384-7386 | `mul_mat_id_reorders_src0` (graph-capture mirror) uses the helper |

**Scope kept tight:** the fused-dequant-GEMM gate (fused-gemm.cpp:1069) and the host-scheduled grouped-GEMM gate (:1136) **keep** the f32 policy — only the device-scheduled (sync-free) path is lifted. Default (bit unset) = byte-identical behavior to today.

### Why correct

- `needs_sync` (:7373) = `!eligible || !device_supported` → with the bit set and IQ4_XS shapes passing, `device_supported` returns true → `needs_sync` false → `check_graph_compatibility` stops declining at :7449.
- The compute path (:6061) and the capture mirror (:7384) consult the **same** predicate, so the reorder state recorded at capture equals the state at replay — the invariant :7436-7437 exists to protect.
- Fall-through risk (device_supported true but launch fails → host fallback with `wait()` during capture) is **pre-existing and identical in F16 builds today**; `device_supported` checks everything the launch needs (combo, BN==GGML_SYCL_FG_BN=32, shapes, device limits), so no new risk class.
- Decode untouched: `ne12 = 1 ≤ MMVQ_MAX_BATCH_SIZE` (8, common.hpp:269) takes the fused MMVQ path before any of this (:6049-6053).

## 5. What the GPU window must prove (test plan)

- **A. Correctness gate (§8 protocol):** greedy temp-0 seed-42, 3 prompts × {stock F32, F32 + `GGML_SYCL_MMID_SCHED=5`} — **expect divergence** (bf16 operands); this is the quality-eval datum, not a pass/fail.
- **B. Graph engagement:** F32 build + `GGML_SYCL_ENABLE_GRAPH=1` + `MMID_SCHED=5`: expect "enabling SYCL graphs" per backend and **zero** "disabling SYCL graphs due to host wait in MUL_MAT_ID" (the 46 declined cgraphs from §8 T6b → ~0).
- **C. Perf A/B (standalone, BRIEF protocol):** pp512/pp2048 + server pp12K: {stock F32} vs {F32+bit, graphs on} vs {F32+bit, graphs off} — isolates the MoE-GEMM win from the graph-replay win.
- **D.** `test-backend-ops` MUL_MAT_ID cases with the bit set (covers the skipped-slot device-schedule paths #30156 added).

## 6. Risks / honest limits

- **Precision:** bf16 operands (7-bit mantissa) for the MoE GEMM when the bit is on — the picker prefers bf16 over tf32 for UNDEFINED src1 requests (xmx.hpp:298-302 modes order). If the quality gate fails, the tf32 lever exists (`GGML_SYCL_DYNAMIC_PRECISION=TF32` build-wide, or a picker tweak scoped to this path — follow-up).
- The bit is **opt-in**; prod stays F32-exact until that decision is made.
- Graph capture with the bit on still requires `GGML_SYCL_ENABLE_GRAPH=1` and the T6b per-device work for 2-card (already on `feat/b60-eff`).
- Untracked risk: none new — default path byte-identical.

## 7. Rejected alternatives (why not) — so the next agent doesn't re-derive them

- **"Async/pinned IDs so graphs stop declining"** (lead's suggested sub-patch): **structurally impossible.** The decline is not caused by the wait's *width* but by the node taking a host-schedule path at all: the schedule is host C++ that cannot be replayed, and `wait()` is illegal on a recording queue. Pinned/async IDs remove neither. 
- **Unconditional gate removal (no flag):** silent behavior change; §8 proved F16-class divergence is prod-ineligible without a quality eval. Rejected.
- **Segmented graph capture around sync islands** (capture/replay sync-free segments, run mul_mat_id eagerly between): real option (~50-100 LOC in the ggml-sycl graph path), but novel capture semantics + buffer-lifetime risk across segments. Only worth it if the precision trade of §4 is rejected AND the 59% graph win is still wanted. Filed as future work, not v1.
- **Scheduler-level split at sync islands** (ggml-backend.cpp): invasive core change, upstream-hostile. Rejected.

## 8. P3 — REPEAT anomaly (interim verdict, 2026-12-19)

**Question (REPORT §11):** REPEAT = 16 nodes @ 162 ms/node (pp2048) / 258 @ 11.3 ms/node (tg128) — "anomalously expensive for a tensor-copy op". Lead hypothesis: one giant tensor (PLE/embedding) host-repeated or copied per pass.

**Finding 1 — the "giant tensor" hypothesis is DISPROVEN by shape math.** The only `ggml_repeat` call sites for this arch are in `src/models/qwen4exp.cpp` (GGUF: `qwen4exp`, n_embd=2048, `hyper_connection.count=4`, 41 layers, 256 experts top-8, nextn=1):
- :544 `res_hc` — wide-residual init: repeat [n_embd,1,n_tokens]→[n_embd,**4**,n_tokens]. Prefill (n_tokens=512): **16.8 MB**; decode: 32 KB.
- :698 `e_norm` (nextn/MTP), :1815 `v3`, :1203/:1208/:1217 (attn mask/pool) — same order or smaller.
- The per-layer-token-embd path (`-ot per_layer_token_embd=CPU`) runs on **CPU** (offloaded) and never appears as a SYCL REPEAT.

No repeat tensor exceeds ~17 MB. At B60 bandwidth the movement is **~0.07-0.2 ms**, not 162 ms — the measured cost is **~1000× the copy**.

**Finding 2 — the REPEAT dispatch path contains no blocking call (code-verified).** `ggml_sycl_compute_forward` (ggml-sycl.cpp:6454, head = split-buffer peer-access only) → `ggml_sycl_repeat` → `ggml_sycl_op_repeat` (binbcast.cpp:348) → `ggml_sycl_op_bin_bcast` functor (binbcast.cpp:100-264): pure host-side dimension arithmetic + one async `parallel_for`. No `wait()`, no memcpy, no sync anywhere. A pure-enqueue call cannot spend 162 ms of host time on its own.

**Finding 3 — so the 162 ms is queue backpressure misattributed to the REPEAT node.** The only things that block a SYCL enqueue are runtime backpressure (queue/command-list full) or an implicit sync; neither exists in the path. In pp, 942 `mul_mat_id` nodes take the host-wait fallback (§11 gate (c)); each fallback enqueues up to 128 per-expert library GEMMs with **no trailing wait** (ggml-sycl.cpp:6240-6267), and subsequent nodes enqueue behind that backlog. When the runtime applies backpressure, the blocked-enqueue time is billed to whichever node is dispatching — here REPEAT. This is exactly §11's open item (host-dispatch sums exceed wall by 3-4×, "dispatch calls include blocking waits").

**Finding 4 — pp vs tg.** pp's 162 ms is consistent with the mul_mat_id backlog (942 host-wait nodes). tg's 11.3 ms/node is **not** explained by that (tg mul_mat_id uses the MMVQ fused path, no host-wait) — tg's residual is flagged OPEN, needs the extended profiler (per-node distribution + shapes) to characterize.

**Verdict:** the REPEAT ops are architecture-inherent (the HC wide residual must materialize 4 copies) and **cheap** (~0.1 ms). The 162 ms/node is a **submission-side artifact of the mul_mat_id host-wait regime**, not an inherent cost. **P3 resolves with P1:** removing the mul_mat_id host-wait (T6a device-scheduled path / graph capture) removes the backlog that misattributes time to REPEAT. **No separate REPEAT patch is warranted** — the correct fix is the T6a path already implemented (§4).

**Confirming measurement (GPU window, cheap):** extend the op-prof diagnostic (`~/b60eff/perf/op-prof.patch`) to print (a) each REPEAT node's dst shape + its own dispatch time, (b) per-op min/max/avg. Expected: REPEAT shapes = the qwen4exp HC repeats (≤17 MB), highly variable times (backlog-correlated), anomaly shrinking under `GGML_SYCL_MMID_SCHED=5` (T6a). Extension can be prepared on request.