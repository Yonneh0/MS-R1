# FIX-35122 readiness — does NULL'ing `.reset` leak tensor_extras?

PR under review: ggml-org/llama.cpp #35122 "sycl: remove the buffer reset hook" (open; **not** in
`79513e8f`, so it is a cherry-pick, not a sync pickup). Lead-verified measurement: **+9.41%
spec-decode tok/s** on Arc Pro B70, Qwen4-35B-A3B + MTP — same model family as our B60 service.
Question from lead: our `ggml_backend_sycl_buffer_reset` frees `tensor_extras`; does setting
`.reset = NULL` leak them for COMPUTE buffers, or did #30156 already keep extras off compute buffers?

**Verdict: SAFE-TO-CHERRY-PICK for our configuration, with a one-line test matrix (§4).**
The hook is a no-op on compute buffers in every config we run; the pool-generation bump it triggers
is paid for nothing.

## 1. What the hook does today (`ggml-sycl.cpp`, series lineage `edfdc4ac5`)
```cpp
static void ggml_backend_sycl_buffer_reset(ggml_backend_buffer_t buffer) {   // :1269
    ...
    for (ggml_tensor_extra_gpu * extra : ctx->tensor_extras) {               // :1278
        release_extra_gpu(extra);
    }
    ctx->tensor_extras.clear();                                              // :1281
}
```
Wired as `/* .reset = */ ggml_backend_sycl_buffer_reset` at `:1296`.

## 2. Who can ever call it
- `ggml_backend_buffer_reset()` (`ggml-backend.cpp:350`) — **NULL-checks the hook**:
  `if (buffer->iface.reset) buffer->iface.reset(buffer);` → `.reset = NULL` is handled by design.
- Callers in-tree: `ggml-alloc.c:460` (`ggml_vbuffer_reset`, i.e. the **graph allocator's compute
  buffers**) and `ggml-backend-meta.cpp:1878` (meta backend — not SYCL). **Weight buffers are never
  reset.** So the hook only ever fires on compute buffers.

## 3. Where tensor_extras come from — and why compute buffers have none in our configs
1. `ggml_backend_sycl_buffer` init_tensor creates an extra **only for quantized types**
   `IQ2_XXS / IQ2_XS / IQ2_S / IQ4_XS / MXFP4` (`ggml-sycl.cpp:880-890`). **Our model is Q4_K
   (`UD-Q4_K_XL`) — not in that list → zero extras for our weights.**
2. Split buffers (`--split-mode row/tensor`) always create extras (`:1605-1611`) — but those live in
   `ggml_backend_sycl_split_buffer_context`, freed in that context's destructor (`:1571`), and split
   buffers are not graph-allocator buffers either.
3. The device-side MoE scheduler (#30156 = `18c5a95e2 "sycl: Add device-side MoE scheduler"`) and the
   MXFP4 reorder path (`opt_for_reorder_id`) attach extras to **weight tensors** (weight-buffer
   contexts), freed at buffer destruction (`:822`). #30156 did **not** move extras onto compute
   buffers — the lead's hypothesis is directionally right but the precise mechanism is (1): Q4_K
   simply never creates them.
4. Regular-buffer extras are freed in the buffer context destructor (`:815-826`) — the reset hook is a
   *second* free path that only matters if someone resets a buffer that holds extras. Compute buffers
   in our deployment (F32/F16 activations, Q4_K weights elsewhere) hold none.

**Net:** for Q4_K + layer-split (our prod) and for MXFP4/split-buffer variants, the extras that exist
live on buffers that are never reset; the reset hook that *does* fire (compute buffers) finds an empty
`tensor_extras` vector. NULL'ing it removes a pure no-op — and with it the
`galloc->pool->gen++` at `ggml-alloc.c:1161` ("the reset also freed the state of the tensors of the
other allocators") that was invalidating target/draft graph reuse on the DFlash2 spec path (#34202 =
`d316259b1`, shared compute buffers draft↔target, is in our base; `ggml_vbuffer_has_reset` at
`ggml-alloc.c:465` returns true purely because `iface.reset != NULL`).

## 4. Residual risk + test matrix (cheap)
The only theoretical loss: a config where a **quantized tensor lives in a graph-allocator (compute)
buffer** — e.g. quantized KV cache allocated inside a gallocr buffer. In that case *today's* hook
would free its extras mid-life (a pre-existing bug); removing the hook can only **stop premature
frees**, never add them. So the change is safe-or-strictly-better even there. Verify anyway:
1. Q4_K layer-split, single B60: spec-decode A/B (expect the PR's ~+9% class of win; watch
   `graphs reused` / `graph reallocs` counters — reallocs should drop toward 0).
2. Q4_K + DFlash2 draft context (the #34202 sharing path) — same counters, plus output parity.
3. 2×B60 (`-sm layer` and, if used, `row`): output parity + no garbling (DEV2DEV path unchanged by
   this PR).
4. MXFP4-expert variant (if/when adopted per W3): extras now exist on weights — confirm they are
   freed at buffer destruction (valgrind/ASan or the existing leak-check path), not leaked by the
   missing reset.
5. Quality gate `qwen4_verify.py` (needle + agentic) on the best config.

## 5. Implementation notes for impl4
- The PR presumably deletes `ggml_backend_sycl_buffer_reset` and the `.reset` entry (or sets it to
  `NULL`). If the function is kept but unreferenced, expect `-Wunused-function`; delete it.
- Keep `release_extra_gpu` (still used by the destructors at `:822`/`:1571`).
- Do **not** touch `ggml-alloc.c` — the generation-bump logic stays; it simply stops firing for SYCL.
- Land it **before** the `79513e8f` sync rebase if possible (it applies to the same file region
  independently; no known conflict — the upstream range's SYCL commits touch GEMV/commu_fast/binbcast,
  not the buffer interface).