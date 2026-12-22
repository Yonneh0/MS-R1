# B60 llama.cpp Efficiency Campaign — Report (IN PROGRESS — 2026-12-18 night)

Status: bench window OPEN (impl owns GPU); engagement capture + SYCL-vs-Vulkan matrix + per-op breakdown running. Sections marked ⏳ fill tonight.

## 1. Executive summary (draft — rewrite after final numbers)
the working hypothesis — "llama.cpp is leaving a huge amount of B60 silicon unused; horrible efficiency in SYCL" — **CONFIRMED with mechanism**, and the mechanism is mostly **gating, not missing code**:
- Live 51 K prefill: main thread 99.9 % CPU, all workers 0.0 %, GPU engines ~0-45 % sampled (~80 % idle) → host-starved, not silicon-limited.
- Standalone spike (2×B60): host submit = 3.67 µs/kernel vs GPU execute ~1.2 µs/kernel → **host is the pacer for small kernels**; command_graph replay cuts host cost 175× (0.02 µs/kernel) — but pure enqueue ≈3.3 ms/pass vs multi-second passes ⇒ per-node host work/syncs, not raw enqueue, is where the night's per-op breakdown points.
- llama.cpp already SHIPS the fixes on our base: fused HC kernels (`ggml-sycl/dsv4-hc.cpp`, 338 LOC) and experimental command_graph (cmake ON) — both gated off: `GGML_SYCL_ENABLE_GRAPH=0` default, multi-device hard block (ggml-sycl.cpp:7323), MoE `mul_mat_id` host-wait block (:7356). ⏳ engagement capture verdict (HC/FA/GDN/indexer + XMX-ESIMD) lands tonight.
- External ceiling check (inferzero, same silicon/model family, user-reported): B60 pp4K ~2.5-2.6 K vs our 486-539 t/s; 2×B60 tg 104.9 → their own lesson: fusion wins by REMOVING MEMORY PASSES; launch-count cuts alone were a null on B60 for them.

## 2. Long-context ladder (production :8081, cold, IQ4_XS, np1) — DONE
| depth | tok | prefill t/s | decode t/s | wall | verdict |
|---|---|---|---|---|---|
| 32 K | 30 814 | 377.0 | 41.7 | 82 s | MISS† |
| 65 K | 61 571 | 375.3 | 43.4 | 165 s | MISS† |
| 131 K | 123 082 | 314.2 | 23.5 | 393 s | MISS† |
| 196 K | 184 592 | 273.5 | 18.8 | 676 s | MISS† |
| 262 K | 245 406 | 234.0 | 29.2 | 1049 s | MISS† |
| 307 K | — | 503 FAIL | — | — | slot-overflow (heuristic undercount) |
† harness bug (needle token routed to `reasoning_content`; content empty at max_tokens=24). Fixed probe: **32 K cold = OK** — recall works; other depths = untested, not failed.
**Real finding: decode collapse 63.9 (short-ctx) → 18.8 t/s @196 K** (29.2 @262 K anomalous ⏳ note/verify). Axis #2 of the campaign.

## 3. Submission-starvation evidence — DONE
(thread/GPU samples; spike table B/C result — cite ~/b60eff/spike/ + spike-c2-result.md)

## 4. Engine engagement on our prod config — DONE (① capture at 22:25, graded 7/7 by auditor2)
`:8124` scratch, exact prod flags, `-lv 5` (log `~/b60eff/c1_8124.log`):
- **Fused HC pre/comb/post: ENGAGED** (zero WARN) — the "82 unfused chains" hypothesis is DISPROVED; llama.cpp's HC fusion is alive on R9.
- FA-main **enabled**; **FA-over-K/V-rows variant DISABLED**: 1 device-consistency WARN ("layer 3 → SYCL0 but FA-over-K/V-rows → CPU") — root cause: `ggml_internal_top_k_rows` exists CPU+CUDA only (ops.cpp:12468/internal-ops.cu:1096) + SYCL supports_op rejects FA src[5] (ggml-sycl.cpp:8163-8165). Intentional fallback; fix = two-part upstream port (#33487 + SYCL top_k_rows), LOW-MED.
- GDN (gated-delta) **engaged** — 540 nodes in graph. QSA indexer **engaged via non-XMX path** (`GGML_SYCL_LIGHTNING_INDEXER=0` default). top-k-mask + depthwise conv enabled.
- XMX: compiled in (`SUPPORT_XMX=yes`), `MMID_ESIMD=1`, `FA_DPAS=1`; `ENABLE_GRAPH=0` runtime (machinery compiled); **`F16=no` — F32-centric build** ⇒ GEMMs likely not using fp16 XMX DPAS compute. → parallel `build-f16` (`-DGGML_SYCL_F16=ON`) + env `GGML_SYCL_DYNAMIC_PRECISION` isolate test, both in tonight's plan; no HC conflict (pure-float kernels check tensor types).
- **Command-graph kill-gates, now FOUR** (auditor2 AUDIT-5/8): (a) `GGML_SYCL_ENABLE_GRAPH=0` default :448; (b) multi-device hard block :7323; (c) `mul_mat_id` host-wait :7356; (d) FA/MUL_MAT nodes **routed to oneDNN** (:7366-7392) — per-node check, DPAS/TILE/VEC FA unaffected, decode (q=1) never routes oneDNN so only prefill at risk; entire gate **compiled out if oneDNN ≥3.12.3** (:51-56 — R9 version check ⏳). Realistic path: zero-cost probes tonight (single-device smoke w/ fa=1; 2-card decline confirmation); real 2-card graphs = genuine upstream work (per-device graphs across scheduler). Landmine: MKL-FA graph-incompatible (fattn.cpp:177) with NO compat-scan check — never pair.
- Erratum banked: earlier "HC missing from ggml-sycl" came from grepping phantom path `ggml/src/sycl/`; standing lesson recorded (ls before grep).
## 5. SYCL vs Vulkan bench matrix (STANDALONE single-card regime) — DONE
Regime note (live-verified): `llama-bench --device A,B` = per-device standalone (19 GB on one card, other idle 0 %). All numbers below stamped standalone.
| device | pp512 | pp2048 | pp8192 | tg128 |
|---|---|---|---|---|
| B60 SYCL0 | 511 ±61 (noisy) | 733 ±5 | 709 ±4 | **63.9 ±0.5** |
| B60 SYCL1 | 697 ±1 | 712 ±5 | 438 ±35 | 54.8 ±14 |
| B60 **Vulkan** (2 passes) | **756–869** | prefill wins | | 48.8–56.3 (decode LOSES) |
Verdict: same silicon — **Vulkan prefill path beats SYCL by up to ~1.3–1.7× standalone; SYCL decode wins**. Decode ≈ single-card-bound at this model size (63.9 server == 63.9 standalone), so 2-card configs buy ~nothing for decode today.

## 7. Knob sweep (single-card, pp512/2048+tg128, r=2) — DONE
| knob | effect |
|---|---|
| `GGML_SYCL_LIGHTNING_INDEXER=1` | inert at pp512 (Δ<1 %) — revisit at long ctx |
| `GGML_SYCL_DYNAMIC_PRECISION=F16/BF16` | **+50 % prefill** (797→1195 pp512), tg unchanged — env-level unlock of device-scheduled sync-free grouped GEMM (matches AUDIT-9 T6a) |

## 8. Patches & combos — DONE (feat/b60-eff commit 04898b1bf, 10 LOC)
- **T6b patch (narrow the :7323 multi-device graph ban): WORKS.** 2-card server: 339× "per-device capture enabled (b60-eff)", 0 multi-device declines, graphs replay, no crash. On the F32 build prefill is NEUTRAL (479.9 vs 474.3) because gate (c) `mul_mat_id` host-wait still declines 46 cgraphs — exactly the predicted F32 dependency.
- **F16 × graphs COMBO, server regime (prod flags, 12 K prompt): 937.2 vs 474.3 t/s prefill = ~2.0× on the exact production stack.** Decode confounded by spec-acceptance variance (53.7–111.7) — prefill is the clean signal.
- F16 build standalone A/B: pp512 793→**1670**, pp2048 762→**1664** (2.1×).
- **F16 CORRECTNESS GATE: FAILED (22:05→23:05 EST, ran clean on free GPU, 0 load errors, real outputs).** Greedy temp-0 seed-42, 3 prompts × {stock F32, build-f16}: **all three diverge** — code 17 diff-lines (3900 vs 2119 chars — different continuations entirely), math 8, rep 6. The half2-accumulation risk (AUDIT-6 T2b) is real for IQ4_XS dots. **F16 (both the build and the DYNAMIC_PRECISION env) is a BEHAVIOR CHANGE, prod-ineligible without a dedicated quality evaluation (ppl + needle at depth).** Note: an earlier "diff=0" reading was a false pass (both binaries OOM-errored identically while prod held the cards) — caught by validity check, discarded; this clean run supersedes it.
- Prod-tree contamination incident: build-dir copy trick leaked the 10-LOC patch into prod `~/build` binaries (dormant: default env = off = pre-patch semantics). Resolution: pristine restore (checkout feat/review-hardening + 4-min rebuild) BEFORE restart — prod stays audited. Patch preserved on branch + build-graph.
## 9. Ranked backports (living doc → audit/RANKED-BACKPORTS.md rev3)
1. Command-graph engagement: single-device-per-card restructure + mul_mat_id sync removal (gates (b),(c)) — biggest structural lever; spike proven 175× host-side.
2. XMX int8 GEMM path (verify GGML_SYCL_ENABLE_XMX_ESIMD state first — compat layer IS in base).
3. MoE grouped-GEMM quality (design ref: Vulkan PR #33745).
4. ~~QSA group-size~~ **CLOSED (T3): CUDA-only row-list path — never executes on SYCL** (needs `ggml_internal_top_k_rows`, CPU+CUDA only; SYCL rejects FA src[5]). Collapse is NOT group-size. PR #34959 = only after a SYCL top_k_rows port (#33487 pair).
5. Long-ctx decode: KV-depth scan (collapse curve §2).

## 10. Constraints honored / final state / open items
- Prod :8081: stopped 22:24 EST for window (authorized), **pristine-restored** (feat/review-hardening @ edfdc4ac5, llama-server rebuilt 100 %), restarted, `n_slots=1 n_ctx_slot=393216`, health ok, no stray processes. The 10-LOC patch was briefly in prod binaries DORMANT (default env off) — removed by rebuild, preserved on `feat/b60-eff` @ 04898b1bf + `~/build-graph`.
- Never: rebooted, touched strata/:8080 or the 3090, pushed anywhere. Scratches died only via 81[2]4 pattern. CAT errors during campaign: **0** (baseline reset; 2 old entries had rotated out pre-window). Strata load stamped per row (480-530 %).
- x1 provider instability: 2 TRANSPORT + 2 HTTP-400 agent deaths (context-overflow pattern); mitigated with fresh-agent + file-first hygiene; zero results lost.
- Open (next session): ① F16 correctness gate verdict (§8) → if PASS, candidate prod config change `GGML_SYCL_DYNAMIC_PRECISION=F16` (env-only, instant ~+50 % prefill) + eval full-F16 build (2.1× standalone); ② gate-(c) mul_mat_id sync removal on F32 builds per AUDIT-9 T6a; ③ upstream PR material: T6b per-device graphs (novel — zero upstream activity on :7323), SYCL top_k_rows port pairing #33487; ④ 307 K re-probe with corrected token budget; ⑤ LIGHTNING_INDEXER retest at long ctx; ⑥ decode axis: long-ctx collapse (63.9→18.8 t/s @196K) + spec-acceptance variance (53.7-111.7) unexplained — next campaign.

## 11. Per-op breakdown / submission counts (impl3, FINAL measurement, 04:20 UTC) — DONE
**Method:** option (3) instrumented build — no `sycl-profiling` binary on R9 and no profiling env knob exists in ggml-sycl (grep-verified), so neither method (1) nor (2) was available. ~63 LOC added to `ggml/src/ggml-sycl/ggml-sycl.cpp`, env-gated `GGML_SYCL_PROFILE_OPS=1`: times each `ggml_sycl_compute_forward` dispatch (host-side `steady_clock`), counts nodes per op, records `MUL_MAT_ID` id-element fan-out; dumps a per-op table at exit. Built `/home/yonneh/build-prof` (`cmake -S ~/llama.cpp`, Release, icx/icpx 2026.3, GGML_SYCL=ON F16=OFF GRAPH=ON VULKAN=OFF — Vulkan off is build-time only, no SYCL-path impact); prod tree restored clean after build (`git checkout`), diff preserved at `~/b60eff/perf/op-prof.patch`. **This is HOST-dispatch timing + node counts, NOT GPU-event timing** (per-op GPU events would need ~16-site instrumentation and would serialize the queue; flagged as follow-up).
**Command:** `GGML_SYCL_PROFILE_OPS=1 build-prof/bin/llama-bench -m <Qwen4-35B-A3B UD-IQ4_XS> --device SYCL0 -ngl 99 -fa on -b 2048 -ub 512` — pp arm `-p 2048 -n 0` (prefill-only instance), tg arm `-p 0 -n 128` (gen-only instance); both confirmed contamination-free in `tools/llama-bench/llama-bench.cpp` (prefill loop skips `n_prompt==0`, gen loop skips `n_gen==0`).
**Conditions:** single B60 (SYCL0), prod :8081 stopped (lead-confirmed window), standalone regime per §5; strata ~495% stamped before/after; CAT errors 0 before/after; measured pp2048 517.8 t/s, tg128 40.1 t/s (tg is cold-start — `-p 0` skips the warmup prefill the 63.9 baseline includes; op-mix unaffected). Raw: R9 `~/b60eff/perf/{pp2048,tg128}.{txt,ops.log}`; local copy `perf-raw-impl3.txt`.

### pp2048 (4 ubatch passes; 15,358 timed nodes / 18,878 seen; host-dispatch sum 15,888 ms)
| op | nodes | host_ms | share | us/node |
|---|---|---|---|---|
| MUL_MAT_ID | 942 | 6,468 | 40.7% | 6,866 |
| REPEAT | 16 | 2,599 | 16.4% | 162,478 |
| CPY | 370 | 2,212 | 13.9% | 5,978 |
| MUL_MAT | 4,056 | 2,047 | 12.9% | 504 |
| UNARY | 2,330 | 1,231 | 7.8% | 528 |
| SET_ROWS | 320 | 414 | 2.6% | 1,294 |
| FLASH_ATTN_EXT | 80 | 410 | 2.6% | 5,133 |
| LIGHTNING_INDEXER | 80 | 216 | 1.4% | 2,703 |
| GET_ROWS | 288 | 189 | 1.2% | 658 |
| SCALE/MUL/CONT/FILL/TOP_K_MASK/etc. | ~4,600 | ~76 | ~0.5% | — |

### tg128 (128 passes; 211,152 timed nodes / 281,457 seen; host-dispatch sum 9,236 ms)
| op | nodes | host_ms | share | us/node |
|---|---|---|---|---|
| REPEAT | 258 | 2,906 | 31.5% | 11,267 |
| UNARY | 30,315 | 1,509 | 16.3% | 49 |
| CPY | 4,121 | 1,372 | 14.9% | 333 |
| MUL_MAT_ID | 15,480 | 854 | 9.2% | 55 |
| MUL_MAT | 56,115 | 801 | 8.7% | 14 |
| SET_ROWS | 5,160 | 496 | 5.4% | 96 |
| LIGHTNING_INDEXER | 1,290 | 322 | 3.5% | 249 |
| GET_ROWS | 3,089 | 222 | 2.4% | 72 |
| SCALE/ADD/MUL/ROPE/CONCAT/GLU/FLASH_ATTN/etc. | ~95,000 | ~560 | ~6% | — |

### Submissions/pass vs the ~900 estimate
- Measured dispatch nodes: **3,840/pass (pp2048), 1,650/pass (tg128)** — the BRIEF's ~900 structural estimate UNDERCOUNTS by ~2-4x (it misses QSA ~40 small ops per full-attn layer, HC mixer chains, and MoE router nodes).
- `MUL_MAT_ID` fan-out cross-check (validates the counting): pp id_elems 3,833,904 / 942 nodes = **4,070 ≈ 512 tokens x top_k 8** per node (exact); tg 123,840 / 15,480 = **8.0 = 1 token x 8** (exact). Expert fan-out is real and large: each prefill `mul_mat_id` node represents ~4,096 expert-GEMM rows.

### Verdict — where prefill time goes
Host dispatch time is dominated by **MoE expert dispatch (MUL_MAT_ID, 41%)** plus **memory-movement ops (REPEAT + CPY, 30%)**; dense GEMM (MUL_MAT) is only **13%** of dispatch time despite being **26% of nodes**. Attention (FLASH_ATTN_EXT + LIGHTNING_INDEXER) is ~4%. This is the signature of a **host-bound, submission-limited regime** (BRIEF: main thread 99.9% CPU, GPU ~80% idle): the wall clock goes into submitting MoE expert work and shuffling tensors, not into GEMM math. `REPEAT` at 162 ms/node (pp) / 11.3 ms/node (tg) is anomalously expensive for a tensor-copy op — follow-up candidate.

### Open item (honest flag)
Host-dispatch sums (15.9 s pp / 9.2 s tg) exceed wall time (3.96 s / 3.19 s) by ~3-4x — impossible for strictly sequential single-thread dispatch. Candidate causes: (a) `graph_compute` invoked multiple times per ubatch (opt/warmup passes), (b) dispatch calls include blocking waits (e.g. the `mul_mat_id` host-wait path, BRIEF gate (c)). The relative per-op distribution is robust (identical method for all ops) and the mul_mat_id fan-out cross-check confirms node counting is internally consistent; absolute scale and the pp-vs-tg node mismatch (3,840 vs 1,650/pass) remain open. **Follow-up: count `graph_compute` invocations per ubatch; add event-based GPU timing to split submit vs execute.**

## 12. Vulkan prod-shape probe (impl3 addendum — AUDIT-10 deciding datum, 04:25 UTC)
**Command:** STOCK `~/llama.cpp/build/bin/llama-server` (prod build, not build-prof), `:8124`, EXACT prod flags (`-ngl 99 -fa 1 -b 2048 -ub 512 -c 393216 -np 1 --lazy-mode on -ot per_layer_token_embd=CPU` + dflash2 spec flags `--spec-type draft-dflash2 --spec-draft-n-max 7 --spec-draft-n-min 3 --spec-draft-adaptive --spec-draft-suffix`), **`--device Vulkan1,Vulkan2`** (the two B60s — lead's "Vulkan0,Vulkan1" was a numbering slip: Vulkan0 = RTX 3090/strata, off-limits; ruling adopted), `-lv 2`. Probes: 18.2K-token prompt completion (64 tok; target was ~12K, repeat-count overshot) + cached re-prompt decode row. Server KILLED via `~/k8124.sh` after; no stray procs.
**Result — the server LOADS and SERVES on Vulkan at prod shape (no KV-alloc / coopmat-FA / ANV crash), but decode is pathological:**
| probe | prefill | decode | spec |
|---|---|---|---|
| 18,201-tok prompt, 64 tok gen (cold) | **664.6 t/s** (27.4 s) | **2.72 t/s** (23.1 s) | draft 63, accepted 52 |
| same prompt cached, 64 tok gen | (cache hit) | **14.29 t/s** (4.4 s) | draft 63, accepted 52 |
**Verdict:** Vulkan prefill at prod shape (664 t/s) BEATS the SYCL server baseline (pp12K 539 t/s per BRIEF; 474-480 per §11) — consistent with §5's "Vulkan prefill wins". But Vulkan **decode collapses to 2.7-14.3 t/s vs SYCL 63.9** (4.5-23x slower), and the server log shows the **dflash2 draft context FAILS to initialize on Vulkan** (`failed to initialize the context: dflash requires ctx_other to be set`; `failed to measure the memory of the extra model ... failed to create llama_context from model`) — so the spec-decode numbers (52/63 accepted) are not trustworthy against that failure. **Vulkan is NOT a decode-viable stopgap at prod shape; the SYCL decode path stays.** The prefill-side Vulkan advantage is real and argues for a hybrid / fixed-SYCL-prefill direction, not a backend switch.

## 13. ub ladder WIN + prod deploy + 128K validation (lead, 05:10-05:36 UTC) — DONE, SHIPPED
**A/B (prod-shape server :8124, exact prod flags, cold probes, needle-in-prompt):**
| ub | 12K prefill | 64K prefill | 64K wall | decode |
|---|---|---|---|---|
| 512 (old) | 392.5 | 292.9 | 205.9 s | 37.7-72.8 (spec-lottery noise) |
| 1024 | 297.5 | 406.6 | 148.7 s | 30.2-46.0 |
| **2048** | **545.1** | **563.2** | **107.9 s** | 34.9-64.0 |
Winner **`-ub 2048`** (-b kept 2048): +39%/+92% prefill, ~2x wall-time at 64K. Mechanism confirmed source-side (§11 tiles: FG_BN=32 rows/expert; ub raises rows/expert). Caveats: 12K ub1024 datapoint looks JIT-warmup-contaminated; decode flat within spec-acceptance variance.
**Deploy:** /etc/systemd/system/llama-qwen4.service `-ub 512` -> `-ub 2048` (verified unit + running proc), daemon-reload, restart.
**Validation (user-requested, :8081, temp0, 128-tok gen):** 32K cold: prefill **597.7 t/s**, decode 53.3, NEEDLE_OK | 128K cold: 119,736 tok prefill **448.6 t/s**, decode 37.9, **NEEDLE_OK**. vs old ub512 ladder (377 @32K, ~234-300 @128K interp): **+59%/+~50%**. CAT=0 before/after, np1/393216 intact, single server, no strays.
**Mystery note:** transient 2nd :8124 server (pid 92798) observed ~05:25 by impl6, cause unidentified (likely A/B script tail race), self-departed; contention checks clean (CAT=0, no OOM). If reproduced: add pgrep-abort guard to scratch scripts.

## 14. F16 SHIPPED TO PROD (lead, 06:11-06:16 UTC) — prefill 1.78-2.16x, gates green
**Evidence chain:** canary gate (impl6 W1): shape A confirmed — late chaotic divergence only (933-1255/1555 chars after banner-strip correction; earlier "109" was spinner-artifact), zero NaN, ppl +0.08% (f16) / +0.14% (dyn), BF16/TF32/noOPT/noFlashAttn bit-identical to F32, needle OK @20K. Q4 real-shape (build-f16, prod flags minus spec): 12K cold **1188.5** t/s, 57.5K cold **1046.6** t/s, 32K needle OK x2.
**Deploy:** unit ExecStart -> `/home/yonneh/build-f16/bin/llama-server` (script b60eff/deploy_f16.sh; backup b60eff/unit-backup-f32.txt; all prod flags incl ub2048+spec kept). Rollback = sed path back + daemon-reload + restart.
**Post-deploy gauntlet (:8081, spec ON):** 32K cold NEEDLE_OK wall 25.2s, prefill **1290.5 t/s** (2.16x vs 597.7), decode 67.7 acc2.89 | 128K cold NEEDLE_OK, prefill **798.9 t/s** (1.78x vs 448.6), decode 36.0 acc2.80, wall 153.6s (was 270.7s). Draft+dflash2+suffix verified active in journal. CAT check post-deploy: see next line added after check.
**Next wave (queued):** capstone ~/build-f16-t6a (F16+T6b graphs+T6a MMID_SCHED=5+35122 @c897a7270, built clean) -> Q4-ENGAGE arms (decline tallies, 12K/64K cold) -> promote if clears; then ub re-ladder @F16, knob burn-down, decode axis (-ctk/-ctv q8_0, 196K collapse), MS-R1 ARM pass.

## 15. PROD LADDER on F16 engine + greedy reference set (impl6, 06:22-06:27 UTC)
| size | tokens | prefill t/s | wall | vs ub512-F32 | vs ub2048-F32 |
|---|---|---|---|---|---|
| 4K | 4,143 | 1311.4 | 3.2 s | — | — |
| 16K | 16,716 | 1391.1 | 12.2 s | ~3.6x | ~2.5x |
| 64K | 66,307 | 1033.9 | 64.3 s | 3.53x | 1.84x |
| 128K | 132,591 | 736.5 | 181.1 s | 2.34x | 1.64x |
16K-warm cache hit 99.97% (0.1s). 128K row: graphs reused 169, reallocs 0, truncated 0. Raw: ~/b60eff/prodprof/ladder_table.txt.
Greedy reference set vs F16 engine: greedy_ref_f16_{code,math,rep} (md5 12f4f356/a18a926e/3929f0f8; 100%-reasoning_content pattern, canonical formula in index) — future quality gates diff against THESE.
Upstream sweep CLOSED (RANKED-BURN-DOWN §6.7): base == master HEAD; zero adoptable open PRs; capstone is the play.

## 16. CAPSTONE PROMOTED TO PROD (lead+impl8, 06:28-06:45 UTC) — the engine stack is live
**ENGAGE arms (impl8, one box, :8124, prod flags, 12K cold / arm3 +64K):**
| arm | engine | declines | 12K prefill | decode | notes |
|---|---|---|---|---|---|
| 1 | build-t6a F32 graphs bit-OFF | **14** | 587.2 | 56.4 | needle OK |
| 2 | +MMID_SCHED=5 (T6a) | **0** | 1049.8 (+78.8%) | 59.6 | T6a alone ~doubles F32 |
| 3 | build-f16-t6a +SCHED5 (F16+T6b+T6a+35122) | 0 | **1372.0** | **87.7 acc3.92** | 64K: **1144.1**; needles OK x2; T6b per-device confirmed; no crash/NaN |
**Promotion:** deploy_capstone.sh — ExecStart -> build-f16-t6a/bin/llama-server + Environment=GGML_SYCL_ENABLE_GRAPH=1 + GGML_SYCL_MMID_SCHED=5 (backup unit-backup-f16only.txt). Rollback chain: capstone -> f16 -> f32 (all three unit backups on disk).
**Prod validation (:8081):** 32K cold **1364.3 t/s** NEEDLE_OK decode 69.6 | 128K cold **802.4 t/s** NEEDLE_OK | 16K cold **1652.7** (vs 1391 F16-alone = +19%, graphs live proof) | 4K **1811.5** | CAT=0 | n_slots=1/393216 | ENV 2/2. vs campaign start (ub512-F32): 32K 2.28x, 128K 1.78x, 16K ~4.3x.
**Cumulative engine today:** ub2048 (1.9-2.3x) x F16 (1.7-2.2x) x graphs+T6a (1.06-1.2x @short/mid) — 12K-era wall time now: 4K in 2.4s, 16K in 9.8s, 128K in ~2.5min.
**Next levers (queued):** SCHED=7 (UNBOUNDED bit), ub re-ladder @capstone (2048->4096), GRAPH_RECORD/EVICTION thresholds, then decode axis (-ctk/-ctv q8_0 needle-gated, 196K collapse, #34832 watch), spec-n-max ladder on DSpark canary, MS-R1 ARM pass.

## 17. TUNING SWEEP + KV CROSSOVER DISCOVERY (impl8, 06:50-07:19 UTC, 6 arms at prod shape)
| arm | prefill12K | prefill64K | decode64K | verdict |
|---|---|---|---|---|
| T4 control (SCHED5 ub2048) | 1380.7 | 1132.6 | 39.6 | baseline |
| T1 SCHED=7 (unbounded bit) | 1388.2 (+0.5%) | 1144.0 (+1%) | 42.1 | NOISE — keep SCHED=5 |
| T2 -b/-ub 4096 | — | OOM (UR_OUT_OF_DEVICE_MEMORY at 393K ctx) | — | INFEASIBLE at prod ctx |
| T3 GRAPH_RECORD=2 EVICT=60 | 1381.5 | 1125.6 | 35.2 | wash |
| T5 q8_0 KV @64K | — | 978.2 (-14%) | 28.9 (-27%) | HURTS at 64K |
**T6 THE DISCOVERY — 150K KV crossover (paired, medians of 3 cold draws @140.3K tok, needles OK all legs):** f16-KV decode med **34.5** vs q8_0-KV med **52.5 = +52.2%**. Crossover between 64K and 150K: short/mid decode is NOT KV-bound (q8_0 costs dequant); >=~150K decode IS KV-bandwidth-bound. Settles the 196K-collapse forensics (impl6: gradual decay, non-monotonic tail, no slot cliff) — bandwidth + fixed-cost mix, not eviction pathology. **Prod decision: keep f16 KV** (typical depths 4K-64K dominate; q8_0 costs -27% there). If a long-ctx profile ever matters, dedicated q8_0-KV instance (not co-resident with prod — needs its own ~20 GB/card).
Codified: decode verdicts require >=3 draws, medians (12K spec-lottery variance measured 30-78 t/s same engine).
Post-tune gauntlet (restart 07:20): 32K NEEDLE_OK 22.9s, 128K NEEDLE_OK 153.1s, CAT=0 — capstone stable.

## 18. LIGHTNING_INDEXER SHIPPED — long-ctx prefill +63% (lead, 07:25-07:47 UTC)
Scratch gate: control @140K prefill 712 -> INDEXER 1182.6 (+66%) NEEDLE_OK; -sm row = CRASH at load (dead lever, recorded). Quality gate @:8124 indexer-on: needles **32K/60K/128K ALL OK** (perf rows 1528/1626/1310 t/s, decode normal, no NaN). Deploy: unit +Environment=GGML_SYCL_LIGHTNING_INDEXER=1 (awk-script via scp — inline sed-append is pwsh-hostile; ENVCOUNT=3, proc env verified).
**Final prod (:8081, all stacks: ub2048+F16+graphs+T6a+35122+indexer):** 32K cold **1507.0** NEEDLE_OK decode 64.6 | 128K cold **1310.7 t/s** NEEDLE_OK wall **94.5s** (tonight's start: 448.6/270.7s) | CAT clean.
**Cumulative from 20:00-UTC baseline (ub512-F32):** 16K ~3.9x (385->1650+), 64K ~3.7x (293->1100+), **128K 4.2x (314->1310)**, 128K wall 270s->94s. Decode 128K: 37.9->43.9 (+ spec intact).
Rollback tiers: f32-in-tree | f16 | capstone | capstone+indexer (current) — unit backups chain in ~/b60eff/.

## 19. FINAL PROD PROFILE (indexed capstone, 07:44-07:52 UTC) — the landing point
| tokens | prefill t/s | tonight start (ub512-F32) | gain |
|---|---|---|---|
| 512 (warm) | ~1050-2000 band (wall 0.5s steady; graph warmup doubles cold row 1.1->0.5s) | — | — |
| 1K | 1610 | — | — |
| 2K | 1912 | — | — |
| 4K | **1947** | — | — |
| 8K | 1891 | — | — |
| 16K | ~1850 (wall 8.1s) | ~385 | **4.8x** |
| 32K | 1507 | 597.7 | 2.5x |
| 128K | **1310.7** NEEDLE_OK, wall 94.5s | 314 / 270s | **4.2x** |
Stack: ub2048 -> F16(XMX) -> per-device graphs (T6b) -> T6a sync-free MoE (MMID_SCHED=5) -> #35122 -> LIGHTNING_INDEXER. Decode 32K 64-69 w/ spec acc ~2.6-2.9; CAT clean; np1/393K intact.
**Structural ceiling analysis (why not 3000 for single requests):** single-card F16 pp2048 = 1664; two-card = 1912 (+15%) because layer-split executes SERIALLY across cards per request — the 2nd card adds capacity, not compute parallelism. Paths to true 2x: (a) tensor-parallel + P2P allreduce (upstream sm-tensor exists and qwen4exp passes NMSE, but host-staged allreduce halves decode — needs real P2P engine work, est 500-1500 LOC); (b) TWO single-card instances (each full model fits 19.3/24GB; each capped ~160K ctx by KV — doubles concurrent throughput, no per-request gain). Deployed-config prefill is at the layer-split frontier; peak measured 1947 t/s.
Open next-window items: DSpark spec-n-max ladder (needs scratch window), sm-tensor/P2P exploration (big), MS-R1 (awaiting board power).

## 20. FRONTIER SETTLED — why ~1950 is the llama.cpp ceiling and what 3000 would actually cost (auditor7 FEASIBILITY-TP.md + AUDIT-1 re-read, 03:00 UTC)
**Layer-split truth:** splits execute strictly serially (ggml-backend.cpp:2376-2468); SYCL cpy_tensor_async=NULL (:7657) forces host-staged boundary copies — but the bubble is <0.1% (8MB hidden state vs ~1.2 s compute). The real fact: layer-split = ~1.0x compute, capacity only. The previously-claimed "+15% from 2 cards" was a harness confound (llama-bench pp2048 = 4x ub512 passes vs prod 1x ub2048; ub512->2048 alone = +39-92%). Same-harness 2-card ~= 1-card. Our 1947 t/s peak is single-card F16-XMX kernel throughput, honestly measured.
**TP paths on SYCL:** -sm row = DEAD (supports_buft rejects; GGML_ABORT at ctx-init — tonight's L2 crash fully traced). -sm tensor = allreduce hook exists but host-staged by design (ggml-sycl.cpp:8506-8634, :8608-8610); upstream #35165 measured pp +6.2% / **decode HALVED** on 2x B70. Verdict: CONDITIONAL NO-GO — condition = R1 P2P micro-probe (5 min, queued in tonight's window) + R2 sm-tensor A/B datum. Even all-green: launch-bound regime + ~100 ARs/forward => est 2200-2700, NOT 3000.
**Where ~2600-3000 provably lives:** inferzero's closed-kit engine (docs-measured on THIS card+quant: Qwen4 UD-IQ4_XS pp4K 2,425->2,621 via int8 W8-repack XMX GEMMs + fused attention + 892->~400 launches). llama.cpp-side concept ports, ranked by evidence/LOC (AUDIT-1 §e): (1) **SYCL fused HC-mixer ops** DSV4_HC_PRE/_GATED (CUDA/CPU have them, SYCL doesn't — 160 mixers x ~11 unfused nodes fallback; CUDA-port value +9.7% B60 pp) — **PATCH LAUNCHED (impl9, feat/b60-hc)**; (2) int8/DPAS XMX GEMM family (>1000 LOC, the real 2.5K path); (3) MoE 9->6 launch folding. Zero-LOC alternative for throughput: dual single-card instances (~160K ctx each).

### MS-R1 memory-speed deep dive (lead, 03:20-03:45 EST —: push BW, monitor temps; 52 = field OC datum, 88 = pipe-dream)
**Diagnosis:** DMI (4x16GB LPDDR5, rank2, ECC None): **trained 5500 MT/s = 44 GB/s theoretical**; measured ~42 GB/s (first report; precision re-measure 42.68 = **97.0%**, §21) — **the vendor driver is NOT the limiter**. Clocks: ddrc aclk 916M / dficlk 687M (687x8=5496 ✓), 4 DDRC channels; devfreq CIXH3010:00 governor=performance already at its top OPP (that table is the interface clock, not DRAM rate — DRAM rate is MRC/firmware-trained). 52 GB/s needs ~6400 MT/s — proven reachable by another MS-R1 in the field (field datum).
**The knob is BIOS Setup, and only there:** efivarfs holds 43 standard vars, ZERO Setup/MRC/memory vars (config lives in raw SPI). Community (bios#5 reporter) changed MT/s 5500/4800/3200 via setup on factory + 0429 BIOS -> option exists (System Manager -> SOC Configuration per playbook convention). Firmware newer than ours (our: **1.0 factory 10/25/2025**): cix_flash_all2_MGP1WSB_20260429 and cixtech/bios 2026Q3 (RC2.3 = the GitHub release title; string embedded in the ms-r1_2026Q3.bin blob reads `2026Q3-W20261116`); 8533 string NOT found in cixtech/bios or edk2-platforms sources (training tables likely binary blobs / non-matching literals).
**Corruption landmine (bios#5 / MS-R1-Docs#31 / cix-linux-main#81):** 64GB units have OPEN silent-corruption reports — byte 18 of 64B line, one 1/512 address slice, low-nibble 2-4 bit flips, survives cache flush, ECC-unfixable (inline ECC -> SEA panic); reproduces on GENERIC kernels; one workaround class = CONFIG_CIX_DST off (driver maps RSVL pool onto normal RAM) + snd_hda_cix_ipbloq blacklist; our vendor 6.6.10 cmdline carries neither module -> lower exposure, unit-specific screening REQUIRED before any OC result is trusted.
**Push plan (ladder, gated):** physical session needed (HDMI+kb or IP-KVM; Del -> SOC Configuration): step 5500 -> 6400 (-> 7200/8533 if offered); per step: dmidecode verify rate, memtester+stress-ng screen, STREAM triad (1/big8/all12), temp log (fan=performance; acpitz zones passive 85C), canary bench delta. Any flip/panic -> back one step. Never blind-flash SPI without console fallback.
**Kernel-side squeeze at 5500 (no OC):** THP=always already on; HugePages=0 (marginal); small-core disable is a real dial per vendor playbook ("interconnect bandwidth of small cores is much lower" — matches our big-LITTLE taskset plan). 7.3.x CIX series (Armbian cix-7.3 patches, fork PRs) carries NO memory-speed fix (five-fix list = HDA/GPU-coherency/AER/NVMe/USB); "7.3.8 fixes" likely = stability backports, not BW. Upstream mainline 7.3.9 attempt exists in board history (R1.md) — files removed from ESP.
**Status:** impl10 running corruption screen -> bandwidth baseline -> canary matrix w/ temp logging; board models staged + hash-verified (Qwen4 UD-IQ4_XS = HF current; R9's 00001 shard is a stale HF rev — noted, prod unaffected, LAN sourcing of that file prohibited).

## 21. 6400 MT/s ACHIEVED — full BIOS RE path, config-only OC (2026-12-19 03:30-04:40 EST)
**Goal:** memory speed push (5500 stock=44GB/s theo, 42 actual; field datum: another MS-R1 stable 52GB/s @6400 w/ extra heatsink; V100 bifurcation hang = bonus item, parked).
**Path taken (no display, no keyboard, headless throughout):**
1. Vendor kernel exposes NO SPI/MTD → BIOS writes must go through UEFI. Found official update flow (MS-R1-Docs#11): FAT32 + FlashUpdate.efi -f bin via built-in UEFI shell → realized boot0002 shell + ESP `startup.nsh` autoexec = fully headless automation (proved: 3 boot cycles).
2. **HeyMeco/edk2-cix-sky1** (open Sky1 EDK2, ships full FlashUpdate SOURCE + README spec of CIX's container) → CI artifact = open FlashUpdate v2.00 efi (read-back-verify, refuses bad writes; writes via same CIX_FW_UPDATE_PROTOCOL in vendor FW).
3. `-i`: live flash map: header@0x100000, 8 entries (BL1@0x188000 keys fb3f60e4 chain-B, BL2 FIP@0x288000, NVRAM@0x380000, **memconfig@0x3F8000 len0x380**, pmcfg, se_cfg, UEFI@0x3FE000 2MB). FW = Beta2-W43M251025052445N (factory). NOR driver present → `-dump` 8MiB FULL BACKUP (X1: r1-spi-backup.bin md5 8f5ac387 + board copy EFI/UPD/).
4. `-r 3` → live MemConfig.bin (896B). Fully decoded via repo `MGP1WSB/mem_config/*.h` (MGP1WSB=MS-R1): QuickConfig(0x20, holds FEAT DJB-hash) + CDCB header + block table (guid/offset) + blocks, cks=~sum(byte-zeroed). 14 blocks ALL checksum-VERIFIED live. Blocks: BSET(BIOS-setup mirror: MemFreq=FFFF=AUTO), CONF×4(width/rank variants x16r1/x16r2/x8r2/x8r2, all 16Gb: **MaxFreq u16=0x0ABE=2750MHz** ← THE ceiling; ChMask0F/LPDDR5/rank2 match DMI — NOT "DMI-exact": DMI's 32-bit-width/64GB fields don't reconcile with memconfig's x16/16Gb, soldered-LPDDR5 DMI fields unreliable; 64-bit BW math corroborated by measured 97% STREAM), FEAT, BCL5×2(LPDDR5 bus/ODT: **entries already 0x0C80=3200** rank1+rank2 ✓), PADC×2(3200 pad profiles present ✓), DQMP, TLDF, TNOP.
5. **Patch: 12 bytes** (4×CONF MaxFreq 0x0ABE→0x0C80 + 4×block cks; FEAT untouched → FeatHash stays valid; vendor 0429 package diff also confirmed = its memconfig is a template, live has board training → patched from LIVE). Re-verified 15/15 offline.
6. Apply via `FU.efi -mem mem6400.bin` (official raw-entry path, 4KiB sector, read-back verify) through shell startup.nsh w/ deadman design. Lesson: BootOrder change bypassed by fastboot; BootNext one-shot works; **dmpstore BootNext re-arm FAILED** (even w/ 8be4df61 GUID — this shell's dmpstore can't write firmware globals) → deadman demoted, rollback = OS-side BootNext 2-boot (proven ×5).
7. **RESULT: `Configured Memory Speed: 6400 MT/s` all channels, first boot.** SE trained clean. 44→51.2 GB/s theo (+16.4%).
**Validation (impl10 — PASSED):** STREAM big8 **44.22 GB/s** (+3.6% vs 42.68@5500, same OpenMP triad; not interface-clamped: dficlk re-trained 687.5→**800 MHz**, aclk→1067); memtester 4G ×2 clean; 12-min sustained combined soak = **0 errors, peak 49 °C (gate 75), zero throttle events, 2.6 GHz held**; dmesg clean. Artifacts archived in `MS-R1/firmware/post-oc/` (dated dmidecode 6400 + clk_summary + BENCH1.txt). 2B bench: pp512 83.2 / decode 20.9 t/s (no same-config 5500 baseline — matrix supplies 1B-KleidiOFF delta). Full 8-config matrix in flight. Rollback kit on ESP: FU.efi + memlive.bin (+ backup.bin full SPI) — instability = 2 remote boots.
**Kit on board:** /boot/efi/EFI/UPD/ (FU.efi open tool, memlive/mem6400, vendor 0429 pkg, 8MB backup) — do NOT delete; X1 keeps r1-spi-backup.bin + FLASH-SPEC.md (container spec + commands) + cixfw/MemConfig headers + FlashUpdate-open.c.
**BIOS version update (0429 pkg via `-s... 7`):** NOT done — UEFI-only update available anytime now (surgical path known); no evidence needed for OC; hold unless stability demands. V100/PCIe hang: parked for kernel-side follow-up (AER storm #103, x2 strap patch). RC-mapping of the physical x16/OCuLink port is OPEN: pcie-bifurcation.md says PRC0(x8) absent on this SKU with no x8 connector brought out — contradicted by the V100 being attached to the "x8" OCuLink; the V100 retest itself must pin the real RC (audit flag 7, 2026-12-19).

## 22. B60 SEALED — final config, final sweeps, P2P answer, push state (08:00-08:20 UTC)
**T7 knob sweep (control-paired, indexer baseline):** K1 -b 4096/ub 2048 survives (b>ub OK) but prefill = noise; K2 ASYNC_MEM_OP confirmed default-ON (no-op); K3 DEV2DEV=1 (L0) neutral. **No knob beats control.** K4 spec n-max 10 decode "+49%" at 12K = half lottery — PROTOCOL-CHECK on prod (>=3 draws): n7 med 62.2 vs n10 66.1/65.8 @32K = **real +5-6%, kept** (unit now n-max 10). Indexer warm-32K prefill rows ~1828.
**P2P/TENSOR SPLIT (impl8 R1/R2):** direct cross-card USM copy 13.0-13.3 GB/s both ways vs 5.5 host-staged (2.4x) — **P2P exists but PCIe-class, no fast interconnect**; -sm tensor aborts at common_fit_params (not implemented for SPLIT_MODE_TENSOR). TP door CLOSED for this rig: NO-GO final, both conditionals measured.
**HC FUSION GHOST EXORCISED (impl9):** SYCL fused HC ops **already exist and are LIVE** in prod (ggml-sycl/dsv4-hc.cpp 338 LOC, #26568+#29132 ancestors, runtime "fused DSV4 HC pre/comb/post enabled", 634x in pp2048). AUDIT-1's "+9.7% CUDA-port gap" was inferzero's own kernels misattributed as a llama.cpp gap (earlier audits grep'd nonexistent ggml/src/sycl/). No work needed; int8/DPAS family remains the only real engine gap (>1000 LOC — explicitly deferred by the 2026-12 gear-switch).
**FINAL PRODUCTION CONFIG (validated, gauntlet green 08:13:32K NEEDLE_OK 18.7s wall / 128K OK 97.1s, CAT=0):** build-f16-t6a @ feat/b60-cap tip c897a7270; ExecStart spec n-max **10** (n-min 3 adaptive suffix); env GRAPH=1 + MMID_SCHED=5 + LIGHTNING_INDEXER=1; ub/b 2048; -c 393216 np1. Warm: 32K pp ~1830. Peak measured 1947 (4K).
**PUSH STATE:** all engine work export-ready: 13 patches (79513e8fb..feat/b60-cap) + 10 (review-hardening) at R9 ~/b60eff/push/ + mirrored docs/b60\push\ (23.patch + tip hashes). **Blocked on credentials:** R9 has no GitHub auth (git@ = permission denied, no gh, origin=upstream which we never push to). NEEDED FROM: fork URL + deploy key (or fine-grained token) -> push = 3 commands.
> **CORRECTION (auditor-b60, same day, `ls-remote`-verified):** superseded minutes after this line was written — **the push happened from X1**: fork https://github.com/Yonneh0/llamap.cpp live with `feat/b60-cap=c897a7270` (= prod tip, patch series reproduces it byte-exact), `feat/b60-eff=bea2fad7d`, `review-hardening=fb18d220`, `master=a9f1d81`, `docs-um780=8c0c0a61` + all tags; full evidence `PUSH-MANIFEST.md`. Only true residual gap: pushing FROM R9 itself (no auth there). B60 = fully shipped.
**PIVOT ORDER (03:05 EST):** after B60 tested/perfected/pushed -> optimize MS-R1 "beyond measure" (board ONLINE, V100 attempt failed, stays CPU-only). B60 = sealed pending push creds; MS-R1 recon launched (impl6 phase 1).

---

## Addendum 2026-12-22 (supersedes items 4-6 of the flash section above)

Two claims in this report were correct for the December state and are now wrong for the live board:

- "-r 3 -> live MemConfig.bin (896B)" -- the live type-3 entry is **976 B / 16 blocks** after the
  E6 factory `-f` restore (third BCL5 @0x230, third PADC @0x280; DQMP -> 0x2B0, TLDF -> 0x360,
  TNOP -> 0x3B0). `BlockCount` is u8 at header+0x0E, `TotalSize` u16 at header+0x32, and table
  Offsets are relative to the CDCB header (abs = 0x20 + Offset). The 896 B / 14-block decode below
  stays valid as the December state, not as the current layout.
- "Apply via FU.efi -mem mem6400.bin ... read-back verify" -- the 896-byte image is silently ignored
  by the SE (written, reported `update success`, not adopted), and the FlashUpdate `0312` build
  cannot read this board's flash at all (`status unsupported`). 6400 was restored on 2026-12-22 with
  FlashUpdate-Q3.efi against a freshly read 976-byte image, proven by byte-exact read-back.
  See firmware/APPLY-ONE-SHOT-UEFI-SHELL.md and firmware/FLASH-HISTORY.md section 8.

The decoded field locations and the MaxFreq 0x0ABE -> 0x0C80 patch itself were correct and still are.
