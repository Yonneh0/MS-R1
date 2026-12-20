# AUDIT-5 — ERRATUM + verification of impl's SYCL findings (T1)

Date: 2026-12-18, agent `auditor2`. Method: direct file reads + read-only `git` in the X1 mirror
`C:\Projects\llama.cpp`, branch **feat/review-hardening** (the production branch per BRIEF; X1 mirror = same branches as R9).

## 1. ERRATUM — predecessor's "fused HC ops missing from ggml-sycl" is FALSE

AUDIT-4 §3 claimed: "GGML_OP_DSV4_HC_PRE/_GATED implementations exist for ggml-cpu, ggml-cuda, hexagon — and
**none for ggml-sycl** (grep over `ggml/src/sycl/` on feat/review-hardening: zero hits)."

**The grep path was wrong.** The directory is `ggml/src/ggml-sycl/`, not `ggml/src/sycl/`. Grepping a nonexistent
path returns zero hits, and zero-hats-on-a-phantom-path was read as "not implemented". The ops ARE implemented
and wired in SYCL. AUDIT-4 §3, RANKED-BACKPORTS #1 ("Fused HC mixer op for SYCL … implementation sketch"), and
BRIEF root-cause #5's "NEW real gap" line are **superseded by this file**.

**Standing lesson (formalized in BRIEF STATUS, now with its mechanism named): `ls` the directory before you
grep it.** A zero-hit grep is evidence only when the grep root is known to exist. Corollary: before publishing a
"missing implementation" claim, `ls ggml/src/` and confirm the backend directory name.

## 2. Verification of impl's claims (all CONFIRMED unless noted)

| # | Claim | Verdict | Evidence (feat/review-hardening) |
|---|-------|---------|----------------------------------|
| a | `ggml/src/ggml-sycl/dsv4-hc.cpp` exists, ~338 LOC, pre/comb/post kernels | **CONFIRMED, LOC off** | File exists, **286 lines** (impl said ~338 — likely counted a different rev or included the hpp). Kernels: `dsv4_hc_pre_f32_sycl` (template `<bool gated>`, :15), `dsv4_hc_comb_f32_sycl` (:83) + `dsv4_hc_comb_norm_cols/rows` (:55/:69), `dsv4_hc_post_f32_sycl` (template `<bool has_comb>`, :161); launchers `ggml_sycl_op_dsv4_hc_pre/comb/post` at :199/:245/:287 |
| b | wiring: ggml-sycl.cpp:80 include; ~:6415-6422 dispatch; ~:7876-7886 supports_op | **CONFIRMED, exact** | `:80 #include "ggml-sycl/dsv4-hc.hpp"`; `:6415-6422` dispatch cases PRE/COMB/POST → `ggml_sycl_op_dsv4_hc_*`; `:7876-7886` supports_op cases — **F32-only gates** (PRE: src0/src1/dst F32; POST: src3 optional F32) |
| c | `31558dbb7` and `bb3c853c3` are ancestors of `3740a6b60` | **CONFIRMED, both exit 0** | `git merge-base --is-ancestor` in X1 mirror: `31558dbb7` = "sycl: Support DSv4 OPs: LIGHTNING_INDEXER, DSV4_HC_COMB/POST/PRE (#26568)"; `bb3c853c3` = "sycl: support gated DSV4_HC_PRE and optional HC_POST comb matrix (#29132)"; `3740a6b60` = "tests: fix CI, wait for the loaded status in the SSE test (#35125)" |
| d | command_graph at ~:7408-7514; cmake GGML_SYCL_GRAPH default ON; gates: env default 0 ~:448, multi-device ~:7323, MoE host-wait ~:7356-7364 | **CONFIRMED, all four** | See §3 |

## 3. Command-graph machinery — verified detail + ONE NEW GATE

- `ggml/CMakeLists.txt:257`: `option(GGML_SYCL_GRAPH … ON)` — compiled in by default. ✓
- `ggml-sycl.cpp:107`: `int g_ggml_sycl_enable_graph = 0;` — global default off.
- `ggml-sycl.cpp:448`: `g_ggml_sycl_enable_graph = ggml_sycl_get_env("GGML_SYCL_ENABLE_GRAPH", 0);` — env gate, default 0. ✓ (logged at :609)
- `ggml-sycl.cpp:7322-7327`: `check_graph_compatibility` — `if (ggml_sycl_info().active_device_count > 1)` → "disabling SYCL graphs due to multiple devices" → return false. ✓ **On R9's `--device SYCL0,SYCL1` this alone kills graphs even with the env set.**
- `ggml-sycl.cpp:7356-7364`: `case GGML_OP_MUL_MAT_ID:` → `ggml_sycl_mul_mat_id_needs_sync()` → "disabling SYCL graphs due to host wait" → return false. ✓ (MoE host-wait block; our model is MoE → MUL_MAT_ID nodes exist in every layer.)
- `ggml-sycl.cpp:7419`: `if (g_ggml_sycl_enable_graph)` — recording entry; `:7434` calls check_graph_compatibility; `:7478-7499` build `sycl_ex::command_graph` (+executable variant). ✓
- **NEW (not in impl's list): a fourth disable gate at `:7366-7372`** — `case GGML_OP_FLASH_ATTN_EXT:` → if `ggml_sycl_flash_attn_ext_uses_onednn(...)` → "disabling SYCL graphs due to … using oneDNN" → return false. Prod runs `-fa 1`; if the FA takes the oneDNN/MKL path, graphs stay off **even with GGML_SYCL_ENABLE_GRAPH=1**. Check the :8124 capture for this log line before declaring graphs "impossible".

## 4. Consequences

1. **RANKED-BACKPORTS #1 (fused HC for SYCL) is dead** — shipped upstream (#26568+#29132), already in our base. The open question is *engagement*, not implementation → AUDIT-6 predicts it.
2. The command-graph headline for RANKED rev 3: graphs are compiled but **triple- (now quadruple-) gated**; on 2×B60 with `--device SYCL0,SYCL1` the multi-device check (:7323) is the hard block. Restructuring cost assessed in AUDIT-8 (rev 3).
3. AUDIT-4's other findings (HC tensors consumed, blk.40 warnings benign, semantics) are unaffected by this erratum.