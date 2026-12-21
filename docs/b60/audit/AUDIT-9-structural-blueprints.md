# AUDIT-9 — structural blueprints: mul_mat_id sync-free path + per-device SYCL graphs (T6)

Date: 2026-12-18, agent `auditor2`. Source: `C:\Projects\llama.cpp` @ feat/review-hardening. Purpose: turn
tonight's findings into next week's implementable patches. All line refs verified this session.

## T6a — mul_mat_id host-wait removal

### The exact sync sites (ggml-sycl.cpp)

| Site | Lines | What happens |
|------|-------|--------------|
| S1 | **6009-6018** | Fallback path: `stream->memcpy(ids_host ← ids_dev)` copies expert **ids** (I32 `[n_ids × n_as]`) device→host, then **`stream->wait()`** (blocking). Comment :6015-6017: the wait also drains `ctx.mmid_row_mapping_host` / `ctx.mmid_tile_schedule_host` — the grouped GEMM enqueues an async copy out of the tile schedule, so dropping the wait would let the next node overwrite a buffer the device still reads. |
| S2 | **6113** | Second `stream->wait()` after the host-issued `k_zero_dst_rows` kernel (skipped slots, id==-1). |

**What the host consumes after S1:** expert ids → `mmid_counting_sort_rows()` (:6085-6086) builds on the HOST
`expert_row_counts`, `expert_row_offsets`, `routed_row_src` (mmid_row_mapping), `skipped_row_dst`; mapping is
copied back to device (:6090-6092); the grouped GEMM then consumes host-side `ctx.mmid_tile_schedule_host`
(:6148-6152), or a per-expert host loop runs (:6155+). So the waited-on data = **routing ids + the host-built
expert schedule**, not weights.

### When the fallback runs — and the production-relevant finding

`ggml_sycl_mul_mat_id_needs_sync()` (:7277-7291) returns true when: split buffer; OR not
device-sched-eligible (:5939-5947: needs `GGML_SYCL_MMID_SCHED_DEVICE` bit [default ON, :131/:473],
`src1->ne[2] != 1`, contiguous src0, I32 contiguous ids, F32 contiguous src1/dst); OR
`ggml_sycl_grouped_dequant_gemm_device_supported()` false — **fused-gemm.cpp:1335: `dynamic_precision ==
F32 → false`**.

**⚠ Production is an F32-centric build (capture: F16=NO) ⇒ the device-scheduled, sync-free MoE path is
DISABLED in prod ⇒ every non-MMVQ mul_mat_id takes the host-wait fallback.** Decode escapes via the MMVQ
fused path (`ne12 ≤ 8`, :5964-5968); prefill/medium batches eat S1+S2 per layer per pass. This is also
precisely gate (c) of the graph-compat scan (:7356-7364) — the same condition, seen from the graph side.

### Device-side alternative — it already exists (no new kernel needed)

`ggml_sycl_grouped_dequant_gemm_device()` (fused-gemm.cpp:1359+) builds the expert schedule **on the GPU**
(:1334: "active expert count is unknown until the GPU builds the schedule"); the device path reads ids
on-device (ggml-sycl.cpp:5984-5986) with zero host round-trip, and skipped-row zeroing is a device kernel
(:5992-6004). CUDA comparison: the CUDA mul_mat_id I inspected sorts ids on the **host** (mm.cu:642-665,
`ids_to_sorted_host`/`ids_from_sorted_host`); no device-side counting sort found in mm.cu/mmf.cu — so there
is no upstream sync-free template to copy; **SYCL's own fused-gemm device scheduler IS the model.**

### Change map (file:line → action)

1. **Config-only (tonight/next):** make the device path eligible in prod. Either build `GGML_SYCL_F16=ON`
   (flips dynamic-precision default to F16, common.hpp:141-145 — same A/B as AUDIT-6 §4) or run the F32
   build with `GGML_SYCL_DYNAMIC_PRECISION=F16` (ggml-sycl.cpp:482-483). Then verify IQ4_XS passes
   `xmx_gather_type_enabled` + `fg_visit_type` + `shape_ok` (fused-gemm.cpp:1335-1339, 1349-1356).
   Success signal: mul_mat_id timing drop; absence of "disabling SYCL graphs due to host wait" when
   graphs are enabled.
2. **If IQ4_XS still fails type/shape gates:** extend `ggml_sycl_grouped_dequant_gemm_shape_ok` /
   `fg_visit_type` coverage (fused-gemm.cpp) — kernel-side work, medium LOC; validate vs CPU fused impl +
   greedy-diff (BRIEF discipline).
3. **Graph-compat mirror:** `mul_mat_id_reorders_src0` (:7294-7302) + pre-record reorder (:7347-7350)
   already make the recorded graph see the reordered layout; once (1) lands, gate (c) should stop firing
   for eligible shapes — no separate patch needed.
4. S2 (:6113) disappears only when the fallback is never taken; it remains for ineligible shapes.

**Risk:** LOW-MED. (1) is config-only and reversible; carries AUDIT-6 §4's F16 numeric risk (same A/B
covers it). (2) is the only real kernel work. No weight-format change, no probe change.

## T6b — per-device command graphs for 2×B60

### Where scope is decided, and the structural fact that changes the picture

- Gate: `check_graph_compatibility` (ggml-sycl.cpp:7322) bails when
  `ggml_sycl_info().active_device_count > 1` (:7323-7327). That counter is **global across backends**
  (`set_device_active` :8699-8707 counts every initialized device; `--device SYCL0,SYCL1` ⇒ 2).
- **The scheduler already hands each backend a device-local subgraph.** `ggml_backend_sched_graph_compute`
  executes per split: `ggml_backend_graph_compute_async(split_backend, &split->graph)`
  (ggml-backend.cpp:2421), where `split->graph` is that backend's filtered cgraph; cross-device tensors go
  through scheduler-inserted copies (:2397-2418). So `ggml_backend_sycl_graph_compute` (:7408) receives
  **only its own device's nodes**, and the per-node locality scan `graph_node_is_in_local_device`
  (:7304-7320, called :7341-7345) already rejects foreign/split-buffer nodes by returning false.
- Per-device capture is therefore **structurally already possible**: `sycl_ctx` is per-backend/per-device
  (:7409), `sycl_ctx->sycl_graph(key)` caches per cgraph-uid (:7428-7434), and `sycl_ex::command_graph` is
  built on that context's single-device stream (:7478-7499). The blunt global count at :7323 is the only
  thing standing between us and per-device graph recording on 2×B60.

### Minimal patch sequence

1. Delete/relax :7323-7327 (the `active_device_count > 1` bail). The existing per-node scan (:7341) keeps
   the safety property: any cgraph containing a non-local node still disables graphs for that cgraph —
   behavior-preserving even for direct (unscheduler) callers like test-backend-ops.
2. No other changes: per-context graph cache, per-split uid keys, replay path all stay.
3. Residual risk to validate empirically: whether `sycl_ex::command_graph` on device A's queue behaves when
   device B's queue is active in the same process. The :7324 comment ("can only be created for a single
   device") describes the graph **object**, not the process; each graph is built on one device's stream.

### Test plan

(a) 2-card, `GGML_SYCL_ENABLE_GRAPH=1`, patched build → expect INFO "enabling SYCL graphs" (:7438) per
backend and NO "disabling … multiple devices" DEBUG; (b) A/B tg/pp vs unpatched-with-graphs-off (BRIEF
protocol, alternating, strata stamp); (c) greedy-text identical on/off; (d) stress: prefill+decode mix and
the DFlash2 target+draft two-context shape (interaction with buffer-reset hook #35122); (e) fallback if
cross-device command_graph misbehaves: narrow the check to "this context's device is the only active one"
instead of deleting — smaller blast radius.

**Cost: ~10-20 LOC.** Risk concentrated in test (a)/(d). This is by far the smallest known path to graphs
on 2×B60 — the "single-device-per-card restructuring" framing from AUDIT-8 §2 is obsolete: the split
machinery already produces per-device subgraphs; only the conservative global check blocks capture.
(Llama-bench per-device rows / `-md` question is orthogonal — scheduler splits are per backend instance.)

## T6c — upstream scan (GitHub search API, 2026-12-18; open PRs only)

- **#34643** [open] "sycl: do not record a mul_mat that ends in the host-waiting gemm into a SYCL graph" —
  same host-wait class as gate (c); if T6a(1) lands, this node class shrinks.
- **#35122** [open] "sycl: remove the buffer reset hook" — graph reuse across target/draft contexts
  (already RANKED rev3 #3; interacts with T6b test (d)).
- **#33487** [open] "sycl: Add kv_rows support for GGML_OP_FLASH_ATTN_EXT on SYCL" — the T2a/T3 gap.
- **#35073** [open] XMX ESIMD arch list += PTL/WCL — not our gates.
- **#35165** [open] "model: enable tensor parallelism (-sm tensor) for NemoChonk" — upstream's
  multi-device direction, model-specific, not SYCL graphs.
- **#25319** [open] "ggml: asynchronous scheduler memory copies"; **#29796** [open] "cuda: skip redundant
  stream synchronization" — adjacent infra, not the same gates.
- **Query "command_graph": 0 open PRs. No upstream work touches the :7323 multi-device gate or per-device
  graph capture.** ⇒ T6b's patch would be novel upstream; worth filing as a PR once (a)-(d) pass.

## Bottom line for the follow-on session

- T6a: the sync-free device path exists and is one precision-config away in prod (F16 build or
  DYNAMIC_PRECISION=F16); the host wait protects routing ids + host-built schedule, not weights.
- T6b: per-device graphs need a ~15-line deletion of the global device-count bail; the scheduler already
  delivers device-local subgraphs; validate cross-device command_graph behavior empirically.
- T6c: nobody upstream is doing either; both patches are PR-worthy after validation.