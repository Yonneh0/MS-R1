# survey-sycl.md — ggml-sycl backend survey (Qwen4-35B-A3B on 2× Arc Pro B60)

Agent: `impl` · Date: 2026-12-18 · Source of truth: `feat/review-hardening` (prod branch; worktree `docs/b60\scratch\wt-rh` @ `edfdc4ac5`). All line numbers refer to that branch unless noted. Hardware context: R9, 2× Arc Pro B60 (`SYCL0,SYCL1`), oneAPI 2026.3 (icpx 2026.3.0.20261206, libze-intel-gpu 26.44), xe driver.

Purpose: feed Phase B (knob sweep, per-op breakdown) and Phase C (fusion + command-graph spike). Four items: (a) env knobs, (b) fused-op / `supports_op` analysis, (c) kernel-submission estimate, (d) oneAPI command_list/command_graph header + existing-capture findings.

---

## (a) Environment-knob catalog

All SYCL knobs are read once at backend init in `ggml-sycl.cpp:444-518` via `ggml_sycl_get_env(name, default)` (`common.cpp:70`, `getenv`+`atoi`, falls back to default on parse failure). A few extra `getenv` sites exist outside that block (listed at the end). Full table (name → default → effect):

### Debug / tracing
| Knob | Default | Effect |
|---|---|---|
| `GGML_SYCL_DEBUG` | 0 | Verbose `[SYCL]` debug prints (`GGML_SYCL_DEBUG` macro). |
| `GGML_SYCL_DEV_DEBUG` | 0 | Per-device debug prints. |
| `GGML_SYCL_FA_TILE_DEBUG` | 0 | Flash-attn tile debug. |
| `GGML_SYCL_MEMTRACE` | 0 | Device-alloc tracing. |
| `GGML_SYCL_MEMTRACE_STEP` | 64 | Memtrace step. |

### Core execution toggles
| Knob | Default | Effect |
|---|---|---|
| `GGML_SYCL_ENABLE_OPT` | 1 | Master "optimize" toggle (`g_ggml_sycl_enable_optimize`). |
| `GGML_SYCL_ENABLE_GRAPH` | **0** | Enable SYCL `command_graph` capture/replay (see §d). **Off by default.** |
| `GGML_SYCL_GRAPH_EVICTION_TIMEOUT` | 10 | Graph cache eviction timeout (s). |
| `GGML_SYCL_GRAPH_RECORD_THRESHOLD` | 8 | Record a graph only after N consecutive stable calls (warmup). |
| `GGML_SYCL_ENABLE_FUSION` | 1 | `g_ggml_sycl_enable_fusion` — elementwise fusion pass. |
| `GGML_SYCL_FUSE_CONV_WINDOW` | 1 | Fuse conv window ops. |
| `GGML_SYCL_ENABLE_VMM` | 1 | Virtual memory management alloc path. |
| `GGML_SYCL_ENABLE_FLASH_ATTN` | 1 (if `SYCL_FLASH_ATTN` compiled) | Flash attention on. |
| `GGML_SYCL_PRIORITIZE_DMMV` | 0 | Prefer dmmv (dequant-matmul-vec) path. |

### XMX / ESIMD (the big lever for root-cause #3)
| Knob | Default | Effect |
|---|---|---|
| `GGML_SYCL_ENABLE_ESIMD` | 1 | ESIMD kernels on. |
| `GGML_SYCL_MMID_ESIMD` | 1 | MMID (matmul-id / MoE expert) ESIMD path. |
| `GGML_SYCL_ENABLE_XMX_ESIMD` | 1 | XMX (DPAS/tensor-core) ESIMD path. |
| `GGML_SYCL_MMVQ_WIDE` | 1 | Wide MMVQ (mat-vec quantized) kernels. |
| `GGML_SYCL_XMX_MAX_COLS` | `GGML_SYCL_XMX_MAX_COLS_DEFAULT` | Max cols for XMX path (clamped >=0). |
| `GGML_SYCL_XMX_GLU_MAX_COLS` | `GGML_SYCL_XMX_GLU_MAX_COLS` | Max cols for XMX GLU (fused gate+up) path. |
| `GGML_SYCL_XMX_GATHER_TYPES` | default bitmask | Which IQ types use XMX gather (IQ4_NL/IQ3_S/IQ4_XS/...). |
| `GGML_SYCL_XMX_GATHER_SHAPES` | default | XMX gather shape allowlist. |
| `GGML_SYCL_XMX_EMULATED_HW` | 0 | Emulate a different arch's XMX (needs `GGML_SYCL_XMX_EMULATION` build; ignored otherwise, warns `:476-481`). |
| `GGML_SYCL_MMID_SCHED` | `GGML_SYCL_MMID_SCHED_DEVICE` (&3) | MMID scheduling mode. |
| `GGML_SYCL_LIGHTNING_INDEXER` | **0** | XMX kernel for the QSA lightning-indexer op. **Off by default** (see §b/Phase B). |
| `GGML_SYCL_LIGHTNING_INDEXER_XMX_TYPES` / `_SHAPES` | defaults | Indexer XMX type/shape allowlists. |

### Attention backends
| Knob | Default | Effect |
|---|---|---|
| `GGML_SYCL_ENABLE_DNN` | 1 | oneDNN/DNNL path (if compiled). |
| `GGML_SYCL_FA_ONEDNN` | 1 | oneDNN flash-attn. |
| `GGML_SYCL_FA_ONEDNN_MAX_KV` | 0 | Max KV for oneDNN FA. **Landmine (RANKED-BACKPORTS): >0 with `GGML_SYCL_ENABLE_MKL_FA=1` aborts ~14k prompts (#34272); keep 0.** |
| `GGML_SYCL_ENABLE_MKL_FA` | 1 | oneMKL flash-attn. |
| `GGML_SYCL_FA_DPAS` | 1 | DPAS (XMX) flash-attn. |
| `GGML_SYCL_SPARSE_FA` | 0 | Sparse flash-attn. |
| `GGML_SYCL_SPARSE_FA_DEBUG` | 0 | Sparse FA debug. |
| `GGML_SYCL_SPARSE_FA_MARGIN` | 256 | Sparse FA margin. |

### Memory / transport
| Knob | Default | Effect |
|---|---|---|
| `GGML_SYCL_USE_LEVEL_ZERO_API` | 1 (if `GGML_SYCL_SUPPORT_LEVEL_ZERO_API`) | Use Level-Zero API path. |
| `GGML_SYCL_DEV2DEV_MEMCPY` | `DEV2DEV_MEMCPY_SYCL` | Dev-to-dev copy method. |
| `GGML_SYCL_GET_MEM_API` | `MEMORY_API_TYPE_LEVEL_ZERO` | Mem-query API. |
| `GGML_SYCL_USM_SYSTEM` | 0 | USM system allocator. |
| `GGML_SYCL_VRAM_CHECK` (alias `GGML_SYCL_BMG_VRAM_CHECK`) | 1 | Pre-alloc VRAM sanity check (`common.cpp:160-190`); `=0` disables. |
| `GGML_SYCL_ENABLE_HOST_PINNED_MEM` | 1 | Pinned host mem. |
| `GGML_SYCL_HOST_PINNED_MEM_2G` | 0 (and'd with pinned) | 2G pinned variant. |
| `GGML_SYCL_UPLOAD_STAGING_SLOTS` | 4 | Upload staging slots. |
| `GGML_SYCL_NO_PINNED` | (presence) | If set, host malloc is unpinned (`common.cpp:35`, `ggml-sycl.cpp:7637`). |
| `GGML_SYCL_DYNAMIC_PRECISION` | default | Dynamic precision mode. |
| `GGML_SYCL_DYNAMIC_REQUIRED_PRECISION` | F32 | Required precision floor. |

### Outside the init block
| Knob | Site | Effect |
|---|---|---|
| `GGML_OP_OFFLOAD_MIN_BATCH` | `ggml-sycl.cpp:8662` (default 32) | Min batch to offload an op. |
| `ONEAPI_DEVICE_SELECTOR` | `dpct/helper.hpp:915` | DPCT helper device pick. |

Compile-time macros (not env, but gate behavior; logged at init `:522-568`): `GGML_SYCL_DNNL`, `GGML_SYCL_F16`, `GGML_SYCL_XMX_EMULATION`, `GGML_SYCL_FORCE_MMQ` (**landmine: never set on Battlemage — mmq.cpp hangs GPU, #32607**), `GGML_SYCL_SUPPORT_XMX`, `GGML_SYCL_GRAPH` (**ON by default**, `ggml/CMakeLists.txt:257`), `GGML_SYCL_SUPPORT_LEVEL_ZERO_API`, `GGML_SYCL_SUPPORT_VMM`, `SYCL_FLASH_ATTN`, `GGML_SYCL_GRAPH_DNNL_SUPPORTED`.

**Phase-B sweep candidates** (pp2048, SYCL, 2 reps): `GGML_SYCL_ENABLE_GRAPH` 0→1 (note multi-device gate, §d), `GGML_SYCL_ENABLE_XMX_ESIMD`, `GGML_SYCL_MMID_ESIMD`, `GGML_SYCL_LIGHTNING_INDEXER` 0→1, `GGML_SYCL_PRIORITIZE_DMMV`, `GGML_SYCL_MMVQ_WIDE`, `GGML_SYCL_XMX_MAX_COLS`. (Avoid `FORCE_MMQ`; avoid `FA_ONEDNN_MAX_KV>0` with MKL_FA.)

---

## (b) Fused-op / `supports_op` analysis — root-cause #2 is NOT accurate as stated

`ggml_backend_sycl_device_supports_op` → `do_ggml_backend_sycl_device_supports_op` (`ggml-sycl.cpp:7678-8173`). SYCL registers the **same fused-op set CUDA advertises** for this model:

| Op | SYCL | CUDA | Notes |
|---|---|---|---|
| `GGML_OP_DSV4_HC_PRE` | ✅ `:7876` (F32) | ✅ `ggml-cuda.cu:2277` | fused HC mixer (gated param) |
| `GGML_OP_DSV4_HC_COMB` | ✅ `:7879` (F32) | ✅ `:2274` | |
| `GGML_OP_DSV4_HC_POST` | ✅ `:7882` (F32) | ✅ `:2280` | |
| `GGML_OP_LIGHTNING_INDEXER` | ✅ `:7887` | ✅ `:2304` | QSA indexer |
| `GGML_OP_FLASH_ATTN_EXT` | ✅ `:8163` | ✅ `:2256` | |
| `GGML_OP_GATED_DELTA_NET` | ✅ `:8133` | ✅ `:2271` | linear-attn |
| `GGML_OP_SSM_CONV` / `SSM_SCAN` | ✅ `:8136`/`:8144` | ✅ `:2244`/`:2247` | |
| `GGML_OP_TOP_K_MASK` | ✅ `:8108` | ✅ `:2307` | |
| `GGML_OP_GLU` (SwiGLU etc.) | ✅ `:7757` | ✅ `:2084` | |
| `GGML_OP_RMS_NORM`, `ROPE`, `MUL_MAT`, `MUL_MAT_ID` | ✅ | ✅ | |

**Conclusion: SYCL does advertise the fused ops.** The audit's "no op fusion advertised on SYCL" (BRIEF root-cause #2) and "no SYCL fused-HC op" (AUDIT-4 §3) are both **false at the `supports_op` level** — AUDIT-4 grepped `ggml/src/sycl/` (nonexistent; real path `ggml/src/ggml-sycl/`) → false negative. See `hc-investigation.md` §4 for the full ancestry proof (the SYCL HC ops are upstream `#26568`/`#29132`, ancestors of prod base `3740a6b60`, hence in the shipped binary).

**What the Qwen4 graph actually emits** (`src/models/qwen4exp.cpp`, graph builders): per layer — 2 HC mixers (`build_hc_mix` `:378-449`: `rms_norm`,`mul`,`mul_mat`(down_inject),`scale`,`silu`,`mul_mat`(up), then **`ggml_dsv4_hc_pre_gated`** `:421` when `cparams.fused_dsv4_hc_pre` (default true, `llama-context.cpp:352`), else a ~10-node sigmoid/mul/add/scale chain `:425-439`); `build_hc_combine` `:451-476` → **`ggml_dsv4_hc_post`** `:466` (fused) or repeat/mul/add chain. Attention: full-attn layers (10 of 40; `full_attention_interval=4` default `:169`, full-attn where `(i+1)%4==0`) emit `rope`+`flash_attn_ext`+a large **QSA/lightning-indexer block** (`:1024-1209`: `lightning_indexer`,`top_k`,`top_k_mask`,`get_rows`,`cumsum`,`set_rows`,`clamp`,`scale_bias`,`pad`,`fill`,`repeat` — ~40 small ops); linear-attn layers (30) emit `ssm_conv`+`ssm_scan`/`gated_delta_net`+conv/silu/state ops. MoE every layer: `mul_mat_id` (experts) + `top_k` router + shared-expert (`sigmoid`,`mul`,`add`). PLE layer: `get_rows`,`im2col`,`mul_mat`,`transpose`. So the graph is **op-dense with many small elementwise/reshape nodes** — consistent with the host-bound "~900 kernels/pass" diagnosis (root-cause #1), not with a missing-fusion diagnosis.

**Real fusion gaps that remain** (verified, not assumed):
1. **Runtime engagement of the fused HC ops is unconfirmed on R9.** The ops exist and `supports_op` accepts them (F32), but whether `cparams.fused_dsv4_hc_pre/comb/post` survive the device-consistency probe (`llama-context.cpp:789-795`) on our 2-device + DFlash2 config is unknown — the startup "enabled/disabled" line is INFO-level and filtered at current log verbosity. **This is a ~5-min gated check (raise log level or profiler), not an implementation task.**
2. **No fused RMSNorm+RoPE / fused gate+up-single-GEMM op is advertised by SYCL** as a distinct op (those are inferzero `ARC_*` concepts). llama.cpp expresses gate+up via merged weights (`create_tensor_gate_up_exps`) + `GLU`, not a single fused GEMM op. If inferzero's `ARC_GEMM_XW_GU` (+3.3/+3.8% pp) is the target, that's a **new** kernel, not a wiring fix.
3. **`GGML_SYCL_LIGHTNING_INDEXER` defaults 0** (`:454`) — the QSA indexer XMX path is off by default; the indexer op still runs (`supports_op` `:7887` accepts by dtype), but possibly via a non-XMX/slower path. Candidate for the knob sweep.

---

## (c) Kernel-submission estimate (decode & pp2048)

**Method caveat:** exact counts require instrumenting the emitted `ggml_cgraph` (Phase B item 5 / a graph dump). The numbers below are a **structural estimate** from the graph builders, stated as ranges, and are consistent with the BRIEF's "~900 kernels/pass". They are NOT measurements.

Per-layer compute-node budget (Qwen4-35B-A3B: 40 trunk layers `blk.0-39` + 1 MTP `blk.40`; `hc=4`, `n_embd=2048`, `hc_dim=8192`, `hc_lr=256`; MoE + shared experts; QSA on full-attn layers):

| Block | Fused path | Unfused path | Notes |
|---|---|---|---|
| HC mixer ×2/layer (attn+ffn) | ~3 nodes each (pre + post + down_inject/up matmuls) | ~10-12 nodes each | `build_hc_mix`+`build_hc_combine` |
| Head HC mixer ×1 | ~3 | ~10-12 | final |
| Full-attn layer ×10 | qkv mm + rope + flash_attn + **QSA ~40 small ops** + out proj + gate | same (QSA has no fused variant) | `:1024-1209` |
| Linear-attn layer ×30 | qkvz mm + ssm_conv + ssm_scan/gdn + conv/silu + state + out | same | |
| MoE ×40 | router mm + top_k + `mul_mat_id`(experts) + shared gate/up/down + sigmoid/mul/add | same | `mul_mat_id` = 1 ggml node but **fans out to N expert GEMMs internally** |
| Embed/norm/head | get_rows + final norm + lm_head mm | | |

Order-of-magnitude: ~20-30 compute ggml nodes/layer × 40 layers ≈ **800-1,200 nodes for a full prefill pass**, before counting (i) the `mul_mat_id` expert fan-out (MoE expert path multiplies the *kernel* count well beyond the ggml-node count — this is the "MoE expert path" term the BRIEF asks for) and (ii) decode's per-token graph (same layer structure, 1 token). The BRIEF's "~900 kernels/pass" sits inside this range. **The dominant unknown is the expert fan-out per `mul_mat_id`** (depends on `n_expert`/`n_expert_used` from GGUF metadata, not hardcoded in the model file) — Phase B must read it from the GGUF or a graph dump.

**Decode vs pp2048:** decode (1 token) and pp2048 (2048-token batch) traverse the same per-layer op sequence; the *per-kernel work* differs (GEMV vs GEMM), not the launch count, except attention (pp processes the full seq; decode is incremental with KV). So launch-count/decode ≈ launch-count/pp-pass ÷ (tokens amortized only inside each kernel, not across kernels). **This is exactly why a host-bound regime hurts: ~900 launches happen per token-equivalent regardless of batch, and at 1 token the GPU is idle between them.**

**Phase-B deliverable to replace this estimate:** instrument `ggml_backend_sycl_graph_compute_impl` (or use `test-backend-ops` / a graph dump) to count actual `stream->submit`/kernel launches for one decode and one pp2048 pass, and the `mul_mat_id` expert fan-out. Raw + table → `~/b60eff/perf/`.

---

## (d) oneAPI 2026.3 command_list / command_graph — headers + the existing-capture finding

### Header survey (read-only ssh, `/opt/intel/oneapi/compiler/2026.3/include`)
- `sycl/sycl.hpp` → `/opt/intel/oneapi/compiler/2026.3/include/sycl/sycl.hpp`.
- **Experimental command graph: PRESENT.** `sycl/ext/oneapi/experimental/graph.hpp` + `sycl/ext/oneapi/experimental/graph/` containing `command_graph.hpp`, `executable_graph.hpp`, `modifiable_graph.hpp`, `node.hpp`, `dynamic.hpp`, `common.hpp`.
  - `command_graph.hpp:99-130`: `template <graph_state State = graph_state::modifiable> class command_graph : public detail::modifiable_command_graph`; ctors take `(const context&, const device&, prop_list)`, `(const queue&, prop_list)`, `(const device&, prop_list)`. `command_graph<graph_state::executable>` specialization `:134-138` with `finalize(property_list)`.
  - `graph_state` enum (`common.hpp`): `modifiable` / `recording` / `executable` / `updated` (the states llama.cpp uses).
  - `executable_graph.hpp`: `__SYCL_EXPORT` executable-graph class with `update`/`record`.
- **`ext_oneapi_command_list` (SYCL explicit command lists): ABSENT.** `find -iname '*command_list*'` under the compiler tree → no matches; `grep ext_oneapi_command_list` in `experimental/` → no matches. The SYCL "command list" extension is **not** shipped in 2026.3.
- **Level-Zero command lists: available** (separate mechanism). llama.cpp already uses `ze_command_list_handle_t` (`ggml-sycl.cpp:1127`). L0 is the underlying driver API; the SYCL-level batching primitive that *is* available is the experimental `command_graph`.

### The decisive finding: SYCL graph capture ALREADY EXISTS in-tree, and is off/blocked for us
llama.cpp's SYCL backend already implements full `command_graph` capture/replay — this is **not** a from-scratch spike:
- `ggml_backend_sycl_graph_compute` (`ggml-sycl.cpp:7408-7514`): if `g_ggml_sycl_enable_graph` → check per-device `graph_support` (`:7420`) → `check_graph_compatibility` (`:7322-7405`) → warmup-record after `GGML_SYCL_GRAPH_RECORD_THRESHOLD` stable calls (`:7454-7462`) → record into `sycl_ex::command_graph` (`:7478-7482`) → `finalize` as executable, or in-place `update()` if device has `graph_update_support` (`:7476, 7484-7501`) → replay via `stream->ext_oneapi_graph(*(graph->exec_graph))` (`:7504`).
- `common.hpp:508`: `std::unique_ptr<sycl_ex::command_graph<sycl_ex::graph_state::executable>> exec_graph`.
- Device caps: `graph_support = device.has(sycl::aspect::ext_oneapi_limited_graph)` (`:272`); `graph_update_support = device.has(sycl::aspect::ext_oneapi_graph)` (`:273`).
- Compile gate `GGML_SYCL_GRAPH` is **ON by default** (`ggml/CMakeLists.txt:257`) → the code is compiled into `~/build`.

**Why it is NOT engaging on R9 today (three independent blockers):**
1. **Runtime default OFF:** `GGML_SYCL_ENABLE_GRAPH` defaults to **0** (`:448`).
2. **Multi-device hard block:** `check_graph_compatibility` returns false when `ggml_sycl_info().active_device_count > 1` (`:7323-7327`). `active_device_count` counts devices the app activates (`set_device_active`, `:8699-8708`). Our 2×B60 split activates both → **graphs disabled regardless of the env knob.** (A `sycl_ex::command_graph` is single-device by construction, `:7324` comment.)
3. **Host-wait / oneDNN op block:** recording is refused if any node does a blocking host wait (`GGML_OP_MUL_MAT_ID` needing sync — i.e. the **MoE expert-reorder path**, `:7356-7364`) or uses oneDNN (`:7366-7373, 7387-7393`), or is `OUT_PROD`/`CONV_3D`/`SOLVE_TRI` (oneMKL host wait, `:7395-7401`), or if `MUL_MAT` needs async-mem-op support the compiler lacks (`:7375-7386`). Qwen4 is MoE → the `mul_mat_id` sync check is directly relevant.

### Implication for the Phase-C spike (reframed per lead)
The spike is **not** "build command_graph integration." It is:
1. **Measure the host-submit cost per op** for our exact model/graph (the regime proof): instrument `graph_compute_impl` submit counts + host time per launch; show the host-bound gap (BRIEF: main thread 99.9% CPU, GPU ~80% idle).
2. **Quantify the command-graph delta** that is *achievable* despite the blockers: e.g. single-device (pin to one B60, or per-device graph), and/or route around the `mul_mat_id` sync (async-mem-op / reorder-free path) — then A/B replay vs per-op submit. inferzero's recorded-list replay gave **zero** gain on B60 (their regime GPU-bound; ours host-bound), so set expectations: the win, if any, is in removing host serialization, not in raw launch count.
3. **Go/no-go** for wiring a per-device command_graph path into `ggml_sycl_graph_compute` (the scaffolding at `:7408-7514` is reusable; the multi-device gate at `:7323` and the MoE host-wait at `:7356` are the two things to solve or route around).

Standalone spike vehicle (per BRIEF item 7): `~/b60eff/spike/` `icpx -fsycl` program — 200 tiny kernel submits, regular vs batched in one `sycl_ex::command_graph` (the available primitive; `ext_oneapi_command_list` does not exist in 2026.3), measuring host submit wall-time + GPU kernel time per variant.

---

## Bottom line for Phase B/C
- **Knobs to sweep (pp2048 SYCL, 2 reps):** `ENABLE_GRAPH`(0→1, expect multi-device block — log it), `ENABLE_XMX_ESIMD`, `MMID_ESIMD`, `LIGHTNING_INDEXER`(0→1), `PRIORITIZE_DMMV`, `MMVQ_WIDE`, `XMX_MAX_COLS`. Avoid `FORCE_MMQ`; avoid `FA_ONEDNN_MAX_KV>0` with MKL_FA.
- **Fusion:** do NOT implement SYCL HC ops (already present + shipped). Instead: (1) confirm fused-HC engagement on R9 (5-min gated check); (2) the genuinely-new fusion candidates are inferzero-style `ARC_GEMM_XW_GU` (fused gate+up single GEMM) and XMX int8 GEMM — both larger efforts, rank after the command-graph regime proof.
- **Command-graph spike:** reframe as regime-proof + per-device/ MoE-host-wait workaround; the capture/replay code already exists at `ggml-sycl.cpp:7408-7514`.