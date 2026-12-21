# hc-investigation.md — Qwen4 hyper-connection (hc_*) tensors: consumed or ignored?

Agent: `impl` · Date: 2026-12-18 · Branch of record: `feat/review-hardening` (= upstream `3740a6b60` + 10 seppia backports; none of the 10 touch model code).
Scope per lead re-priority: **confirmation write-up only** (lead+audit already resolved the core question). This file locks the verdict, supplies the file:line evidence, the provenance of the "unused tensor" log lines, and corrects two errors in the prior audits that matter for Phase C.

## VERDICT (one line)

**Hyper-connections ARE implemented and consumed on the production branch. The 270 "unused tensor" warnings are exclusively `blk.40.*` = the model-native MTP/NextN block, which our DFlash2 spec config never builds — benign, by-design. There is NO quality/correctness gap. Separately, the prior audits' claim "no SYCL fused-HC op exists" is FALSE (see §4); the fused HC op is present and shipped — so the re-prioritized Phase-C "implement SYCL HC fusion" task is void.**

---

## 1. Where the hc_* tensors are created and consumed (file:line, feat/review-hardening)

Creation — `src/models/qwen4exp.cpp`, `load_arch_tensors()` → `load_block()` lambda:
- `:276` `layer.hc_attn_norm  = create_tensor(tn(LLM_TENSOR_HC_ATTN_NORM, "weight", il), {n_embd, hc}, flags | TENSOR_ALLOW_RESHAPE)`
- `:277` `layer.hc_attn_up    = create_tensor(tn(LLM_TENSOR_HC_ATTN_UP, "weight", il), {hc_lr, hc_dim}, flags)`
- `:278-279` `create_merged(LLM_TENSOR_HC_ATTN_DOWN_INJECT, LLM_TENSOR_HC_ATTN_DOWN, LLM_TENSOR_HC_ATTN_INJECT, hc_dim, hc_lr, hc, …)` — fused `[hc_dim, hc_lr+hc]` weight if present, else the separate pair (`create_merged` at `:259-273`).
- `:280-283` identical four for the FFN side (`hc_ffn_norm/up/down_inject`).
- Trunk layers `il ∈ [0, n_layer)` get `trunk_flags` (`:336-338`); MTP layers `il ∈ [n_layer, n_layer_all)` get `mtp_flags` (`:341-342`) plus `nextn.*` tensors (`:344-351`).

Consumption — the graph:
- `build_hc_mix()` `:378-449` — the 4-stream hyper-connection mixer: grouped RMSNorm over streams → one fused `down|inject` matmul → `silu(lo)` → `up` gate → mean-over-streams (fused `ggml_dsv4_hc_pre_gated` when `cparams.fused_dsv4_hc_pre`, `:419-424`; else the unfused sigmoid/mul/add/scale chain `:425-439`).
- `build_hc_combine()` `:451-476` — residual + `2·sigmoid(inject)`-weighted block output ("a zero injection is a plain residual add", `:459`).
- Call sites: attn mixer `:541`, ffn mixer `:575`, final head mixer `:605`; MTP graph consumes the same set at `:684`/`:689` plus its own `nextn.hc_head_*`.

Tensor-name table: `src/llama-arch.cpp:763-772` (`blk.%d.hc_attn_norm`, `hc_attn_down`, `hc_attn_up`, `hc_attn_inject`, `hc_ffn_*`, `hc_attn_down_inject`, `hc_ffn_down_inject`). Op/layer info: `src/llama-arch.cpp:1085-1094` (HC_ATTN_NORM→`GGML_OP_MUL`, HC_ATTN_UP/DOWN/INJECT/DOWN_INJECT→`GGML_OP_MUL_MAT`, etc.).

## 2. The "unused tensor" log lines — provenance and content

Emitter: `src/llama-model-loader.cpp:1278-1287` — fires only when `info.op == GGML_OP_NONE || (flags & TENSOR_SKIP)`; it does **not** allocate (`size_data -= nbytes; return nullptr`), so even a flagged tensor costs no VRAM.

`TENSOR_SKIP` for the MTP block comes from `llama_model_base::nextn_flags()` (`src/llama-model.cpp:4373-4392`): when `!ml.load_mtp`, `mtp |= TENSOR_SKIP` (`:4387-4389`). Our server does not load the model-native MTP block (we spec with the external DFlash2 drafter), so `load_block(40, mtp_flags)` runs with `TENSOR_SKIP` and every `blk.40.*` tensor takes the skip path → one warning each.

**Direct evidence (read-only `journalctl -b -u llama-qwen4`, R9, 2026-12-19):** every distinct unused-tensor name is `blk.40.*`, 9 occurrences each (one per service start this boot):
`blk.40.{nextn.hnorm, nextn.hc_head_up, nextn.hc_head_norm, nextn.hc_head_down, nextn.enorm, nextn.eh_proj, indexer.q_proj, indexer.q_norm, indexer.k_proj, indexer.k_norm, hc_ffn_up, hc_ffn_norm, hc_ffn_down_inject, hc_attn_up, hc_attn_norm, hc_attn_down_inject, ffn_up_shexp, ffn_up_exps, ffn_gate_shexp, ffn_gate_inp_shexp, ffn_gate_inp, ffn_gate_exps, …}`.
**No `blk.0`–`blk.39` tensor is ever reported unused.** Count matches the lead's "270 warnings = 30 unique tensors × 9 loads." → Confirms: the warnings are the MTP/NextN block only; benign for our DFlash2 config. (This closes AUDIT-4 §4's open item and RANKED-BACKPORTS "Open verification items" #2.)

## 3. Intended semantics (corroborated)

`hc = hparams.dsv4_hc_mult` (=4) parallel residual streams replace layer norms; `build_hc_mix`/`build_hc_combine` implement DeepSeek-V4-style hyper-connections (the `dsv4_hc_*` naming is shared with `deepseek4.cpp`/`glm5-next.cpp`/`hy-v4-flash.cpp`). inferzero's independent `docs/design-qwen4.md` describes the identical formula (one `down_inject` product scaled 1/4, split; `silu(lo)` then `up`; inject via `2·sigmoid` in the combine). So the math is present and matches the reference. **No quality gap.**

## 4. CORRECTION — the fused HC op DOES exist for SYCL (this is the part that changes Phase C)

AUDIT-1 §(a) and AUDIT-4 §3 state the fused HC op (`GGML_OP_DSV4_HC_PRE/_GATED`) is implemented for CPU/CUDA/Hexagon but **not** SYCL ("grep over `ggml/src/sycl/`: zero hits"). **That is a false negative from grepping a path that does not exist.** The real directory is `ggml/src/ggml-sycl/`, and it contains a complete implementation:

- `ggml/src/ggml-sycl/dsv4-hc.cpp` (338 LOC, real SYCL `parallel_for` kernels): `ggml_sycl_op_dsv4_hc_pre` (gated + ungated, `:199-243`), `ggml_sycl_op_dsv4_hc_comb` (sinkhorn-style mixing, `:245-285`), `ggml_sycl_op_dsv4_hc_post` (comb / identity, `:287-338`). Header `dsv4-hc.hpp`.
- Wired: `ggml-sycl.cpp:80` `#include "ggml-sycl/dsv4-hc.hpp"`; `:6415-6422` dispatch `GGML_OP_DSV4_HC_PRE/COMB/POST`; `:7876-7886` `supports_op` registers all three (F32 src+dst).
- Built: `ggml-sycl/CMakeLists.txt` uses `file(GLOB "*.cpp")` → `dsv4-hc.cpp` compiles unconditionally.
- **In the shipped binary:** the adding commits `31558dbb7` ("#26568 sycl: Support DSv4 OPs … DSV4_HC_COMB/POST/PRE", 2026-08-07) and `bb3c853c3` ("#29132 sycl: gated DSV4_HC_PRE + optional HC_POST comb", 2026-09-21) are both `git merge-base --is-ancestor` of prod base `3740a6b60`. Any build of `feat/review-hardening` contains them.
- Graph side: `qwen4exp.cpp:419-424` emits `ggml_dsv4_hc_pre_gated` + `LLM_FUSED_OP_DSV4_HC_PRE` when `cparams.fused_dsv4_hc_pre` (default **true**, `llama-context.cpp:352`), resolved by a device-consistency probe (`llama-context.cpp:789-795`).

Notes: op enums are `GGML_OP_DSV4_HC_PRE/COMB/POST` (`ggml.h:416-418`) — there is no `_GATED` op (gating is a PRE param). CUDA's impl is `ggml/src/ggml-cuda/dsv4-hc.cu` (not "fusion.cu"); it is also f32-centric (`dsv4_hc_comb_f32`), and Vulkan (`dsv4_hc_{pre,comb,post}.comp`) + OpenCL (`dsv4_hc.cl/.cpp`) ship the same ops — so SYCL's F32-only `supports_op` is consistent with the other backends, not an obvious dtype gap.

**Implication:** the "~82 unfused HC mixers/pass" cost that motivated the re-prioritized Phase-C top item is very likely **already fused/avoided** on R9. The remaining question is empirical (is the probe passing on our 2×B60 + DFlash2 config?), not an implementation task. The startup log at current verbosity only shows WARN lines (e.g. "Flash Attention over K/V rows not supported, set to disabled"); the HC "enabled" line is INFO and filtered — confirm with a raised-log-level restart or a profiler/test-backend-ops probe once the GPU is free (NEEDLE_DONE).

## 5. Severity / next action

- Quality impact: **none** (tensors consumed; semantics match the independent reference; MTP-block skip is by-design for our stack).
- Perf: the fused HC path appears present; **do not** spend the night implementing it. Next action = the ~5-min gated runtime-engagement check (§4), then pivot to root-cause #1 (serialized submission → command-list/regime-proof spike), #3 (XMX int8), #4 (MoE grouped GEMM) per lead.
- This write-up supersedes AUDIT-4 §3-§4's "no SYCL op / probe fails" conclusions; AUDIT-4's §1-§2 (creation/consumption/semantics) and its §4 request for the exact log text remain valid and are now satisfied by §2 above.