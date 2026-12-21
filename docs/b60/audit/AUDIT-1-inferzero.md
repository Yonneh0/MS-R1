# AUDIT-1 — inferzero deep-mining (pass P1)

Date: 2026-12-18, agent `audit` (read-only). Sources fetched this pass (all raw.githubusercontent.com @ HEAD of rizagp/inferzero, Apache-2.0):
`docs/speed-progress.md`, `docs/lessons-intel-arc-igpu.md`, `docs/install.md`, `docs/design-qwen4.md`, `docs/plan-b60-generation.md`,
`docs/gemm-inventory.md`, `docs/xe2-tuning.md`, `site/multi-gpu.html`, `src/arc_switches.h`, `src/full_speed.h`, `src/igpu_share.h`,
plus GitHub trees API for the full repo listing. Labels: **[M]** = inferzero-reported measured number, **[S]** = source/doc fact, **[E]** = my engineering estimate.

## 0. Repo reality check (changes what is portable)

- The public repo (425 files: .github 119, bench 89, docs 49, tests 48, src 47, scripts 38, site 12, docker 5) contains **no engine implementation**:
  no `zero/` tree, no `.cl` kernels except bench harnesses (`bench/pp_kit_moe*.cl`, `bench/gemv_iq3p.cl`, `bench/peak.cl`). **[S: trees API listing]**
- `src/` = 47 headers only (gguf.h, quants.h, iq_tables.h, arc_switches.h, platform.h, …). **`attn_fxq.h` / `attn_dec.h` do not exist in the repo** (the
  queue's file list was wrong); `igpu_share.h`, `full_speed.h`, `arc_switches.h` do and were read.
- Consequence: kernel-level porting from their source is impossible (code not published; the "kit" zip per install.md is the source drop). Everything below is
  **concept-port** material: their docs quantify what each fusion/kernel-form buys, which is exactly what a llama.cpp-side decision needs. Apache-2.0 stays clean
  either way.

## (a) Per-layer kernel/fusion inventory vs llama.cpp op-per-node

inferzero's Qwen4/35B-class per-token launch plan (from `docs/plan-b60-generation.md`, B60 profile of Qwen4 GSQ-IQ3_S precise, tg128 = 55.17 tok/s, 17.43 ms kernels/token) **[M]**:

| Block | Kernels (one line each unless fused) | ms/token |
|---|---|---|
| HC mixers | `hc_up1`, `hc_down1` (f32; 160 mixers = 40 layers × 2 attn/ffn + head chain) | 5.22 (1,411 MB — largest byte block of the token) |
| MoE | `gemm_router_sh` (router + shared gate/up in ONE GEMV), `gemm_router`, `moe_route`, `moe_gateup` (all NU experts, tile-list grid), `moe_quant`, `swiglu_quant`, `gemm_down_sh`, `moe_down` (all NU experts), `moe_combine` — 9 launches | 4.73 |
| Attention (10 layers @ ~512 keys) | `attention`, `attn_prep` (q/k RMSNorm+RoPE+KV-store fused), `attn_gate_quant` (gate+quant fused), `attn_combine`, QSA pieces (`qsa_ix/qsa/combine/gate`) | 1.76 |
| Dense GEMVs | `gemm_qkvz` (q|k|v|z one GEMV), `gemm_q`, `gemm_ab` (alpha|beta fused), `gemm_o`, `gemm_ssm_out`, `lm_head` | 4.95 |
| DeltaNet/rest | `gdn_recur` (recurrence+gates fused), `gdn_conv` (conv+state-update fused), `gated_norm_quant`, ple, lg | ~0.77 |

Launch counts **[M, gemm-inventory §G + design-qwen4 §3.9]**: Qwen4 = **892 launches/token (floor 403)**, 1,688 per 512-row chunk; 35B-A3B = 632 (floor 241);
plain token 734 launches, 4-row spec-verify pass 1,201. Small kernels between products: 3–15 µs each, ~1.7 ms/token together. On the B60 a launch costs ~2.5 µs
plus a ramp. Their roadmap folds MoE 9→6 launches (`moe_quant` into `moe_down` prologue = `ARC_MOE_PLAN=qin`, bit-identical; shared-expert down as an extra tile).

llama.cpp side (feat/review-hardening source): graph is op-per-node; the only HC-specific fusion is `GGML_OP_DSV4_HC_PRE/_GATED`, implemented for **CPU, CUDA
(fusion.cu) and Hexagon — not SYCL** (grep: zero hits under `ggml/src/sycl/`), so on our backend `cparams.fused_dsv4_hc_pre` (default true,
`llama-context.cpp:352`, runtime probe `:791`) falls back to the unfused chain (~10–12 nodes per mixer: rms_norm, mul, lora_mm, scale, silu, lora_mm, sigmoid, mul,
reshape+3×add+scale; `qwen4exp.cpp:431-451`). No SYCL command graphs (seppia R9 report line 68: "llama.cpp has no SYCL graphs"). Net: llama.cpp issues more, smaller
launches per token than inferzero, with the same absence of fusion inferzero explicitly measures value in.

## (b) Level Zero submission strategy + submissions/token numbers

- Engine = OpenCL C kernels executed over Level Zero (default since 2026-10-16); bit-identical to the OpenCL path, TTFT 6.45→4.07 s on the 35B **[M]**.
- Launch costs **[M, lessons §5 vk probe]**: 700 small dependent kernels — Level Zero 1.07 µs (4 KB floats) / 2.27 µs (64 K floats); OpenCL 1.50 / 2.82; Vulkan
  between. Their conclusion: at 700–930 kernels/token the API gap is ~0.3–0.5 ms/token — "<1 % of the 4B's 56-ms token" — i.e. **the API is not the lever; the
  kernels and host round-trips are**.
- Recorded-list replay (`ARC_BATCH`, "kernels sent in recorded lists of 64, each list submitted at once", xe2-tuning): A770 tg 12.67→21.58 (+70 %) and 35B
  24.87→42.00; Arc 140T tg 14.1→21.2 (+50 %), pp512 +7 %; **B60: no gain** (xe2-tuning points at their section-2 table). `replay_probe`: 33–44 µs per kernel
  appended alone vs 2.5 µs recorded **[M]**.
- Host waits: 41/token plain, 47/verify-pass; on streamed-MoE configs the waits come from the expert-cache lookup, not routing; `ARC_XALL` (every expert cached)
  cuts B60-35B waits 43→3/token, +12 % tg **[M]**.
- Explicit negative results worth honoring **[M, lessons §13]**: "Fewer launches alone gain little" — gate+up in one GEMV launch = −3 % (125H) / −4 % (B60);
  command-list batching gained nothing on the B60; "fusion pays by removing passes over memory, not by the count". Also: no indirect launches (one lost a B70, #122).
- **Read-across to our case (E)**: our failure mode is different — brief line 26: main thread 99.9 % CPU R, all workers 0 %, GPU render 0–45 %, i.e. host-bound
  submission, not GPU-bound. inferzero's B60 numbers come from a GPU-bound engine. A oneAPI command-graph / recorded-list spike for ggml-sycl is still justified
  (their A770/140T wins show the mechanism pays where the host is the pacer), but their B60 null result means we should expect kernel-side wins first.

## (c) XMX/DPAS tile shapes + GGUF→int8 repack — works with IQ4_XS, not only GSQ

- Measured B60 peaks (xe2-tuning gpu_bench, 2026-11-11) **[M]**: int8 XMX **196.36 TOPS** (=100 % of 196.61 spec), FP16 XMX 98.18 TFLOPS, DP4a 46.49 of 49.15 TOPS.
- Prompt GEMM on B-series: `gemm_xw` **32×64 tiles** (B60 die: **64×32** since 2026-11-21), 128 regs/thread default (B60 27B 450→617 tok/s from that one change),
  weight prefetch PF/PFD, H8 variant = Hadamard-rotated int8 with one scale per 256 for dense Qwen (on by default B-series dense) **[S+M]**.
- Weight repack: all GGUF types JIT-decoded once into a **W8 int8 layout** (activations int8, per-32 scales); XMX DPAS int8×int8 checked bit-for-bit against DP4a
  at start. MoE expert GEMMs on XMX (`moe_rg` DPAS form) natively support **IQ4_XS, IQ3_S, IQ3_XXS, IQ2_XXS and the per-32 types; Q4_K/Q5_K added 2026-12-08 via
  `ARC_MOE_RG_KQ`** (16-lane). **[S: xe2-tuning rows]** → **Our UD-IQ4_XS (experts gate/up IQ4_XS, down Q4_K — design-qwen4 §"unsloth's UD-IQ4_XS part 1 header")
  is fully covered; the GSQ-RCO 2-bit format is NOT required.**
- Measured wins on exactly our file/quant: B60, Qwen4 UD-IQ4_XS precise pp4K: moe_rg-on-XMX 805→841 tok/s, +`ARC_MOE_RG_FOLD` →912; Qwen4 fast B60 pp4K
  2,425→2,529 (`ARC_GDN_AHEAD`) →2,621 (XMX sparse attention "qfx"); B60 Qwen4 pp4K overall ~2.5 K vs our llama.cpp 486–539 **[M]**.
- Caveats: MoE XMX GEMMs only reach ~21 TOPS vs ~50 for dense on the same card (xe2-tuning `ARC_MOE_CG` note); f16 XMX QSA attention (`ARC_QSA_FX16`) was
  **slower** on two B60s (399→470 ms @4K) — XMX attention is not a free win; prompt attention on XMX (`ARC_ATTN_XMX`) did help (35B 1,808→1,993 @64K, 11-10) **[M]**.

## (d) MoE expert SSD-streaming — N/A for the 2×B60 all-on-card case (proved)

- Their design exists for RAM-limited machines: 52 GB experts on a 32 GB laptop; LRU GPU cache + copy-engine prefetch + CPU-computed misses (`ARC_XCPU` etc.).
- Our case: Qwen4-35B-A3B UD-IQ4_XS = **20.5 GB model** (+11.5 GB PLE table kept host-resident via `-ot per_layer_token_embd=CPU`, seppia report line 30) →
  fits 2×24 GB with KV room; every expert is resident; llama.cpp's mmap + offload is already the "all cached" state (equivalent of their `ARC_XALL`).
- Even inferzero's own 2×B60 Qwen4 numbers show tensor-split gains are small for MoE tg: 45.5→48.7–49.1 tok/s (+7 %), while pp4K 471→702 (site/multi-gpu.html) —
  "a MoE model reads little per token, so the sums weigh more" **[M]**. Streaming adds nothing we don't have.
- Verdict: **N/A-our-case** (not "N/A-iGPU"): no llama.cpp work implied; do not let anyone port the expert-cache machinery.

## (e) Idea ratings (full detail in RANKED-BACKPORTS.md)

| Idea | Rating | Est. win (their data) | LOC (est) |
|---|---|---|---|
| Fused HC mixer kernels (UPMIX/CNORM/W8-int8) | **concept-port** | B60 +9.7 % fast pp (UPMIX); mixers 900→231 ms @4K (W8, B580) | 150–300 (SYCL op impl) |
| int8/DPAS XMX GEMM family | **concept-port (big)** | B60 pp 450→1,522 (27B, iterative); Qwen4 ~2.5 K pp4K | >1,000 |
| Command batching / graph capture | **concept-port (spike)** | A770/140T tg +50–70 %; B60 null | 200–500 |
| MoE 9→6 launch folding (qin/shd) | **concept-port** | ~0.7 ms/token of small launches (B60) | 300–600 |
| gate+up single GEMM | **llama.cpp-already-has?-check-first** | +3.3/+3.8 % pp (B60 4K/16K) | small if missing |
| XMX flash-attention (attn_fx tile plan) | **concept-port** | B60 prompt attn 1,459→1,818 (Inkling, tile=3) | large |
| Expert SSD streaming | **N/A-our-case** | — | — |
| H8 Hadamard | **N/A-ish** (off for MoE/HC models there; accuracy cost) | — | — |
| llm-scaler / vLLM-XPU | **N/A tonight** (server-throughput stack, no qwen4exp support listed) | — | — |

## llm-scaler audit (P1 tail)

- **Public ✓, Apache-2.0 ✓, active ✓**: pushed 2026-12-04, updated 2026-12-18, 603★/95 forks, 177 open issues (GitHub API).
- What it is: Docker distribution (`intel/llm-scaler-vllm`, `-omni`) wrapping **vLLM-XPU** + ComfyUI/SGLang for B60/B70; adds prebuilt images with patches:
  MTP decoding (0.21.0-b2+), FP8 KV cache, online INT4/FP8 quantization, CCL (P2P/USM), TP/PP/DP, LMCache host-memory reuse, prefix-cache-with-MTP fix (0.26.0-b2).
- Model support: Qwen3.5/3.6-35B-A3B yes (FP8/INT4); **no Qwen4/qwen4exp entry**.
- Relevance to single-stream GGUF MoE on 2×B60: **low, as expected** — it is a server-throughput stack (their own blog framing: aggregate tok/s at concurrency),
  not a GGUF single-stream path, and vLLM-XPU ≠ llama.cpp SYCL. Watch-value only: their MTP + attention-cache-compression choices could inform llama.cpp features
  later. Verdict: **watch, no action tonight.**