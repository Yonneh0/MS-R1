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

## 2. Hybrid configs for Qwen4-35B-A3B GGUF (weights ~20.5 GB per docs/llama-cpp/qwen4-gate.md)

Flags verified present in current `common/arg.cpp`: `-dev/--device`, `-ot/--override-tensor`,
`-ncmoe/--n-cpu-moe`, `-sm/--split-mode {none,layer,row,tensor}`, `-ctk/-ctv`, `-fa/--flash-attn`,
and speculative-decoding types incl. **DFLASH / DFLASH2** (`COMMON_SPECULATIVE_TYPE_DRAFT_DFLASH2`
— the fork's DFlash2 lineage is upstream-recognizable) plus `--spec-draft-*` tuning flags.

| Config | Verdict | Expected decode (ESTIMATE) |
|---|---|---|
| **Full offload, 32 GB V100** (weights ~20.5 GB + KV F16 + scratch fit in 32 GB HBM2) | **The play.** `-dev CUDA0 -ngl 99`, KV F16 on GPU | **~60–120 t/s** (3–8× the CPU's 12–19 t/s). Bandwidth math: ~1.7–1.9 GB active bytes/token at Q4; 900 GB/s HBM2 peak, realistic 55–70% utilization; MoE routing + sm_70 kernel overhead eat the rest |
| Full offload, 16 GB V100 | Weights don't fit at Q4 (~20.5 GB). Needs IQ3/Q3-class quant (~14–16 GB) with KV squeezed, or partial offload | marginal; quality/complexity cost high |
| Hybrid: experts on CPU (`-ncmoe N` or `-ot 'blk\.\d+\.ffn_.*exps=CPU'`), attention+KV on GPU | Experts stay **system-RAM-bandwidth-bound (44 GB/s → ~20–26 t/s ceiling)**; PCIe carries activations only. Gain over CPU-only is modest (+30–60%), NOT 3–5× | ~20–30 t/s |
| Hybrid variant: streaming experts over PCIe per token | Would be **PCIe-bound: Gen3 x8 ≈ 7.9 GB/s → ~4–5 t/s** — strictly worse. llama.cpp computes CPU-side experts so it avoids this, but the ceiling stands | avoid |
| Drafter (DFlash2) on GPU alongside target | If draft fits in the ~10 GB VRAM headroom next to the target, spec-decode typically adds **1.3–2×** on top (acceptance-rate dependent) | ESTIMATE |

Prefill: V100 FP16-TC (~100+ TFLOPS) vs this board's CPU (~0.05–0.15 TFLOPS effective) →
pp512 should go from the measured ~40–60 t/s (CPU) to GPU-bound hundreds–1k+ t/s (ESTIMATE, 5–15×).
KV headroom on 32 GB card: ~10 GB after weights → F16 KV for long contexts (gate doc wants
>600K-token-class staging; q8_0 KV doubles it if needed).

**Bottom line**: for this MoE the honest win is *full offload on a 32 GB V100*, not hybrid splits.
16 GB card → only marginal via aggressive quant. All numbers above are estimates; the board's
CPU baseline (12–19 t/s decode, pp 40–60) is the measured anchor.

## 3. Other uses (headless ARM server + V100)

- **CUDA dev/CI box on aarch64 (SBSA)**: yes — nvcc/toolkit aarch64 SBSA supported; V100 as a
  cheap CC 7.0 test target. Note: official PyTorch aarch64 wheels are CPU-only; CUDA-on-aarch64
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
- https://en.wikipedia.org/wiki/Volta_(microarchitecture) — V100 specs (HBM2 900 GB/s, PCIe 3.0 x16,
  250 W, decode stream counts, precision matrix).
- https://github.com/NVIDIA/open-gpu-kernel-modules README — open modules = Turing+ only.