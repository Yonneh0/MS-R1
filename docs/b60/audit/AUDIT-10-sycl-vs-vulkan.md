# AUDIT-10 — SYCL vs Vulkan differential: why Vulkan prefill wins, what it costs (source-only)

Date: 2026-12-18, agent `auditor2`. Source: `C:\Projects\llama.cpp` @ feat/review-hardening. Given numbers
(impl, standalone B60): Vulkan pp **756-869** vs SYCL **511-798** t/s; SYCL wins decode (lead's framing).
Question: would `-d Vulkan0,Vulkan1` be faster for OUR prod mix (12K prefill + decode, DFlash2 spec)?

## 1. (a) Submission path — the structural difference

**Vulkan (ggml-vulkan.cpp):**
- **FLOP-threshold + node-count batching**: submits when accumulated FLOPs reach `flops_per_submit`
  (`last_total_flops/40` clamped to [100M, 200G]; small graphs <1 GFLOP don't split) **and** at least every
  `max_nodes_per_submit = 100` nodes (:5478-5483, env `GGML_VK_MAX_NODES_PER_SUBMIT`; batching loop
  :17490-17560, `submit_after` :17512-17540). Comment :17490: "Submit after enough work has accumulated, to
  overlap CPU cmdbuffer generation with GPU execution."
- **No dedicated submission thread** (none found); CPU records command buffers while the GPU executes.
- **Async transfer queue** for H2D/D2H copies (`async_use_transfer_queue` :6261, env
  `GGML_VK_ASYNC_USE_TRANSFER_QUEUE`) so the compute queue isn't blocked by copies (:7209-7246).
- Vulkan codegen + epilogue cache per cgraph uid (:17428-17433) — pipelines generated/cached, not re-JITed.
- Net: a 12K prefill = a handful of `vkQueueSubmit`s; a decode pass = 1-few submits.

**SYCL (our prod):** command graphs compiled but **runtime-off** (capture: ENABLE_GRAPH=0; gates
AUDIT-5/8/9) → **one queue submission per kernel node per pass** (~900/pass, BRIEF root-cause #1: main
thread 99.9% CPU, GPU ~80% idle). The graph machinery that would batch this is blocked by (b) multi-device
+ (c) MoE host-wait.

**⇒ (a) verdict:** Vulkan's prefill win is substantially a *submission-architecture* win: it batches by
construction; SYCL batches only via the gated graph path. This is the same lever AUDIT-9 T6b targets.

## 2. (b) Prefill GEMM — what actually runs IQ4_XS

**Vulkan:** coopmat/shmem matmul family explicitly covers IQ4_XS and MUL_MAT_ID:
`ggml_vk_matmul_shmem_support` (:1895, IQ4_XS :1921), `ggml_vk_matmul_int_shmem_support` (:1959, IQ4_XS
:1986, `BK_STEP = mul_mat_id ? 1 : 4` :2026-2027, `mmid_row_ids` :2031), `ggml_vk_matmul_cm1_int_shmem_support`
(:2050, IQ4_XS/IQ4_NL/MXFP4 :2061). Device flags `mul_mat_id_s/_l/_l_int` (:2518-2538). ANV exposes
16×16×16 coopmat (mesa MR 46939, AUDIT-2 addendum); #35083 retires Xe-specific FA on Intel Linux in favor
of generic coopmat shaders (B70 pp +28.3%).
**SYCL:** dequant+fused family — MMVQ/DMMV/ESIMD grouped GEMM, XMX compiled + engaged per capture
(MMID_ESIMD=1, FA_DPAS=1); IQ4_XS XMX-gather reorder path exists (`opt_for_reorder_id` :5258).
**⇒ (b) verdict:** kernel-quality is roughly a wash on paper (both have IQ4_XS coopmat/XMX paths); the
measured prefill gap is dominated by (a) submission overhead, not GEMM quality. Caveat: SYCL's XMX paths
are engaged-but-unproven on B60 MoE (landmine #34214 discipline); Vulkan's Battlemage coopmat path is newer
but shipping upstream-tested on B70.

## 3. (c) MoE path + prod-config feasibility on Vulkan

**Vulkan mul_mat_id:** kernel-internal routing — row ids staged in shmem/coopmat tiles (`mmid_row_ids`
:1942/:2031/:2094-2095), consumed inside the matmul kernel. **No host sync, no separate device scheduler**
(SYCL's fused-gemm device scheduler has no Vulkan analogue; #33745 [open] would further fuse gate+up+GLU /
down+multi_add, geomean +5.6% over 8 MoE models). Same sync-free property, different design.

**Prod features we rely on — backend support check:**
- `--lazy-mode on`: host/mmap-level tensor residency (`llama.h:221-224`, `llama-ext.h:117` "host only") —
  **backend-agnostic**, works on Vulkan.
- `-ot per_layer_token_embd=CPU`: scheduler-level tensor→device placement — **backend-agnostic**.
- `--device Vulkan0,Vulkan1`: per-device vulkan backends + scheduler split — same machinery as SYCL,
  **feasible** for this model.
- KV: allocated by the memory module through backend buffers (backend-agnostic); Vulkan caveat = realloc
  sync ("submit and wait before reallocating buffers" :15154). No source evidence Vulkan can't hold the
  prod 393K KV config.
- DFlash2 spec decode: context-level, backend-agnostic. `-fa 1`: coopmat FA on ANV.

**What breaks / risks on Vulkan:**
1. **Decode FA fallback class (#28721):** in our base, scalar FA is only the *no-coopmat* fallback
   (`get_fa_tuning_params` :1522-1524: FA_COOPMAT2 → FA_COOPMAT1 → FA_SCALAR); the old "n_rows==1 forces
   scalar" collapse is gated behind coopmat availability. On ANV+coopmat B60 we should get FA_COOPMAT1/2 —
   **but f32acc 16×16×16 support for our D=256 GQA shapes on R9's mesa is UNVERIFIED** (:1538-1540 shape
   gate). One bench row decides.
2. **ANV reg-spill landmine** (mesa #17300, AUDIT-2): any spilling compute shader flips the GPU to a slower
   execution mode persistently — Vulkan perf on ANV is spill-hygiene-sensitive.
3. Battlemage Vulkan MoE is less battle-tested in our stack than the SYCL prod path (driver 26.44/xe is
   tuned for SYCL; Vulkan goes through ANV/mesa).
4. No SYCL-graph-style capture exists on Vulkan — but its batching already amortizes submission cost, so
   this is not a gap that matters.

## 4. Verdict

**NO — do not switch prod to Vulkan tonight.** The measured ~1.4-1.5× prefill win is real and structural
(submission batching), but our serving mix is decode-dominated and the decode side carries an unverified
risk (coopmat-FA shape gate on R9's mesa; #28721-class collapse if it falls back), against a SYCL path that
is validated in production. **Deciding datum to collect (impl, :8124 bench window):** one row with
`-d Vulkan0,Vulkan1` + exact prod flags (incl. DFlash2 + `-ot` + lazy-mode) measuring *decode* t/s at
prod context length vs the SYCL row. If Vulkan decode lands within ~10% of SYCL decode, a prefill-heavy
Vulkan server becomes a legitimate option; if it collapses like #28721, close the question. Until then,
the same submission-overhead insight points at the SYCL-side fixes already ranked (AUDIT-8/9: F16 build,
graph gates, T6b per-device graphs).