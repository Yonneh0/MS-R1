# Performance scoreboard — measured vs advertised

> The measure of this project. One basis throughout: **1 MAC = 2 operations**, every figure at the
> engine's own measured clock, dtype named wherever the measurement names it. The vendor figures have
> **no published dtype, sparsity qualifier, or decomposition**
> ([`npu-zhouyi.md`](npu-zhouyi.md) §6), so the comparison below is *measured-on-my-basis* against
> *advertised-on-unknown-basis*, and that asymmetry is stated rather than papered over.

## 1. Headline

| | Measured | Vendor claim | Gap attribution |
|---|---|---|---|
| **Machine total, int8** | **≈34.7 TOPS** (CPU 21.2 + Mali 8.04 + NPU 5.48) | `45 TOPS (NPU 28.8 TOPS)` | The NPU term is now measured, on a real model rather than a device peak, so ≈10 TOPS remains unattributed and part of that may simply be an NPU peak these graphs do not reach. The vendor figure's dtype and sparsity are undisclosed, so this row is a comparison of bases, not a percentage of anything |

"45 TOPS" is never decomposed by any reachable source (Minisforum product page calls the rest
"integrated AI performance"; SBCwiki gives the NPU as 30 TOPS and no GPU/CPU figure). Taking the two
vendor numbers at face value leaves 16.2 TOPS for everything that is not the NPU — and the measured CPU
int8 figure alone (21.2 TOPS) already exceeds that, before counting the Mali. So the subtraction that
would produce a residual is not available: the vendor's basis (dtype, dense or sparse, and whether the
45 is a sum of the same three engines) is undisclosed, and the comparison is between two figures that
need not be commensurable. This scoreboard reports each engine on its stated measured basis and does not
invent an attribution, a sparsity, or a dtype for the vendor number in order to make the arithmetic close.

## 2. Per engine

| Engine | Measured | Basis / clock | Source |
|---|---|---|---|
| **CPU int8** | **21.2 TOPS** MT (`SVE SMMLA`), 2.66 ST | 12 cores, `SVE2 VL=128b`, i8mm+bf16 present on all 12; big cluster pinned 2.6 GHz | `clpeak` capture `bench/clpeak-c5-20261224.txt:227-229` (earlier capture 21.4) |
| CPU int8, other paths | `SMMLA` (NEON form) 2.88 MT; `int8_dp` SVE2 10.7 MT; NEON 1.37 MT | same | same, lines 205-225 |
| **CPU int8 per core class** | A720 **2.66 TOPS** @2.6 GHz (=1.023 TOPS/GHz), 2.35 @2.3; A520 **0.459 TOPS** @1.8 GHz (=0.255 TOPS/GHz). NEON `SMMLA`: A720 332 GOPS @2.6 / 294 @2.3 (127.8 ops/cycle), A520 115 GOPS @1.8 (63.9) | one core at a time (`taskset -c N clpeak --cpu`; `int8 ST == int8 MT` in every pinned run, which is the proof the pinning held), so no memory or scheduling contention in the number. Clocks read from `scaling_max_freq` per core | `bench/clpeak-percore-20261226.txt` — cpu0 (2600 MHz) lines 97/101, cpu2 (1800) 266/270, cpu5 (2300) 435/439, cpu11 (2600) 604/608. cpu11 reproduced cpu0 to 0.3 % (333 vs 332 GOPS NEON, both 2.66 TOPS SVE). The `core=all` section of that file is empty: `taskset -fc 0-11` is not a valid invocation there, which is why the MT figure comes from the 2026-12-24 capture above |
| **CPU fp32** | **341 GFLOPS** MT (`SVE2`), 236 MT NEON | same | same, lines 143-149 |
| CPU fp16 / bf16 | 634 / 640 GFLOPS MT | same | same, lines 151-173 |
| **Mali Immortalis-G720 MC10 int8** | **8.02 TOPS** (`int8_dp`); **re-measured 8.04** (dp2 7.31, dp4 6.97, dp8 5.64, dp16 5.67 — every variant within 0.25 %) | 10 shader cores @ **1.0 GHz** (devfreq `cur=max`, ceiling of `72/216/350/600/800/1000 MHz`; `cur_freq` sampled every second through the re-run and read 1000000000 the whole time), vendor DDK r53p0 `libmali`, OpenCL "ARM Platform" driver 3.0 | `bench/clpeak-c5-20261224.txt` lines 105-110; `bench/clpeak-mali-repro-20261226.txt`. The flag is `--int8-dot-product-compute` — `--matrix-compute` runs nothing on Mali and prints only the device header, which is how a null becomes a "result" |
| **Mali fp16** | **4.88 TFLOPS** (`half2`), **4.93** at `half4`/`half8`; re-measured 4.88 / 4.90 / 4.90 | same | same two captures, OpenCL lines 65-67 and Vulkan lines 15-16. **This row previously said 4.49 OpenCL**, a figure that appears in no capture: the Dec-24 capture reads 4.88 OpenCL and 4.93 Vulkan, i.e. the two backends agree to within 1 % |
| Mali fp32 | **2.45 TFLOPS** (`float`), 2.51 at `float4`; re-measured 2.45 | same | same two captures (OpenCL lines 57-61, Vulkan 9-11). The earlier "2.3" in this row was stale; nothing measured 2.3 |
| **NPU Zhouyi (AIPU)** | **5.48 TOPS** int8 (ResNet-50 v1, 3-core NHWC/U8, batch 3, 1.409 ms/image); 2.45 TOPS on the NCHW/S8 build of the same net | 3 cores × 4 TECs, 1.2 GHz ceiling (devfreq `cur=max` of 400/600/800/1200); `QUERY_CAP` = `core_cnt=3 en_core_cnt=3 tec_cnt=4`; op basis 3.858 GMAC/image, derived and blob-checked | [`npu-zhouyi.md`](npu-zhouyi.md) §4 (measurement), §4b (stack inventory), §5 (peak route) |
| **DRAM bandwidth** | ~**44 GB/s** (STREAM-class); clpeak GPU-side `float4` 50.2 GB/s (re-measured 48.9) | 4×32-bit LPDDR5-6400 = **128-bit → 102.4 GB/s theoretical** (88 at 5500). The measured ~44 is a *fabric-clock* result (`ci700_gclk0` 1.5 GHz), not a bus limit — but rate-independence is as far as the evidence goes: the mesh PMU that would name the saturating stage is present and counts nothing, and the cluster PMU is not a byte meter (**§6 of the doc**). `bench/triad.py` on one access pattern: 17.5 GB/s single-thread read-only, 39.9 write-only, 33.5-34.0 mixed at 4 procs (33.3 at 8) — **compare a read-dominated stream against that end of the spread, not against 44** | [`memory-ddr.md`](memory-ddr.md) §1 + §6, `firmware/MEM-6400.md` |
| NPU memory port | ~23-24 GB/s | `npu_memclk` 750 MHz | [`npu-zhouyi.md`](npu-zhouyi.md) §7 |
| Cache read (MT) | L1 687 / L2 397 / L3 241 GB/s | geometry measured from `CCSIDR_EL1` (`drivers/msr1-clidr`): A720 64 KiB I+D + 512 KiB L2 each, A520 32 KiB I+D no L2, shared 12 MiB L3 | [`cpu-cache.md`](cpu-cache.md) §1 |

**No theoretical-peak percentage is quoted for the Mali.** Arm publishes no per-core FMA/int8 rate, no
TOPS-at-clock and no max clock for G720 in any reachable source, so there is no denominator; the
derived per-core figures (fp32 **245** FLOP/cycle/core, fp16 **493**, int8 **802** ops/cycle/core, all
at the 10 cores × 1.0 GHz above) describe this measurement, not a spec. The first two were recomputed
when this row's fp16/fp32 headline numbers were corrected — they had been divided out of the wrong
numerators (230/449), which is what happens when a derived figure is copied instead of re-derived.

**The CPU MT figure is now accounted for, so there is no "utilisation" to chase.** The earlier
framing here assumed the A520s matched the A720 and derived a ~27.9 TOPS bound, then reported 77 %
utilisation. The assumption is **falsified by measurement**: pinned per-core runs give A720
1.023 TOPS/GHz and A520 0.255 TOPS/GHz on `SVE SMMLA` (exactly 4× apart; the NEON `SMMLA` path is
127.8 vs 63.9 ops/cycle, exactly 2×). Summing the classes at their own policy clocks — big clusters
`{0,11}=2600, {9,10}/{7,8}=2500/2200, {5,6}=2300` MHz and the little quad at 1800 MHz — predicts
19.6 + 1.84 ≈ **21.5 TOPS**, against **21.2 TOPS** measured multi-threaded: 1.4 % apart, which is
the run-to-run spread of the harness. The MT number is therefore the eight big cores plus a small
little-core tail, and the remaining CPU headroom is a **per-clock/per-core-class question, not a
scheduling or thermal loss**. What stays unmeasured is any hardware peak to compare against: Arm
publishes no SMMLA/SDOT issue rate for Cortex-A720 or A520, so the per-GHz rates above are measured
facts and not spec comparisons.

## 3. The NPU row: two valid numbers, and the mechanism that had been hiding them

Two of the three vendor ResNet-50 graphs yield a defensible figure. Both pass two validity gates,
which `bench/npu/noe-tops.py --expect` runs before it times anything, because `libnoe` returns
`NOE_STATUS_SUCCESS` for submissions that do not recompute: the output must equal the vendor golden,
**and** the output must change when the input changes.

| Graph | layout / dtype | cores | batch | median ms | TOPS (2·MACs/time) | gate |
|---|---|---|---|---|---|---|
| `tflite_resnet50_3core_3batch` | NHWC U8 | 3 | 3 | 4.228 (1.409/img) | **5.48** | passes both |
| `onnx_resnet50_3core` | NCHW S8 | 3 | 1 | 3.151 | **2.45** | passes both |
| `tflite_resnet50_1core` | NHWC U8 | 1 | 1 | 0.099 | 77.7 **rejected** | re-execution fails |

Op basis for every row: **3,857,973,248 MACs per image** — dense int8, 224×224, 54 weight layers,
4× bottleneck expansion, all convs of a strided block at the post-stride resolution — derived by
[`bench/npu/resnet50-macs.py`](../../bench/npu/resnet50-macs.py), which asserts 54 layers and 4
projection shortcuts and cross-checks its parameter count (25,502,912) against the shipped int8 blob
(25,458,928 bytes, 0.17% apart; a wrong expansion is worth ~3.5 M parameters, so the blob sees that
error class). Measured at NPU `cur=1200000000`, devfreq max of `400/600/800/1200 MHz`, governor
`userspace`. Capture: [`bench/npu-resnet50-20261226.txt`](../../bench/npu-resnet50-20261226.txt).

**What this replaces.** Every figure in the table above is 1.3–3.1× this section's previous values,
which were computed on an op count of 2.05 GMAC/image. That number is wrong: it is a FLOP count
halved, and it produced 1.23 and 2.85 TOPS for these same two graphs. It also produced the section's
old conclusion — that two builds of one model differed **27×** and therefore nothing was publishable.
The spread was never a spread. Two of the three numbers came from a bad op count and the third came
from a graph that is not executing; with the op count derived and the gates applied, the same two
good builds differ by **2.2×**, which is a real property of two different compilations (NHWC/U8 vs
NCHW/S8), not a contradiction.

**The rejected row, and why it looked like a device impossibility.** `tflite_resnet50_1core` returns
in 0.099 ms forever, which on 3.86 GMAC is 77.7 TOPS on a single core — ~27,000 MACs/cycle at
1.2 GHz. Its output also equals the vendor golden byte-for-byte. Both facts survive a changed input:
flip one input byte and the output comes back **identical** in 0.119 ms, still `SUCCESS`. Fresh
`create_job`/`load`/`infer`/`clean_job` per iteration does not restore the cost; neither does
alternating two different input files. But within one process its **first** inference takes
2.762 ms — 2.80 TOPS on one core, which sits sensibly under the 3-core 5.48. So the mechanism is
per-process, per-graph tensor work happening once while later submissions are serviced and answered
from the existing result; steady-state latency on that graph measures nothing about the tensor cores.
The vendor's own loop harness (`/opt/ltp/.../ai_tests/aipu/aipu_infer_perf.py`, which reuses one job)
is exposed to exactly this.

**This also corrects the attestation claim.** 2,050 submissions on that same stale graph raised
**+1,000 `aipu` interrupts — 5.00 per inference**, indistinguishable in signature from the 3-core
graph's 13.00. Interrupts therefore prove the submission path is serviced, **not** that the network
recomputed; before the re-execution probe existed, that interrupt figure was the reason the 1-core
graph was believed to be running. The only attestation of execution here is an output that changes
when the input changes.

The device is **attested** in the narrow sense that the submission path is live: 2,050 back-to-back
`noe_job_infer_sync` calls raise **+10,251 `aipu` interrupts** (~5 each) while the client burns 0.053 s
of CPU in 0.327 s of wall — `bench/npu/device-attest.sh`, whose two tests and results are §5b of the NPU
doc. Read it for what it measures: an interrupt accompanies a *submission*, so it cannot distinguish a
graph that recomputes from one that answers from a previous result — the stale 1-core graph raises the
same 5.00 interrupts per call. Treat ~0.1 ms as the cost of a serviced submission, not as a floor to
compare work against, and use the re-execution probe (§3) to establish that a graph computes at all.

**What is still not known.** These are throughput figures for two specific vendor compilations of one
CNN, not the device peak: 5.48 TOPS is what a 3-core int8 NHWC ResNet-50 does, which does not exclude
a higher ceiling on a graph the shape of which the hardware likes better. The peak vehicle would be a
graph whose MAC count is hand-computable — an INT8 dense MatMul, e.g.
`[64,4096]×[4096,4096]` = 1.0737 GMAC, where `TOPS = 2·MACs/time` is exact — and two routes to it are
closed by measurement: **`cixbuild` is not installed** (only `libaiputoolchain*.so` ship), and the ONNX
Runtime `ZhouyiExecutionProvider`, which compiles at session creation, **cannot complete the device
link** on this image (`aipuold: undefined symbol: start_and_wait_aiff`, defined in a member of the very
archive that ships, which the link line omits) — `npu-zhouyi.md` §5, stages 1-5. It does accept
`MatMulInteger`, runs it at `median 10.1 ms` = **0.212 TOPS** with an exact-match golden, and that
number is **a CPU result**: the same graph on `CPUExecutionProvider` takes the same time, the client
uses 11.0 cores, and zero `aipu` interrupts fire. Quoting it as NPU TOPS is precisely the failure this
section exists to prevent.

That verdict is now mechanism, not inference — see
[`npu-link-analysis.md`](npu-link-analysis.md): across the 722 shipped kernel blobs exactly one member
defines `start_and_wait_aiff` and thirty reference it, `strace` shows the definer is never opened while
the referencer is (same at 64³ and 64×4096×4096), every environment knob the runtime exposes is a
search/output path rather than a link-line addition, and the standalone toolchain that could do a
complete link is absent and supplied by no package. Nor is the ORT route rescued by picking a different
model: all **9** vendor int8/QDQ models run through the EP raise **zero** `aipu` interrupts — 8 fail
inside `session.run` (`aipu_finish_job_umd:113`) and the one that exits 0 runs on 4.33 cores
(`bench/npu/ort-models-attest.sh`, `npu-zhouyi.md` §5). Closing this needs a **vendor artifact**, so the
actionable items below are the ones that do not wait on one.

Corroborating community data, from a *different* driver generation, on the same SoC: an INT8 MatMul of
exactly that shape measured **0.82 TOPS** with `soms_scheduler not found!` at inference and all work on
**one** core (`cixtech/cix-linux-main#34`, unresolved as compiler-side vs KMD/UMD-side). If that
applies here, any GEMM measurement is capped near 1/3 of the NPU and must be quoted that way.

## 4. What is already at its ceiling, and what is not

- **Clocks are not the limiter.** CPU at 2.6 GHz policy tops (`performance` governor, 5 policies),
  Mali pinned at its 1.0 GHz devfreq maximum, NPU at its 1.2 GHz maximum, VPU at 1.2 GHz. Nothing here
  is left on the table by DVFS.
- **What can take clocks away, inventoried.** Five of thirteen thermal zones bind a cooling device
  (four CPU zones and `gpu1` → the devfreq GPU), all at 60 °C and 85 °C, governor `step_wise`; the
  vendor IPA path is inert under `acpi=off` because `CIX_THERMAL` `depends on ACPI_CPPC_CPUFREQ`; and
  `msr1-guard` is a userspace backstop set above the trips (WARN 55, CRIT 70, PARK 80 at 800 MHz). The
  earlier claim here that "the only throttle in the tree is `msr1-guard`" understated it: the kernel's
  DT cooling maps are live. Table and mechanism in `docs/platform/cooling.md` §6.
- **Thermal is not costing clocks today (measured under load, not inferred from idle).** 55 s of
  12-core load (`bench/sustained-thermal-20261226.txt`, `msr1-c5-pptt12`): all five policies pinned at
  `cpuinfo_max_freq` in every sample, minimum `scaling_max_freq` during load equal to `cpuinfo_max` for
  every policy, every cooling device `cur_state` 0 throughout, fan still `normal`, peak 42 °C — 18 °C
  under the first trip. With the `performance` governor that is a direct measurement, not an
  extrapolation: a thermal action would have shown up as a lowered ceiling. Caveats stated where they
  belong (`cooling.md` §3): 55 s is short of steady state, and GPU/NPU were not loaded.
- **Bandwidth is the real shared cap**: ~44 GB/s fabric for CPU/GPU, ~24 GB/s for the NPU port. Mali is
  compute-rich and memory-starved (8 TOPS against 46-50 GB/s), so its value is compute-dense work
  (prefill), as is the NPU's; neither raises a weight-streaming decode ceiling.
- **Sustained-clock risk:** cixtech/bios#7 — A720 voltage-margin crashes at 2.5-2.6 GHz on another
  board, never at 2.2. This board holds 2.6 GHz through 26-minute sustained loads, but that is the
  failure mode to watch if clocks are pushed further.

## 5. Closing the gap, in order

1. **NPU peak** — the only term large enough to matter, and still open. §3 now carries two valid
   int8 model throughputs (5.48 / 2.45 TOPS = 761 / 340 MACs/cycle/core), so the remaining question is
   the ceiling, not whether the device works. Peak needs a graph whose MAC count is hand-computable, and
   there is exactly one route to it: no compiler exists on-board by any path (§4b — no `AIPUBuilder`, no
   `libaipu_ir`, `libnoe` is runtime-only), so it requires a generation-matched `cixbuild`/`aipuold`
   toolchain or a corrected EP build (**download: needs operator approval**). Then the dense INT8 MatMul
   above, then attribute whatever `soms_scheduler`/single-core behaviour shows up rather than reporting
   the fallback as a peak. **Every vendor timing figure now needs re-verification here**, because one of
   the shipped graphs answers repeated submissions from a cached result at 0.1 ms while returning
   `SUCCESS` — a harness that reuses a job cannot tell that from real work.
2. **Fan/thermal module** — replaces the script, and is what makes sustained clocks safe at the
   ceilings above (`docs/platform/power-posture.md`, `drivers/msr1-fan/`).
3. **Sustained re-measurement — CPU half done, 2026-12-26.** §4 now carries a measured answer for CPU:
   all-core load at the full ladder loses no clocks, so today's CPU figures are not silently
   burst-optimistic. Still open: (a) the steady state, past the ~1 min time constant, under a workload
   that actually drives the box toward §6's 48-49 °C plateau; (b) the same test driven on GPU and NPU,
   whose zones (`gpu1`, `npu`) bind devices this run never pushed; (c) re-running it after
   `drivers/msr1-fan` is booted, where the fan answers a 46 °C trip instead of 60 °C and should show the
   same clocks with more acoustic cost — that is the point of the swap, and it needs proving.
