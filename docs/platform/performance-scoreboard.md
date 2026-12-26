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
| **CPU fp32** | **341 GFLOPS** MT (`SVE2`), 236 MT NEON | same | same, lines 143-149 |
| CPU fp16 / bf16 | 634 / 640 GFLOPS MT | same | same, lines 151-173 |
| **Mali Immortalis-G720 MC10 int8** | **8.02 TOPS** (`int8_dp`) | 10 shader cores @ **1.0 GHz** (devfreq `cur=max`, ceiling of `72/216/350/600/800/1000 MHz`), vendor DDK r53p0 `libmali` | same, lines 105-110 |
| **Mali fp16** | **4.49 TFLOPS** OpenCL / **4.93 TFLOPS** Vulkan | same | `evidence/gpu/` captures |
| Mali fp32 | 2.3 TFLOPS | same | same |
| **NPU Zhouyi (AIPU)** | **executes; no defensible peak figure** | 3 cores × 4 TECs, 1.2 GHz ceiling (devfreq `cur=max`); `QUERY_CAP` = `core_cnt=3 en_core_cnt=3 tec_cnt=4` | [`npu-zhouyi.md`](npu-zhouyi.md) §2-§5 |
| **DRAM bandwidth** | ~**44 GB/s** (STREAM-class); clpeak GPU-side `float4` 50.2 GB/s | 4×32-bit LPDDR5-6400 = **128-bit → 102.4 GB/s theoretical** (88 at 5500). The measured ~44 is a *fabric-clock* result (`ci700_gclk0` 1.5 GHz), not a bus limit | [`memory-ddr.md`](memory-ddr.md), `firmware/MEM-6400.md` |
| NPU memory port | ~23-24 GB/s | `npu_memclk` 750 MHz | [`npu-zhouyi.md`](npu-zhouyi.md) §7 |
| Cache read (MT) | L1 687 / L2 397 / L3 241 GB/s | geometry measured from `CCSIDR_EL1` (`drivers/msr1-clidr`): A720 64 KiB I+D + 512 KiB L2 each, A520 32 KiB I+D no L2, shared 12 MiB L3 | [`cpu-cache.md`](cpu-cache.md) §1 |

**No theoretical-peak percentage is quoted for the Mali.** Arm publishes no per-core FMA/int8 rate, no
TOPS-at-clock and no max clock for G720 in any reachable source, so there is no denominator; the
derived per-core figures (fp32 230 FLOP/cycle/core, fp16 449, int8 ~802 ops/cycle/core) describe this
measurement, not a spec.

**The CPU ceiling is a back-calculation, not a spec.** 1024 int8 ops/cycle/core comes from
2.66 TOPS ÷ 2.6 GHz; Arm publishes no SMMLA/SDOT issue rate for Cortex-A720 or A520, and the A520
(in-order) is **assumed** to match the A720 — that assumption is what makes the derived ~27.9 TOPS
bound look like 77 % utilisation. Treat both numbers as measured-relative, not as hardware limits.

## 3. Why the NPU row is not a number

Three graphs run correctly on it (byte-exact vs their golden outputs, and the outputs change when the
input data changes), so the device is not dead — but none can be converted into TOPS:

| Graph | target | convs | batch | median ms | implied if ResNet-50 ≈ 2.05 GMAC |
|---|---|---|---|---|---|
| `tflite_resnet50_1core` | `X2_1204` | 54 | 1 | 0.120 | ~34 TOPS on **one** core — exceeds the whole-NPU claim |
| `onnx_resnet50_3core` | `X2_1204MP3` | 90 | 1 | 3.322 | 1.23 TOPS |
| `tflite_resnet50_3core_3batch` | `X2_1204MP3` | 162 | 3 | 4.319 (1.44/img) | 2.85 TOPS |

Two builds of the same model differing **27×** cannot both be right, and the compiler's own
`ops_count` is ~7× canonical ResNet-50 MACs (it counts lowered/tiled ops, at a `profile.freq` of
1000 MHz rather than the 1.2 GHz the part runs at). Publishing any of these as "NPU TOPS" would be a
fabricated number. The peak vehicle has to be a graph whose MAC count is hand-computable — an INT8
dense MatMul, e.g. `[64,4096]×[4096,4096]` = 1.0737 GMAC, where `TOPS = 2·MACs/time` is exact — and
that needs **`cixbuild`, which is not installed** (only `libaiputoolchain*.so` ship). It must come from
this board's SDK generation (`cix-noe-umd 2.0.4` / `libnoe 0.6.0` / KMD 5.11.0), not the 6.1.x
generation the community uses, or the graph/UMD/KMD mismatch is a silent-wrong-answer risk.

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

1. **NPU peak** — the only term large enough to matter. Needs `cixbuild` of the matching generation
   (**download: needs operator approval**), then the dense INT8 MatMul above, then attribute whatever
   `soms_scheduler`/single-core behaviour shows up rather than reporting the fallback as a peak.
2. **Fan/thermal module** — replaces the script, and is what makes sustained clocks safe at the
   ceilings above (`docs/platform/power-posture.md`, `drivers/msr1-fan/`).
3. **Then** re-measure CPU/GPU under sustained load with the thermal path fixed, so the scoreboard
   numbers are steady-state rather than short-burst.
