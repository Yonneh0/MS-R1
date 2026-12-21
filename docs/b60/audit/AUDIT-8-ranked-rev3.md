# AUDIT-8 — RANKED-BACKPORTS rev 3 (T4)

Date: 2026-12-18, agent `auditor2`. Supersedes RANKED-BACKPORTS.md **rev 2** (left intact per boundary rules).
Inputs: AUDIT-2 landmines, AUDIT-5 erratum+verification, AUDIT-6 probe/F16 analysis, AUDIT-7 QSA row-lists,
impl's :8124 capture (HC engaged; FA-rows CPU-disabled; GDN 540 nodes; indexer non-XMX; XMX+MMID_ESIMD+FA_DPAS
compiled; ENABLE_GRAPH=0; F16=NO).

## Changes from rev 2

1. **STRIKE #1 "Fused HC mixer op for SYCL"** — shipped upstream (#26568 + #29132), already in our base
   (ancestry verified, AUDIT-5 §2), and **ENGAGED on R9** per the :8124 capture. The rev-2 implementation
   sketch is dead; nothing to build.
2. **NEW HEADLINE: SYCL command-graph engagement** (§2 below) — the capture proves graphs are compiled but
   runtime-off, and the gate structure is now fully mapped (four gates, not three).
3. **F16 build knob enters the top 3** (lead directive + AUDIT-6 §4): zero-LOC, build-flag-only, plausible
   prefill+decode win, clean HC-compatibility story, real numeric risk to A/B.
4. **QSA row-list group-size sweep: CLOSED for SYCL** (AUDIT-7) — path is CUDA-only in our base; #34959
   override has nothing to override here. Re-open only if SYCL top_k_rows + #33487 land.

## 1. Tonight's ranked list (rev 3)

| # | Item | Why now | Cost/risk | When |
|---|------|---------|-----------|------|
| 1 | **F16 build A/B** (`-DGGML_SYCL_F16=ON`): full-f16 run + `GGML_SYCL_DYNAMIC_PRECISION=F32` isolation run; greedy-diff + KL; confirm HC probes still log "enabled" | Capture shows F32-centric build; XMX DPAS precision default flips F32→F16, dfloat=half, MKL-fp16 (AUDIT-6 §4) | zero LOC; numeric risk = half2 accumulation on IQ4_XS dots + unvalidated MKL-fp16 path (TODO in code) | **tonight — impl's build-f16 already in flight** |
| 2 | **Command-graph engagement probes** (see §2): (i) `GGML_SYCL_ENABLE_GRAPH=1` run + log grep for which gate fires; (ii) single-device smoke test if a card can hold the model | Graphs are the campaign's root-cause #1 lever; gates fully mapped (AUDIT-5 §3) | (i) one env var; (ii) needs a config that fits one B60 (likely only a reduced-ctx smoke test) | tonight (cheap probes only) |
| 3 | **#35122 buffer-reset hook removal** (graph reuse across target/draft contexts) | measured B70 + Qwen4-35B-A3B w/ MTP: tg 91.4→100.0 (+9.4%) — our exact model family + our DFlash2 two-context shape | medium (buffer lifecycle; open PR rebase risk) | later, after 2 |
| 4 | **`GGML_SYCL_LIGHTNING_INDEXER=1` sweep** | capture: indexer engaged via NON-XMX path; env flips the fast path (lightning-indexer.cpp:568, `aligned && small_shape`) | one env var; verify greedy-diff quality | tonight A/B candidate |
| 5 | **XMX int8 / MoE grouped-GEMM quality** — keep ranked; #33745 (Vulkan, "merge ready", geomean +5.6% over 8 MoE models; Qwen3.6-35B-A3B +8.1%) as the design reference for gate+up+GLU / down+multi_add folding | capture: XMX compiled, MMID_ESIMD=1, FA_DPAS=1 → machinery live, quality unproven on B60 MoE | high effort (new/extended kernels); #34214 landmine discipline first | later |
| 6 | **#33717 `GGML_SYCL_MMID_SMALL_BATCH`** (batches 2..N stay on MMVQ) | DFlash2 verify batches are 2-7 rows | env knob if present in our tree; A/B | later |
| 7 | **#31748 large-GRF `flash_attn_tile`** (A770 pp512 +8.7%, spill 10.6→6.3 KB) | our pp attention D=256 GQA family | open PR, medium | later |

Closed this rev: HC fused op (shipped+engaged); QSA row-list sweep on SYCL (AUDIT-7); expert SSD-streaming
(proven N/A); H8 Hadamard (N/A-ish); llm-scaler (watch only).

## 2. Command-graph gates — honest assessment for 2×B60

Mapped gates (all feat/review-hardening, AUDIT-5 §3):
- **(a)** env `GGML_SYCL_ENABLE_GRAPH` default **0** (ggml-sycl.cpp:448; global :107) — one-line flip.
- **(b)** multi-device hard block: `check_graph_compatibility` returns false when
  `ggml_sycl_info().active_device_count > 1` (:7323-7327). **This count is global across backends**
  (`set_device_active` :8699-8707 counts every initialized device), so `--device SYCL0,SYCL1` ⇒ count=2 ⇒
  blocked even though each backend context is single-device. Verified, not assumed.
- **(c)** MoE host-wait: `GGML_OP_MUL_MAT_ID` + `ggml_sycl_mul_mat_id_needs_sync` ⇒ disable (:7356-7364).
  Our model is MoE; whether sync is needed depends on expert-weight reorder state (:7347-7349 reorders
  before recording) — statically unresolvable; the env=1 run's log will say.
- **(d)** NEW: `GGML_OP_FLASH_ATTN_EXT` via oneDNN ⇒ disable (:7366-7372). Prod runs `-fa 1`; if the MKL/FA
  path is oneDNN, graphs stay off even with (a) flipped. Log line: "disabling SYCL graphs due to … oneDNN".

**Prediction for impl's env=1 run:** graphs still OFF, log shows gate (b) "multiple devices" first (it is
evaluated before (c)/(d) per node loop order — actually (b) is checked up-front at :7434 before the node
scan, so it fires unconditionally on this topology).

### 2.1 Gate (d) deep-check (lead request, 2nd message)

**Q: does the graph-block trigger on any oneDNN op, or only on oneDNN-routed ops actually in the graph?**
Only on ops actually present AND routed to oneDNN. `check_graph_compatibility` scans the cgraph's nodes
(:7331 loop); the FA case (:7366-7372) fires only for a `GGML_OP_FLASH_ATTN_EXT` node whose
`ggml_sycl_get_best_fattn_kernel() == BEST_FATTN_KERNEL_ONEDNN` (fattn.cpp:452-454). An FA node routed to
DPAS/TILE/VEC does **not** trip it. Same structure for MUL_MAT (:7387-7392, `mul_mat_uses_onednn`).

**Q: is the check even compiled in?** `GGML_SYCL_GRAPH_DNNL_SUPPORTED` (ggml-sycl.cpp:51-56) compiles the
oneDNN checks **out** when oneDNN ≥ 3.12.3 ("matmul and inner product primitives compatibility with SYCL
Graph native recording mode on Intel GPUs"). **CONFIRMED by lead 2026-12-18: R9 oneDNN = 3.13.2
(dnnl_version.h MAJOR 3 MINOR 13 PATCH 2) → define present → :7367/:7387 compiled out in our binary; in
prod graphs are blocked only by (b) multi-device + (c) MoE host-wait.**

**FA routing priority (fattn.cpp:128-320):** ONEDNN first (q≥32 + onednn_supported, :160-163) → MKL (q≥32,
n_kv≥1024, `MKL_FA=1`, :187-208) → DPAS/TILE/VEC (:271-318). **Decode (q=1) never reaches ONEDNN/MKL** →
decode FA never trips (d); only *prefill* graphs are at risk. Prod KV is F16 (default with -fa 1) → oneDNN
native SDPA "at any KV length" (fattn-onednn.cpp:65-66) → prefill FA **will** route to oneDNN unless disabled.

**The knobs (lead's question — yes, they exist):**
- `GGML_SYCL_FA_ONEDNN=0` → `onednn_supported()` returns false (fattn-onednn.cpp:49-51) → prefill FA never
  picks oneDNN; falls through to MKL (if `MKL_FA=1`) or TILE/VEC.
- `GGML_SYCL_ENABLE_MKL_FA=0` → forces TILE/VEC native kernels (comment fattn.cpp:175 says exactly this).
- **So `FA_ONEDNN=0` + `MKL_FA=0` = graph-scannable FA at the cost of XMX-accelerated attention** (TILE/VEC
  native kernels). `-fa 1` stays on; only the kernel family changes.
- **LATENT GAP:** MKL-FA is documented "incompatible with SYCL graph capture replay" (fattn.cpp:177) but the
  compat scan has **no MKL check** — only `uses_onednn`. Never combine MKL-FA with graphs; the scan would
  pass it and capture would presumably misbehave. Flag upstream if confirmed.

**Does tonight's {graph=1, fa=0} data point extrapolate to prod? NO.**
1. On 2×B60, gate (b) fires up-front regardless of FA (:7323) — the run only confirms (b), never reaches
   (c)/(d). To exercise (c)/(d) you need a **single-device** run (`--device SYCL0` only, reduced ctx to fit
   one 24 GB card) — that is the informative smoke test, not the 2-card one.
2. fa=0 removes FA nodes from the graph entirely → (d) untested, and the graph shape differs from prod.
3. Prod extrapolation requires graph=1 + fa=1 + (oneDNN ≥3.12.3 verified) OR (FA_ONEDNN=0 + MKL_FA=0).

**Realistic engagement path (honest):**
- **Now (tonight):** 2-card env=1 run → expect "disabling SYCL graphs due to multiple devices" (grade
  against this). Single-device reduced-ctx run with graph=1, fa=1, default FA env → observe whether (c)
  MUL_MAT_ID host-wait fires (depends on reorder state, :7347-7349) and whether (d) is compiled out
  (oneDNN version). These two runs cost nothing and settle the map.
- **If graphs must engage on 2×B60 for real:** it is upstream work — per-device graph recording across
  scheduler split points. "Two graph replays in lockstep" is not the shape: each backend would record its
  own subgraph; split tensors become graph boundaries with copies. No upstream code path exists;
  `check_graph_compatibility` simply bails. Single-card operation is not viable (2-shard weights + 393K
  ctx KV > 24 GB).
- **Cheaper alternative the data may support:** if the single-device smoke test shows graphs give little
  (host-wait nodes or recording overhead eat the win), drop graphs entirely and spend the night on the F16
  build + LIGHTNING_INDEXER sweeps instead — those are configuration wins that do not need graphs.

**What single-device-per-card restructuring would cost (honest):**
- The graph object (`sycl_ex::command_graph`, :7478-7499) is per single device. A 2-card run splits layers
  across two backend contexts; making graphs engage would require **per-device graph recording across
  scheduler split points** — upstream has no such path; `check_graph_compatibility` simply bails. This is
  real upstream work (graph boundary handling at tensor splits, per-context replay, buffer lifetime across
  the split), not a config change.
- Process-level workarounds don't exist: llama.cpp has no cross-process tensor split, and one B60 (24 GB)
  cannot hold the 2-shard IQ4_XS weights + 393K ctx KV anyway.
- **Verdict: graphs on 2×B60 are an upstream feature request, not a tonight lever.** Tonight's cheap probes:
  env=1 run to confirm gate (b) fires as predicted; optionally a single-device reduced-context smoke test to
  see gates (c)/(d) behavior. Everything else (spike, custom submission batching) stays DOWNGRADED per rev 2
  unless impl's per-op breakdown shows submission overhead dominating after 1-4 above.

## 3. Landmines (AUDIT-2, condensed — respect, don't rediscover)

- **Never** `GGML_SYCL_MMQ=1` / `GGML_SYCL_FORCE_MMQ` on Battlemage — mmq.cpp hangs the GPU on first ≥9-row
  batch (#32607; disabled since #7566/2024).
- Don't set `GGML_SYCL_FA_ONEDNN_MAX_KV>0` while `GGML_SYCL_ENABLE_MKL_FA=1` — deterministic abort on ~14k
  prompts (#34272). MAX_KV=0 + MKL_FA=1 is their stable-fast config.
- XMX path on Battlemage unvalidated for MoE: B580-Windows crash from the XMX-compat layer (#34214,
  b13039+). #32728/e07f2c6 **is** an ancestor of our base (verified rev 2) — B60-Linux should be fine, but
  run `test-backend-ops -o MUL_MAT_ID` before trusting any XMX number on the B60s.
- `--spec-type draft-mtp` stall class on SYCL (#34222, Qwen4-35B/B70): we run DFlash2 — keep the watchdog
  habit; log any stall with a gdb bt.
- Driver sensitivity: IGC 2.42.6/NEO 26.40 cost −15% MoE pp on a B65 (#32399); R9 runs libze 26.44 — stamp
  driver versions on every perf row (we do).
- `rms_norm_f32_sycl` UR_RESULT_ERROR_UNSUPPORTED_FEATURE reported on **B60** (#30301, ncols=5120 nrows=2):
  nrows=2 smells like verify/2-row paths (drafters!) — read the thread before dismissing.

## 4. Open items carried

- [ ] impl: per-op breakdown at long ctx (attribute the 63.9→18.8 t/s collapse — AUDIT-7 §3.2).
- [ ] impl: env=1 graph run + gate-log capture (§2 prediction to grade).
- [ ] audit: read #30301 thread (18 comments) for RMS_NORM B60 resolution status.
- [ ] audit: re-check upstream SYCL PR velocity before any multi-day build (rev 2 note, still true).