# AUDIT-4 — hc_* adversarial check (pass P4)

Date: 2026-12-18, agent `audit`. Question (lead P4): are Qwen4's `hc_attn_norm` / `hc_attn_up*` / `hc_ffn_down_inject` tensors consumed anywhere, or silently
ignored? Infer intended semantics from shapes+names; compare with inferzero's hc-kernel claims. Source of truth: `C:\Projects\llama.cpp` @ **feat/review-hardening**
(the production branch: 3740a6b60 + the 10 seppia backports, none of which touch model code — verified via `git log 3740a6b60..feat/review-hardening`).

## Verdict

**Hyper-connections ARE implemented and consumed on the production branch.** BRIEF root-cause #5 ("llama.cpp may not implement Qwen4 hyper-connections") is
**false as stated**. The real gap is narrower and perf-side: the fused HC op has **no SYCL implementation**, so on our backend every HC mixer runs as an
unfused elementwise chain (see §3). No correctness gap found. The R9 "unused tensor blk.40.*" log line cannot be explained from source for these tensors and
needs the exact log text (§4).

## 1. Where the tensors are created and consumed (file:line, feat/review-hardening)

- Creation, per layer: `src/models/qwen4exp.cpp` `load_block()` ~L258-267:
  `hc_attn_norm [n_embd, hc]`, `hc_attn_up [hc_lr, hc_dim]`, `create_merged(HC_ATTN_DOWN_INJECT, HC_ATTN_DOWN, HC_ATTN_INJECT, hc_dim, hc_lr, hc, …)`
  (fused `[hc_dim, hc_lr+hc]` weight if the file has it, else the pair), same four for ffn. `hc = hparams.dsv4_hc_mult` (=4), `hc_dim = 8192`, `hc_lr = 256`
  (design-qwen4.md shapes; `n_embd = 2048`).
- Consumption, trunk graph: `build_hc_mix()` called at ~L541 (attn), ~L575 (ffn), ~L605 (final head mixer); `build_hc_combine()` after each sublayer.
- Consumption, MTP block (blk.40): `load_block(40, mtp_flags)` runs the same creation (L341-342), and `graph_mtp` (~L618+) consumes
  `layer.hc_attn_norm/down/up/inject/down_inject` and the ffn set at ~L684/L689, plus its own `nextn.hc_head_*` tensors (L345-351).
- The loader warning emitter is `src/llama-model-loader.cpp:1277` ("model has unused tensor %s … -- ignoring"); it fires only when
  `info.op == GGML_OP_NONE || (flags & TENSOR_SKIP)`. HC tensors have real ops: `llama-arch.cpp:1085` HC_ATTN_NORM → `GGML_OP_MUL`,
  `:1087` HC_ATTN_UP → `GGML_OP_MUL_MAT` (and ffn/head equivalents `:1091`, `:1316-1318`). Neither condition holds for blk.0-40 hc tensors.
  Note the skip path does NOT allocate (`size_data -= nbytes; return nullptr`) — so even if something were flagged, it would not waste VRAM.

## 2. Intended semantics (from code, corroborated by inferzero's independent writeup)

`build_hc_mix` (qwen4exp.cpp ~L377-455): hc=4 parallel residual streams `[n_embd, hc, T]` replace layer norms.
1. grouped RMSNorm over the stream, then `× w_norm` ([n_embd, hc] gamma; converter folds each gamma as 1+w — comment in code);
2. one matmul for `down|inject` (`w_down_inject`, fused [hc_dim, hc_lr+hc]), scaled `1/hc`, split into `lo` (256 rows) and `inject` (4 rows);
3. `silu(lo)` → `up` projection = gate; `mixed = mean_over_streams(xn × sigmoid(gate))` (fused variant `ggml_dsv4_hc_pre_gated` when enabled);
4. `build_hc_combine`: residual + `2·sigmoid(inject)`-weighted block output ("a zero injection is a plain residual add" — code comment).
inferzero's `docs/design-qwen4.md` describes the identical formula ("one product of down_inject, scaled by 1/4, then split. silu(lo), then up; inject through
2·sigmoid in the combine") from their own reading of llama.cpp — independent corroboration. So: hyper-connections (residual mixing across 4 streams),
as in DeepSeek-V4-style designs (`dsv4_hc_*` naming throughout; same code family shared with deepseek4.cpp / glm5-next.cpp / hy-v4-flash.cpp).

## 3. The actual gap: no SYCL fused HC op

- `cparams.fused_dsv4_hc_pre` defaults **true** (`src/llama-context.cpp:352`) with a backend probe (`:791`, `llm_fused_op_dsv4_hc_pre_probe`).
- `GGML_OP_DSV4_HC_PRE/_GATED` implementations exist for **ggml-cpu** (`ggml-cpu.c:2297`, `ops.cpp:11727+`), **ggml-cuda** (`fusion.cu`), **hexagon**
  (`htp/dsv4-hc-ops.c`) — and **none for ggml-sycl** (grep over `ggml/src/sycl/` on feat/review-hardening: zero hits).
- Consequence on R9: probe fails → unfused branch runs → per HC mixer ≈ 10-12 ggml nodes (rms_norm, mul, mul_mat, scale, silu, mul_mat, sigmoid, mul,
  reshape+3×add+scale) × (40 layers × 2 + head) ≈ **~82 mixers per prefill pass**, each with several small elementwise kernels the SYCL backend must submit
  individually. This feeds BRIEF root-cause #1/#2 (submission overhead + no fusion advertised on SYCL).
- inferzero contrast (their docs): they fuse the same math into `hc_up1`/`hc_down1` kernels and quantize mixers to int8 — `ARC_HC_W8` (int8 two-pass mixers):
  A770 pp4096 809.8→846.9 (+4.7 %, mixers 654→432 ms), B580 mixers 900→231 ms @4K, 140V `hc_gemm_f32` 2,336→125 ms; `ARC_HC_UPMIX` (up-proj passes + gated
  mean in one launch): B60 +9.7 % fast pp; `ARC_HC_CNORM` (combine folded into next mixer's norm): B390 +25 % fast. Their +25 % pp claim (BRIEF line 35) is
  **faster kernels for HC, not HC existing** — llama.cpp already has HC.
- Byte weight: in inferzero's B60 decode profile the f32 HC mixers are 1,411 MB of 3,560 MB per token (5.22 of 17.43 ms) — the single largest byte block;
  Q8-stored they'd be 370 MB (plan-b60-generation). llama.cpp SYCL runs them f32/unfused → same exposure.

## 4. The "unused tensor blk.40.hc_*" log — unresolved from source, needs impl

From source alone I cannot reproduce that warning for `blk.40.hc_attn_norm/up/down_inject`: the tensors are created (load_block(40, mtp_flags)) and consumed
(graph_mtp L684-689), and the only emitter checks op==NONE/SKIP, which does not hold. Possibilities: (a) the real log names other blk.40 tensors (the BRIEF's
paraphrase compressed it); (b) those GGUF tensors are extras unsloth's MTP block carries that no `create_tensor` claims (then they'd be skipped at load, no
VRAM cost, harmless); (c) the R9 binary predates current source. **Action for impl (owns R9): grep the exact warning lines in the llama-qwen4.service journal
or the launch log** (`journalctl -u llama-qwen4 | grep "unused tensor"`) — read-only, no GPU impact. Until then: no evidence of a quality/correctness impact.

## 5. Severity

- Quality impact: **none found** (tensors consumed; semantics match inferzero's independent reading; fused-op fallback is functional, only slower).
- Perf impact: **real but unquantified for us**: unfused f32 HC chains on SYCL, ~82 mixers/pass. inferzero's fused/int8 equivalents are worth +5-10 % pp-class
  on B60 (UPMIX +9.7 % fast; W8 +4.7 % A770) — treat as a ranked candidate (RANKED-BACKPORTS #1/#2), not a tonight fix.
- The `--lazy-mode on` + PLE-on-host production config is unaffected by any of this.