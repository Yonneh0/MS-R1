> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# STRATA-PORTABILITY.md — deep portability analysis of github.com/Niko1221/Strata against the MS-R1 llama.cpp stack

Date: 2026-12-19. Author: `strata-src` (delegated read-only analysis). Source tree: `C:\Projects\strata-src` (shallow clone, depth 200, HEAD `1503ce9f`, 2026-12-19). Comparison tree: `C:\Projects\llama.cpp` at `8c0c0a61` (2026-12-18), our build-b1 base.

**Tag legend.** `READ-VERIFIED` = read in the cloned trees on 2026-12-19, cited file:line. `INFERRED` = reasoning about the MS-R1 regime (CIX CP8180, 8×Cortex-A720 + 4×Cortex-A520, CPU-only, Qwen4-35B-A3B UD-IQ4_XS, measured 11–15 t/s decode, t8 best, n3 > n7, workload-shaped acceptance); not measured on our hardware.

**Scope.** Read-only. No board, no SSH, no model runs, no commits. One output file (this one).

---

## 0. Tree identity — the "llama.cpp-derived" premise from the prior sweep is WRONG

`READ-VERIFIED`. Strata is **not a llama.cpp fork**. It shares no git history with llama.cpp. It is an independent C++ engine (own quantizers `q4lite`/`quant`, own kernels, own spec-decode stack, own Python server) that *vendors small frozen fragments* of llama.cpp:

| Fragment | What it is | Used for |
|---|---|---|
| `engine/third_party/strata-ggml` | trimmed ggml-base + ggml-cpu, pinned at `3cf03257f219afbe7334045ff7c6a06ac68c627d`, **Sun Sep 20 2026** (`engine/third_party/ggml/VERSION.txt`, `strata-ggml/UPSTREAM.md:9`) | oracle tests only, plus the *legacy* CPU expert pool of a `-DSTRATA_OWN_CPU_QUANT=OFF` build — "A release engine builds none of it" (`strata-ggml/UPSTREAM.md:3-4`) |
| `engine/third_party/strata-gguf-py` | gguf-py + HF converter, frozen at the same pin | model pack tooling (`strata-gguf-py/UPSTREAM.md:1-11`) |
| `engine/third_party/stb` | stb_image copy | picture reading (`stb/UPSTREAM.md:4-5`) |

`docs/HOW_IT_WORKS.md:67` states it: "Built with parts of llama.cpp / ggml (MIT). Ideas from …". The engine itself is the "own-stack" rewrite (`strata-ggml/UPSTREAM.md:16`: "Phase 2 of the own-stack plan replaces gguf-py with Strata's own reader/writer").

**Divergence age (git log comparison, as requested).**
- Strata's vendored ggml pin `3cf03257` (2026-09-20) vs our master `8c0c0a61` (2026-12-18): **2079 commits / ~3 months apart** (`git rev-list --count 3cf03257..HEAD` in `C:\Projects\llama.cpp` = 2079). `READ-VERIFIED`.
- Strata repo itself is young and very active: 200 commits span 2026-12-04 → 2026-12-19 (~13/day; oldest visible commit `4b13772d` "Release stamp 0.2.26", 2026-12-04; HEAD `1503ce9f` is dated today). Product 0.2.35 / engine 0.1.85 (`AGENTS.md`). `READ-VERIFIED`.
- **Strata cannot run on MS-R1 at all**: `BACKEND_MATRIX["cpu"] = ("macos-arm64", "macos-x86_64", "windows-x86_64", "linux-x86_64")` — no `linux-aarch64` (`terminal/strata_control/targets.py:25-31`); aarch64 is CUDA-only via DGX Spark, and that row says "No HIP, SYCL or CPU engine … for arm64 Linux" (`tools/packaging/ENGINE-COMPONENT.md:111`). `READ-VERIFIED`.

**Consequence for this analysis.** "Backport to llama.cpp master" cannot mean cherry-picking patches from a shared tree — there is none. It means **re-implementing policies/algorithms in llama.cpp's architecture**, and every Strata number (tok/s, GB/s, %) was measured on x86 desktops with RTX/RX/Arc/Mac GPUs in a GPU-attached tier layout. There is **zero ARM big.LITTLE CPU-only measurement anywhere in the repo** (searched). Their own docs enforce re-measurement: "any split must be re-measured here, not copied" (`docs/A770_SPEED_SPEC.md:200-203`); "Change a default only where you measured it faster" (`AGENTS.md`). A stale fork's numbers don't transfer — here it's worse than stale: a *different codebase on different hardware*.

Also note the architectural mismatch that makes code-level porting impossible for the CPU pool: Strata's expert pool is a **spin-worker, epoch-tagged claim pool** (flat batch, `head` = `epoch|njobs|index`, CAS claims, park/sleep protocol — `engine/include/strata/kernels/cpu/pool.hpp:8-27, 386-396`), while llama.cpp CPU is a **barrier-synchronized ggml-cpu threadpool** over a static graph. The policies transfer; the machinery does not.

---

## 1. Master table

R3 was not in the deepening list; the seven items below are R1, R2, R4, R5, R6, R7, R8.

| ID | Strata feature (primary cite) | What llama.cpp master already has | Verdict for MS-R1 | GPU-assuming? | Expected effect on our regime | Risk | Effort |
|----|----|----|----|----|----|----|----|
| **R1** | Pool-worker count policy: cap 32, core reserve, hybrid P+E/2 rule, cgroup-quota clamp, warn-never-force — `pool_plan.hpp:28, 99-120, 126-146`; wiring `pool.cpp:883-884, 928-944, 1044-1052` | x86-only P-core counting `common.cpp:186-221` ("efficiency cores harm lockstep threading" `:193`); aarch64 default = **all** physical cores `common.cpp:92-108, 248`; `-t` manual `arg.cpp:1508` | **PORT (policy)**: ARM branch in `common_cpu_get_num_math()` | No (policy) | Our t8-best = P-cores-only; llama.cpp defaults to 12 incl. 4×A520 — INFERRED several % | Low (user-overridable) | M |
| **R6** | Host-thread pinning; measured **1.35×** (36.32→26.9 GB/s) from unpinned spinning host — `pool.hpp:150-176`; `HostCore First/Last/Sibling` `pool.hpp:112-123`; aux-thread placement `aux_cpus.hpp:6-7, 245-254, 318-349` | Nothing pins the main thread; `--poll` busy-wait knob `arg.cpp:1565`; pool threads get `--cpu-mask` `ggml-cpu.c:2800-2827` | **Partial port via R1** (host-core reservation); standalone flag optional | No | INFERRED 0–10% (their 1.35× is x86 6-core + GPU doorbell spin; our main thread does sampling/HTTP, less spin-heavy) | Low-Med (single-core main could bottleneck) | S-M |
| **R7** | `sched_getaffinity` ∩ sysfs topology ∩ `cpu_capacity` ∩ hybrid-PMU lists ∩ cgroup quota → one worker per physical core, P-first — `pool.cpp:475-647, 301-339`; `--pool-cores` override `pool_plan.hpp:183-282` | `--cpu-mask`/`--cpu-range` manual only `arg.cpp:1528-1586`; mask-bits warning `common.cpp:327-329`; **no auto topology derivation, no cgroup quota** (grep of C sources) | **PORT**: auto-derive worker mask from topology ∩ affinity ∩ quota; honor taskset/cgroup | No | Makes "t8 best" reproducible: threads land on the 8 A720s and stay there under taskset/cgroup | Med (misclassification silently degrades; Strata's own bug history `pool.cpp:476-479, 563-568`) | M |
| **R8** | `--spec-min-p` per-step draft-probability gate — `window_rule.hpp:25, 131-133`; cumulative-tau variant `:111-115, 121-130` | **Already present**: `--spec-draft-p-min` `arg.cpp:4289` (gate `speculative.cpp:447-453`), `--spec-draft-adaptive` EMA width `arg.cpp:4305` (`speculative.cpp:197-219`), DSpark nextn-confidence gate `speculative.cpp:1636-1640` | **NO PORT — tune existing flags.** Only new fragment: draft-prob-driven *verify-window* sizing | No | n3>n7 + workload-shaped acceptance: adaptive EMA covers most of it; p_min trims bad drafts | Low — Strata's own calibrated gate was *removed* as 2.7–4.9% slower (`window_rule.hpp:154`) | S |
| **R2** | MoE-aware spec cost model (73 lines): `step_ms` = dense·ratio[n] + (1−hit)·miss_ms·U(n)·(1+extra·(n/U−1)) + sync + k·draft_ms; `choose()` with min-gain off-switch; per-position EMA learning — `controller.cpp:8-18, 36-55, 57-71` | **No cost model.** Static `--spec-draft-n-max/n-min` `arg.cpp:4222, 4232`; acceptance EMA only `speculative.cpp:197-219`; per-pos acceptance stats already tracked `speculative.cpp:195, 224-226` | **PORT** (2nd candidate): cost model + min-gain, calibrated on our box | No (their calibration data is x86+GPU; the model shape is hardware-agnostic) | Automates depth per workload — directly targets our workload-shaped acceptance; n3>n7 becomes emergent | Med (miscalibration picks wrong depth; bounded by min-gain + static fallback) | M |
| **R4** | VRAM-resident expert tier: slot arena + residency table + frequency profile + adaptive swap tier — `expert_cache.hpp:1-22, 57-66`; auto budget `auto_cache.hpp:23-56` | No analogue; only the static `--n-cpu-moe` split `arg.cpp:2754` | **NO PORT — GPU-world cargo cult.** CPU-only: every expert is already resident; no tier, no swaps, no hit rate | **Yes** (VRAM, `cudaMemGetInfo`/NVML sizing `expert_cache.hpp:75-81`) | None on CP8180 (UD-IQ4_XS ~20 GB fits RAM) | N/A | N/A |
| **R5** | KV ladder fp16→int8/fp8→q4_0→**k8v4** (INT8 K exact scores + rotated Q4_0 V, 816 B/cell) + host-authoritative KV streaming — `ink_kv_rule.hpp:4-9`; `kv_stream.hpp:44-48`; `layer.cpp:1790-1797`; bytes table `kvq4_report.py:15` | **Ladder already present**: `-ctk`/`-ctv` with q8_0/q4_0/tq1_0/tq2_0 `arg.cpp:2433`; `GGML_TYPE_TQ1_0=34, TQ2_0=35` (`ggml.h`); draft KV types `arg.cpp:4172, 4185` | **NO PORT.** k8v4 ≈ `-ctk q8_0 -ctv q4_0`, already expressible. Optionally adopt their KL-vs-fp16 quality-gate method | Streaming half is GPU-centric (VRAM page residency + clock eviction, `kv_stream.hpp:1-20`) | KV is not the decode bottleneck at 11–15 t/s (MoE expert reads dominate); Strata's own `--kv q4_0` measured *neutral* (`A770_SPEED_SPEC.md:266-269`) | Low | S |

---

## 2. Item detail

### R1 — CPU pool worker-count policy (`pool_plan.hpp`)

**Strata side (READ-VERIFIED).** `engine/include/strata/kernels/cpu/pool_plan.hpp` is a pure-function policy (no OS calls, unit-tested on mock topologies, `pool_plan.hpp:1-3, 76-123`):
- `n = local_cores − 1` (host gets the first core) `:95`;
- reserve one more core when the CPU has ≥16 usable cores (`kPoolReserveFrom=16`, `kPoolReserve=1`) `:31-32, 99-102`;
- hybrid rule **only when E-cores outnumber P-cores**: `h = p_cores − 1 + e_cores/2` `:103-109` (measured: i9-14900KF 8P+16E → 15 workers 165/116 tok/s vs 106/84 on all 23; Core Ultra 7 265 8P+12E → 12–16 workers +12.6% over 19, 24 workers −44%) `:41-43`;
- cgroup `cpu.max` quota clamp `:110-116` (from `container_cpu_quota()`, `pool.cpp:301-315` + `cgroup_cpu.hpp`);
- hard cap `kPoolWorkersCap = 32` — "past this the layer barrier costs more than the extra cores read" `:26-28, 117-120`;
- rationale block `:5-14`: spin-waiting workers without their own core steal cycles ("~256 workers, speed collapsed" on a 256-thread machine); kernel is DRAM-bound; 2-socket workers read across the interconnect (35 slower than 17–18, bench #674/#707);
- configured counts always run, with a plain-language warning, never forced `:16-17, 126-146`; wiring + warning at `pool.cpp:1044-1052`.
Corroborating measurements in `docs/DETAILS.md` (community table): "20-core CPU; 32-core EPYC — 24 workers decoded 44% slower than the default; 63 workers 35% slower"; "2× Xeon Gold 6226 … Default (11 workers) 52.6 tok/s, 22 workers 50.3 (lower)".

**llama.cpp side (READ-VERIFIED).** `common_cpu_get_num_math()` (`common/common.cpp:206-249`) does P-core filtering **only on x86_64 Linux**: CPUID hybrid bit `:172-176`, then pin-walks every CPU and counts those *not* running on an efficiency core, skipping SMT siblings `:186-199` — with the comment "efficiency cores harm lockstep threading" `:193`. On aarch64 the whole branch is compiled out (`:207` guard) and the default falls through to `common_cpu_get_num_physical_cores()` = thread_siblings enumeration `:92-108, 248` → **on CP8180 that is 12, i.e. all cores including the 4 A520s**. No reserve, no cap, no cgroup awareness (grep for `cgroup`/`cpu.max` in C sources: no hits).

**Backport sketch (function-level).**
1. `common.cpp`: add an aarch64-Linux branch to `common_cpu_get_num_math()`: read `/sys/devices/system/cpu/cpuN/cpu_capacity` (exists under EAS; Strata uses exactly this, `pool.cpp:490-499`) and count cores with `cap*10 >= max_cap*9` (Strata's fallback rule, `pool_plan.hpp:64`); intersect with `sched_getaffinity(0)` (taskset respect); clamp by cgroup `cpu.max` (port `cgroup_cpu.hpp` + `container_cpu_quota()`, `pool.cpp:301-315`).
2. Do **not** copy Strata's E>P formula verbatim: on CP8180 (8P+4E) it does not fire and would yield 11 workers + host = 12 threads. Our measured **t8-best** corresponds to Strata's `PoolAffinity::PCores` mode instead (`pool.cpp:934`: `p_cores − 1` = 7 workers + host = 8 threads on P-cores; Linux ordering P-first at `pool.cpp:619-644`). The portable principle is "exclude E-cores from the DRAM-bound lockstep pool" — which llama.cpp's own x86 code already asserts — calibrated by our t8 measurement, not by their formula.
3. Print the chosen count + reason at startup (Strata's `plan_limit`/`placement_line` pattern, `pool.hpp:219-226`).

**GPU dependence:** none — this is pure CPU policy. **Expected effect (INFERRED):** llama.cpp today spreads 12 barrier-synchronized threads over 8 fast + 4 slow cores; the A520s are the stragglers of every graph barrier. Moving to 8 pinned A720 threads should reproduce our measured t8 optimum automatically and help every user of the build. **Risk:** low — it changes a default only; `-t`/`--cpu-mask` still override; Strata's warn-never-force philosophy (`pool_plan.hpp:16-17`) is the right template. **Effort: M** (topology detection + quota + tests; no kernel work).

### R6 — host-thread pinning, the "1.35× bandwidth theft" claim

**Strata side (READ-VERIFIED).** `pool.hpp:150-158`: "THE RESERVATION IS A FICTION UNLESS THE HOST IS ACTUALLY PUT THERE" — measured: pool at **36.32 GB/s** with 5 workers and nothing else running, **26.9 GB/s inside the host loop** where "the unpinned spinning host is free to land on a worker's core or its SMT sibling. That 1.35x is not the kernel." Mechanism: `pin_current_thread(int core)` / `restore_thread_affinity()` `pool.hpp:164-176`, called by the host loop on entry/exit. Companion knobs: `HostCore::First|Last|Sibling` `pool.hpp:112-123` (`Last` exists because Windows sends GPU interrupts to the first logical processor, "~13 us in the ISR and a DPC"; `Sibling` puts the host on the first core's other hardware thread — applies to hybrids too). The host thread also *works* in the drain (`host_works`, `pool.hpp:197-209`: measured 33.7 GB/s where 5-workers+host should reach 36.8 — "the sixth core is being paid for and not used"). Sibling feature `--aux-cpus` (`aux_cpus.hpp:1-19`): measured on a 16-worker box — "while the adaptive tier was busy the host thread was preempted 5× as often and the per-layer wait for the host's flag was 60-155 us instead of 8"; `derive()` never gives an aux thread a core shared with a worker `:87-116`; `sweep()` catches foreign (CUDA-driver) threads over `/proc/self/task` `:245-254`; `place_off_host()`/`release_host_inheritors()` `:318-349`. `home_cpus.hpp:57-60` widens background copy/checkpoint threads to a recorded "home" mask instead of every CPU. DETAILS.md measured payoff of aux placement: solo decode 79.7/80.4 vs 72.1/72.4 tok/s, host-thread context switches 43.8k → 3.9k over ten minutes.

**llama.cpp side (READ-VERIFIED).** The main thread (decode loop, sampling, detokenize, HTTP in server mode) is never pinned. `--cpu-mask`/`--cpu-range` apply to the ggml threadpool (`ggml-cpu.c:2800-2827` `ggml_thread_apply_affinity`; batch and draft variants `arg.cpp:1572-1586, 4128-4165`). `--poll` `arg.cpp:1565` controls busy-wait vs sleep in the pool. No host-core reservation concept exists.

**Backport sketch.** In `common.cpp` after `postprocess_cpu_params()` (`:309-329`): if a cpu-mask is set and popcount(mask) ≥ n_threads+1, pin the main thread to the one CPU outside the worker mask (`pthread_setaffinity_np`), restore on shutdown; or add an explicit `--pin-host` flag. Strata's reversible `ThreadAffinity` save/restore (`pool.hpp:164-176`) is the right pattern for Windows CPU-sets vs hard affinity.

**GPU dependence:** the *mechanism* is CPU-only; the *measurement context* is GPU (the host spins on `cudaEventQuery` doorbells — `pool.hpp:112-113, 152-154`). **Expected effect (INFERRED):** our main thread does real work between barriers (sampling, detok, HTTP), so it contends less than Strata's doorbell spinner, but with 8 pinned workers + main + HTTP threads on 12 cores the contention is real; expect **0–10%**, not 1.35×. The 1.35× figure itself does not transfer (x86 6-core box, GPU doorbell). **Risk:** medium-low — a single-core-pinned main thread can bottleneck on long detokenize bursts or high tps; Strata's own `host_works` shows the host is better *in* the work than reserved away from it, and llama.cpp's main thread cannot join the ggml graph. **Effort: S-M.** Best delivered *inside* the R1 patch (host-core reservation is the natural companion of P-core sizing); as a standalone item it is not worth a PR on its own.

### R7 — `sched_getaffinity`-based pool sizing/placement

**Strata side (READ-VERIFIED).** Linux path of `detect_cpu_topology_impl()` (`pool.cpp:475-647`): reads the process's allowed CPUs via `detail::get_thread_affinity` (sched_getaffinity) `:525-529`; per-CPU sysfs `physical_package_id`/`core_id` `:480-489, 542-561`; `cpu_capacity` `:490-499`; Intel hybrid PMU cpulists `cpu_core/cpu_atom/cpu_lowpower` `:501-575` with a capacity fallback (<90% of max = E-core, `pool_plan.hpp:57-65`); emits **one worker CPU per physical core** (first allowed CPU of each SMT pair kept — issue #40 rationale `:476-479`), P-cores sorted first on hybrids `:602-617`; `fill_plan_fields()` adds package counts + cgroup quota `:210-278`; `pool_plan_input()` `:317-339` feeds `plan_pool_workers()`. `--pool-cores` explicit list with validation/warnings `pool_plan.hpp:183-282`, applied at `pool.cpp:887-902`. Worker pinning at thread spawn `pool.cpp:1056-1067`; startup placement line `pool.hpp:224-226, 288-326`.

**llama.cpp side (READ-VERIFIED).** Manual `--cpu-mask`/`--cpu-range` (+`-b` batch, +`-d` draft variants) `arg.cpp:1528-1586, 4084-4165`; warning when mask bits < thread count `common.cpp:327-329`; NUMA pinning exists in ggml-cpu (`ggml-cpu.c:2355-2393`) but is node-level, not core-placement-level. **No automatic derivation of a worker mask from topology, no E-core avoidance on ARM, no cgroup quota clamp** (READ-VERIFIED by grep).

**Backport sketch.** Same function as R1 step 1, plus placement: when `-t` equals the auto-derived P-core count and no explicit mask was given, pin threadpool thread *j* to the *j*-th P-core (Strata's `physical_cores()` ordering, `pool.cpp:649-651, 602-617`), via the existing `ggml_thread_apply_affinity` path (`ggml-cpu.c:2800-2827`) or `ggml_backend_cpu` thread setup. Keep `--cpu-mask` as an override that disables auto-placement (Strata's "recommend, never force" split: `pool_plan.hpp:16-17`).

**GPU dependence:** none. **Expected effect (INFERRED):** correctness/locality — guarantees the 8 compute threads sit on the 8 A720s (no drift onto A520s, no two threads on one core), and keeps working under `taskset`/cgroup limits (Strata's cgroup clamp exists because "a container limited to a few CPUs … still shows every core", `pool_plan.hpp:13-14`). Combined with R1 this is the concrete "make t8-best automatic" patch. **Risk:** medium — wrong P/E classification degrades silently; Strata's bug history is the caution list: SMT-sibling double-booking (#40, `pool.cpp:476-479`), TBM "favored" cores 1024-vs-1012 capacity starting a 1-worker pool (`:563-568`), Meteor Lake LP-E in a third list (#3262, `:567-568`). On ARM, `cpu_capacity` + MIDR should be cross-checked, and the startup line must print the placement so a wrong guess is visible. **Effort: M.**

### R8 — `--spec-min-p` gate

**Strata side (READ-VERIFIED).** `window_rule.hpp:25` (`spec_min_p`), gate at `:131-133`: extend the verify window `T` while `dprob[T-1] >= spec_min_p`, stop at the first weaker draft; minimum 1 draft. Cumulative variant `mtp_continue_draft()` `:111-115` (stop when `prod p_i < cum_tau`, `STRATA_MTP_CONF_TAU`, `:85-91`) and DFlash2's product-confidence `draft_conf` `:135-139`. Notable negative result, same file `:154`: "An opt-in calibrated DFlash2 window gate … was removed in 0.2.13: it measured 2.7-4.9% slower." Measured sweep (GPU regime, A770): `--spec-min-p 0.0` = 10.4/10.5/10.4 tok/s (acceptance ~52%), `0.5` = 12.2/12.0/11.7 (~68%), `0.7` = 11.8/11.4/11.6 (~93%) — "0.5 is best or tied, 0.0 clearly worse" (`A770_SPEED_SPEC.md:243-248`).

**llama.cpp side (READ-VERIFIED) — mostly already present.**
- `--spec-draft-p-min` / `--draft-p-min` `arg.cpp:4289`; semantics at `speculative.cpp:447-453`: "only collect very high-confidence draft tokens" — if the draft's top-1 probability < `p_min`, drafting for that sequence stops (same gate at `:898, :1391, :2384`; applicability check `:3510-3527`).
- `--spec-draft-adaptive` `arg.cpp:4305`: EMA of accepted drafts per round (`acc_len_ema = 0.75·ema + 0.25·v`, `speculative.cpp:202-208`), width = `clamp(round(ema + 1.5), max(n_min,1), n_max)` `:212-219` — explicitly labeled "backport of the seppia-style confidence-gated verify width" `:197` (our `patches/seppia` lineage).
- DSpark nextn-confidence gate: `llama_get_embeddings_nextn` < `p_min` → drop `speculative.cpp:1636-1640`.
- Per-position acceptance stats already recorded: `n_acc_tokens_per_pos` `speculative.cpp:195`; draft/accept timing `:224-226`.

**Difference that would remain (the only new fragment):** Strata sizes the **verify window** from the drafts' own probabilities *before* paying for verification (`window_rule.hpp:131-133`), whereas llama.cpp's `p_min` only stops draft *extension* (the drafted tokens are still verified) and its adaptive width reacts *after the fact* (EMA of observed acceptance). A patch could shrink the verify batch when draft probabilities are low. **Verdict: NO PORT — tune existing flags first** (`--spec-draft-p-min 0.5`, `--spec-draft-adaptive`), which is free. Strata's own history (calibrated gate removed, `window_rule.hpp:154`) and the GPU-regime sweep both say: low expected value, real regression risk. **Effort if pursued: S; recommended: S (tuning only).**

### R2 — MoE-aware speculative cost model (`controller.cpp`, 73 lines)

**Strata side (READ-VERIFIED).** The whole file is `engine/src/spec/controller.cpp` (exactly 73 lines):
- `CostModel::step_ms(k, mtp)` `:8-18`: `dense = dense_ms·dense_ratio[n−1]` (n = k+1 verified tokens); **MoE term** `cpu = (1−hit_rate)·cpu_all_miss_ms·u·(1 + extra_use_cost·(n/u − 1))` where `u = distinct_ratio[n−1]` = U(n), the number of *distinct* experts the n tokens route to (units of one token's 10 experts) — "each extra token routed to a missed expert adds a fraction of a read" `:11-12`; plus `sync_ms` and `draft = k·(mtp_draft_ms | lookup_draft_ms)`.
- `Controller::choose()` `:36-55`: candidates = lookup drafts at match-length-bucketed acceptances `lookup_q_ = {0.35, 0.6, 0.8, 0.92}` `:24` and MTP at per-position `mtp_p_` (prior 0.86/draft `:21-23`); picks max `E[accepted]/step_ms`; **min-gain off-switch**: if the best is < baseline·(1+min_gain), speculate nothing `:49-53`.
- `observe()` `:57-71`: per-position EMA updates `:62-66`; "everything drafted was accepted" pull-toward-deeper rule `:69-70` so the window can grow.
This is a *workload-shaped* depth controller: it turns spec decoding off when the draft doesn't pay, and sizes depth from measured per-hardware cost ratios.

**llama.cpp side (READ-VERIFIED).** No cost model anywhere: depth is static (`--spec-draft-n-max/n-min` `arg.cpp:4222, 4232`) or the acceptance-EMA width above; there is no "speculate nothing this round" decision and no notion that a verify round's cost grows with *distinct experts touched* rather than token count.

**Backport sketch (function-level).**
1. New `common/spec_cost.hpp`: port `CostModel` (the 73 lines translate nearly verbatim; they are plain doubles). CPU-only specialization: `hit_rate = 0` (no VRAM tier exists — R4), so the MoE term is `(1)·cpu_all_miss_ms·U(n)·(1+extra_use·(n/U(n)−1))`.
2. Calibration on CP8180 with UD-IQ4_XS: `dense_ms`/`dense_ratio[n]` from n=1..8 decode timings; `cpu_all_miss_ms` = single-token expert-read ms; `U(n)` from a routing trace (or analytically from the model's experts-per-layer and top-k — Qwen4-35B-A3B's shape) — Strata's tables are Flash-Next/x86-specific and must not be copied (`controller.cpp:21-24` priors are theirs).
3. Hook: in `common_speculative_impl` (the `draft()`/`refresh()` path, `speculative.cpp`), replace the static/EMA width choice with `choose()` over {none, lookup/ngram depth k, draft-model depth k} using measured `step_ms`; feed `observe()` from the existing `accept()` (`speculative.cpp:238`) and the already-tracked per-pos counters (`:195`). Keep `p_min` and `adaptive` as fallbacks; gate the whole thing behind a flag (Strata's own rule: new features opt-in, `AGENTS.md`).
**GPU dependence:** the model *shape* is hardware-agnostic; Strata's *numbers* are not (their `dense_ratio`/`distinct_ratio`/priors come from x86 boxes + GPU-attached hit rates). **Expected effect (INFERRED):** directly attacks our two facts — workload-shaped acceptance and n3>n7 — by making depth an output of measured cost instead of a hand-picked constant; the min-gain off-switch captures the "spec decoding doesn't pay on this workload" cases we currently handle by eye. Magnitude on CPU: the dense term usually dominates at small n, so expect a few % on mixed workloads and larger wins when the workload shifts mid-session. **Risk:** medium — miscalibration picks wrong depths; failure is bounded (min-gain floor, static fallback, EMA convergence), but calibration is per-model-per-hardware work. **Effort: M.**

### R4 — expert-cache budget

**Strata side (READ-VERIFIED).** `expert_cache.hpp:1-22` states the purpose: the CPU expert pool is the largest single cost — "663.6 MB of expert bytes per token at ~40 GB/s = 16.2 ms, on a token of ~53 ms … the CPU work is 96% exposed" — so hot experts move to **VRAM** and the GPU computes the hits. Sized against measurement: `h_expert` 0.6447 ten-fold leave-one-out vs 0.4864 compulsory-miss (`:11, 45-50`); profile file format + learned-profile save (#477, `:40-73`); `auto_cache.hpp:23-56`: auto slots = (free − reserve − 256 MiB late-alloc) / blob, capped by profile and model expert count; `device_free_bytes()` is `cudaMemGetInfo`/NVML/UMA (`expert_cache.hpp:75-81`). Adaptive swap tier, foresight swaps, KV-borrows-cache-slots (`foresight_swap.hpp`, `kv_grow_rules.hpp`) all hang off this VRAM tier.

**llama.cpp side (READ-VERIFIED).** No dynamic residency tier exists; the closest is the static `--n-cpu-moe`/`--cpu-moe` split (`arg.cpp:2747, 2754`), which is a GPU/CPU *partition*, not a cache.

**Verdict: GPU-world cargo cult for MS-R1.** On a CPU-only box every expert is already resident in RAM (UD-IQ4_XS ~20 GB fits the CP8180); there is no tier below RAM, nothing to evict, no hit rate to manage. The R2 cost model's `hit_rate` input degenerates to 0 there. The only transferable artifact is the *measurement methodology* (leave-one-out hit-rate scoring, `tools/routing_kfold.py`; profile-transfer test on a different prompt, `expert_cache.hpp:48-50`) — worth borrowing **only if** we ever build a RAM expert tier, which the memory numbers say we don't need. **Effort: N/A. Do not port.**

### R5 — KV k8v4 ladder

**Strata side (READ-VERIFIED).** Ladder `fp16 → int8/fp8 → q4_0 → k8v4` (`ink_kv_rule.hpp:4-9`); bytes/token for their 10 QSA layers × 2 KV heads × 256 dim: fp16 20480, int8 10560, fp8 10560, **k8v4 8160**, q4_0 5760 (`engine/tests/qwen4/kv/kvq4_report.py:15`); k8v4 = INT8 K (unrotated, "exact attention scores") + **rotated Q4_0 V** (Hadamard `fwht256`), 816 B/cell (`layer.hpp:372`; implementation `layer.cpp:996, 1201-1208, 1790-1797`; `kv_stream.hpp:44-48`). Rules: k8v8/k8v4 are **never auto-chosen**, opt-in only, "CUDA and CPU only" (`ink_kv_rule.hpp:8`); HIP/SYCL/Metal refuse them (`ink_hip_backend.hip.cpp:909`, `ink_sycl_backend.cpp:92`, `ink_metal_backend.mm:216`); the MTP drafter falls back to plain INT8 under k8v4 (`mtp.cpp:793-798`). The streaming half (`kv_stream.hpp:1-20`: authoritative KV in pinned host memory, VRAM page pool as residency map, clock eviction) is a GPU-PCIe design with no CPU-only meaning. Quality is gated by KL-vs-fp16 reports (`kvq4_report.py`).

**llama.cpp side (READ-VERIFIED).** The ladder already exists and is per-side: `--cache-type-k`/`--cache-type-v` (`arg.cpp:2433`+) with `f16/bf16/q8_0/q4_0/tq1_0/tq2_0` (`GGML_TYPE_TQ1_0=34, TQ2_0=35`, `ggml/include/ggml.h`); draft-model KV types `--spec-draft-type-k/-v` (`arg.cpp:4172, 4185`). Strata's asymmetric k8v4 is expressible today as `-ctk q8_0 -ctv q4_0` (or `tq2_0` for V).

**Verdict: NO PORT.** The format space is covered; the streaming half is GPU-world; and at our regime KV bandwidth is not the decode bottleneck — the MoE expert reads are (Strata's own accounting, `expert_cache.hpp:3-7`, and their measured `--kv q4_0` = *neutral*, `A770_SPEED_SPEC.md:266-269`). The one thing worth stealing is the **quality-gate method**: validate any `-ctv q4_0`/`tq2_0` experiment on CP8180 with a KL-against-fp16 report over a fixed prompt set before trusting it (their `kvq4_report.py` pattern). **Effort: S (methodology adoption only).**

---

## 3. Recommendation (3 paragraphs)

**Paragraph 1 — the two worth a real backport attempt.** (1) **R1+R7 as one patch: ARM big.LITTLE-aware thread sizing and placement.** This is the highest-value item because it converts a measured fact (t8-best on CP8180) into an automatic default: today llama.cpp's aarch64 path defaults to all 12 physical cores including the 4 A520s (`common.cpp:92-108, 248`), while its own x86 code already asserts that "efficiency cores harm lockstep threading" (`common.cpp:193`) — the logic simply never reaches ARM. Strata contributes a complete, unit-tested policy vocabulary to imitate (P-core-first ordering `pool.cpp:619-644`, `p_cores−1` worker rule `:934`, reserve/cap/quota clamps `pool_plan.hpp:99-120`, warn-never-force `:126-146`, sched_getaffinity ∩ sysfs ∩ cpu_capacity sizing `pool.cpp:475-647`, cgroup clamp `:301-315`), and the host-thread reservation (R6) rides along as the natural companion. Expected effect on our regime: several percent, INFERRED — it makes the measured optimum the default and keeps it correct under taskset/cgroup; risk is low because `-t`/`--cpu-mask` remain overrides and a startup placement line makes a wrong guess visible. (2) **R2: the MoE-aware speculative cost model with the min-gain off-switch.** This is the only genuinely *new algorithm* in the seven items — llama.cpp has probability gating (`--spec-draft-p-min`) and acceptance-EMA width (`--spec-draft-adaptive`) but no cost model, no "speculate nothing" decision, and no distinct-expert (U(n)) cost term. It targets our workload-shaped-acceptance and n3>n7 findings directly, and the 73-line `controller.cpp` ports nearly verbatim with `hit_rate=0` for CPU-only. Do the free tuning first (`--spec-draft-p-min 0.5 --spec-draft-adaptive`, zero code) — if that closes most of the gap, skip the port; if workload shifts still cost us, the controller is the attempt. Risk medium, bounded by min-gain + static fallback; calibration must be ours (CP8180 + UD-IQ4_XS), never Strata's tables.

**Paragraph 2 — the GPU-world cargo cult and the already-covered items.** R4 (VRAM expert tier, `expert_cache.hpp`) is pure GPU-world: on a CPU-only box every expert is resident, there is no tier to budget, and the auto-sizing reads `cudaMemGetInfo` — nothing to port, and the R2 model's hit-rate input degenerates to 0. R5 (KV k8v4 ladder) is already in our tree as `-ctk/-ctv q8_0/q4_0/tq1_0/tq2_0`; Strata's asymmetric K8V4 is just `-ctk q8_0 -ctv q4_0`, their streaming KV is a VRAM-residency-map design with no CPU meaning, and their own measurement found `--kv q4_0` neutral — borrow only their KL-quality-gate methodology. R8 (`--spec-min-p`) needs no port: `--spec-draft-p-min` + `--spec-draft-adaptive` + the DSpark nextn gate already cover it, and Strata's own history is a warning (their calibrated window gate was removed in 0.2.13 as 2.7–4.9% *slower*, `window_rule.hpp:154`; their 0.5-best sweep was a GPU regime, `A770_SPEED_SPEC.md:243-248`). R6 standalone is mostly subsumed by item 1 above; its headline 1.35× (36.32→26.9 GB/s, `pool.hpp:156-158`) was measured on an x86 6-core box whose host thread spun on GPU doorbells — our main thread does sampling/HTTP between barriers, so expect 0–10% (INFERRED), not 1.35×, and a single-core-pinned main thread carries its own bottleneck risk.

**Paragraph 3 — divergence caveat and execution order.** The prior sweep's "llama.cpp-derived" label is wrong (Section 0, READ-VERIFIED): Strata shares no history with llama.cpp, vendors only a ~3-month-stale trimmed ggml snapshot (pin `3cf03257`, 2026-09-20; our master `8c0c0a61`, 2026-12-18, is 2079 commits ahead) for oracle tests alone, and ships no CPU engine for linux-aarch64 at all (`targets.py:30`) — it cannot run on the CP8180. Every Strata number therefore arrives without our hardware in its measurement set, and their own docs demand re-measurement before any default changes (`A770_SPEED_SPEC.md:200-203`, `AGENTS.md`). Suggested order: **(a)** today, zero code — run `-t 8` pinned to the A720s (via `--cpu-range`) plus `--spec-draft-p-min 0.5 --spec-draft-adaptive` on the existing benchmark suite to validate both hypotheses against our 11–15 t/s baseline; **(b)** if (a) confirms, the R1+R7 policy patch as the first real backport attempt (M, low risk); **(c)** the R2 cost-model port only if (a) leaves visible workload-shaped variance (M, medium risk). All comparisons should use Strata's own controlled protocol — interleaved pairs, ms/round on a controlled token stream, std-dev thresholds (`A770_SPEED_SPEC.md:214-219`) — since single-side probes demonstrably mislead (their router microbench: "3.3× gave no end-to-end gain", `:217-218`).

---

## 4. Citation index (primary, all READ-VERIFIED 2026-12-19)

Strata (`C:\Projects\strata-src`): `engine/include/strata/kernels/cpu/pool_plan.hpp:5-17,26-32,41-43,57-65,76-123,126-146,183-282,336-349`; `engine/include/strata/kernels/cpu/pool.hpp:8-27,112-123,150-176,197-209,219-226,288-326,305-315,386-396`; `engine/src/kernels/cpu/pool.cpp:210-278,280-299,301-339,343-647,649-651,865-1068`; `engine/include/strata/platform/aux_cpus.hpp:1-19,87-116,227-231,245-254,318-349`; `engine/include/strata/platform/home_cpus.hpp:34-60`; `engine/src/spec/controller.cpp:8-18,20-25,27-34,36-55,57-71`; `engine/include/strata/spec/window_rule.hpp:25,85-115,117-141,154`; `engine/include/strata/core/expert_cache.hpp:1-22,40-81`; `engine/include/strata/core/auto_cache.hpp:1-56`; `engine/include/strata/core/ink_kv_rule.hpp:4-9,48-68`; `engine/include/strata/kernels/kv_stream.hpp:1-20,44-63`; `engine/include/strata/core/layer.hpp:372`; `engine/src/core/layer.cpp:996,1201-1208,1790-1797`; `engine/src/core/mtp.cpp:793-798`; `engine/tests/qwen4/kv/kvq4_report.py:15`; `engine/src/inkling2/hip/ink_hip_backend.hip.cpp:909`; `engine/src/inkling2/sycl/ink_sycl_backend.cpp:92`; `engine/src/inkling2/metal/ink_metal_backend.mm:216`; `terminal/strata_control/targets.py:25-31`; `tools/packaging/ENGINE-COMPONENT.md:29-30,111`; `engine/third_party/strata-ggml/UPSTREAM.md:3-4,9,16`; `engine/third_party/ggml/VERSION.txt`; `docs/HOW_IT_WORKS.md:67`; `docs/A770_SPEED_SPEC.md:200-203,214-219,243-248,260-269`; `docs/DETAILS.md` community table (workers/aux-cpus/Strix Halo rows); `AGENTS.md`.

llama.cpp (`C:\Projects\llama.cpp`, `8c0c0a61`): `common/common.cpp:82-108,120-151,172-199,206-249,309-329`; `common/arg.cpp:1508,1528-1586,1565,2433,2710,2747,2754,4084-4165,4172,4185,4222,4232,4289,4305`; `common/common.h:79,181-194,349-381,401-415`; `common/speculative.cpp:190-226,435-464,1636-1640,3510-3527`; `ggml/src/ggml-cpu/ggml-cpu.c:2355-2393,2800-2827`; `ggml/include/ggml.h` (`GGML_TYPE_Q4_0=2, TQ1_0=34, TQ2_0=35`).

## 5. Implementation record (2026-12-20, backport session)

### 5.1 What landed (forkgh `feat/strata-backport`, base `8c0c0a61a`, 8 commits, tip `249fd1f82`; exported as `patches/strata/series/0001..0008`; a 9th, `0009` = fork `ea4b00caf`, landed 2026-12-21 — §5.5)

| Commit | Content |
|---|---|
| `742e0d80c` | R1+R7+R6: pool policy in `common/common.cpp`/`common.h`/`arg.cpp` -- generic-Linux `common_cpu_get_num_math()` branch, auto-derived worker mask (topology intersect affinity, one CPU per physical core), `--pool-cores LIST`, `--pin-host {auto,on,off}` (main thread pinned off the worker mask), startup placement line, warn-never-force over-configuration |
| `1277ba732` | R5: `tools/py/kv_quality_gate.py` -- Strata `kvq4_report.py` methodology (fixed prompt set, agreement + logprob-delta vs reference, needle check, gate verdict), fresh stdlib-only implementation; Strata's numbers and thresholds NOT carried over (stated in-script) |
| `f5ef60bea` | R2: `common/spec_cost.{hpp,cpp}` + hooks in `common/speculative.cpp` -- `step_ms` cost model, `choose()` with min-gain off-switch (default 5%), per-position EMA + pull-toward-deeper; calibration via `LLAMA_SPEC_COST_*` env (required: DENSE_MS, CPU_ALL_MISS_MS, DRAFT_MS); uncalibrated -> passthrough (static/adaptive width stands); `hit_rate` fixed 0 (CPU-only, no VRAM tier); multi-seq observe() approximate, documented |
| `8eaa89309`, `73b6ffb44` | Board-build fixes: `COM_INF` macro name (not `COM_INFO`); fmt-only `COM_*` expands to a trailing-comma call; pwsh-5.1 ANSI-read mojibake neutralized to ASCII |
| `499cd86e8`, `73af05c87` | Classification fixes found by the board gate: Strata's binary P/E rule (cap < 90% of max = E) is invalid on this SoC; replaced with capacity-gap clustering (split where relative drop > 20%; pool = top segment); log-once for the placement line |
| `249fd1f82` | calibration note: `LLAMA_SPEC_COST_*` values must come from measurement on this SoC, not from Strata's hardware |

### 5.2 Board verification (r1, 2026-12-20)

- Build: clean, 0 errors -- gcc 12.2, `-DGGML_NATIVE=off -DGGML_CPU_ARM_ARCH=armv9-a+sve2+i8mm+bf16+fp16+fp16fml+dotprod+aes+sha2+sha3+sm4+rcpc+lse+crc+sb+ssbs+pauth` (explicit arch, never native detection); worktree `/root/b60/llama-strata` @ `73af05c87`, build dir `/root/b60/build-strata`.
- Hardware record: sysfs shows five distinct cpu_capacity values {1024, 984, 905, 866, 279} tracking cpuinfo_max_freq (~2.6/2.5/2.3/2.2/1.8 GHz): an 8-core big band spanning 2.2-2.6 GHz (four frequency points — the README's 8x A720 + 4x A520 cluster mapping holds, but the big band is not one frequency) plus a 4-core 1.8 GHz little tier. Gap clustering splits them at the single 866->279 cliff into the pool band (8 cores) and the excluded tier (4 cores). No MIDR "CPU part" in /proc/cpuinfo; no device-tree access; DMI product "MS-R1"/board "P1WSB" identify nothing. 12 CPUs, no SMT.
- Policy result (default invocation): pool = 8 workers on CPUs {0,1,6,7,8,9,10,11} (the 2.2-2.6 GHz band), main thread pinned to CPU 2 (1.8 GHz tier), placement line printed exactly once; `--pool-cores` and explicit `-t` honored; over-config warns, never forces.
- Correctness gate (<= 2 min, no perf numbers; **described here, raw transcript not archived**): MiniCPM5-1B `-ngl 0`, greedy seed 42 -- two runs byte-identical after log-strip (deterministic); generation healthy (thinking-model preamble consumed the 12-token budget -- expected for this model); no crash/assert. GPU untouched throughout (no probes, per the standing rule).
- NOT verified: R2 at runtime (env unset by default -> passthrough, by design); any ranking of placement variants. Throughput has now been measured, and came back neutral — §5.4.

### 5.3 Open items for the perf window (board window required)

- Arms: t4-top (4 workers on the 2.5-2.6 GHz tier only) vs t8-band (policy default) vs t12-all vs explicit `--pool-cores`; crossed with `--pin-host on/off`. The top-only vs mixed-band question is explicitly unresolved -- the policy chose top-band-by-cliff (the 866->279 gap is 241%, 27x the next-largest gap, so the partition is not threshold-sensitive), and the earlier t8-best measurement is consistent with it, but that measurement predates the tier discovery.
- R2: calibrate `LLAMA_SPEC_COST_*` on-board (dense_ms, cpu_all_miss_ms, draft_ms from measured primitives), then measure spec-decode gain vs static width. No gain expected uncalibrated -- that is the design, not a bug.
- R5: run `tools/py/kv_quality_gate.py` for any `-ctk/-ctv` arm (e.g. q8_0/q4_0) before its numbers enter a bench table.

### 5.4 First measured A/B (r1, 2026-12-21) — throughput-neutral, and that is the result

Harness `bench/strata-ab.sh` (on-board `/root/msr1/strata-ab/`, run as unit `strata-ab.service`).
Arms: base `8c0c0a61a` vs fork tip `249fd1f82`, built with the **identical** documented recipe
(`-DGGML_NATIVE=off` + explicit `GGML_CPU_ARM_ARCH`, gcc 12.2 — the b5 recipe from `bench/r1-build.sh`),
interleaved base→fork per pair. Command per arm: `llama-bench -m MiniCPM5-1B-Q4_K_M -ngl 0 -fa 1
-p 512 -n 128 -r 2 -t 8`. Board uptime 18 min, mali loaded with the thermal monitor running (41 °C, far
from the 75 °C warn, so the fan demand path was idle). Both arms built clean in ~4.5 min each and both
smoke-tested before any timing. Artifacts: `evidence/strata/strata-ab-20261221.tgz` (raw per-run tables
carry the `build: <sha>` line, which is how arm identity is verified rather than assumed).

| arm | pairs | pp512 base | pp512 fork | Δpp | tg128 base | tg128 fork | Δtg |
|---|---|---|---|---|---|---|---|
| plain (`-t 8`, default placement) | 3 | 171.38 | 171.59 | **+0.12 %** | 61.49 | 61.44 | **−0.09 %** |
| placement (`taskset -c 0-1,6-11`, A720 band only) | 2 | 171.23 | 171.49 | +0.16 % | 61.33 | 61.47 | +0.22 % |

**This is a null, not a win.** Within-arm run-to-run spread on the plain arm is pp 171.06–171.63 (0.33 %)
and tg 61.44–61.55 (0.18 %) — **both larger than the mean deltas**, so |Δ| < noise. Three consequences,
each stated only as strongly as the data allows:

1. **No throughput benefit is demonstrated for R1/R2/R5/R6/R7 on this box.** "Backported" means the code
   is present and builds; these numbers do not upgrade that to "faster", and no file may imply otherwise.
2. **Thread placement is not a pp/tg lever on this workload class.** Pinning to the A720 band moved base
   pp by −0.09 % (171.38 → 171.23) versus leaving it unpinned — indistinguishable. Against a measured
   ~43 GB/s fabric (`evidence/mali/clpeak-cpu-dram-bw-20261221.txt`) and a 1 B Q4 model, pp/tg is
   memory-bound, so *which* big core a worker lands on is second-order to *how much bandwidth* it gets.
   The per-core frequency spread that motivated R7 (2.2–2.6 GHz across the big band, §5.2) is real; its
   effect here is below measurement. This is the §9-style "within noise ⇒ not demonstrated" case the run
   sheet pre-registered, reached.
3. **This is not the run-sheet protocol.** No `bq` wrapper (so by `bench/README.md` these are not
   publishable-as-citable rows), no greedy-text identity sub-gate, D1/D2 not fixed first, 3+2 pairs
   instead of ≥5, one small model, no `-sm`/context sweep. It supports the claim "no measurable pp/tg
   change at pp512/tg128 on MiniCPM5-1B" and nothing broader.

What would actually move the question: a **spec-decode** arm, because R2 only engages there — dflash2
draft with `LLAMA_SPEC_COST_*` calibrated on-board (§5.3), plus D1 fixed first, since with the ratio
arrays zero-initialised `choose()` returns k=0 forever and a spec-decode A/B would silently measure two
identical code paths. And a long-context arm, where locality rather than frequency is the axis placement
policy could plausibly move.

### 5.5 The controller was unmeasurable, and why (2026-12-21, fork `ea4b00caf` = series `0009`)

§5.4 named D1 as a precondition. Writing the test for it found that the spec arm was **doubly**
blocked, and that the earlier A/B could not have measured R2 for a more basic reason: it ran
`llama-bench -p 512 -n 128` with no drafter, so the speculative path — where the entire cost model
lives — was never entered. Numbers from that run describe the placement work only.

Four defects, all found by `tests/test-spec-cost.cpp` (154 checks, red→green), none by hardware:

1. **Ratio arrays defaulted to 0.0, not 1.0.** `std::array` value-initialises; the header said
   "1.0 = flat". The ratios multiply their terms, so the minimal documented calibration
   (three anchors, ratios unset) priced a verify round at `sync_ms` alone = 0, making
   `base_rate = 1/0 = +inf`. No candidate can beat infinity, so a *fully calibrated* controller
   answered `k = 0` — "do not speculate" — on every round, forever.
2. **`calibrated_` rejected the models we run.** It required `dense_ms > 0` **and**
   `cpu_all_miss_ms > 0`, which is false for a dense model (no expert term) and for a pure-MoE
   isolation. What must hold is that the anchors are finite, non-negative, and price the baseline
   round strictly above zero, since every rate divides by it.
3. **`strtod` accepts `"nan"` and `"inf"`,** so a typo in `LLAMA_SPEC_COST_DENSE_MS=inf` claimed to
   be a calibration and poisoned the whole ratio table with NaN. Non-finite entries are dropped now,
   `choose()` re-prices its own baseline, and `consider()` skips unpriceable depths rather than
   comparing against NaN.
4. **The override was inline in `dflash2` only.** `ngram_mod`, `draft_simple`, `dflash` and
   `dspark` — every other spec type, including both that need no second model — silently ignored
   it. It is `common_speculative_impl::draft_depth()` now (cost model > adaptive > static
   `n_max`), asked by those five. `eagle3`, `mtp` and `lilicorr` are deliberately **not** wired:
   they size per-layer/anchor buffers from `params.n_max`, and rewiring that without a model to
   run them is an unverified edit (named TODO in the source).

Verified on X1: the test builds and passes (154/154, clang++ 20, `tests/test-spec-cost.cpp`
compiled from `common/spec_cost.cpp` alone — no model, no GPU, no backend); `speculative.cpp`
clean under `-fsyntax-only` against the in-tree headers. **Not** verified: the five wiring sites
at runtime. That needs the board.

**And the drafter choice decides whether the model can discriminate at all.** With
a scratch ngram-draft-cost probe (not committed) measured on X1: one ngram lookup = **4.7 µs/1000 = 4.7e-5 ms**
(best of 3, identical corpus each rep), against a MiniCPM5-1B decode step of ~16 ms. Drafting is
four orders of magnitude cheaper than verifying, so `step_ms(k) = 16 + k·4.7e-5` is flat, and
since expected-committed-tokens only grows with k, the controller's answer is `k_max` whenever
acceptance is non-zero and `0` when it is not. **For lookup drafting the cost model has nothing
to choose between** — the only real variable is acceptance, which the adaptive width already
estimates. A discriminating arm needs a drafter that costs real time: `draft-simple` with a draft
GGUF (then `DRAFT_MS` is a forward pass, ms-scale, and the min-gain switch starts biting).
`bench/spec-cost-calibrate.sh` measures both anchors and prints the ratio with that warning, so
this cannot be discovered after the fact again.

What that means for the next board window, in order: (1) `bench/spec-cost-calibrate.sh` →
`spec-cost.env`; (2) Arm 3 of `bench/strata-ab.sh` with `--spec-type ngram-mod`
`--spec-ngram-mod-n-min 1 --spec-ngram-mod-n-max 8` — note `n_min`/`n_max` **must** be set
explicitly, the shipped 48/64 defaults clamp against `SPEC_COST_K_MAX=16` and would pin every
round to one depth; (3) the run is only valid if `spec-cost:` lines appear — the arm gates on
that and refuses to record a pair without it. Expected honest outcome of (2): no regression, and
a demonstration that the controller no longer returns `k=0` unconditionally. Demonstrating that
it *chooses well* requires the draft-model arm — see §5.6, which settles the pairing offline.

### 5.6 The draft-model pairing is settled: `MiniCPM5-2B` can draft for `MiniCPM5-1B` (2026-12-21, no board)

`draft-simple` requires the draft and target to share a tokenizer, and I had been reporting that
pairing as an open question needing a download decision. It needed neither. `tools/gguf-meta.py`
(added here) parses GGUF KV metadata with the stdlib and compares the **ordered** token table, so
it answers the contract question in milliseconds on a machine with no build and no GPU:

```
target: arch=llama n_vocab=130560 tokens=05f92215f1b6ed7e   (MiniCPM5-1B-Q4_K_M)
draft : arch=llama n_vocab=130560 tokens=05f92215f1b6ed7e   (MiniCPM5-2B-Q4_K_M)
RESULT: COMPATIBLE for draft-simple
```

`D:\models\MiniCPM5-2B-Q4_K_M.gguf` is token-for-token identical to the board's target, same
order — so the discriminating arm (`DRAFT_MS` = a real forward pass, where the min-gain switch can
actually lose money) is runnable with what is already on disk. No download is required, and the
`ngram-mod` degeneracy of §5.5 is no longer the only arm available.

Negative control, because a verdict tool that only ever says "compatible" measures nothing:
`LFM3-1.7B → MiniCPM5-1B` reports `vocabulary size differs (130560 vs 128000)` and
`NOT usable as a draft for this target`, exit 1. Both FAIL branches fire.

One caveat that is *not* settled by the digest: `tokenizer.ggml.pre` differs across the family
(`llama-bpe` on 1B/2B, `minicpm5` on 15B). `pre` selects the BPE pre-tokenizer regex, which shapes
how text is chunked before merging. The draft only ever consumes tokens the target already
produced, so this should not affect `draft-simple`, but that is reasoning, not measurement — if
acceptance rates come back implausibly low on the board, this is the first thing to check.

Measured target facts worth having on one line: 24 blocks, ctx 131072, embedding 1536, vocab
130560, `tokenizer.ggml.model = gpt2`, `add_bos_token = 0`.

The tool's first version had a bug worth recording: GGUF type id 4 is `UINT32`, and I read it as
`i16`, so every `*.block_count` under-consumed 2 bytes and the next key decoded as
`unknown GGUF type 2730801346`. Off-by-two in a length-prefixed format does not fail loudly, it
fails by describing the wrong field. The enum order and that failure mode are now a comment in
the source.

### 5.7 The exported series is verified to reproduce the branch (2026-12-21, no board)

`patches/strata/series/0001..0009` are the deliverable, so they were checked as deliverables instead
of trusted as exports:

```
git clone --shared --no-checkout C:/Projects/llama/llama.cpp <tmp>
git checkout -B verify 8c0c0a61a
git am patches/strata/series/00*.patch     # 9 x "Applying:", no rejects, no fuzz
git diff ea4b00caf..HEAD                   # EMPTY
clang++ -std=c++17 tests/test-spec-cost.cpp common/spec_cost.cpp -o t && ./t
                                           # all 154 checks passed
```

Applied to the declared base, the series yields a tree identical to the fork's real tip, and the
test shipped inside `0009` compiles and passes from that rebuilt tree. A reviewer holding only the
patch files and an upstream checkout ends up with the same code, which is the property that makes
them worth exporting at all.

That run also caught me reporting a false success, which is the more useful note here. The first
attempt piped `git am` through `tail`, so the exit code PowerShell reported belonged to `tail`: it
said success while `git am` had never run, and the clone was still parked on the base commit with
zero commits over it. An exit code behind a pipeline is the last stage's, not the interesting one's.
Anything that decides a claim now gets its output redirected to a file and its status taken from the
process itself — which is what produced the lines above.
