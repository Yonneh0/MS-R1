# AUDIT-7 — QSA row-list group size: is the constant-8 live on SYCL? (T3)

Date: 2026-12-18, agent `auditor2`. Source: `C:\Projects\llama.cpp` @ feat/review-hardening. Question from
lead: does the SYCL runtime path execute the constant-8 row-list group size at long context (decode collapse
63.9→18.8 t/s by 196K), or is that path CUDA-only; and is draft PR #34959 (`LLAMA_KV_ROWS_GROUP`) a sweep item?

## 1. Where the constant lives

`src/models/qwen4exp.cpp:864-869` — `sel_group(cparams, ubatch)`:

```
if (!cparams.flash_attn || !cparams.fused_kv_rows || !cparams.fused_top_k_mask) { return 0; }
return ubatch.n_tokens <= 8*ubatch.n_seqs_unq && ubatch.n_tokens <= 64 ? 1 : 8;
```

(AUDIT-2 cited ":844-855"; the constant is at :868, inside :854-869 — `n_sel_rows` at :854 is the reserve-shape
helper.) Semantics: ≤8 tokens/seq and ≤64 total → one list per token (decode/drafts); otherwise 8 tokens share
one list (prompt prefill, "the query tile of the flash attention kernels", comment :860-861).

## 2. Is it executed on SYCL? — NO. The gate chain dies one link earlier.

- Row lists exist only when `fused_kv_rows` is true (:865). On R9 prod (`-fa 1`, `-np 1`, indexer_kpool>0)
  `auto_fkvr` is true (llama-context.cpp:414-415), but the **probe fails on SYCL** (AUDIT-6 §3): the internal
  op `ggml_internal_top_k_rows` has CPU+CUDA implementations only (ops.cpp:12468 / internal-ops.cu:1096; none
  in ggml-sycl) and SYCL's FA supports_op rejects `src[5]!=nullptr` (ggml-sycl.cpp:8163-8165). Capture-confirmed:
  "FA over K/V rows assigned to CPU (missing support)" → `fused_kv_rows=false`.
- Therefore `sel_group()` returns **0** on every SYCL graph → `inp_kpool->n_group == 0` → the row-list branch
  (qwen4exp.cpp:1129-1148) is never taken → **the constant-8 never executes on the SYCL runtime path, at any
  context length.** QSA runs the TOP_K_MASK path instead (:1151-1159; SYCL-supported: dispatch :6687,
  supports_op :8108, `ggml-sycl/top-k-mask.cpp`), i.e. attention over the n_kv-wide pool mask.
- The CUDA path DOES execute it (internal op + `ggml_flash_attn_ext_rows` kernel exist: internal-ops.cu:1096,
  top-k-mask.cu:150-386) — so "CUDA-only" is the correct characterization for our base.

## 3. Consequences

1. **PR #34959 (`LLAMA_KV_ROWS_GROUP` override): sweep item = NO for tonight.** The override only changes
   `n_group` when row lists are active; on SYCL they never are. It becomes relevant only if/when (a) an SYCL
   `top_k_rows` port AND (b) upstream #33487 (FA-ext-rows on SYCL) land. Re-file as a sweep candidate then.
   (`LLAMA_KV_ROWS_DISABLE`, llama-context.cpp:410-418, is likewise a no-op on SYCL — already off.)
2. **The 196K decode collapse is NOT explained by row-group size on SYCL.** Whatever degrades 63.9→18.8 t/s,
   it happens inside the mask-path QSA or elsewhere (MoE decode kernels, FA fallback, host sync) — candidate
   causes for impl's per-op breakdown at long ctx; source-only I cannot confirm which.
3. If impl ever wants the row-list path on SYCL for long-ctx decode, the work is the two-part backport in
   AUDIT-6 §3.5 (SYCL top_k_rows + #33487), then re-test #34959's group-size question on B60 (their 890M
   data point — 2 tokens/list faster from 32k — is a different GPU; B60 XMX tile shapes differ).

## 4. Verdict

Constant-8 is **model-side but SYCL-dead** in our base: probed off, never built, never run. No sweep tonight;
tracked as a conditional follow-up tied to #33487 + an SYCL internal-op port.