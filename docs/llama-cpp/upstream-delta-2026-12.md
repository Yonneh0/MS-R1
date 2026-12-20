# UPSTREAM-DELTA-2026-12 — llama.cpp upstream audit, window 2026-12-15 → 2026-12-19

Audit run: 2026-12-19 (subagent `upstream-delta`, READ-ONLY; web/GitHub API + local repo reads only; zero board contact).
Method: fetched `origin/master` (tip **6e5718293**, 2026-12-19 17:00 +0800); 204 commits in window; issue states pulled live from the GitHub API; `common/arg.cpp` + `tools/llama-bench/llama-bench.cpp` fetched from master raw.

## Build-line ground truth (verified, not assumed)

- Our b5 base: `r1-master` = **075e6c75d** ("server: drop u8path() #35218", 2026-12-19 14:03 +0800) + build-fix cherry-pick **bfc82f02**. `merge-base --is-ancestor` confirms 075e6c75d is an ancestor of the current tip.
- **Exactly 6 commits landed after our base**, none of them ours: `6e5718293` vulkan bf16 MUL_MAT (#34878), `66ec94166` vulkan fused MoE (#33745), `0e2d1bcc0` vulkan cmd-buffer capture (#34011), `37ef73b56` vulkan device-lost (#27183), `cf23f7b4b` inkling2 SWA copies (#35177), `67c5ad3dd` NemoChonk rollback (#35206). **All Vulkan/other-backend; zero ARM/CPU/spec-decode impact → no re-sync needed for b5.**
- Every window commit below was ancestry-checked against 075e6c75d: **all IN-BASE** (already baked into b5). Whether each is also in **b1** depends on b1's sync date — verify on-board with `git merge-base --is-ancestor <sha> <b1-base>` when attributing b1→b5 deltas.
- Confidence legend: **HIGH** = verified against fetched master / live API. **MED** = solid commit evidence, impact on our config unverified. **LOW** = inference.

---

## (a) Delta table

| id | what | window-date (UTC) | affects-us? | action | conf |
|---|---|---|---|---|---|
| **ggml-cpu ARM** | | | | | |
| [44907cc3](https://github.com/ggml-org/llama.cpp/commit/44907cc3e) / [#27470](https://github.com/ggml-org/llama.cpp/pull/27470) | SVE port of **q4_K gemv** kernel (`arch/arm/repack.cpp` +225; guard `__ARM_FEATURE_SVE && (MATMUL_INT8 \|\| fp16-fml…)`) | merged 12-18 18:44 (commit 12-19 00:14 +0530) | **YES** — first SVE gemv for Q4_K. Our UD-IQ4_XS carries Q4_K output tensors (Unsloth probe: output=Q4_K); MiniCPM5 canaries are Q4_K_M → tg/pp may move on b5 vs b1 | **Re-baseline k0t8 gate on b5 before comparing any spec arm**; b5's ARM_ARCH string (dotprod+i8mm+fp16fml) satisfies the kernel guard — verify the kernel actually compiles in (`nm`/objdump for `ggml_q4_K_8x8_dot_group_sve`) | HIGH (commit), MED (magnitude) |
| [7cb4151](https://github.com/ggml-org/llama.cpp/commit/7cb411517) / [#34580](https://github.com/ggml-org/llama.cpp/pull/34580) | "prefetch for better tg performance" | merged 12-14 21:06 | **NO for ARM — correction.** Diff is s390x-only: `#if defined(__s390x__) chunk_size=1024 #else 64` in ggml-cpu.c + `arch/s390/quants.c`. GAP-ANALYSIS harvest line "#34580 … expect tg bump" is **wrong for our board** | Strike the tg-bump expectation from GAP-ANALYSIS; do not cite #34580 as a b5 tailwind; if b5 tg moves, attribute elsewhere (see 44907cc3 / #34215) | HIGH (diff read directly) |
| IQ4_XS / iq-quant repack | **No window commits touch IQ4 ARM kernels** — the only `arch/arm/` commit in the whole window is 44907cc3 (q4_K). F1 conclusion STANDS | — | F1 (IQ4_XS no SVE/repack matmul kernels → generic decode path) unchanged by upstream | Keep F1 arm (UD-Q4_K_M same-model A/B) as the decode lever. Footnote: NEON `iq4_nl`/`iq4_xs` dot kernels **do** pre-exist in `arch/arm/quants.c` (L4429/L4489) + repack gemv iq4_nl 4x4 (L635) — what is absent is **SVE-vectorized** IQ4 + IQ4 repack matmul; F1's "zero iq4 in quants.c" grep wording was imprecise | HIGH (no delta); MED (nuance) |
| [#34219](https://github.com/ggml-org/llama.cpp/issues/34219) | 2.6–3.4× **Q8_0 prefill regression on 128-bit SVE2** (Neoverse-N2/V3, `GGML_NATIVE=ON` SVE vs `GGML_SVE=OFF`) | issue open; created 12-09, **last update 12-12 — no window movement, no fix** | **YES (standing risk)** — A720 is also 128-bit SVE2; b5 enables sve2 via ARM_ARCH | Keep F4 canary (`-DGGML_SVE=OFF`) ready; **compare pp512 b5 vs b1 in the gate**; if pp512 regresses, run the canary build before blaming anything else | HIGH (API-verified state) |
| [#35197](https://github.com/ggml-org/llama.cpp/issues/35197) | **Caller-affinity leak after OpenMP graph** with explicit mask — caller stuck on CPU0; long-server incident 37.65 → **0.14 t/s**; reproducer: 9/32 threads pinned to CPU0 after a 24-thread graph | **ISSUE** (not a PR — harvest note correction) filed **12-19 08:21**, open, 0 comments, **no fix in window** | LOW for benches (we pin externally via `taskset`, arms ≤2 min); REAL for long server soaks; F2's proposed `--cpu-strict 1` engages the masked path | Prefer `taskset` over internal `--cpu-mask`/`--cpu-strict` for any long-running server; re-check upstream before soak configs; nothing to cherry-pick (unfixed) | HIGH (API-verified) |
| `--cpu-strict` / `--cpu-strict-batch` | Flag presence re-verified on master (arg.cpp L1556/L1600) — no churn | — | F2 sweep flag remains valid | none | HIGH |
| **spec-decode / dflash / draft-mtp** | | | | | |
| [e24105dc9](https://github.com/ggml-org/llama.cpp/commit/e24105dc9) / [#34791](https://github.com/ggml-org/llama.cpp/pull/34791) | **Qwen4 DFlash draft vocabulary export fix** (converter-side: shared BPE vocab writer, Qwen4 pre-tokenizer preserved; `conversion/qwen.py` + `qwen4exp.py`) | merged 12-16 11:21 | **YES, conditionally** — if `dflash2-f16.gguf` was exported before 12-16 its draft vocab may carry the bug → degraded acceptance. NOTE: our tree carries a **parallel local fix**: `8c0c0a61a` (12-18, "convert dflash: run the target vocab handler on a typed instance") + `patches/platform/0004` (12-18) — same problem class | Reconcile local patch vs upstream fix (don't carry two divergent vocab fixes); verify the drafter GGUF's converter vintage; **re-export with post-fix converter if stale, then re-run PSHAPE dflash arms** | HIGH (commit); MED (whether our GGUF is affected) |
| [77ea610b2](https://github.com/ggml-org/llama.cpp/commit/77ea610b2) / [#34462](https://github.com/ggml-org/llama.cpp/pull/34462) | **NextN hidden-state width separated from `n_embd_out`** (`n_embd_nextn()`); fixes "tensor read out of bounds" when embeddings enabled (llama-server `--embedding` warmup) on qwen4exp/deepseek4; +imatrix & 15-file accessor refactor | merged 12-18 08:35 | LOW for current benches (we run no embedding path); removes a crash class if serving adds embeddings | none (note only) | HIGH |
| [b046a8d2d](https://github.com/ggml-org/llama.cpp/commit/b046a8d2d) / [#34647](https://github.com/ggml-org/llama.cpp/pull/34647) | **Hadamard-folded weights enabled for QWEN4EXP** + `attn_qkv_gate` added to foldable kinds (`llama-model.cpp`, 3 lines) | merged 12-15 01:05 | CONDITIONAL — no-op unless our GGUF carries Hadamard metadata; if it does, b1→b5 numerics/perf shift (fold applies D·H to matmul inputs) | Before attributing any b5 vs b1 output/acceptance delta: check the GGUF for hadamard keys (`gguf-dtype-probe.py` / strings). If absent, strike from suspects | HIGH (commit); MED (relevance) |
| [c67eecf64](https://github.com/ggml-org/llama.cpp/commit/c67eecf64) / [#34431](https://github.com/ggml-org/llama.cpp/pull/34431) | **erf GELU for Spark and DFlash** (model-side activation) | merged 12-15 | **YES if b1 predates it** — DFlash draft scoring numerics change → acceptance/PSHAPE dflash numbers may shift on b5 | Re-run PSHAPE dflash arms on b5 rather than carrying b1 numbers | MED |
| [d316259b1](https://github.com/ggml-org/llama.cpp/commit/d316259b1) / [#34202](https://github.com/ggml-org/llama.cpp/pull/34202) | Draft context **shares compute buffers with its target** (+test-alloc) | merged 12-15 18:48 | LOW-MED — memory/alloc change under spec-decode; small footprint/perf delta possible on draft arms | Note; watch tg on spec arms b1 vs b5 | MED |
| [f294bd888](https://github.com/ggml-org/llama.cpp/commit/f294bd888) / [#34340](https://github.com/ggml-org/llama.cpp/pull/34340) | Drop draft sampler for Markov-context **DSpark** drafts; greedy draw chain | merged 12-15 14:57 | NO — dspark-only; we run draft-mtp / draft-dflash2 | none | HIGH |
| [#35226](https://github.com/ggml-org/llama.cpp/issues/35226) / [#35189](https://github.com/ggml-org/llama.cpp/issues/35189) / [#35183](https://github.com/ggml-org/llama.cpp/issues/35183) | Three **open issues filed 12-19** (all unresolved, no window fixes): draft-device check for DFlash feature-buffer access; `--moe-cache-fit` × DFlash draft contexts; `--moe-cache-fit` × MTP-layer experts on device | 12-19 03:41 / 05:31 / 14:09 UTC | LOW — single-device CPU board; `--moe-cache-fit` family closed by forum-mine2 verdict (62 GB all-resident, no offload) | No action; revisit only if moe-cache or multi-device serving is ever adopted | HIGH |
| moe-cache window merges | [#34577](https://github.com/ggml-org/llama.cpp/pull/34577) `000778bff` in-graph lookup after expert pinning (12-18); #34911 `c4b6890f8`, #34267 `d8f2a2a26`, #33130 `864f14b86`, #34173 `b3f8560b5` (12-16); #33473 `f8b2ea0be` (12-15) | 12-15→12-18 | NO — expert-offload machinery; no-op on all-resident CPU config | Keep the **#34508 hazard audit** (`LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output): confirm no unit file sets it | MED |
| `--spec-type` churn | **None.** `draft-mtp`, `draft-dflash`, `draft-dspark`, `draft-dflash2` all valid on master (`common/speculative.cpp` L77-80); new `draft-lilicorr` type exists; dflash/dflash2/dspark/lilicorr mutually exclusive (L3389) | — | Our scripts' values unaffected | none | HIGH |
| acceptance-metrics logging | **No additions in window.** Stats already exist and are OLD: #24536 per-position acceptance + mean acceptance length (2026-06-16), #26389 spec counters on `/metrics` (2026-08-05), #26920 metrics refactor (2026-08-13), #23869 server-bench speed-bench harness | pre-window | The server-side acceptance stats you want **already ship in b1 and b5** | For shape work use: `/metrics` spec counters + per-request `draft acceptance = …` log line (server-context.cpp L852-870) + `tools/server/bench/speed-bench/` | HIGH |
| **qwen4 / qwen35moe / model** | | | | | |
| [#31472](https://github.com/ggml-org/llama.cpp/issues/31472) | temp-0 spec (dflash/dspark) ≠ plain AR output on **qwen35moe** targets at 100% acceptance; GDN recurrent-state suspect | open since 10-31; **last update 12-10 — no window progress** | Our MTP 1681 B identity diff remains the first qwen4exp-adjacent datapoint; upstream unchanged | Needle gate stays the control; no upstream fix to wait for | HIGH |
| [1c22f13f1](https://github.com/ggml-org/llama.cpp/commit/1c22f13f1) / [#35001](https://github.com/ggml-org/llama.cpp/pull/35001) | qwen35moe: merge `qkv_gate` + `ssm_beta_alpha` | merged 12-17 | NO — qwen35moe arch, not our qwen4exp | none | HIGH |
| [858a5fe92](https://github.com/ggml-org/llama.cpp/commit/858a5fe92) / [#34916](https://github.com/ggml-org/llama.cpp/pull/34916) | **qwen4exp now rejects PLE metadata with overlapping head ranges** | merged 12-18 00:58 | **RISK for the engram arm** — if the engram PLE GGUF has overlapping head ranges, b5 will **refuse to load it** (b1 may have accepted) | Before the engram-Q8 arm on b5: validate the PLE file against the new check (or attempt a dry load); expect a hard load error if it trips | HIGH (commit); MED (whether our file trips it) |
| [3f4c934b9](https://github.com/ggml-org/llama.cpp/commit/3f4c934b9) / [#34215](https://github.com/ggml-org/llama.cpp/pull/34215) | **BF16 for SSM_CONV + GDN q/k/v (CPU, CUDA)**; SSM_CONV templated, result type follows input (F16 keeps F32) | merged 12-16 05:17 | **YES, conditionally** — qwen4exp has recurrent layers + `ssm_conv1d` + PLE conv history in the recurrent cache (`qwen4exp.cpp` L168/L301) → recurrent-path numerics/perf may shift b1→b5 | Prime suspect (with #34647/#34462) if b5's MTP identity-diff size or tg moves; needle gate covers identity | MED |
| [94f0743eb](https://github.com/ggml-org/llama.cpp/commit/94f0743eb) / [#33664](https://github.com/ggml-org/llama.cpp/pull/33664) | **Quantized + asymmetric KV in CPU tiled flash attention** | merged 12-15 16:33 | **YES (positive)** — q8-KV prefill 2.2–3× on ARM64 (SD8E 5.19→11.55 t/s); decode deliberately unchanged | Validates queue item #3 (`-ctk q8_0 -ctv q8_0`): expect the long-ctx **prefill** uplift on b5; re-measure pp at long ctx, not just tg128 | HIGH (commit + harvest) |
| [7b923e60a](https://github.com/ggml-org/llama.cpp/commit/7b923e60a) / #34894 + `0bed5d63f` | Version bump: **llama.cpp 1.2.0**, ggml 1.3.0 | 12-16 | Cosmetic — b5 binaries report 1.2.0/1.3.0 | Docs citing build numbers should note it | HIGH |
| **breaking changes / CLI** | | | | | |
| `--ple` / `--shard` | `--ple` **survives as an alias**; canonical name is now `--shard` (arg.cpp L3109-3111: "--ple is an alias for --shard") | pre-window state on master | Docs citing `--ple` remain valid; cite both going forward | Update doc wording when convenient | HIGH |
| `--fit`, `--fit-target`, `--fit-ctx` | All present (L2933/2961/2986) — no churn | — | engram arm plan (`--fit off`) unaffected | none | HIGH |
| **Removed args** | `--draft`, `--draft-n`, `--draft-max`, `--draft-min`, `--draft-n-min` → **hard error** "use `--spec-draft-n-max` or `--spec-ngram-mod-n-max`" (arg.cpp L4583-4595) | pre-window (not among window's arg.cpp commits) | Our staged scripts already use `--spec-draft-n-max` / `-md` — **clean** | none; watch for old-form flags in future scripts | HIGH |
| [bc90d5510](https://github.com/ggml-org/llama.cpp/commit/bc90d5510) / [#34350](https://github.com/ggml-org/llama.cpp/pull/34350) | `llama serve` app now uses **service mode**: model held through the log stream; unloads when the last stream closes (Ctrl+C/SIGHUP/kill) | merged 12-18 | LOW — our scripts invoke the `llama-server` **binary** directly (needle-mtp.sh etc.), not `llama serve` | Update any doc/script that assumes `llama serve` keeps the model loaded after the terminal detaches | HIGH |
| [0c93da0d7](https://github.com/ggml-org/llama.cpp/commit/0c93da0d7) / [#34318](https://github.com/ggml-org/llama.cpp/pull/34318) | **NEW flag `--moe-cache-fit`** (auto-picks moe-cache args from free memory/CPUs) + 727-line server-context change | merged 12-17 | Not breaking; only relevant if moe-cache is ever adopted (currently closed for us) | none | HIGH |
| Server behavior in-base | #32358 shared-prefix prompt across slots (`7de71dc21`); #33562 pause+recompute when unified KV full (`a537382b2`); #26460 KV re-create when FA resolves disabled (`8f3abefc7`) | 12-18→12-19 | Single-request needle arms unaffected; **multi-slot serving semantics changed** | Note for serving-config work; re-run any multi-slot comparison on b5 | MED |

---

## (b) Flags audit — every CLI flag in staged `bench/*.sh` vs current master

Source of truth: master `common/arg.cpp` (fetched 2026-12-19) + master `tools/llama-bench/llama-bench.cpp`. Scripts audited: `gate-qwen4.sh`, `pshape-run.sh`, `pshape.sh`, `mtpshape.sh`, `mtpshape2.sh`, `lad-arm.sh`, `ladder-minicpm.sh`, `check-tree.sh`, `sve-read.sh`, `r1-build.sh`, `r1-sync.sh`, `f1gate-check.sh`, `gov-arm.sh` (+ `serve/needle-mtp.sh`, `serve/spec-arm.sh` share the same set).

### llama-cli flags (pshape-run / mtpshape2 / lad-arm / sve-read / check-tree)

| flag | used by | master status |
|---|---|---|
| `-m` / `--model` | all arms | ✅ present (arg.cpp L3100) |
| `-ngl` / `--n-gpu-layers` | all arms | ✅ present (L2854) |
| `-t` / `--threads` | all arms | ✅ present (L1514) |
| `-c` / `--ctx-size` | pshape-run, mtpshape2, lad-arm | ✅ present (L1638) |
| `--temp` | all arms | ✅ present (L2055) |
| `--no-warmup` | pshape-run, mtpshape2, lad-arm | ✅ present (L2008) |
| `--no-display-prompt` | pshape-run, mtpshape2, lad-arm | ✅ present (L1490) |
| `-p` / `--prompt` | all arms | ✅ present (L1810) |
| `-n` / `--predict` / `--n-predict` | all arms | ✅ present (L1657) |
| `-md` / `--model-draft` / `--spec-draft-model` | pshape, ladder, needle | ✅ present (L4439) |
| `--spec-type` | pshape, ladder, mtpshape | ✅ present; values `draft-mtp`, `draft-dflash2` both valid (speculative.cpp L77-80) |
| `--spec-draft-n-max` | pshape, ladder, mtpshape | ✅ present (L4313) |
| `--version` | sve-read | ✅ stable |

### llama-bench flags (gate-qwen4.sh)

| flag | master status |
|---|---|
| `-m`, `-ngl`, `-t` | ✅ present (llama-bench.cpp L531/L695/L667) |
| `-p` / `--n-prompt`, `-n` / `--n-gen`, `-r` / `--repetitions` | ✅ present (L560/L567/L994); **zero deprecations** in llama-bench.cpp |

### Docs-cited flags (serve/research/cli-README.md, GAP action queue)

`--ple`/`--shard` ✅ (alias), `--fit`/`--fit-target`/`--fit-ctx` ✅, `--lazy-mode` ✅ (L2746), `--load-mode` ✅ (L2726), `-ot`/`--override-tensor` ✅ (L2790), `--cpu-strict` ✅ (L1556), `--cpu-mask`/`-C` ✅, `--cpu-range`/`-Cr` ✅, `--prio` ✅, `--poll` ✅. **All citations in cli-README.md and the engram plan remain valid on master.**

### Deprecation / removal sweep

- **Removed (hard error):** `--draft`, `--draft-n`, `--draft-max`, `--draft-min`, `--draft-n-min` → use `--spec-draft-n-max` / `--spec-ngram-mod-n-max`. **No staged script uses the removed forms.**
- **New in window:** `--moe-cache-fit` (#34318) — additive only.
- No other deprecation strings in arg.cpp touch our flag set (only duplicate-arg warnings + the Llama-Chat browser-tools note).

### ⚠ Staged-script drift found (not upstream's fault — ours)

1. **`bench/r1-build.sh` does not match the stated b5 plan**: it configures `-DGGML_NATIVE=ON` and carries **no `-DGGML_CPU_ARM_ARCH`**, while b5 is supposed to bake `armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+memtag+sb+ssbs+predres+pauth` + `GGML_NATIVE=off`. Update the script (repo copy and board copy) **before** the b5 gate runs, or the build silently reverts to native detection — the exact F3/#34219 risk class.
2. **`bench/r1-sync.sh` cherry-picks `e010ee1`** (the b1 build-fix), but the b5 build-fix is **`bfc82f02`**. If r1-sync runs as-is it will cherry-pick the wrong/old fix onto the new master. Update the hash before the next sync.

---

## (c) Top-3 deltas that would change measured outcomes if b5 includes them

1. **44907cc3 — SVE q4_K gemv kernel (#27470), enabled by b5's own ARM_ARCH string.** First SVE gemv path for Q4_K on ARM; b5's `dotprod+i8mm+fp16fml` satisfies its compile guard (b1's native-detected build may or may not have). Our UD-IQ4_XS carries Q4_K output tensors and every MiniCPM canary is Q4_K_M → **tg128/pp512 can move on b5 independently of any spec-decode change**. Consequence: the canonical k0t8 baseline (11.31 / 37.26) **must be re-measured on b5 before any b1-vs-b5 or spec-arm comparison**; otherwise kernel gains get misattributed to build flags or spec-decode. *Confidence: HIGH that it's in b5; MED that it moves numbers.*
2. **Recurrent/numerics cluster on qwen4exp: #34215 (BF16 SSM_CONV/GDN q/k/v, CPU) + #34647 (Hadamard-folded weights now enabled for QWEN4EXP) + #34462 (NextN width).** Qwen4-35B-A3B has recurrent layers, `ssm_conv1d`, and PLE conv history in the recurrent cache — #34215 changes exactly that path's compute/typing on CPU; #34647 changes weight folding **iff** the GGUF carries Hadamard metadata. If b5's MTP needle verdict, the 1681 B identity-diff size, or tg shifts vs b1, these three are the prime suspects (before blaming hardware/contention). Action: needle gate first on b5; check GGUF for hadamard keys; treat identity-diff delta as a real signal, not noise. *Confidence: MED.*
3. **DFlash stack changes: #34431 (erf GELU for DFlash) + #34791 (draft vocab export fix; reconcile with our local 8c0c0a61a / patches/platform/0004) + #34202 (draft/target compute-buffer sharing).** DFlash draft scoring numerics changed upstream mid-window; our PSHAPE dflash numbers (json +14/+32%, code −18/+15%, prose −32%) were measured on b1. **Re-run the dflash arms on b5 before trusting any dflash conclusion**, and verify the drafter GGUF's converter vintage (#34791 fix landed 12-16 11:21 UTC — a pre-fix export can carry a wrong draft vocab and depress acceptance). *Confidence: MED.*

**Honorable mentions (outcome-changers with conditions):**
- **#34916 PLE overlap rejection** — potential *hard block* for the engram arm on b5 (load failure, not a slow number). Validate the PLE file before scheduling that arm. HIGH confidence the check exists; MED whether our file trips it.
- **#33664 quantized-KV tiled FA** — makes the q8-KV arm's long-ctx **prefill** case materially better (2.2–3× on ARM64); re-measure pp at long ctx, not just tg128.
- **#34219 / #35197** — standing risks, not window deltas: 128-bit SVE2 prefill regression (F4 canary ready) and OpenMP caller-affinity leak (prefer `taskset`; no long soaks with internal masks until fixed).

---

## Evidence & method notes

- Fetched `origin/master` 2026-12-19; window = 204 commits (`git log --since=2026-12-15`). Ancestry of all 20 cited commits vs 075e6c75d checked with `git merge-base --is-ancestor` → all IN-BASE.
- Issue states (#34219, #35197, #35226, #35189, #35183, #31472, #34791, #34462, #34647) pulled live from `api.github.com` on 2026-12-19; bodies of #34219 and #35197 read in full.
- `common/arg.cpp` (234 KB) and `tools/llama-bench/llama-bench.cpp` (104 KB) fetched from master raw and grepped for every flag listed above.
- Key diffs read directly: 7cb4151 (s390x gate), 44907cc3 (SVE q4_K gemv, guard line), b046a8d2d (Hadamard QWEN4EXP + attn_qkv_gate), 3f4c934b9 (SSM_CONV templating), 77ea610b2 (n_embd_nextn), e24105dc9 (DFlash vocab writer), 858a5fe92 (PLE overlap reject), bc90d5510 (service mode).
- No board contact; no files written except this report.