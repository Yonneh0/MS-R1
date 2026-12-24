# VOLTA CAPABILITY INVENTORY — what a V100 on the MS-R1 can actually do

All llama.cpp facts below re-verified 2026-12-19 against current `ggml-org/llama.cpp` master
(files kept in `_ref/`). Performance numbers are ESTIMATES unless marked measured.

## 1. sm_70 status in llama.cpp TODAY — supported

- `ggml/src/ggml-cuda/CMakeLists.txt` (master): arch comment block still lists
  `# 70 == V100, FP16 tensor cores`; default (non-native) arch list for CUDA < 13 includes
  `50-virtual 61-virtual 70-virtual` + `75-virtual 80-virtual 86-real` (+89/90/120a/103/121a on
  newer toolkits). So sm_70 is still a first-class build target.
- **Toolkit caveat**: the `VERSION_LESS "13"` guard around the 50/61/70 entries means CUDA 13+
  no longer defaults them — build with a **CUDA 12.x toolkit** (12.4–12.9 era) and/or pass
  `-DCMAKE_CUDA_ARCHITECTURES=70` explicitly. Driver (580.x) and toolkit are independent.
- Flash attention: **works on Volta in current master.** `fattn.cu` has explicit Volta branches
  (`GGML_CUDA_CC_VOLTA`, `volta_mma_available(cc)`, "On Volta and RDNA it is preferable to
  minimize wasted compute…"), and `fattn-mma-f16.cuh` ships `ggml_cuda_fattn_mma_get_config_volta`
  (marked "TODO tune specifically for Volta" — i.e., functional but untuned). Some head-dim/shape
  combos fall back to the tile kernel or non-FA path; expect lower throughput than Ampere-class,
  not breakage. The old WMMA-based path is gone; MMA-based path covers sm_70.
- Precision reality on GV100 (CC 7.0):
  - FP16 tensor cores: YES (1st gen; ~112–125 TFLOPS dense FP16-TC; ~14–16 TFLOPS FP32 CUDA;
    ~7 TFLOPS FP64).
  - BF16: NO hardware support (no bf16 TC; llama.cpp emulates/converts — prefer F16 or Q4/Q8 GGUF).
  - INT8 tensor-core MMA: NO — those start at Turing sm_75 (CMake comment: "75 == Turing, int8
    tensor cores"). BUT **DP4A int8 CUDA-core instructions: YES** (sm_61+), which is what
    llama.cpp's Q4/Q8 MMVQ/MMQ quant kernels use → quantized inference works fine on V100.
  - KV-cache quant (`-ctk/-ctv`, q8_0/q4_0): arch-independent (memory-side) → works on V100.
    mmap/CPU-offload tricks are host-side → unaffected.

## 2. Hybrid configs for Qwen4-35B-A3B GGUF (weights ~32 GB staged: UD-IQ4_XS, 2 shards,
## 32.04 GB / 29.84 GiB per C:\Projects\llama\docs\gap-analysis.md + GGUF parse)

Flags verified present in current `common/arg.cpp`: `-dev/--device`, `-ot/--override-tensor`,
`-ncmoe/--n-cpu-moe`, `-sm/--split-mode {none,layer,row,tensor}`, `-ctk/-ctv`, `-fa/--flash-attn`,
and speculative-decoding types incl. **DFLASH / DFLASH2** (`COMMON_SPECULATIVE_TYPE_DRAFT_DFLASH2`
— the fork's DFlash2 lineage is upstream-recognizable) plus `--spec-draft-*` tuning flags.

| Config | Verdict | Expected decode (ESTIMATE) |
|---|---|---|
| **Full offload, 32 GB V100** (weights 29.84 GiB vs 32 GiB HBM2) | **Does not fit usefully** — cuda-build-bench §4.7 (arithmetic on parsed weights + measured-class bandwidth): zero KV headroom, "can never be a full-offload device for it on 32 GB" | n/a as a full-offload config; the honest GPU config is the partial-offload ramp (§4.7: ~2–3× via ngl≈20–24) |
| Full offload, 16 GB V100 | Weights don't fit at all (~29.84 GiB > 16 GB). Needs IQ3/Q3-class quant with KV squeezed, or partial offload | marginal; quality/complexity cost high |
| Hybrid: experts on CPU (`-ncmoe N` or `-ot 'blk\.\d+\.ffn_.*exps=CPU'`), attention+KV on GPU | Experts stay **system-RAM-bandwidth-bound (the ~44 GB/s measured-in-one-config figure → ~20–26 t/s; this projection rests on the unverified CPU-side bandwidth assumption — modelling, not measurement)**; PCIe carries activations only. Gain over CPU-only is modest (+30–60%), NOT 3–5× | ~20–30 t/s |
| Hybrid variant: streaming experts over PCIe per token | Would be **PCIe-bound: this slot is Gen3 x4 ≈ 3.9 GB/s raw / ~3.4 GB/s effective (measured LnkSta 8 GT/s × 4, splitter topology) → ~2 t/s** — strictly worse. llama.cpp computes CPU-side experts so it avoids this, but the ceiling stands | avoid |
| Drafter (DFlash2) on GPU alongside target | No ~10 GB headroom exists next to a 29.84 GiB target (§4.7); a drafter only fits alongside a smaller target quant or a partial offload. Where it fits, spec-decode typically adds **1.3–2×** (acceptance-rate dependent) | ESTIMATE |

Prefill: V100 FP16-TC (~100+ TFLOPS) vs this board's CPU (~0.05–0.15 TFLOPS effective) →
pp512 should go from the measured 37.2 t/s pp512 / 33.7 t/s pp2048 (CPU, 2026-12-19) to
GPU-bound hundreds–1k+ t/s (ESTIMATE, 5–15×). KV headroom on a 32 GB card: ~0 after IQ4_XS
weights (§4.7) — F16 KV for long contexts needs a smaller quant or partial offload.

**Bottom line**: for this MoE the honest GPU win is *partial offload* (ngl ramp, ~2–3×, §4.7),
not full offload — IQ4_XS weights leave ~0 KV headroom on 32 GB. 16 GB card → only marginal via
aggressive quant. All numbers above are estimates except the CPU anchors: tg128 11.31 /
pp512 37.23 / pp2048 33.69 t/s (measured 2026-12-19, C:\Projects\llama\docs\gap-analysis.md).

## 3. Other uses (headless ARM server + V100)

- **CUDA dev/CI box on aarch64 (SBSA)**: yes — nvcc/toolkit aarch64 SBSA supported; V100 as a
  a CC 7.0 target we already own - a USD 1200-class part, so it is the workload card, not a
  throwaway CI box. Note: official PyTorch aarch64 wheels are CPU-only; CUDA-on-aarch64
  means NGC containers or source builds. (Knowledge-base item; not re-verified live.)
- **FAISS/vector search**: V100 (CC 7.0) is within FAISS GPU support; aarch64 = build from source
  (no official arm64 GPU wheels). Fine for RAG/vector experiments.
- **ffmpeg NVENC/NVDEC**: V100 has Volta-gen NVENC (H.264/HEVC encode) + NVDEC (decode).
  Wikipedia-cited V100 decode throughput: 16× H.264 / 22× HEVC / 22× VP9 concurrent 1080p30
  streams. No AV1 (Ampere+). `h264_nvenc`/`hevc_nvenc` + `-hwaccel cuda` work on Linux/aarch64.
- **Headless/displayless quirks**: V100 has NO display outputs — pure compute card. Use
  `nvidia.ko` + `nvidia-uvm` only; skip nvidia-drm/modeset entirely; run `nvidia-persistenced`
  to avoid per-client init latency. HBM2 ECC is on by default on V100 (small capacity/perf cost;
  check `nvidia-smi -q -d ECC`; disabling is possible but not recommended for a compute node).
- **compute-sanitizer / profiling**: CUDA toolkit for aarch64 SBSA ships compute-sanitizer and
  the profiling tools stack (Nsight Systems/Compute support for aarch64 target has improved but
  verify versions at install time).
- Not worth it: vGPU (licensing), display workloads, AV1 anything, bf16-native training.

## Sources

- https://github.com/ggml-org/llama.cpp (master, fetched 2026-12-19): ggml/src/ggml-cuda/CMakeLists.txt,
  ggml/src/ggml-cuda/fattn.cu, fattn-mma-f16.cuh, common/arg.cpp — all kept in `_ref/`.
- https://en.wikipedia.org/wiki/Volta_(microarchitecture) — base-V100 specs (HBM2 900 GB/s, PCIe
  3.0 x16, 250 W, decode stream counts, precision matrix). This card is a V100S PCIe: rated
  1134 GB/s (FACTS.md V100 chapter) — the 900 figure is not this card's.
- https://github.com/NVIDIA/open-gpu-kernel-modules README — open modules = Turing+ only.
