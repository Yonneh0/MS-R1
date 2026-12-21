# RANKED-BACKPORTS — living ranked list of llama.cpp-side ideas (P5)

Maintained by `audit`. Rev 2 after pass P2 (upstream sweep). Labels: win = expected benefit, ev = evidence, risk, LOC = rough lines of change,
when = tonight (during current campaign, with impl) / later. inferzero numbers are theirs (B60/B70/A770/125H); upstream numbers are measured on their hardware as cited.
Our rig: 2×Arc Pro B60 (bmg_g21), Qwen4-35B-A3B UD-IQ4_XS, llama.cpp feat/review-hardening (base 3740a6b60) + 10 backports.

## Top of the list after P2 — diagnose enablement BEFORE writing kernels

| # | Idea | Source | Expected win | Evidence | Risk | LOC | When |
|---|------|--------|--------------|----------|------|-----|------|
| 0a | **Verify XMX-ESIMD + SYCL-graph enablement on R9** (startup log lines `GGML_SYCL_ENABLE_XMX_ESIMD`/`MMID_ESIMD`/`ENABLE_ESIMD`, "disabling SYCL graphs"; `test-backend-ops -o MUL_MAT_ID` on B60 first — see landmines) | AUDIT-2; our tree: ggml/CMakeLists.txt:256-257 (both ON by default), ggml-sycl.cpp:462-465 (runtime defaults 1), common.hpp:301 (bmg_g21 listed) | possibly large, at ~zero cost if a flag/log-level issue; otherwise rules out the whole "missing XMX/graphs" hypothesis | upstream PR #35073 A/B: PTL Qwen3.6-35B pp512 +46% when XMX-ESIMD engages | none (read-only diagnosis; test-backend-ops is impl's GPU call) | ~0 (log grep) + test run | **tonight — first action for impl** |
| 0b | **Backport #35122** (remove SYCL buffer-reset hook → graph reuse across target/draft contexts) | upstream open PR, measured B70 + Qwen4-35B-A3B w/ MTP: tg 91.4→100.0 (+9.4%), step −7% | tg with DFlash2 drafter: single-digit % | medium (touches buffer lifecycle; PR is open — rebase risk) | small (hook removal + test) | later, after 0a |
| 1 | **Fused HC mixer op for SYCL** (`GGML_OP_DSV4_HC_PRE` gated+plain, `GGML_OP_DSV4_HC_POST` in ggml-sycl; COMB deferred) — **implementation sketch below** | AUDIT-4; inferzero ARC_HC_UPMIX/CNORM/W8 | pp: single-digit % (B60 +9.7% fast pp UPMIX there); removes ~4-6 small kernels × ~82 mixers/pass | low (probe-gated; unfused fallback works) | ~250 | tonight-impl candidate (lead-assigned) |
| 2 | **int8/DPAS XMX GEMM path** — FIRST check whether 0a shows the existing XMX ESIMD paths already cover it (mmvq XMX, grouped-GEMM ESIMD, fused gate+up GLU exist in-tree); only build new kernels if those are proven absent/slow on B60 | AUDIT-2; inferzero xe2-tuning (their pp 450→1,522 on 27B B60; Qwen4 ~2.5K pp4K) | potentially the largest lever — but possibly already 80% present | high if new kernels; ~0 if enablement-only | 0 (enablement) to >1,000 (new kernels) | tonight: enablement check only |
| 3 | **SYCL command-graph / submission spike** — DOWNGRADED: upstream graphs exist and default-on; reframe as "why isn't recording engaging/sticking on R9" (#34643 host-waiting nodes, #35122 reset hook are known disruptors); only build a custom spike if 0a disproves engagement | AUDIT-2; inferzero ARC_BATCH (A770/140T +50-70%, B60 null) | uncertain; host-bound regime is ours (99.9% CPU R, GPU 80% idle) | medium | 0-500 | tonight: diagnosis; spike only if evidence demands |
| 4 | **MoE grouped-GEMM quality** (moe_rg-style single-launch experts; 9→6 launch folding qin/shd) | inferzero plan-b60-generation; BRIEF #4 | tg/pp mid single-digit % | medium | 300-600 | later |
| 5 | **Fused gate+up** — CHECK FIRST: in-tree XMX paths already include `ggml_sycl_mul_mat_vec_q_glu_xmx` + ESIMD fused gate+up+GLU (ggml-sycl.cpp:5510-5534); inferzero XW_GU +3.3/+3.8% pp | AUDIT-2; inferzero xe2-tuning | likely already covered on XMX archs; verify on B60 | low | ~0 if present | tonight: fold into 0a checks |
| 6 | **MMID_SMALL_BATCH for spec-verify batches** (#33717's knob: batches 2..N stay on MMVQ kernels; "applies to every weight type") | upstream PR #33717 | tg for DFlash2 verify (2-7 row batches) | low-medium (env knob exists? verify in our tree) | ~0 (env) if knob present | later A/B on R9 |
| 7 | **Large-GRF flash_attn_tile** (#31748: A770 pp512 +8.7%, spill 10.6→6.3 KB, D=256 GQA cases 2.3×) | upstream open PR | pp attention on B60 (our D=256, 2 kv heads) | medium (open PR, unmerged) | medium | later |
| 8 | XMX/int8 prompt attention (attn_fx-style; inferzero ARC_ATTN_XMX 35B 1,808→1,993 @64K; caveat ARC_QSA_FX16 slower on B60) | inferzero | pp at long ctx | medium-high | large | later |
| 9 | HC mixer weights int8/Q8 with KL discipline (inferzero ARC_HC_W8; their requant experiment missed their 0.015 KL limit on half the mixers) | inferzero | pp bytes ↓ | medium | medium | later |
| 10 | Expert SSD-streaming | inferzero | **N/A proved** (20.5 GB + PLE-on-host fits 2×24 GB; all-resident = their ARC_XALL state) | — | — | — | **closed** |
| 11 | H8 Hadamard GEMM | inferzero | **N/A-ish** (off for MoE/HC models there; accuracy cost) | — | — | — | **closed** |
| 12 | llm-scaler / vLLM-XPU | intel/llm-scaler | **watch only** (server framing, no qwen4exp) | — | — | — | **closed for tonight** |
| 13 | Token-outer multi-row GEMV for spec-verify (inferzero 23.4→42.9 GB/s) | inferzero lessons §3 | tg only; prefill is the fire | medium | medium | later |

## Implementation sketch — RANKED #1 (fused HC ops for ggml-sycl) — for impl tonight

**Reference inventory (all feat/review-hardening file:line):**
- Op constructors: `ggml/include/ggml.h:2563` (`ggml_dsv4_hc_comb`), `:2574` (`ggml_dsv4_hc_pre`), `:2582` (`ggml_dsv4_hc_pre_gated`), `:2595` (`ggml_dsv4_hc_post`). One op id `GGML_OP_DSV4_HC_PRE` carries a `gated` op-param (CPU reads `ggml_get_op_params_i32(dst,1)`; CUDA templates it).
- **CPU (canonical semantics)**: `ggml/src/ggml-cpu/ops.cpp:11589-11725` comb (norm_cols/norm_rows variants), `:11727-11809` pre — `dst[e,t] = scale · Σ_h x[e,h,t]·w(h,e,t)` where gated: `w = sigmoid(weights[e,h,t])` (gate tensor [n_embd,hc,T]), plain: `w = weights[h,t]` (per-stream scalars); thread split over `n_embd×n_tokens` rows, inner loop over hc; types f32/bf16 only. `:11811-11905` post (residual add + fused `scale_out·sigmoid(scale_in·post)+bias` chain). Dispatch `ggml-cpu.c:2293-2301`.
- **CUDA (closest to a SYCL kernel)**: `ggml/src/ggml-cuda/dsv4-hc.cu` — `dsv4_hc_comb_f32:38`, `dsv4_hc_pre:107` (thread-per-element `ir` over `n_embd×n_tokens`, hc-loop inside; template params gated/affine; affine variant computes `w_scale_out·sigmoid(w_scale_in·w[h,t]+w_base[h])+w_bias_out` — that is the dequant-in-kernel path = inferzero ARC_HC_W8 territory), `dsv4_hc_post:160` (fuses qwen4exp's SCALE→SIGMOID→SCALE chain, `has_comb/gated/T` templates), `dsv4_hc_weights_f32:216` + launcher `:243`. Dispatch `ggml-cuda.cu:2274-2281` (graph compute) + `:4067-4073` (supports_op → true). Graph-level fusion patterns: `fusion.cu:1991-2007` (PRE + single-use weight affine), `fusion.cu:1208/1228/2578-2584` (POST + {SCALE,UNARY_SIGMOID,SCALE}).
- Hexagon NPU path exists (`ggml/src/ggml-hexagon/htp/dsv4-hc-ops.c`) — irrelevant for us.
- **Probe/wiring (no changes needed there)**: probes `src/llama-context.cpp:123-166` (`LLM_FUSED_OP_DSV4_HC_PRE/COMB/POST`, 1 tok/seq); `resolve()` `:718+` builds a 1-token probe graph and asks the backend for the fused node's device; enables `:791-793`; cparams `src/llama-cparams.h:43` (`fused_dsv4_hc_pre` + comb/post), default true `llama-context.cpp:352`. Model side: `src/models/qwen4exp.cpp:419-451` (build_hc_mix → `ggml_dsv4_hc_pre_gated` + fused-node registration; unfused fallback = the ~10-node chain we run today), `:466` (build_hc_combine → `ggml_dsv4_hc_post`). Other consumers: deepseek4.cpp:292/396/423 (pre+comb+post, fullest user), glm5-next.cpp:383/476/503, hy-v4-flash.cpp:527/593, kimi-k3/k31, raon1-mini, limite — **qwen4exp uses only PRE(gated)+POST, never COMB**.

**Recommendation: (b2) — port from the CPU fused impl, with the CUDA kernel's thread mapping.** The CUDA kernel is not a tensor-core monster: it is one thread
per (e,t) element with a 4-iteration inner loop — directly liftable to a SYCL nd_range kernel (no SLM, no XMX, hc=4 fits in registers). CPU is the semantic
oracle; CUDA proves the mapping and the affine-weights variant. A fresh design (b3) adds risk for zero benefit. **Scope for tonight: PRE(gated) + POST only**
(qwen4exp's actual path); COMB can stay unsupported (probe auto-disables it; deepseek4/glm5 not our models).

**Wiring checklist:**
1. `ggml/src/ggml-sycl/dsv4-hc.cpp` (new): kernels `dsv4_hc_pre` (template gated; types f32/bf16 to match CPU), `dsv4_hc_post` (fused sigmoid-scale chain + residual add). nd_range over `n_embd×n_tokens`, inner hc loop; strides from tensor `nb` like CPU GGML_TENSOR_LOCALS.
2. `do_ggml_backend_sycl_device_supports_op` (`ggml-sycl.cpp:7678`): add `GGML_OP_DSV4_HC_PRE`/`POST` cases (type-gated f32/bf16, mirroring CUDA `:4067-4073`).
3. Graph-compute dispatch in the SYCL backend's op switch (CUDA analogue `ggml-cuda.cu:2274-2281`): route to the new kernels; respect `ggml_get_op_params_f32(dst,0)` scale + gated flag.
4. No llama-context changes (probes + cparams already there); once supports_op flips, `fused_dsv4_hc_pre/post` resolve true and qwen4exp builds fused nodes.
5. **Validation** (inferzero discipline, lessons §13): (a) test-backend-ops-style A/B vs CPU fused impl and vs the unfused chain on random f32/bf16; (b) watch fma contraction across the fused boundary (oneAPI `-fp-model=fast` can fuse mul+add where CPU rounds twice — inferzero's volatile-read fix; prefer explicit rounding or accept + KL-check); (c) end-to-end: Qwen4 greedy text identical with fused on/off (their bit-identical bar), then the BRIEF bench protocol (alternating A B B A, strata stamp).
6. LOC: kernels ~120-160, dispatch/support ~40, tests ~60. Risk: low — probe-gated, fallback intact, no weight-format change.

## Landmines for R9 (from P2; respect, don't rediscover)

- **Never** `GGML_SYCL_MMQ=1` / `GGML_SYCL_FORCE_MMQ` on Battlemage — mmq.cpp hangs the GPU on first ≥9-row batch (issue #32607; disabled since #7566/2024).
- Don't set `GGML_SYCL_FA_ONEDNN_MAX_KV>0` while `GGML_SYCL_ENABLE_MKL_FA=1` — deterministic abort on ~14k prompts (issue #34272). MAX_KV=0 + MKL_FA=1 is their stable-fast config.
- XMX path on Battlemage unvalidated for MoE: B580-Windows crash from the XMX-compat layer (#34214, b13039+); confirm our base contains #32728/e07f2c6 or not, and run test-backend-ops before trusting XMX numbers on the B60s.
- `--spec-type draft-mtp` stall class on SYCL (issue #34222, Qwen4-35B/B70): we run DFlash2, but keep the watchdog habit; log any stall with a gdb bt.
- Driver sensitivity: IGC 2.42.6/NEO 26.40 cost −15% MoE pp on a B65 (#32399); R9 runs libze 26.44 — stamp driver versions on every perf row (we do).
- `rms_norm_f32_sycl` UR_RESULT_ERROR_UNSUPPORTED_FEATURE reported on **B60** (issue #30301, ncols=5120 nrows=2): check whether our drafter/verify shapes hit it.

## Open verification items (P3 duty)

- [ ] impl's `survey-sycl.md` / `hc-investigation.md` / `IMPL-REPORT.md` when they land: cross-check vs BRIEF production flags (fa 1, -b 2048 -ub 512, one-server rule,
      alternating order, strata stamp, prefill band 51-71 under load) and vs this list.
- [x] Exact R9 log lines for "unused tensor blk.40.*" — **RESOLVED by lead 2026-12-18**: 270/270 warnings = blk.40.*, 30 unique/load = the MTP block's tensors; benign for the DFlash2 config. Source pointer for the mechanism: `nextn_flags` (llama-model.cpp:4373) sets the skip flags; warning emitter llama-model-loader.cpp:1277. No VRAM cost (skipped tensors are not allocated).
- [x] MTP-vs-DFlash2 stacking question (lead follow-up A) — verdict sent: **watch, do not stack** (single speculative impl per context; per-domain winners already split between draft-mtp and DFlash2-adaptive; see AUDIT/RANKED note).
- [ ] R9 startup-log grep for XMX/ESIMD/graph state (item 0a) — impl.
- [ ] Recount submissions/pass independently from llm-build-graph.cpp once impl's survey exists (dense/MoE/hybrid op counts × 40 layers + head).
- [x] Check whether #32728 (XMX compat layer, e07f2c6/b13039) is an ancestor of 3740a6b60 — **YES, verified 2026-12-18**: `git merge-base --is-ancestor e07f2c6 3740a6b60` exit 0; e07f2c6cb = "sycl: XMX enablement 1/4 - XMX Compat layer (#32728)", first tagged b13039. → The XMX machinery is ALREADY in the production build; #34214's B580-Windows crash does not apply to our B60-Linux config (upstream tested the compat layer on B60), but it argues for the 0a log check before trusting XMX numbers.
- [ ] Read issue #30301 thread (18 comments) for RMS_NORM B60 resolution status.