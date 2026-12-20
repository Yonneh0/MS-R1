# SWEEP-2 — additional ggml-sycl wins beyond W1 (auditor3, series lineage `edfdc4ac5`)

Scope per lead: (i) ops that fall back to CPU unnecessarily for this model (the five from REPORT §11:
SET_ROWS, CONV_2D_DW, LIGHTNING_INDEXER, TOP_K_MASK, SUM_ROWS); (ii) env knobs that default poorly for
Battlemage beyond the three known (F16, LIGHTNING_INDEXER, GRAPH).

## 1. The five ops: all are SYCL-implemented — no cheap missing-op win here

Every one has **both** a compute implementation and a `supports_op` entry (the §11 list was a graph
dump, not a fallback list):

| Op | compute dispatch | supports_op | notes |
|----|------------------|-------------|-------|
| CONV_2D_DW | `ggml-sycl.cpp:7709` region → `ggml_sycl_op_conv2d_dw` | `:7709` (WHCN/CWHN layout + F32/F16/BF16 gates) | vision op; not in a Qwen4 text graph |
| SET_ROWS | `:7867` | `:7867-7877` | rejects TQ2_0/TQ1_0/PTQ1_0 outputs only — irrelevant for Q4_K Qwen4 |
| LIGHTNING_INDEXER | `:6424-6426` → `lightning-indexer.cpp:521` | `:7887-7898` (F32 src0 `WARP_SIZE*8`, src1 F16/F32/BF16/Q8_0/Q5_*/Q4_*/IQ4_NL, src3 F16) | fully implemented; see §2 for the env gate |
| SUM_ROWS | `:8094` | `:8093-8095` (`ggml_is_contiguous(src0)`) | trivially supported; also used inside topk-moe fusion (`topk-moe.cpp:448,592`) |
| TOP_K_MASK | `:8108` | `:8107-8108` (F16/F32 out) | supported |

**Verdict: no quick-win here.** Nothing in the five is "cheap to SYCL but missing"; all are present.
The only real gaps are type/layout restrictions that don't intersect Qwen4-35B-A3B Q4_K text inference.

## 2. LIGHTNING_INDEXER env gate — investigate, possibly real win [medium]

- The op dispatch is **unconditional** (`ggml-sycl.cpp:6424`) and `supports_op` does not check the env
  knob — so if the model graph contains the op, it runs on SYCL regardless.
- But `g_ggml_sycl_lightning_indexer` defaults to **0** (`ggml-sycl.cpp:454`,
  `GGML_SYCL_LIGHTNING_INDEXER`), and the XMX fast-path type mask defaults to 7
  (`GGML_SYCL_LIGHTNING_INDEXER_XMX_TYPES_DEFAULT`, `common.hpp:175`; shapes default `0xff`).
- Question to settle: does Qwen4-35B-A3B's graph emit `GGML_OP_LIGHTNING_INDEXER` at all (the name
  suggests a Qwen3-Next-style sparse-attention indexer)? If yes, A/B `GGML_SYCL_LIGHTNING_INDEXER=1`
  on B60 — the XMX path exists and the default-off may be leaving it on a slower internal variant.
  If the model doesn't use it, this is a non-issue. **Action: dump one Qwen4 graph (or grep the model
  converter) for the op; then one A/B run.** Cheap, potentially significant for prefill.

## 3. Env-knob defaults that matter for Battlemage beyond the known three

| Knob | Default | file:line | Assessment | Rank |
|------|---------|-----------|------------|------|
| `GGML_SYCL_DEV2DEV_MEMCPY` | 0 (SYCL API) | docs/backend/SYCL.md table (upstream) | Docs: L0 API faster but crash-prone; **2 (host-forward) is the documented stability workaround for multi-GPU garbled output**. For 2×B60 this belongs in the runbook as the first thing to try if artifacts appear. Not a code change. | medium (runbook) |
| `GGML_SYCL_ENABLE_COMMU_FAST` | 0 | added upstream `e06355a36` (in sync range) | Fast GPU↔GPU comm for `-sm tensor` when GPUs share a SYCL context; driver-failure caveat. Evaluate on 2×B60 only if/when we go tensor-parallel; pairs with the #35165 allreduce caveat in PATCH-READINESS §6. | medium |
| `GGML_SYCL_XMX_GLU_MAX_COLS` | 16 (compile-time cap) | `common.hpp:283`, used `esimd.hpp:603` | "most columns the fused gate and up XMX kernel is built for; can only lower this limit". If Qwen4 expert intermediate width per GLU call exceeds the fused kernel's coverage, MoE prefill may fall off the fused XMX path. **Check expert `ne` dims vs 16-col tiling; if over, this is a compile-time knob worth raising for B60.** | medium (investigate) |
| `g_ggml_sycl_prioritize_dmmv` | 0 | `ggml-sycl.cpp:127` | No env knob found (code-only). DMMV = decode-oriented matmul priority; decode-heavy B60 service may want it on. Investigate what it gates before touching. | low (investigate) |
| `GGML_SYCL_FA_ONEDNN` / `GGML_SYCL_ENABLE_DNN` / `GGML_SYCL_ENABLE_MKL_FA` | 1 / 1 / 1 | `ggml-sycl.cpp:449-452` | oneDNN/MKL paths default-on; verify BMG kernel mapping exists (silent fallback to generic paths would erase the benefit). Quick check: run with =0 and compare prefill t/s. | low (investigate) |
| `GGML_OP_OFFLOAD_MIN_BATCH` | 32 | `ggml-sycl.cpp:8662`, used `:8205` | Already flagged PATCH-READINESS §6 — decode batch=1 falls below; verify which path small-batch ops take. | medium (carried) |
| `GGML_SYCL_USE_ASYNC_MEM_OP` | 1 | `ggml-sycl.cpp:651`, auto-on with graphs `:689` | Default good; just confirm it stays on (capability check `:693` can force it off). | low (confirm) |
| `GGML_SYCL_XMX_GATHER_TYPES/SHAPES`, `XMX_EMULATED_HW` | `~0` / `0xff` / 0 | `ggml-sycl.cpp:128-130`, `common.hpp:112,122` | Defaults are permissive (all types/shapes on, no emulation) — fine for BMG. No action. | none |

## 4. Ranking summary
1. **[medium]** LIGHTNING_INDEXER: confirm op presence in Qwen4 graph, then A/B `=1` (§2) — cheapest
   potentially-large win found in this pass.
2. **[medium]** `GGML_SYCL_XMX_GLU_MAX_COLS=16` fused-kernel coverage vs Qwen4 expert width (§3) —
   compile-time investigation, possible B60 rebuild knob.
3. **[medium/runbook]** DEV2DEV_MEMCPY=2 stability fallback + COMMU_FAST evaluation for 2×B60 (§3).
4. **[low]** prioritize_dmmv, oneDNN/MKL FA mapping checks (§3).
5. **none** — the five REPORT-§11 ops (§1); gather-type/shape/emulation knobs (§3).

No moonshots found in this pass; the earlier moonshot list (Mamba-1 gap, MoE device-sched F16/decode
variant) still stands in PATCH-READINESS §6.