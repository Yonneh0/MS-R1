# AUDIT-6 — fused-op probe analysis (T2) + FA-rows CPU placement (T2a) + GGML_SYCL_F16 (T2b)

Date: 2026-12-18, agent `auditor2`. Source: `C:\Projects\llama.cpp` @ feat/review-hardening. Graded against
impl's :8124 capture (prod flags, -lv 5) received mid-task.

## 1. Prediction vs capture (grading)

| Op | My prediction (pre-capture) | Capture reality | Grade |
|----|------------------------------|-----------------|-------|
| HC PRE/POST | ENGAGED (F32 supports_op true, scheduler keeps on layer device) | ENGAGED, zero WARN | ✓ |
| HC COMB | log line "enabled" but zero COMB nodes exist (qwen4exp never builds COMB) | "engaged" logged | ✓ (log is vacuous — don't count as real engagement) |
| FA main (-fa 1) | ENGAGED, no probe needed | enabled | ✓ |
| FA over K/V rows | DISABLED via device-consistency WARN (custom op + FA-rows kernel absent on SYCL) | DISABLED, exact WARN: "layer 3 assigned to SYCL0 but FA over K/V rows assigned to CPU (missing support)" | ✓ mechanism confirmed |
| GDN | ENGAGED (delta-net-base → SYCL kernel exists) | engaged, 540 nodes | ✓ |
| Indexer | op ENGAGED, fast path OFF (GGML_SYCL_LIGHTNING_INDEXER default 0) | engaged via NON-XMX path | ✓ |
| SYCL graphs | OFF (env default 0) | ENABLE_GRAPH=0 runtime, compiled yes | ✓ |

Extra capture facts: XMX compiled yes, MMID_ESIMD=1, FA_DPAS=1, **F16=NO (F32-centric build)** → drove T2b.

## 2. Probe mechanism — every disable condition (T2)

`llama-context.cpp:716-764` `resolve_fused_ops` + lambda `resolve`:
1. **Flag already false** → skipped, stays off (`:719-721`). HC pre/comb/post + top_k_mask + conv_2d_dw default
   true (`:352-362`); flash_attn from `-fa`; kv_rows from auto_fkvr.
2. **Probe-graph reserve fails** → `throw std::runtime_error` (`:726-728`) — crash, not disable.
3. **Device mismatch** → for each fused node of the op: `ggml_backend_sched_get_tensor_backend(node.tensor)`
   vs `model.dev_layer(node.il)`; any difference → `enabled=false` + WARN "…not supported, set to disabled"
   (`:738-759`). This is the ONLY graceful disable; it is what fired for FA-over-K/V-rows.
4. Else → `enabled=true` + INFO "…enabled" (`:760-763`). Probe names to grep (`:129-167`): "Flash Attention",
   "Flash Attention over K/V rows", "fused DeepSeek V4 HC pre/comb/post", "fused top-k mask", "direct depthwise conv".

Per-op gates: FA probe only when `flash_attn_type==AUTO` (`:338,:766-769`); kv_rows: `auto_fkvr =
(kv_unified && arch!=nemochonk) || (indexer_kpool>0 && n_seq_max==1)` (`:414-415`) + `LLAMA_KV_ROWS_DISABLE`
env override (`:410-418`); `fused_kv_rows = flash_attn` first (`:773`). Model-side build gates: qwen4exp.cpp
`:419` (HC PRE built only if `cparams.fused_dsv4_hc_pre && il>=0`), `:464` (POST), `:865` (row lists need
flash_attn && fused_kv_rows && fused_top_k_mask). Probe runs BEFORE the real graph build (`:1040` inside
graph reserve), so a flipped flag is seen by the model builder.

## 3. T2a — why FA-over-K/V-rows lands on CPU (exact chain)

1. Row-list tensors come from `qsa_top_k_rows` → `ggml_custom_4d(..., nullptr, "ggml_internal_top_k_rows")`
   (qwen4exp.cpp:992-993). ggml.h:2683-2687: internal ops — **CPU implements all; other backends report only
   what they implement in supports_op**.
2. Implementations exist ONLY in CPU (`ggml-cpu/ops.cpp:12468`) and CUDA (`ggml-cuda/internal-ops.cu:1096`).
   **Zero in ggml-sycl** (no internal-op registry there at all).
3. Even with a producer, the consumer rejects it: `ggml_flash_attn_ext_rows` passes `kv_rows` as the 6th tensor
   (ggml.h:2313-2322; called llama-graph.cpp:3311) → `GGML_OP_FLASH_ATTN_EXT` **src[5] != nullptr**, and SYCL
   supports_op requires `op->src[5] == nullptr` (ggml-sycl.cpp:8163-8165).
4. → scheduler runs the QSA selection on CPU → probe device check fails → `fused_kv_rows=false` →
   `sel_group()` returns 0 (qwen4exp.cpp:864-868) → QSA falls back to the TOP_K_MASK path, which SYCL DOES
   implement (dispatch :6687, supports_op :8108, `ggml-sycl/top-k-mask.cpp` incl. `top_k_rows_grouped_sycl`).
   The fallback is **intentional** (comment qwen4exp.cpp:1144: "a backend without the op keeps the mask path").
5. **Fix cost: not cheap, and not a one-liner.** Needs BOTH (a) a SYCL port of the `ggml_internal_top_k_rows`
   op (CPU ref ops.cpp:12096-12107; CUDA ref top-k-mask.cu:150-386) and (b) an SYCL FA-ext-rows kernel —
   upstream open PR **#33487** covers (b) (+8% @64k w/ DFlash2 on B70, per AUDIT-2); (a) appears unbuilt
   upstream. Priority LOW-MED: the mask path already avoids full-KV attention; measure the mask path's cost
   share in impl's per-op breakdown before investing.

## 4. T2b — GGML_SYCL_F16 knob (default OFF; `ggml/CMakeLists.txt:255` → compile def
`ggml-sycl/CMakeLists.txt:211-212`)

What it changes (all in ggml-sycl):
1. **XMX dynamic-precision default F32→F16** (`common.hpp:141-145`; global `:132`; env override
   `GGML_SYCL_DYNAMIC_PRECISION` ∈ {F16,BF16,TF32,F32} at `ggml-sycl.cpp:482-483`, logged `:622`).
   `GGML_SYCL_DYNAMIC_REQUIRED_PRECISION` semantics (`common.hpp:147-149`): default F32 = "none"; in an F16
   build, F32-src1 XMX requests are ignored → precision loosening on the DPAS path.
2. **`dfloat`/`dfloat2` = `sycl::half`** (`common.hpp:261-267`) — dequantize math inside quantized
   GEMV/GEMM (MMVQ/DMMV family) runs in f16.
3. **half2 mad uses native FMA accumulate** (`common.hpp:1057-1081`): `acc += v*u` in half instead of
   float-promoted mul-add — faster, lower accumulation precision.
4. **oneMKL/oneDNN GEMM `use_fp16=true`** (`ggml-sycl.cpp:3340-3344`, carries a `TODO(Yu) capability check` —
   unvalidated on some stacks).
5. DMMV may convert src1→f16, gated by `ggml_sycl_src1_f16_ok(dst)` (`:5375-5378`).
6. F16 build takes the BF16/F16 DNNL-optimized GEMM branch for F16/quantized contiguous src0 (`:7254-7264`).

XMX/DPAS impact: prefill batch GEMM (`can_use_xmx_batch`) precision default flips to f16 → XMX f16 DPAS
throughput ≥ tf32/f32 (typically ~2×) → plausible prefill win; decode IQ4_XS MMVQ/DMMV dequant in f16 →
lower register pressure/bandwidth → plausible tg win, at accumulation-precision cost.

**Correctness risk vs fused ops: NO HC conflict.** `dsv4-hc.cpp` uses plain `float` throughout (verified: no
`dfloat`/`sycl::half` in the file), and supports_op gates check *tensor types* (F32 from the model), not the
build flag — an F16 build still passes DSV4_HC_PRE/POST. Real risk is numeric: half2 accumulation over
IQ4_XS dot products (item 3) and the unvalidated MKL-fp16 path (item 4). Upstream keeps the option OFF by
default. Known thread to check (unverified, snippets only): issue #22413 "brutally bad SYCL performance on
Battlemage" — F16 discussions often live there; no fetched content, do not cite as evidence yet.

**A/B guidance for impl's build-f16:** (a) run with `GGML_SYCL_DYNAMIC_PRECISION` unset (full f16 package);
(b) run once with `=F32` to isolate the XMX-precision component from the dfloat/mad/MKL-fp16 compile changes;
(c) greedy-text diff + KL discipline per BRIEF; (d) confirm the capture still logs HC pre/post "enabled" and
no new WARNs; (e) stamp driver/libze versions per landmine discipline.

## 5. Verdict

Probe mechanism fully mapped; every disable condition enumerated (§2). FA-rows-on-CPU is a designed-in
capability gap (two missing SYCL pieces), not a bug — fix is a two-part backport, low priority. F16 build is
a zero-LOC, build-flag-only candidate with a clean risk story for HC fusion and a real numeric-risk story for
quantized GEMM accumulation — rank it high for tonight's A/B (see AUDIT-8 rev 3).