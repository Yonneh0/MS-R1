# Performance scoreboard — measured vs advertised

> The measure of this project. One basis throughout: **1 MAC = 2 operations**, every figure at the
> engine's own measured clock, dtype named wherever the measurement names it. The vendor figures have
> **no published dtype, sparsity qualifier, or decomposition**
> ([`npu-zhouyi.md`](npu-zhouyi.md) §6), so the comparison below is *measured-on-my-basis* against
> *advertised-on-unknown-basis*, and that asymmetry is stated rather than papered over.

## 1. Headline

| | Measured | Vendor claim | Gap attribution |
|---|---|---|---|
| **Machine total, int8** | **≈29 TOPS** (CPU 21.2 + Mali 8.0, NPU uncounted) | `45 TOPS (NPU 28.8 TOPS)` | The unmeasured part is the NPU. Nothing in the CPU or GPU numbers approaches 28.8, so closing the advertised figure **requires an NPU number that means something** — not CPU/GPU tuning |

"45 TOPS" is never decomposed by any reachable source (Minisforum product page calls the rest
"integrated AI performance"; SBCwiki gives the NPU as 30 TOPS and no GPU/CPU figure), so the residual
16.2 TOPS is unattributed by the vendor and this scoreboard does not invent an attribution for it.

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
| **NPU Zhouyi (AIPU)** | **executes (attested); no defensible peak figure** | 3 cores × 4 TECs, 1.2 GHz ceiling (devfreq `cur=max`); `QUERY_CAP` = `core_cnt=3 en_core_cnt=3 tec_cnt=4`; per-submission floor ~0.1 ms | [`npu-zhouyi.md`](npu-zhouyi.md) §2-§5, attestation §5b |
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

## 3. Why the NPU row is not a number

Three graphs run correctly on it (byte-exact vs their golden outputs, and the outputs change when the
input data changes), so the device is not dead — but none can be converted into TOPS:

| Graph | target | convs | batch | median ms | implied if ResNet-50 ≈ 2.05 GMAC |
|---|---|---|---|---|---|
| `tflite_resnet50_1core` | `X2_1204` | 54 | 1 | 0.120 | ~34 TOPS on **one** core — exceeds the whole-NPU claim |
| `onnx_resnet50_3core` | `X2_1204MP3` | 90 | 1 | 3.322 | 1.23 TOPS |
| `tflite_resnet50_3core_3batch` | `X2_1204MP3` | 162 | 3 | 4.319 (1.44/img) | 2.85 TOPS |

Two builds of the same model differing **27×** cannot both be right, and the compiler's own
`ops_count` is not usable at all: in one and the same `graph.json` the graph-level figure
(13,967,713,232) is exactly **2×** the sum of its own per-node `ops_count` (6,983,856,616), the
AlexNet build's per-layer figures sit 7× to 111× off the MACs implied by its own tensor shapes, and the
shapes in that file describe a 784-byte input while the runtime is handed a 150,528-byte one. All
three contradictions, and the fact that execution ignores `graph.json` entirely, are in
[`npu-zhouyi.md`](npu-zhouyi.md) §4. Publishing any of these as "NPU TOPS" would be a fabricated number.

The device is **attested**, not merely assumed to be working: 2,050 back-to-back `noe_job_infer_sync`
calls raise **+10,251 `aipu` interrupts** (~5 each) while the client burns 0.053 s of CPU in 0.327 s of
wall — `bench/npu/device-attest.sh`, whose two tests and results are §5b of the NPU doc. That also
fixes the floor of any measurement here: **~0.1 ms per submitted inference**, host-side included, so a
graph whose device work is shorter than that measures the submission path, not the tensor cores.

The peak vehicle has to be a graph whose MAC count is hand-computable — an INT8 dense MatMul, e.g.
`[64,4096]×[4096,4096]` = 1.0737 GMAC, where `TOPS = 2·MACs/time` is exact. Two routes to it are now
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
- **Thermal headroom is large at idle** (all zones ~41 °C), and the only throttle in the tree is
  `msr1-guard` at 60/85 °C — the vendor IPA path is inert under `acpi=off` because `CIX_THERMAL`
  `depends on ACPI_CPPC_CPUFREQ`, so sustained-clock behaviour is bounded by the fan module
  (`docs/platform/power-posture.md`), not by the kernel's IPA.
- **Bandwidth is the real shared cap**: ~44 GB/s fabric for CPU/GPU, ~24 GB/s for the NPU port. Mali is
  compute-rich and memory-starved (8 TOPS against 46-50 GB/s), so its value is compute-dense work
  (prefill), as is the NPU's; neither raises a weight-streaming decode ceiling.
- **Sustained-clock risk:** cixtech/bios#7 — A720 voltage-margin crashes at 2.5-2.6 GHz on another
  board, never at 2.2. This board holds 2.6 GHz through 26-minute sustained loads, but that is the
  failure mode to watch if clocks are pushed further.

## 5. Closing the gap, in order

1. **NPU peak** — the only term large enough to matter, and **no longer a board task**: the link
   mechanism is settled (`npu-link-analysis.md`), so what is needed is a generation-matched
   `cixbuild`/`aipuold` toolchain or a corrected EP build (**download: needs operator approval**).
   Then the dense INT8 MatMul above, then attribute whatever `soms_scheduler`/single-core behaviour
   shows up rather than reporting the fallback as a peak.
2. **Fan/thermal module** — replaces the script, and is what makes sustained clocks safe at the
   ceilings above (`docs/platform/power-posture.md`, `drivers/msr1-fan/`).
3. **Then** re-measure CPU/GPU under sustained load with the thermal path fixed, so the scoreboard
   numbers are steady-state rather than short-burst.
