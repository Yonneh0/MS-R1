# MiniCPM5-1B — benchmark record (R1)

**MiniCPM5-1B-Q4_K_M is the only supported benchmark target.** Qwen4/35B serving benchmarking is
**withdrawn** ([`bench/README.md`](../../bench/README.md)). The 35B numbers that remain in
[`gap-analysis.md`](gap-analysis.md) are historical, anchored fact — not a plan.

> **KNOWN-BAD BASELINE — read this before quoting any number below.** Every performance figure in this
> file was measured on a machine with a **broken rootfs and no working CPU DVFS** (no cpufreq; cores
> firmware-pinned; clocks uncontrolled). These are the **"before" numbers for this machine.** Post-fix
> numbers are compared against them. They are **never a ceiling, never a target, and never quoted
> without their conditions.** Nothing here is "canonical", "authoritative", "representative", or a
> healthy-state measurement — the machine was not in a known-good state when any of it was taken.

---

## Canary

| | |
|---|---|
| Model | `MiniCPM5-1B-Q4_K_M.gguf` |
| Size | 688,065,920 bytes |
| sha256 | `81b64d05a23b17b34c475f42b3e72fbde62d4b92cc34541f7a8031d0752deafa` |
| Re-verified | on-board 2026-12-22 06:00 UTC (pre-bq ladder + `20261222T061328Z-lad-m1-plain`) |

Staging/verify procedure: [`bench/README.md`](../../bench/README.md).

---

## KNOWN-BAD BASELINE (pre-DVFS, broken rootfs)

All rows below share the condition set: **broken rootfs, no CPU DVFS (clocks uncontrolled), and the
other defects noted per row.** Keep them for comparison against the post-fix matrix; do not read them
as healthy-state performance.

### 1 · 2026-12-22 — `bq` baseline run

`20261222T061328Z-lad-m1-plain` · **status=valid, exit 0** · host r1.

| metric | value |
|---|---|
| Prompt processing | **234.2 t/s** |
| Generation | **56.8 t/s** |

Conditions: broken rootfs, no CPU DVFS. Build: llama.cpp fork `feat/strata-backport` @ `ea4b00caf`
(build 13150), gcc 12.2.0, `-DGGML_NATIVE=off` + `-DGGML_CPU_ARM_ARCH=armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+sb+ssbs`,
`GGML_CPU_KLEIDIAI=OFF`. Harness: `lad-arm.sh` defaults `-t 8 -c 4096 --temp 0 --no-warmup -n 128`,
no spec args. Pre `load1=1.01 memavail_pct=87.6 swapio=0`.
Source: [`gap-analysis.md`](gap-analysis.md) §"A720 SVE-VL", [`bench/README.md`](../../bench/README.md) "Runs of record".

**Caveat (load-bearing):** no `system_info` / `SVE_CNT` line was captured — `llama-cli` needs `-v`
for it, and `/proc/sys/abi/sve_default_vl` does not exist on this kernel. **SVE vector length is
still unmeasured**; the "128-bit" figure elsewhere is inherited, not measured here.

### 2 · 2026-12-22 — decode-bandwidth estimate (baseline conditions)

Under the same broken-rootfs / no-DVFS conditions, `tg128 ≈ 56 t/s` at 7–8 threads sits against a
**~59 t/s** bandwidth-derived figure (40.4 GB/s ÷ 0.683 GB/token). This is an estimate of where the
**uncontrolled-clock** decode lands against the DRAM-bandwidth wall — **not** a healthy-machine ceiling
and **not** a target. Evidence:
[`evidence/gpu/clpeak-20261222.txt`](../../evidence/gpu/clpeak-20261222.txt) — CPU SVE2 VL=128 b,
DRAM read 43.5 / copy 42.9 / triad 40.4 GB/s; SMMLA 21.4 TOPS. Consolidated in
[`FACTS.md`](../../FACTS.md) §5.

### 3 · 2026-12-20 — CPU control matrix (`bq`)

From [`docs/v100/cuda-build-bench.md`](../v100/cuda-build-bench.md) §5.1 / §5.1b — MiniCPM5-1B-Q4_K_M,
build-b1, `-ngl 0 -t 8`, r=3. Conditions: broken rootfs, no CPU DVFS.

| run id | pp512 | pp2048 | tg32 | tg128 |
|---|---|---|---|---|
| `20261220T101103Z-v100-cpu-ctrl2` | 174.92 ±0.19 | 74.55 ±4.31 | 62.51 ±0.23 | 61.88 ±0.11 |
| `20261220T114951Z-v100-cpu-verify-postreboot` | 174.58 ±0.45 | 77.17 ±0.09 | 62.17 ±0.13 | 61.76 ±0.05 |

§5.1b 2 B control `20261220T124812Z-v100-cpu-ctrl-2b`: pp512 76.13 ±0.05, pp2048 38.71 ±0.03,
tg32 26.28 ±0.08, tg128 26.07 ±0.01.

**Caveat:** DRAM rate at run time was not pinned per-run (the 5500↔6400 window); the
"rate unconfirmed" caveat in `cuda-build-bench.md` §5.1 stands for these rows.

### 4 · 2026-12-21 — Strata A/B (NOT `bq`-wrapped → not citable)

From [`strata-portability.md`](strata-portability.md) §5.4 — base `8c0c0a61a` vs fork tip
`249fd1f82`, `llama-bench -m MiniCPM5-1B-Q4_K_M -ngl 0 -fa 1 -p 512 -n 128 -r 2 -t 8`. Conditions:
broken rootfs, no CPU DVFS.

| arm | pp512 base → fork | tg128 base → fork |
|---|---|---|
| plain | 171.38 → 171.59 (+0.12 %) | 61.49 → 61.44 (−0.09 %) |
| placement | 171.23 → 171.49 | 61.33 → 61.47 |

**Null result** — both deltas are smaller than within-arm spread (0.33 % / 0.18 %); no measurable
throughput effect for R1/R2/R5/R6/R7 on this workload. The correctness-gate transcript was never
archived. Because this was not run under `bq`, it is **not** a citable bench row
([`bench/README.md`](../../bench/README.md)).

### 5 · 2026-12-19 — canary ladder (historical, pre-`bq`)

From [`gap-analysis.md`](gap-analysis.md) §"MiniCPM5 canary ladder" (bq `lad-m*`, every arm ≤ 45 s).
Conditions: broken rootfs, no CPU DVFS.

| arm | gen t/s | verdict |
|---|---|---|
| m1-plain (1B) | 59.2 | baseline |
| m1-dflash | fatal | `ctx_other` — 1B also mismatched |
| m1-mtp | fatal | MiniCPM5-1B has no MTP heads |
| m2-plain (2B) | 24.4 | baseline |
| m2-dflash | 23.1 | **NOT a dflash number** — silent plain-fallback (audit-1) |

`dflash2-f16.gguf` is the Qwen4-family drafter (taps layer 28 → out of range on 1B's 24 layers);
the m2-dflash arm fell back to plain. Raw outputs were on-board `/root/msr1/lad/` (not archived in
this repo). Superseded as a *plan* by the baseline row, kept as the first canary record.

### 6 · pre-`bq` historical (weak provenance)

[`evidence/bench/BENCH2_final.txt`](../../evidence/bench/BENCH2_final.txt) rows 3–4, 7: 1 B/2 B at
6400 MT/s, "config-only, BIOS 1.0", **predates `bq`** (no run id) — 1 B KleidiOFF all12 tg128 49.0,
big8 tg128 61.6, pp512 big8 176.1; 2 B big8 KleidiOFF tg128 26.1. Kept as historical context only;
**not citable** (no run id, no policy wrapper).

---

## POST-FIX — governed-DVFS numbers (2026-12-23)

CPU DVFS now works on this machine: [`drivers/msr1-scmi-cpufreq`](../../drivers/msr1-scmi-cpufreq/)
binds all five policies under `schedutil` on the stock production tree (no DTB change, no firmware
reflash), and the cores scale from 800 MHz up to their domain ceiling under load — confirmed by
per-second sampling during the runs below. These are the first **governed** (not firmware-pinned)
MiniCPM5-1B numbers for this machine.

Harness: `llama-bench`, build 13150 / `ea4b00caf`, `-ngl 0 -p 512 -n 128 -r 3 -t 8 -fa 1 -ctk q8_0
-ctv q8_0`; model MiniCPM5-1B-Q4_K_M, sha256 `81b64d05…` (re-verified). Not `bq`-wrapped, so per
[`bench/README.md`](../../bench/README.md) these are exploratory, not yet citable rows.

| run | pin | DVFS | pp512 t/s | tg128 t/s |
|---|---|---|---:|---:|
| all-big, governed | 0,5-11 | schedutil | **203.38 ± 0.80** | **57.40 ± 0.02** |
| standing canary, governed | 0,1,6-11 | schedutil | 175.80 ± 2.14 | 44.40 ± 0.25 |

**Reading.** The all-big governed run is the healthy-machine figure: tg128 57.40 t/s reproduces the
KNOWN-BAD BASELINE's ~57 t/s decode and the pinned 8-thread sweep's 58.35 — decode was never
clock-starved, so the DVFS fix leaves it unchanged; pp512 203.38 t/s is governed-clock prompt
processing. The standing-canary pin `0,1,6-11` includes **cpu1, an A520 little core**, which costs
~14% pp512 / ~23% tg128 versus the all-big pin — the canary number is therefore *not* an all-big-core
number and the two rows are not interchangeable. Compare like-for-like against the llama-bench
thread-sweep below, **not** against baseline row 1 (a llama-cli prompt/generation run).

Open work that still gates a *complete* POST-FIX matrix (gaps, not numbers):

1. **Working CPU DVFS — closed 2026-12-23.** cpufreq binds all five policies under `schedutil` via
   the built-in-ladder driver (no OPP-table reflash, no DTB change); the governed numbers above are
   the first controlled-clock results (see [`FACTS.md`](../../FACTS.md) and
   `docs/platform/power-posture.md`).
2. **Thread / arch sweep.** Only `-t 8` (and the 7–8-thread note) is characterised. No `-t 4/6/12`
   matrix, no per-cluster (A720 vs A520) split beyond the single-core datapoint.
3. **`bq`-wrapped rows for the Strata null.** Row 4 is a real A/B but was not run under `bq`; re-run
   it policy-wrapped if the null is to be cited.
4. **SVE-VL / `system_info` read.** Row 1 captured no `system_info` line; the 128-bit figure is
   inherited. Re-run with `-v` to measure it.
5. **Fabric-clock plan.** The ≈44 GB/s ci700-fabric figure (measured in one configuration; not a universal ceiling) and the staged 1.6→1.7 GHz clk-debugfs
   experiment are planned, not executed.
6. **12-thread rows + long-run soak.** [`docs/platform/cooling.md`](../platform/cooling.md) points
   here for a 12-thread row and a long-run thermal soak; **neither was ever captured.**

## Machine-level run — healthy nicfix boot (2026-12-22)

`20261222T123424Z-minicpm5-1b-nicfix` · **status=valid, exit 0** · host r1 · build b13150-ea4b00caf ·
model MiniCPM5-1B-Q4_K_M (`/srv/models/MiniCPM5-1B/`).

| metric | value |
|---|---|
| Prompt processing | **214.2 t/s** |
| Generation | **56.9 t/s** |

Conditions: DT-nicfix boot (GRUB entry 2, `SKY1-EVB-NICFIX.DTB`), clocks **pinned for this run** at
~1.9 GHz big / ~1.747 GHz LITTLE — a pinned-clock result, not a governed one. The platform is not
firmware-locked: the vendor OPP ladder tops at `.level = 2600`, and cpufreq now binds via
[`drivers/msr1-scmi-cpufreq`](../../drivers/msr1-scmi-cpufreq/) (built-in ladder — the booted tree's
missing OPP binding no longer blocks it; see [power-posture.md](../platform/power-posture.md)). This
run predates that driver and had its clocks pinned manually. `lad-arm.sh` defaults
(`-t 8 -c 4096 --temp 0 --no-warmup -n 128`). Pre `load1=2.05/12c mem=88.7% swapio=0`.

**Read against the KNOWN-BAD BASELINE:** generation 56.9 t/s reproduces the baseline's 56.8 t/s (row 1)
to within noise; prompt 214 t/s is below the baseline's 234 t/s. A same-day earlier attempt taken on the
pre-nicfix (stock-DTB) boot returned 115.6 / 22.8 — roughly half — and is **discarded**: it ran while the
boot chain was in an unknown state, not on the verified nicfix configuration. This run is the citable
machine-level number.

**Update 2026-12-23 — the "POST-FIX DVFS matrix" is no longer moot.** DVFS was restored **without**
reflashing the PM firmware's OPP table: [`drivers/msr1-scmi-cpufreq`](../../drivers/msr1-scmi-cpufreq/)
carries a built-in, PMU-verified ladder + the corrected core→domain map and binds on the stock
production tree. The governed post-fix numbers are in the section above; this firmware-pinned run
stands as the pinned-clock reference. Remaining genuine gaps: thread/arch sweep, SVE-VL
`system_info`, 12-thread row + soak (items 2–6 above).

## What we have never measured

These are gaps, not numbers. None of the following has ever been measured on this machine:

1. **Memory-controller achievable bandwidth.** The ~40–46 GB/s figures are STREAM/clpeak results in
   one configuration with the fabric clock as the limiter; the controller's actual achievable
   bandwidth was never measured. Community-cited controller capability (~52 GB/s, ~48 GB/s observed
   elsewhere) is not a measurement of this machine.
2. **NPU-side achievable bandwidth.** The NPU's off-chip memory port (~23–24 GB/s from `npu_memclk`
   750 MHz) is a derived figure; the NPU's actually-achievable memory bandwidth was never measured,
   and the NPU path's bandwidth assumptions are unverified.
3. **Per-token memory traffic for MiniCPM5-1B.** The `0.683 GB/token` used in the decode arithmetic
   is **derived from parameter count, not measured** — it needs its own provenance or must stay
   labelled derived-from-parameter-count. Actual per-token DRAM traffic was never measured.

---

*Add new rows with run id + date + build + raw-output location + **condition set**; mark anything not
`bq`-wrapped as non-citable. Pre-DVFS / broken-rootfs numbers belong in the KNOWN-BAD BASELINE above,
never presented as healthy-state or canonical. Do not restate withdrawn Qwen4/35B plans here.*

## 2026-12-22 thread-sweep final matrix (all bq-valid, MiniCPM5-1B Q4_K_M, 6.6.10-cix-build-generic, DT-nicfix boot)

| run id | threads | pin | pp512 t/s | tg128 t/s |
|---|---:|---|---:|---:|
| 20261222T132424Z-mc5fx-t4 | 4 | 0,5,6,7 | 93.23 +/- 0.20 | 36.21 +/- 0.02 |
| 20261222T132506Z-mc5fx-t6 | 6 | 0,5,6,7,8,9 | 136.61 +/- 0.38 | 50.57 +/- 0.16 |
| 20261222T132539Z-mc5fx-t12 | 12 | 0-11 | 196.47 +/- 0.40 | 47.55 +/- 0.66 |
| 20261222T132805Z-mc5fin-t12 (repro) | 12 | 0-11 | 196.44 +/- 0.54 | 47.85 +/- 0.79 |
| 20261222T132827Z-mc5fin-soak | 8 | 0,5-11 | 181.28 +/- 0.02 (pp only) | - |
| 20261222T150803Z-minicpm5-1b-final-8t | 8 | 0,5-11 | 127.80 +/- 0.13 | 58.35 +/- 0.04 |

SVE-VL system_info (llama-cli -v, /root/benchruns/svevl-systeminfo.txt):
NEON=1 ARM_FMA=1 FP16_VA=1 MATMUL_INT8=1 SVE=1 DOTPROD=1 SVE_CNT=16 OPENMP=1 REPACK=1; n_threads=8 / batch 8 of 12 logical.

Harness gotcha (cost two refused runs, 2026-12-22): bq's FOREIGN_PAT matches llama-cli
anywhere in a cmdline, including inside a nohup sh -c wrapper whose command string merely
mentions the binary; the wrapper is an ancestor of bq and foreign_pids only excludes
descendants, so bq refuses its own launcher. Invoke bq directly, or from a script file
whose argv carries no llama token.

Thermals under the 8t final run: all 13 zones 42-43 C at loadavg 3.24 (cooling.md sec.3).
