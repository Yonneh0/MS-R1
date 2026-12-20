# FEASIBILITY-TP — true 2-card compute parallelism on 2×B60 (llama.cpp B60 campaign)

Auditor: auditor7 (read-only source feasibility) · 2026-12-19
Tree audited: X1 mirror `C:\Projects\llama.cpp` @ `feat/review-hardening` (git refs, not checkout);
capstone cross-check: R9 `~/llama-work-t6a` @ `feat/b60-cap` (c897a7270, read-only).
All line numbers below are `feat/review-hardening` unless stated. Evidence index at end.

## VERDICT: CONDITIONAL NO-GO for TP investment today; cheapest decisive probes cost ~20 min GPU

- The only living tensor-parallel path in this tree is `-sm tensor` (meta-backend + per-backend
  allreduce hooks). Its SYCL allreduce is **host-staged over PCIe by construction**
  (ggml-sycl.cpp:8608-8610 comment; comm_exchange :8446-8504). Upstream's own measurement on
  2×B70 SYCL (PR #35165, recorded in RANKED-BURN-DOWN.md:253): **pp +6.2%, decode HALVED
  (59.1→31.9 t/s)**. qwen4exp numerics pass (NMSE 1.5e-08 in #35165's table).
- `-sm row` on SYCL is **dead code that aborts at load** (crash traced, §Q2). It is not a fallback.
- True device-side allreduce needs inter-GPU P2P on the xe driver — **availability on 2×Arc Pro B60
  is UNKNOWN and unmeasured on R9** (no campaign log ever captured a dev2dev debug line; the w7
  K3/L0 arm was written but never ran). Everything else is downstream of that one fact.
- Even with perfect P2P allreduce, the target pp2048 >2800 is unlikely: prefill here is
  submission/launch-bound (campaign's own "GPU ~80% idle, host pacer" evidence, BRIEF.md:29),
  TP adds ~O(100) allreduce sync points per forward, and a launch-bound workload scales
  sub-linearly when split. Realistic TP ceiling est. ~2200-2700 t/s pp2048, with decode risk.
- **Cheapest next probe (rung 1, ~5 min, ~zero GPU): driver P2P capability probe on R9** (§Ladder).
  NO from it ⇒ TP is dead on this stack; the proven play stays dual single-card instances
  (REPORT.md:191(b)) or single-card kernel work (inferzero-class, BRIEF.md:43: 2528-2621 pp4K
  on B60 exists in the wild).

---

## Q1. Where `-sm layer` serializes, and why 2 cards ≈ +15% not +100%

**Mechanism (file:line):**
1. The ggml backend scheduler executes splits in a **strict serial host loop**:
   `ggml_backend_sched_compute_splits` — ggml/src/ggml-backend.cpp:2376-2468. For each split:
   copy its inputs to the split's device (:2400-2405), enqueue the split graph (:2421),
   record an event (:2460). No split starts before the previous one's work is done; there is
   no cross-split pipelining in this path.
2. The cross-device input copy takes the **fully-synchronous fallback** because the SYCL backend
   leaves `cpy_tensor_async = NULL` (ggml-sycl.cpp:7657 — the implementation exists at :6947-6975
   but is commented out of the iface). Fallback: `ggml_backend_synchronize(input_backend)` =
   host-blocking full queue wait (ggml-backend.cpp:2303-2311 → ggml-sycl.cpp:6977-6984
   `stream->wait()`), then `ggml_backend_tensor_copy` (ggml-backend.cpp:848-869) → SYCL buffer
   `cpy_tensor` = `ggml_backend_sycl_buffer_cpy_tensor` (ggml-sycl.cpp:1163-1203: waits BOTH
   device queues, then `dev2dev_memcpy` :1117-1161 = SYCL peer-access query, else L0 copy, else
   host-forward staging). **Who waits: the host thread, twice per boundary** (source-device drain
   + copy staging), and the destination device sits idle until then.
3. The scheduler's prefetch overlap (`ggml_backend_sched_prefetch_inputs`, ggml-backend.cpp:2318-2374)
   only fires when the copy target is **host** memory (:2337) — i.e., CPU-offload pipelining.
   It never helps GPU→GPU.
4. With `-sm layer` there is exactly **one device boundary per ubatch** (all SYCL0 layers, then all
   SYCL1 layers; splits are contiguous backend runs), plus extra CPU boundaries if
   `-ot per_layer_token_embd=CPU` puts embedding work on CPU (prod flag — worth one log check,
   but bounded). T6b per-device graph capture (R9 capstone ggml-sycl.cpp:7392-7400,
   "per-device capture ... multi-device hosts no longer veto") does not change this: the scheduler
   still hands each device a device-local subgraph and orchestrates the boundary copy itself.

**Serial bubble, quantified (one paragraph):** per ubatch the bubble is one drain of SYCL0 + one
hidden-state copy + SYCL1 ramp. The hidden state at the boundary is n_embd=2048 (measured, R9
c1_8124.log:157) × tokens × 2 B F16: at pp2048 that is ~8 MB ≈ 0.3-0.6 ms on PCIe4 x16 — against
~1.2 s of compute for a 2048-token prefill at the measured 1664 t/s, i.e. **<0.1%**. The copy is
not the bottleneck; the structural fact is that serial split execution moves the same total FLOPs
and bytes through the same serial pipeline as one card: **expected single-request speedup of
layer-split ≈ 1.0×, not 2×.** The measured 1664→1912 (+15%) is therefore not card parallelism —
the two numbers come from different harnesses: standalone llama-bench pp2048 runs 4 ubatch passes
at default `-ub 512` (llama-bench.cpp:392), prod 2K prefill runs 1 pass at `-ub 2048`, and the
campaign's own ub ladder measured **+39-92% from ub512→ub2048 alone** (REPORT.md §13:120-129);
with ±10-30% strata noise (IMPL-REPORT.md:63) the same-harness expectation is 2-card ≈ 1-card ±
copy overhead. Cheap confirmation: llama-bench `-sm layer` 1 vs 2 cards at identical `-ub` (~10 min);
expect ratio ≈ 1.0. (Caveat kept honest: prefill is launch/host-bound, not FLOP-bound — BRIEF.md:29
"GPU ~80% idle, host pacer" — so ub2048's win is fewer/larger submissions, which also means TP's
per-card launch savings would be similarly muted.)

## Q2. `-sm row` / `-sm col` / tensor-parallel on SYCL: what exists, what's dead

**`-sm row` split buft exists but is scheduler-dead (this is the crash):**
- The buft is implemented: row-split allocation `get_row_split` (ggml-sycl.cpp:1548-1560),
  per-device `extra->data_device[i]` (init_tensor :1601-1675), split set/get tensor (:1683-1790),
  and it is exported via reg proc address `"ggml_backend_split_buffer_type"` (:8701-8706), which is
  exactly what llama.cpp asks for in `make_gpu_buft_list` (llama-model.cpp:1424-1449).
- But `ggml_backend_sycl_device_supports_buft` (ggml-sycl.cpp:8265-8272) accepts **only** the
  per-device plain buft (identity check on `get_name`). The scheduler's
  `ggml_backend_sched_backend_from_buffer` (ggml-backend.cpp:1354-1374) therefore finds no backend
  for any weight living in a SYCL_Split buffer, and `ggml_backend_sched_backend_id_from_cur`
  hits `GGML_ABORT("pre-allocated tensor ... cannot run the operation ...")` at
  **ggml-backend.cpp:1407**.
- **Crash trace (R9 ~/b60eff/t4/logs/L2.log, tail):** abort message names
  `blk.0.hc_attn_norm.weight` in buffer `SYCL_Split` with op `NONE`; stack:
  `llama_init_from_model → llama_context::llama_context → sched_reserve → resolve_fused_ops →
  graph_reserve → ggml_backend_sched_split_graph+0x1f6 → ggml_abort`. So it dies at first context
  init, before any compute — the tensor name is incidental; **any** weight in the split buffer
  triggers it. Root cause = the one-sided `supports_buft` predicate above, not HC-specific.
- The "peer access" machinery around it is a dead stub: `ggml_sycl_set_peer_access`
  (ggml-sycl.cpp:3790-3828) is gated by `GGML_SYCL_PEER_MAX_BATCH_SIZE` = **128**
  (presets.hpp:67-69) and its actual enable/disable calls are **commented out** (:3815-3821);
  it is only invoked when src0 is on a split buffer (:6459-6461) — i.e., exclusively in the dead
  row path. There is no `GGML_OP` for cross-device reduction anywhere in ggml; row-split would
  have to move whole tensors between devices through the same host-staged copy path of §Q1.
- Note: upstream CUDA **removed** its row-split buft in this tree — ggml-cuda exports only
  `comm_init/comm_free/comm_allreduce_tensor` (ggml-cuda.cu:4275-4285); only SYCL and Hexagon
  still export the split-buft proc address. Row-split is a legacy dead lever everywhere.

**The living TP path: `-sm tensor` (LLAMA_SPLIT_MODE_TENSOR) via the meta-backend:**
- llama.cpp wraps all devices in one meta device: src/llama.cpp:160-185 (explicit `--device`) and
  :203-225 (auto), with per-tensor split decisions from `llama_meta_device_get_split_state`
  (llama-model.cpp:447+): head-split attn q/k/v (+biases, qk_norms), attn_output, FFN up/gate/down
  **including MoE expert tensors** (`ffn_up(_exps)?` patterns), SSM/GDN state, KV caches;
  everything else mirrored. qwen4exp is supported (`llm_arch_supports_sm_tensor` default-true,
  llama-arch.cpp:1606+; QWEN4EXP not in the false list). Requires `-fa 1`
  (llama-context.cpp:4894-4900); blocks prism.hadamard models (llama-model.cpp:2236-2238 — verify
  our UD-IQ4_XS GGUF doesn't carry it; rung-2 probe settles it empirically).
- Allreduce lowering: meta backend prefers a backend-specific
  `ggml_backend_comm_allreduce_tensor` (ggml-backend-meta.cpp:2034-2065, :2571+), else generic
  fallback = `tensor_copy_async` + `GGML_OP_ADD` through a temp buffer (:2572-2620) — i.e.
  **host/backend-staged**. It can delay/merge reductions (AllReduce(a)+AllReduce(b)=AllReduce(a+b),
  :2380) to cut I/O.
- **SYCL implements the hook** (ggml-sycl.cpp:8380-8634; present in capstone too — grep count 5 on
  R9): N=2 only (:8513-8517), F32/F16 contiguous only (:8568-8586). N=2 degenerate ring:
  small tensors (<32K elem) = D2H→cross→H2D through **pinned host** + per-device ADD kernel;
  large = BF16-compress variant (6 submissions, :8395-8401). The "fast" exchange
  (`GGML_SYCL_ENABLE_COMMU_FAST=1`, requires both devices in ONE SYCL context via
  `SYCL_ENABLE_DEFAULT_CONTEXTS=1`, :8526-8533) makes it async (submit-barriers, no host block,
  :8446-8478) — **but still host-staged**: the code comment is explicit that devices are in
  separate SYCL contexts and "a raw peer-USM q->memcpy would be a silent no-op", so copies go
  through host memory (:8608-8610). Non-fast variant additionally host-blocks mid-call (:8496-8503).
- **Answer to "does the SYCL buft implement the allreduce row-split needs":** there is no
  row-split allreduce at all (row-split is dead, above), and the tensor-split allreduce that does
  exist is host-staged end-to-end today. No device-side collectives exist in this tree for SYCL.

## Q3. CUDA / Vulkan / vLLM comparison — is anyone doing true device-side TP without fabric?

- **CUDA (this tree):** `ggml-cuda/allreduce.cu` header (lines 17-42) is explicit: the 2-GPU
  allreduce "targets setups **without NVLink/xGMI**, where data is exchanged between the GPUs by
  **staging it through pinned host memory over PCIe**" — chunked kernel path for small tensors
  (in-kernel busy-wait on host flags) and copy-engine D2H/H2D path for large ones. With NVLink/
  xGMI present it uses NCCL (device-side). So upstream CUDA TP on a PCIe-only pair is host-staged
  too — SYCL's situation is not a backend deficiency, it's the no-fabric reality.
- **Vulkan (this tree):** `ggml-vulkan-comm.cpp` — per-device host-visible staging buffers
  (`host_ptr`, `host_buf` per peer, :31-40), semaphore bridge, optional spin-wait
  (`GGML_VK_ALLREDUCE_SPIN_US`, :419), F16-size heuristic (:9). Also host-staged; no VK P2P path.
- **vLLM-style TP:** vLLM on CUDA uses NCCL (device-side only with NVLink or P2P-capable PCIe);
  vLLM on XPU uses oneCCL/symm-mem, which likewise degrades to host staging when the driver has no
  P2P. intel/llm-scaler (vLLM-based, BRIEF W6) inherits the same constraint. The 4×B60 TP4 datapoint
  in BRIEF.md:48 (~1000 tok/s aggregate @ concurrency) is server-throughput framing, not single-stream.
- **Conclusion:** no backend in this tree performs device-side TP collectives without a fabric that
  provides P2P. The only route to real 2-card parallelism on R9 is driver-level P2P (or USM sharing
  that rides on it) — see Q4.

## Q4. P2P reality on Arc Pro B60 (xe driver + oneAPI 2026.3, libze 26.44)

**What the code can do today:** `dev2dev_memcpy` (ggml-sycl.cpp:1117-1161), used by every
cross-device buffer copy (incl. the layer-split boundary):
- mode 0 (default, `GGML_SYCL_DEV2DEV_MEMCPY` unset; common.hpp:225-227): SYCL peer path —
  runtime query `ext_oneapi_can_access_peer(access_supported)`; if true → enable peer + cross-device
  `q_dst.memcpy` (:1144-1151); if false → fall through to host-forward staging (:1154-1160).
- mode 1: Level Zero `zeCommandListAppendMemoryCopy` direct dGPU-dGPU (only under
  `GGML_SYCL_SUPPORT_LEVEL_ZERO_API` build + `g_ggml_sycl_use_level_zero_api`, :1120-1141).
- mode 2: forced host-forward (`memcpy_host_forward`).

**What is actually known on R9:** nothing measured.
- No retained log ever captured a dev2dev debug line (`GGML_SYCL_DEBUG` was never on in kept logs;
  grep of ~/b60eff finds only the knob script). The w7 sweep's K3 arm (`DEV2DEV_MEMCPY=1`, L0 path)
  was written (t7/w7_knobs.sh:13,120) but **never ran** — t7/logs contains only K0/K4.
- PATCH-READINESS.md:124-127 records `DEV2DEV_MEMCPY=2` (host-forward) as "the documented stability
  workaround for multi-GPU garbled output" — i.e., on some setups the peer/SYCL D2D path is known to
  produce corruption. That plus the allreduce comment (:8608-8610, peer-USM memcpy = silent no-op
  across contexts) means: **assume host-staging until proven otherwise.**
- Driver-level truth (does xe/libze 26.44 report peer access between two B60s? is there an
  xe_link/P2P path at all for client Battlemage?) is **UNKNOWN** from everything available here;
  public docs give noArc-client-P2P guarantee I can cite. No `sycl-ls` capture exists on R9 to check.

**Would `sycl::ext::intel::free_buffer_shared_usm_handle` / shared-USM peer sharing work for an
allreduce?** It reduces to the same unknown: shared USM across two physical devices requires both
devices in one context/device-group (SYCL_ENABLE_DEFAULT_CONTEXTS=1 — the knob COMMU_FAST already
assumes) **and** driver support for cross-device USM access, which is the peer-access question
again. If the rung-1 probe says peer access = unsupported, shared-USM is dead too; if supported,
the allreduce patch becomes a ~50-150 LOC swap of `comm_exchange` bodies (direct peer memcpy +
event ordering) inside the existing hook — no new architecture.

**Experiment that settles it (rung 1 below):** 20-line SYCL probe compiled with the R9 icpx:
query `ext_oneapi_can_access_peer` both directions + try a 64 MB `q0.memcpy(dev0←dev1 USM ptr)`
with exception capture; optionally `sycl-ls` for topology. Minutes, no model load, no prod risk.

## Q5. Scope estimate for minimal viable TP (if rung 1 says P2P-YES)

**What would need allreduce, for this model (qwen4exp, Qwen4-35B-A3B MoE-256/top-8, hybrid GDN/attn, HC):**
the meta-backend split state already enumerates it (llama-model.cpp:447+): per layer — attn q/k/v
(head-split) → no AR inside attn if qkv stays head-local, but attn_output proj is sliced → **AR**;
FFN/MoE up+gate sliced → SwiGLU elementwise per-slice → down sliced → **AR** (the meta backend
merges the two branch ARs where possible, :2380); GDN/ssm state and HC tensors mostly mirrored or
state-sliced (verify per-tensor). Roughly **~2 AR points/layer × n_layers** per forward, plus
logits/output-head handling. Decode (1 token): AR payload = n_embd×2 B ≈ 4 KB — pure latency,
~O(100) round-trips/token → this is exactly why #35165 saw decode halve with host staging
(~50-100 µs × O(100) ≈ 5-10 ms on a ~16-60 ms token budget).

**LOC estimate (correcting REPORT.md:191's 500-1500):** the 500-1500 figure predates awareness that
the in-tree capstone **already ships** the SYCL comm hook (comm_init/allreduce/free, ggml-sycl.cpp:8506-8634)
and that qwen4exp passes sm-tensor NMSE (1.5e-08, #35165 table). Minimal viable TP =
(a) peer/USM exchange inside `ggml_sycl_comm_exchange*` (~50-150 LOC + fallback logic),
(b) single-context setup + COMMU_FAST integration (~20-50 LOC/config),
(c) validation: NMSE vs layer-split, needle ladder, decode-latency A/B (~est. days, not LOC).
Total ~100-250 LOC **if** P2P exists; **0 justified LOC if it doesn't** (host-staged TP is measured
at +6% pp / −50% decode — a regression, not a feature).

**What breaks / risk list:**
1. **P2P unknown** — the whole plan is contingent on rung 1. (Highest risk; cheapest to retire.)
2. **T6b graphs × meta-backend:** per-device capture rejects foreign/split-buffer nodes
   (capstone ggml-sycl.cpp:7392-7410 locality scan); AR glue must stay outside captured graphs —
   meta-backend already orchestrates per-step compute + AR, but this exact combo (graphs ON +
   -sm tensor + T6a MMID_SCHED + LIGHTNING_INDEXER) has never been run on this tree. Untested ≠ broken.
3. **Prod-stack interaction:** -sm tensor replaces the two device backends with ONE meta device;
   T6a's MoE device scheduler, the indexer, and `-ot per_layer_token_embd=CPU` all assume the
   current device topology. Regression surface is the whole prod stack, not just TP.
4. **Decode is the canary:** even a perfect prefill-TP that costs >10% decode fails the prod
   profile (spec-decode already sensitive; #35165's halving is the cautionary datum).
5. **prism.hadamard / FA gates:** llama-model.cpp:2236 + llama-context.cpp:4896 — load-time errors
   if our GGUF carries hadamard folding or FA is off (prod has -fa 1 ✓).
6. **Memory:** ~10 GB weights/card + split KV fits 24 GB, but -c 393216 KV distribution across the
   meta device needs a soak (T2's OOM at -b 4096, REPORT.md:166, shows headroom is thin).
7. **Honest ceiling:** launch-bound regime + O(100) AR sync points ⇒ expect sub-2× on prefill even
   with device-side AR. >2800 t/s pp2048 target is **not credibly reachable by TP alone**; the
   single-card kernel frontier (inferzero-class: 2528-2621 pp4K on B60, BRIEF.md:43) remains the
   bigger lever for that number.

## The 3-rung ladder (≤45 min GPU total, GO/NO-GO, no implementation)

- **Rung 1 — P2P capability probe (~5 min, ~0 GPU).** R9, icpx-compiled 20-line SYCL program
  (impl8 lane; I cannot run it — read-only): `ext_oneapi_can_access_peer` both directions under
  default and `SYCL_ENABLE_DEFAULT_CONTEXTS=1`, plus one 64 MB cross-device USM memcpy with
  exception capture; `sycl-ls` capture for the record. **GO signal:** peer access true both ways.
  **NO signal:** false/exception ⇒ TP investment dies here; skip rungs 2-3; record and pivot.
- **Rung 2 — host-staged TP ceiling on real hardware (~15 min GPU).** Existing capstone binary
  (`~/build-f16-t6a/bin/llama-server`, already contains the meta-backend + SYCL comm hook):
  :8124 scratch, prod flags + `-sm tensor` (keep `-fa 1 -np 1`), 12K prefill + tg128, vs the
  layer-split control (K0 numbers exist: 1380.7/1132.6 prefill, REPORT.md:164). Arms: default,
  then `GGML_SYCL_ENABLE_COMMU_FAST=1` (+`SYCL_ENABLE_DEFAULT_CONTEXTS=1`). Expected if healthy:
  reproduces #35165 shape (small pp gain, decode loss). **This measures the prize the P2P patch
  would buy** and validates the path end-to-end (hadamard/FA gates, graph interaction) before any
  LOC is spent. If it crashes/garbles at load → that IS the GO/NO-GO datum (path not viable on
  this stack today).
- **Rung 3 — decision (~0 GPU + ≤30 min only if rungs 1-2 both green).** If P2P-YES and rung 2
  confirms the meta path runs: GO for the ~100-250 LOC peer-exchange patch (ggml-sycl
  comm_exchange only), gated on: NMSE vs layer-split, needle 32K/128K, decode ≥ −5%, then a
  pp2048/pp8192 A/B against the 1664/1912 baselines. If P2P-NO: **NO-GO**; the documented
  alternatives stand — dual single-card instances (2× concurrency, zero LOC, REPORT.md:191(b))
  and/or single-card kernel work toward the inferzero-class numbers.

## Evidence index (file:line)

| Claim | Source |
|---|---|
| Splits run serially; input copy per split; event chain | ggml-backend.cpp:2376-2468 (compute_splits), :2400-2405 |
| SYCL cpy_tensor_async = NULL (sync fallback w/ full device sync) | ggml-sycl.cpp:7657 (iface), :6947-6975 (dead impl), :6977-6984 (synchronize); ggml-backend.cpp:2303-2311 |
| Cross-device copy = wait-both-queues + dev2dev (peer/L0/host-forward) | ggml-sycl.cpp:1163-1203, :1117-1161, common.hpp:225-227 |
| Prefetch overlap is host-target-only | ggml-backend.cpp:2318-2374 (:2337) |
| n_embd = 2048; MoE 256 experts top-8, ffn 512 | R9 ~/b60eff/c1_8124.log:49-54,156-157 |
| llama-bench default -ub 512 (standalone pp2048 = 4 passes) | tools/llama-bench/llama-bench.cpp:392 |
| ub512→2048 = +39-92% prefill (confound for the +15%) | REPORT.md:120-129 (§13) |
| 1664 (1-card F16 pp2048) / 1912 / 1947 peak / ceiling analysis | REPORT.md:53, :184-185, :191 |
| -sm row crash: abort at ggml-backend.cpp:1407, SYCL_Split buffer, ctx-init stack | R9 ~/b60eff/t4/logs/L2.log (tail); ggml-backend.cpp:1354-1374, :1400-1407 |
| SYCL supports_buft rejects split buft | ggml-sycl.cpp:8265-8272 |
| Split buft exists + exported via proc addr | ggml-sycl.cpp:1548-1560, :1568-1790, :8701-8706; llama-model.cpp:1424-1449 |
| Peer stub: batch gate 128, calls commented out, split-buffer-only call site | ggml-sycl.cpp:3790-3828 (:3815-3821 commented), presets.hpp:67-69, :6459-6461 |
| CUDA removed row-split buft; exports comm hooks only | ggml-cuda.cu:4275-4285 (no split_buffer in ggml-cuda/) |
| -sm tensor wiring (meta device) | src/llama.cpp:160-185, :203-225; llama-model.cpp:447+ (split state), :430-431 (arch gate), :2236-2238 (hadamard gate); llama-context.cpp:4894-4900 (FA required) |
| qwen4exp sm-tensor supported (default-true) + NMSE 1.5e-08 | llama-arch.cpp:1606+ (QWEN4EXP absent from false list); RANKED-BURN-DOWN.md:253 (#35165) |
| Meta allreduce: backend hook preferred, generic = copy+ADD fallback | ggml-backend-meta.cpp:2034-2065, :2380, :2571-2620 |
| SYCL comm hook: N=2, F32/F16, host-staged (both variants), COMMU_FAST | ggml-sycl.cpp:8380-8413 (design), :8446-8504 (exchanges), :8506-8536 (init), :8560-8630 (allreduce), :8608-8610 (host-staged comment), :8715-8716 (export); capstone grep confirms present (R9, feat/b60-cap) |
| #35165 measured: pp +6.2%, tg 59.1→31.9 on 2×B70 SYCL | RESEARCH-FINDINGS.md W5; RANKED-BURN-DOWN.md:253 |
| DEV2DEV=2 host-forward = documented garbled-output workaround | PATCH-READINESS.md:124-127 |
| w7 K3 (L0 dev2dev) written, never run | R9 ~/b60eff/t7/w7_knobs.sh:13,120; t7/logs has only K0/K4 |
| CUDA allreduce = host-staged PCIe w/o NVLink; NCCL w/ | ggml-cuda/allreduce.cu:17-42 |
| Vulkan allreduce = host staging + spin option | ggml-vulkan-comm.cpp:9, :31-40, :383, :419 |
| T6b per-device capture (multi-device no longer vetoed) | R9 capstone ggml-sycl.cpp:7392-7400 |
| GPU ~80% idle / host pacer (launch-bound regime) | BRIEF.md:29; IMPL-REPORT.md:50 |
| inferzero B60 pp4K 2528-2621 (single-card kernel frontier) | BRIEF.md:43 |