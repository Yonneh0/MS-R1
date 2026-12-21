# AUDIT-2 — upstream llama.cpp SYCL/Vulkan intel (pass P2)

Date: 2026-12-18, agent `audit`. Method: GitHub search API (`api.github.com/search/issues`, repo ggml-org/llama.cpp; queries "sycl graph" → 412 hits,
"battlemage" → 144, "sycl performance" → 533), individual issue/PR fetches, and cross-checks against our tree (`C:\Projects\llama.cpp` @ feat/review-hardening,
base upstream 3740a6b60). Labels: [open]/[merged]/[closed-issue]; "ours?" = present in our base.

## HEADLINE FINDING (changes campaign direction)

**Upstream llama.cpp already contains SYCL command graphs AND XMX/DPAS ESIMD kernels, both ON by default — and BMG-G21 (the B60 die) is on the supported list.**
- `ggml/CMakeLists.txt:256-257` (ours): `option(GGML_SYCL_SUPPORT_XMX … ON)`, `option(GGML_SYCL_GRAPH … ON)`; `ggml/src/ggml-sycl/CMakeLists.txt:215-216,246-248` turn them into compile defs.
- Runtime gates default ON: `ggml-sycl.cpp:462-465` (ours): `GGML_SYCL_ENABLE_ESIMD=1`, `GGML_SYCL_MMID_ESIMD=1`, `GGML_SYCL_ENABLE_XMX_ESIMD=1`.
- Arch gate `ggml/src/ggml-sycl/common.hpp:301-302` (ours): `intel_gpu_bmg_g21 || intel_gpu_bmg_g31 || intel_gpu_lnl_m` — **bmg_g21 = B60**. Runtime check `ggml_sycl_xmx_enabled()` at common.hpp:401.
- Startup logs print the state: ggml-sycl.cpp:619/638/645 print `GGML_SYCL_MMID_ESIMD`, `GGML_SYCL_ENABLE_ESIMD`, `GGML_SYCL_ENABLE_XMX_ESIMD` values (and "disabled by compile flag" when built without).
- XMX paths include: wide-batch GEMM (`can_use_xmx_batch`, 9..80 cols), `ggml_sycl_mul_mat_vec_q_xmx` (Q2_K..Q8_0), **fused Gate/Up GLU XMX** (`ggml_sycl_mul_mat_vec_q_glu_xmx`), ESIMD DMMV fused gate+up+GLU on the reorder layout (ggml-sycl.cpp:5510-5534), grouped-GEMM ESIMD with per-type exclusions (ggml-sycl.cpp:5244: Q5_1/NVFP4/IQ1_M/Q1_0/Q2_0/IQ1_S/IQ4_NL lose 3-37% — IQ4_XS and Q4_K not listed).
- PR #35073 [open, 2026-12-18] extends the arch list to Panther/Wildcat Lake only — B60 support predates it. Its A/B on PTL (Qwen3.6-35B-A3B UD-Q4_K_M): pp512 **+46.1%** (655→958 t/s), pp16 +34.8%, q2_K/q3_K MUL_MAT 2.25-3.95× at m=4096 — the prize size when these paths run.

**Consequence:** BRIEF root-cause #1/#3 fixes may be configuration/enablement problems, not missing code. The seppia report's line "llama.cpp has no SYCL graphs"
(R9-B60-Qwen4-optimization.md:68) is **contradicted by our own tree** — graphs exist, are compiled by default, and record dynamically (`GGML_SYCL_GRAPH_RECORD_THRESHOLD`,
`stable_calls` counters, common.hpp:511). What we cannot see from X1: whether R9's runtime log shows them active, whether `ggml_sycl_xmx_enabled()` passes on R9's
driver stack (libze 26.44/xe), or whether graph recording is being defeated per-pass (e.g. #34643-class host-waiting nodes, buffer-reset hook #35122).
→ **Ask impl (owns R9, read-only): grep the llama-qwen4.service startup log for `GGML_SYCL_ENABLE_XMX_ESIMD`, `GGML_SYCL_MMID_ESIMD`, `disabling SYCL graphs`,
`graph` lines; and run `test-backend-ops -b SYCL0 -o MUL_MAT_ID` before trusting XMX on the cards (see landmine #34214).** No GPU work by me.

## Table — PRs/issues (state → relevance)

| # | State | What | Relevance to 2×B60 Qwen4 campaign |
|---|-------|------|-----------------------------------|
| 35073 | open PR | XMX ESIMD arch list += PTL/WCL | **watch**; proves XMX-ESIMD machinery + A/B method; B60 already listed. PTL pp512 +46% = prize size |
| 35122 | open PR | remove SYCL buffer-reset hook → graph reuse across target/draft contexts | **backport candidate**: measured on B70 + Qwen4-35B-A3B w/ MTP: tg 91.4→100.0 (+9.4%), step −7%. Our DFlash2 path is exactly target+draft contexts |
| 34643 | open PR | don't record host-waiting MUL_MAT (oneMKL f16 gemm) into SYCL graph; A770, oneDNN-off | robustness of graph recording; if R9 log shows recording disabled, this class of node is a suspect |
| 34272 | open issue | B70: MKL-FA aborts on 14k prompts when `GGML_SYCL_FA_ONEDNN_MAX_KV>0`; L0 queue wedge (urQueueFinish spin) w/ fused SDPA | **landmine + benchmark**: their Qwen4-35B Q4_K_XL prefill on B70: 2150/1830/1437/1252 t/s @12k/36k/72k/96k with MAX_KV=0+MKL_FA=1 — vs our 539 t/s pp12K on B60 (different chip/stack, but shows headroom + which knobs matter). Ensure R9 doesn't set MAX_KV |
| 34222 | open issue | SYCL + `--spec-type draft-mtp` intermittent mid-decode stall (B70, Qwen4-35B): spins, /health ok, SIGTERM ignored | hang-class risk for our spec-decode production; we run DFlash2 (different path) — watch, and it matches the "benign bcs CAT error" vigilance |
| 34214 | open issue | B580 Windows: all MoE models crash in `ggml_sycl_op_mul_mat` from b13039 (XMX Compat layer #32728/e07f2c6); `GGML_SYCL_ENABLE_OPT=0` avoids, slower; "#32728 testing appears B60-only. B580 shows systemic failure" | **landmine for XMX on Battlemage**: verify B60-Linux behavior (test-backend-ops) before leaning on XMX ESIMD; check whether #32728 is in our base (3740a6b60 is post-b13039-era — confirm) |
| 33717 | open PR | Q2_0 MoE expert kernels (`GGML_SYCL_Q2_0_FAST`) + `GGML_SYCL_MMID_SMALL_BATCH` (batches 2..N stay on MMVQ; "applies to every weight type" when set) | Q2_0 itself N/A (our experts IQ4_XS/Q4_K); but MMID_SMALL_BATCH could help DFlash2 verify batches (2-7 rows) — candidate A/B on R9 |
| 33632 | open issue | tg −18% qwen35/qwen35moe (Qwen3.6-35B-A3B UD-IQ4_XS!) between 07ba74b..b9fcf77 on Arrow Lake iGPU; suspects #32944 GDN Replay, #30606, #33214 | our model is qwen4exp (different graph) but same MoE family; if we ever bisect a tg regression, these three commits are the prior list |
| 34417 | open PR | BF16 batched mul_mat; qwen4exp PLE conv = 8192 batches of [1x4]×[4x1], ~190 ms GEMM setups/call on B70; "10× slower decode for ggml-org Qwen4 GGUF" (ple_conv1d BF16); master routes PLE conv via `ggml_conv_2d_dw_direct` (#34164) | limited impact for us: production keeps PLE host-resident (`-ot per_layer_token_embd=CPU`); relevant only if PLE ever goes on GPU or unsloth's routing differs |
| 33487 | open PR | FLASH_ATTN_EXT `kv_rows` on SYCL (−kvu, spec-decode, SWA); +8% @64k w/ DFlash2 on Muse-Glimmer/B70 | only if we enable kv-unified (single-slot production: no) — watch |
| 31748 | open PR | large-register-file `flash_attn_tile` (256 GRF, batch≥32): A770 pp512 +8.7%, spill 10.6→6.3 KB, test-backend-ops 2.3× on D=256 GQA-6 cases | candidate for B60 prefill attention (our D=256, 2 kv heads, GQA 8 — same family) |
| 32607 | open issue | **MMQ kernels hang Battlemage** (B70): mmq.cpp disabled since #7566 (2024, "accuracy issues"); re-enabled via patch → first ≥9-row batch hangs GPU, SIGKILL-only | **landmine: never set GGML_SYCL_MMQ / FORCE_MMQ on B60**; also evidence large-batch MMQ path unvalidated on Battlemage |
| 32399 | open issue | B65: 32K-token MoE pp −15% after IGC 2.42.6 / NEO 26.40 bump | driver-version sensitivity; R9 on libze 26.44 — log driver versions with every perf row (we do) |
| 30301 | open issue | **RMS_NORM (`rms_norm_f32_sycl`) fails at launch: UR_RESULT_ERROR_UNSUPPORTED_FEATURE on Arc Pro B60** (ncols=5120 nrows=2 WARP16; Qwen3.8-27B; 18 comments, updated 12-16) | B60-specific kernel-launch failure; nrows=2 smells like verify/2-row paths (drafters!); read the thread — may intersect our DFlash2/MTP shapes |
| 28990/28918/28931 | issue + PRs | anantshri SYCL perf catalog: #28918 MKL-FA softmax coalescing **merged 2026-09-21** (B70 deep prefill +33-49%: softmax 2407→440 ms); #28931 tg improvements | #28918 already in our base (Sept < Dec-18). #28931 merged? — check before crediting elsewhere. Author also filed #32607/#28990 |
| 35083 | open PR (Vulkan) | B70 Linux ANV: 16×16×16 coopmat exposed (mesa MR 46939) → generic FA shaders beat Xe-specific paths; Qwen4-35B pp512 1614→2071 (+28.3%), deep pp +27-43%; ANV reg-spill mode-switch landmine (mesa #17300); split-k 4× for Battlemage | Vulkan half of our dual-backend build; secondary tonight (SYCL is production). Notable: "Xe-specific FA paths necessary" claim (#24406) is being retired on Linux |
| 28721 | open issue (Vulkan) | B70 Vulkan deep-context decode collapses ~8× (1k→64k: 35.6→4.5 t/s) while SYCL degrades 2.4×; root: `n_rows==1 → FA_SCALAR` forced even on coopmat2 | explains why SYCL is our production backend; if Vulkan ever becomes the fallback, this is the wall |

## What this means for the ranked list (feeds RANKED-BACKPORTS.md)

1. **Diagnose enablement before writing kernels** (new top item): R9 startup log + test-backend-ops will tell us whether XMX ESIMD / SYCL graphs are actually
   engaging on the B60s. If `GGML_SYCL_ENABLE_XMX_ESIMD` prints 1 and graphs record, the host-bound prefill has a different culprit (per-op submission,
   oneDNN fallbacks, or scheduler splits) — measure with the existing profilers before building anything.
2. **Backport candidates from open PRs**: #35122 (graph reuse for draft contexts, +9.4% tg measured on our exact model family), possibly #33717's
   MMID_SMALL_BATCH for verify batches, #31748 (attn tile GRF) — all small, contained, measurable on R9.
3. **Landmines to respect on R9**: no GGML_SYCL_MMQ (#32607); don't set FA_ONEDNN_MAX_KV>0 without MKL_FA=0 (#34272); validate XMX path on B60 before trusting
   it (#34214 B580 crash); driver-version stamping (#32399).
4. Upstream velocity is high (dozens of SYCL PRs in Dec 2026) — our 3740a6b60 base will age; re-check this table before any multi-day build effort.

## Addendum — ggml-vulkan Battlemage coopmat/int8 status (P2 tail)

- **Coopmat on ANV**: Mesa now exposes the 16×16×16 coopmat shape (mesa MR 46939); with it the *generic* cm1/flip FA shaders beat the Xe-specific paths on B70
  Linux, so #35083 disables the Xe-specific path entirely on Intel Linux. Landmine from the same PR: on ANV, **any compute shader that spills registers flips the GPU
  into a slower execution mode that persists for following shaders** (mesa work item 17300) — spill hygiene is a perf requirement, not polish. Battlemage split-k
  core multiplier = 4× (was unset; 2× on Alchemist).
- **Vulkan MoE fused expert kernels**: PR #33745 [open, "merge ready"] — gate+up+GLU in one kernel, down+multi_add+expert-sum fused; geomean +5.6 % over 8 MoE models
  on RTX 5090, Qwen3.6-35B-A3B UD-Q3_K_M +8.1 %. Design reference for our RANKED #4 (SYCL MoE folding) even though it targets Vulkan.
- **Qwen4-specific (our model!)**: QSA prompt attention uses shared K/V **row lists** (#33007 CUDA, #34421 Vulkan); the tokens-per-list constant is **8**
  (qwen4exp.cpp:844-855), tuned on CUDA's MMA tile. Issue #34958 [open, 2026-12-17]: on Radeon 890M Vulkan, 2 tokens/list is 10-14 % faster from 32k up
  (pp2048@64k 316→362 t/s); draft PR #34959 adds `LLAMA_KV_ROWS_GROUP` override. Device-specific → worth a sweep on the B60s if our QSA path shares the constant
  (check SYCL's qwen4exp QSA route during impl's survey).
- **Deep-context Vulkan decode**: issue #28721 — B70 Vulkan decode collapses ~8× from 1k→64k (scalar FA forced at n_rows==1 even on coopmat2 devices) while SYCL
  degrades ~2.4×; RDNA3 immune. Reinforces SYCL-as-production-backend; Vulkan remains fallback only.
- int8 coopmat on Vulkan/Battlemage specifically: no dedicated finding in this sweep; the quantized-MoE work above (NVFP4/Q4_K/Q3_K kernels in #33745's tables)
  is the current frontier. No action tonight.