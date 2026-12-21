# Perf-window run sheet — Strata A/B + staged bq assets

**Status: the driver lane has the box. This sheet waits.** It is written so it can be handed
over as one block the moment a window is posted.

**Ban status:** the bench ban was retracted 2026-12-20 (`bench/README.md:76` — the
"mushroom fueled hallucination trip order" traced entirely to our own commits cross-citing one another; no
mushroom fueled hallucination trip-authored record exists). The queue is open, but `bq` discipline stands: numbers are
citable **only** from `bq` runs marked `valid`; manual benches are fiction.

**Nothing in the Strata backport had been benchmarked on this box until 2026-12-21, and the first
measurement is a null.** `bench/strata-ab.sh` ran base `8c0c0a61a` vs tip `249fd1f82` (8 commits, not
7 — the count in this file's earlier revision was stale) interleaved on MiniCPM5-1B: pp512 +0.12 %,
tg128 −0.09 %, both inside within-arm spread → **no measurable throughput effect**, reported in
`docs/llama-cpp/strata-portability.md` §5.4. That run is deliberately *not* this protocol (no `bq`,
no identity sub-gate, no D1/D2 fix first, 3 pairs) and is not citable as a bench row. What the
protocol still has to answer — R2 at a calibrated spec-decode arm, placement-variant ranking at long
context — is untouched. Every benefit statement in `docs/llama-cpp/strata-portability.md` is INFERRED
expectation, not measurement. If a file lets "backported" drift into "benefit measured", that file is
wrong — fix it before filing anything based on it.

**One heavy workload at a time.** Every step below is time-boxed.

## Preconditions (all before any number)

| # | Step | Time-box | Pass criterion |
|---|------|----------|----------------|
| P0 | Correctness gate: `/root/b60/v100-correctness-gate.sh` (CHECK-1..5; named failures; non-zero exit) | ≤10 min | exit 0. **Fail ⇒ stop; no numbers this session.** |
| P1 | `bq precheck` passes; sampler running (`bench/gpu-sampler.sh` repo-side, or the board copy if/when deployed) | ≤2 min | precheck PASS + CSV rows flowing |
| P2 | Strata fork defects fixed on-board (D1 + D2 below) — **re-read the source on-board before editing; do not patch blind from this sheet** | ≤60 min | post-fix checks in D1/D2 pass |
| P3 | Fork worktree `/root/b60/llama-strata` clean at `73af05c8`; base build `8c0c0a61a` present with identical flags (`r1-build.sh`/`r1-sync.sh` — board copies stale until sync; sync is a board op) | ≤20 min | both binaries + flags recorded |

## D1 — ratio-array init defect (audit S1-B; `docs/llama-cpp/known-issues.md` §1.1)

- **Where (audit + known-issues):** `common/spec_cost.hpp:41` (`dense_ratio{}`) and `:45`
  (`distinct_ratio{}`) — value-initialized to 0.0 while the header documents the neutral
  1.0; consumed by `common/spec_cost.cpp:11-25` (`step_ms`).
- **Effect with minimal calibration** (only the three required `LLAMA_SPEC_COST_*` env vars
  set, `SYNC_MS` unset): `step_ms(0)` ≈ 0 → `base_rate = 1/step_ms(0)` → +inf → every
  candidate loses → `choose()` returns k=0 forever, while dropping both verify-cost terms.
  The controller still reports `calibrated() == true` and engages.
- **Change required:** fill both ratio arrays with 1.0 at construction (ctor / `from_env`
  defaults); guard `step_ms(0) > 0` before dividing in `choose()`.
- **Post-fix check (mandatory):** with the minimal env set, run one decode and confirm
  `choose()` returns k>0 for at least some rounds (log the chosen k per round). k=0 forever
  after the fix ⇒ the fix did not land ⇒ A/B invalid, stop.
- **Re-read the source on-board before editing.** This sheet summarizes the audit; it is not
  a substitute for reading `spec_cost.hpp`/`spec_cost.cpp` as they exist at `73af05c8`. A
  diff written from someone else's description of code you have not read is how a confident
  wrong fix happens.

## D2 — depth override is dflash2-only (audit S1-C; `known-issues.md` §1.2)

- **Where:** `common/speculative.cpp:1739-1757` — the `choose()` / `last_round_k` override
  lives inside `common_speculative_impl_draft_dflash2` (class at :1681); it is the only call
  site of `adaptive_n_draft` / `choose()`. MTP (`common_speculative_impl_draft_mtp`, class at
  :1993) never consults `choose()`; the generic accept site (:3747) feeds `observe()`
  `last_round_k = 0` → early return (`spec_cost.cpp:127`).
- **Effect:** on MTP — the primary prose path — a calibrated controller is a silent no-op
  with no warning.
- **Change required:** wire the same override into the MTP draft path, **or** state the
  dflash2-only scope in code comments and in `strata-portability.md` §5.1. Either is
  acceptable; what is not acceptable is the current silent middle.
- **Post-fix check:** MTP arm logs the chosen k per round. If the scope-statement option is
  chosen instead, the A/B must not claim any MTP benefit, and the MTP arm is reported as
  controller-inert.
- **Re-read the source on-board before editing** (same rule as D1).

## Phase 1 — Strata A/B (CPU; the main event)

- **Arms:** base `8c0c0a61a` vs fork `feat/strata-backport` @ `73af05c87`. Identical build
  flags, model, prompt set, spec flags.
- **Protocol:** interleaved pairs on a controlled token stream, ms/round with std-dev
  thresholds (Strata's own controlled protocol — `strata-portability.md` §5 cites
  `A770_SPEED_SPEC.md:214-219`); ≥5 paired rounds per workload; every run via
  `bq run NAME -- CMD`.
- **Correctness sub-gate before any throughput number:** greedy-text identity, spec-on vs
  spec-off, on the fixed prompt set (temp 0). Any diff ⇒ correctness bug, halt the A/B, fix
  first. Spec-decode must not change output.
- **Workloads:** gate model + prompt set per `docs/llama-cpp/qwen4-gate.md`; spec arms
  dflash2 + MTP; placement arm (R1+R7): auto-derived mask vs manual `-t 8 --cpu-range` A720
  pin.
- **Telemetry:** sampler CSV + per-arm `WINDOW` markers; per-arm stats sliced as in
  `cuda-build-bench.md` §4.
- **Time-box:** ≤90 min per workload family. One heavy workload at a time.

## Phase 2 — staged bq assets

- **CPU-control re-verify** (cheap, runnable now): `lad-arm.sh` parity protocol
  (`-ngl 0 -t 8 -c 4096 --temp 0 --no-warmup -p <fixed prompt> -n 128`) wrapped in `bq`.
  ≤20 min. Compare against the banked §5.1/§5.1b rows.
- **GPU ladder** (`bench-cuda-v100.sh` arms): **driver-blocked** (nvdriver stage-8 open;
  580.178.04 userspace/module skew). Not runnable this window; do not attempt without a
  lead-posted window and the driver lane's go-ahead.

## Pre-registered negative + falsifiers (written before any number exists)

- **Negative A/B:** the fork arm is not faster than base on the primary workload within
  run-to-run noise under the paired protocol ⇒ report the null; the backport's benefit
  premise is unsupported on this box; no benefit claim goes into any doc.
- **Falsifier 1 (active regression):** fork slower than base beyond noise ⇒ do not land as
  default; investigate before any further A/B.
- **Falsifier 2 (controller dead):** after D1, `choose()` still returns k=0 every round
  under calibrated env ⇒ the fix did not land or calibration is wrong ⇒ A/B invalid.
- **Falsifier 3 (scope still wrong):** after D2, the MTP arm shows zero difference with
  controller on/off ⇒ scope is still dflash2-only ⇒ the A/B must not claim MTP benefit.
- **Falsifier 4 (identity diff):** greedy-text diff spec-on vs spec-off ⇒ halt as a
  correctness bug; a throughput number on a build that changes output is meaningless.
- **Placement-arm negative:** auto-derived mask performs the same as the manual pin within
  noise ⇒ "auto-placement reproduces the measured optimum" is not demonstrated (it may still
  be correct as a default — report it as such, not as a win).

## Hard rules

1. `bq` only. Manual benches are fiction (`bench/bq` header). Contaminated runs:
   `bq invalidate ID REASON`.
2. One heavy workload at a time; the driver lane has the box — schedule only in a posted
   window.
3. Every published row carries the mandatory columns (`cuda-build-bench.md` row rule).
4. Throttle rule R0 (FACTS.md V100 chapter) applies to any GPU arm; N/A for CPU arms.
5. Sampler running for every arm; register-path temperature while the driver is down.
6. No blind patches: D1/D2 are edited on-board after re-reading the source.
7. Fork fixes are fork fixes: until Phase 1 produces numbers, every mention of the backport
   is "code present, unmeasured".
