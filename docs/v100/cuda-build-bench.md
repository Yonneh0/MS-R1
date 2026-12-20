# CUDA build & benchmark — Tesla V100 (sm_70) on MS-R1 — Lane B

**Owner:** llamacuda (Lane B). **Task:** shared board `task-2`. **Status:** BUILDING (driver-pending for cuda:0 runs).
**Last updated:** 2026-12-20 ~18:05 UTC+2 session time.

Scope: compile llama.cpp with the CUDA backend tuned for this exact target (aarch64 / CIX CP8180 "sky1" /
Tesla PG500-216, sm_70), prove the binary is real CUDA, prepare the bench ladder, and — once Lane A's
driver lands — measure MiniCPM5-1B on `cuda:0` vs the CPU baseline and drive it toward the hardware limit.
Companion docs: `volta-capability.md` (capability inventory), `docs/llama-cpp/gap-analysis.md` (CPU ledger),
`FACTS.md` §5/§8.

---

## 1. Environment (measured, not assumed)

| item | value | source |
|---|---|---|
| board | Minisforum MS-R1, CIX CP8180 (sky1), aarch64 | `uname -a` |
| kernel | 6.6.10-cix-build-generic (vendor, SMP PREEMPT) | `uname -a` |
| CPU | 8×A720 (cpu 0,1,6–11) + 4×A520 (cpu 2–5), 12 logical | FACTS §1 |
| RAM | 62 GiB LPDDR5 @ 5500 (stock), no ECC, no swap | FACTS §1/§4 |
| GPU | `0000:c1:00.0` GV100GL [Tesla PG500-216] [10de:1df0], 32 GB HBM2, CC 7.0 | `lspci`, FACTS §8 |
| link | Gen3 x4 negotiated — **expected/correct**: card sits on a 2-port OCuLink splitter fed from the board's x8. Not a fault; do not chase width. Operator-reported 2026-12-20 (lead). | lead msg |
| toolkit | CUDA 12.9.2 (V12.9.86) at `/usr/local/cuda`, **non-standard layout**: flat `lib/` (no `lib64/`, no `targets/`) | measured |
| host tools | cmake 3.25.1, make (no ninja), gcc 12.2.0, ccache present | measured |
| driver | **absent at build time** (no `/dev/nvidia*`, no `libcuda.so.1`) — Lane A installing 580.159.03 | measured |
| model | `/root/b60/models/MiniCPM5-1B-Q4_K_M.gguf` (688 MB) | measured |

## 2. Build

### 2.1 Source tree

- `/root/b60/llama.cpp`, branch `r1-master`, HEAD `bfc82f02` ("MS-R1 build fixes: native-march derivation
  (fleet 0002) + GCC<13 kleidiai vectorizer guard"), **clean** working tree at configure time.
- Existing `build-b1` / `build-b2` (CPU/vendor builds) untouched — new build dir only.

### 2.2 Configure line (exact)

```sh
cd /root/b60/llama.cpp
LIBRARY_PATH=/usr/local/cuda/lib cmake -B /root/b60/build-cuda-v100 -S . \
  -DCMAKE_BUILD_TYPE=Release \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=70 \
  -DCMAKE_CUDA_COMPILER=/usr/local/cuda/bin/nvcc \
  -DCMAKE_EXE_LINKER_FLAGS="-L/usr/local/cuda/lib -Wl,-rpath,/usr/local/cuda/lib" \
  -DCMAKE_SHARED_LINKER_FLAGS="-L/usr/local/cuda/lib -Wl,-rpath,/usr/local/cuda/lib"
```

Build: `LIBRARY_PATH=/usr/local/cuda/lib make -j10` (no ninja on box; -j10 to leave headroom for Lane A).

### 2.3 Two toolkit quirks that had to be solved (recorded for reproducibility)

1. **`nvcc` not on PATH** in non-interactive SSH shells → CMake `enable_language(CUDA)` failed with
   "No CMAKE_CUDA_COMPILER could be found" despite `find_package(CUDAToolkit)` succeeding.
   Fix: explicit `-DCMAKE_CUDA_COMPILER=/usr/local/cuda/bin/nvcc`.
2. **Flat `lib/` toolkit layout.** This install has `/usr/local/cuda/lib/` (not `lib64/`, no
   `targets/aarch64-linux/`). nvcc's link step then failed with `cannot find -lcudadevrt` /
   `-lcudart_static` (verified: `/usr/local/cuda/lib/` does contain `libcudart*`, `libcublas*`,
   `libcudadevrt.a`, `libcudart_static.a`, …). Fix: `LIBRARY_PATH=/usr/local/cuda/lib` in the
   environment (the host linker honors it) **plus** `-L/usr/local/cuda/lib` +
   `-Wl,-rpath,/usr/local/cuda/lib` in the linker flags so the built binaries resolve the toolkit
   at runtime without env setup. Verified with a standalone `nvcc -arch=sm_70` smoke compile.

### 2.4 Configure result (verified from cmake output)

- `-- The CUDA compiler identification is NVIDIA 12.9.86`, host compiler GNU 12.2.0.
- `-- Using CMAKE_CUDA_ARCHITECTURES=70` — **real sm_70 only** (nvcc command line confirmed:
  `--generate-code=arch=compute_70,code=[compute_70,sm_70]`; no PTX-JIT-only entries, no 90/100/120).
- `-- Including CUDA backend` — backend NOT silently skipped.
- NCCL absent (single GPU; irrelevant). OpenSSL 3.0.22 found.
- Compile flags observed on the nvcc line: `-O3 -DNDEBUG -use_fast_math -extended-lambda
  -compress-mode=size`, `GGML_CUDA_USE_GRAPHS` defined (graphs ON), ccache active.
- Defaults kept: `GGML_NATIVE=ON` (matches build-b1/b2 baseline — CPU path comparable),
  `GGML_CCACHE=ON`, `GGML_CUDA_FA=ON` (flash-attn kernels compiled), `GGML_LTO=OFF` (see §7).

### 2.5 Build status

- `make -j10` started 17:55 board time; log `/tmp/build-v100.log`. Long pole = ggml-cuda
  mmq template instances. **RESULT: (pending — fill on completion)**

## 3. Pre-driver verification

- `devicequery.cu` (written to `/root/b60/`) compiles clean with `nvcc -arch=sm_70`
  (only the expected "offline compilation pre-sm_75 deprecated" warning). Runtime probe
  (device count, SM count, clocks, alloc/launch smoke test) **pending driver**.
- `ldd` link verification of `llama-cli`/`llama-bench` (libcudart, libcublas, libcuda):
  **pending build completion**.
- CPU-side control: `lad-arm.sh` parity confirmed — established protocol is `llama-cli -m MODEL
  -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup -p <fixed prompt> -n 128`, wrapped in `bq`.
  Our ladder uses `llama-bench` for the pp/tg matrix (same model/prompt discipline, `-t 8 -c 4096`).

## 4. Bench ladder (ready-to-run)

Script: `/root/b60/bench-cuda-v100.sh` (on board). Features:

- `--dev <idx>` → `CUDA_VISIBLE_DEVICES` for device selection; `--t-split "<ts>"` → `--tensor-split`
  (future 2nd V100 on the splitter's dead port is a drop-in: `--t-split "1,1"`; script records which
  devices were used via the smi CSV + log header).
- Arms: `fa auto/on/off` × {pp 512,2048} × {tg 32,128} at `-ngl 99` (full offload), plus ubatch
  variants `-b 512 -ub 256` and `-b 2048 -ub 512`; `-r 3` reps; `-t 8 -c 4096`.
- `--cpu` mode runs the identical matrix on the build-b1 CPU binary (`-ngl 0`) for the honest A/B.
- Telemetry: `nvidia-smi --query-gpu=timestamp,utilization.gpu,memory.used,clocks.sm,clocks.mem,
  power.draw,temperature.gpu --format=csv -l 1` captured to CSV alongside every GPU run.
- Model load time: measured separately (see §6) — on Gen3 x4 (~3.4 GB/s effective) a 688 MB model is
  ~0.2 s; becomes material with 2B+ models or partial offload.

## 5. Results

### 5.1 CPU control (MiniCPM5-1B-Q4_K_M, build-b1, -ngl 0, -t 8, -c 4096)

**PENDING** — run gated on build completion + idle board (bq discipline).

### 5.2 CUDA cuda:0 (build-cuda-v100, -ngl 99)

**PENDING driver.**

## 6. Analysis

**PENDING numbers.** Framework to fill:

- Decode (tg) with full offload is **HBM-bandwidth-bound** (~900 GB/s peak HBM2; realistic 55–70%
  on this kernel class), NOT PCIe-bound. The Gen3 x4 link (~3.9 GB/s raw / ~3.4 GB/s effective)
  affects only: model load time, partial-offload spills, KV/host traffic. Keep these distinct.
- Prefill (pp) is compute-bound: V100 FP16-TC ~112–125 TF dense vs CPU ~0.05–0.15 TF effective
  (volta-capability.md §2) → expect order-of-magnitude pp uplift; measure, don't assume.
- Q4_K_M on Volta: no int8 tensor cores (sm_75+), but DP4A exists → MMVQ/MMQ quant paths run on
  CUDA cores; FP16 TC available for dequant+matmul paths where the backend uses them.
- `-ngl` cliff: with 32 GB HBM and a 688 MB model, full offload is trivially resident; the
  link-width-specific cliff appears only if someone under-offloads (`-ngl` low) — document where
  tg falls off as layers spill to CPU over x4.

## 7. Ranked optimizations (status)

1. **Full offload `-ngl 99`** — baseline arm. (pending measure)
2. **flash-attn on/off** — Volta FA path exists but "untuned" (volta-capability §1); measure. (pending)
3. **ubatch/batch sizing** — `-ub 256/512`, `-b` variants for pp. (pending)
4. **KV quant `-ctk/-ctv q8_0`** — arch-independent, works on V100; helps long-ctx pp/decode. (pending, secondary for 1B/4K ctx)
5. **`GGML_CUDA_FORCE_MMQ` / `FORCE_CUBLAS`** — A/B the matmul engine for this shape. (pending)
6. **LTO (`GGML_LTO=ON`)** — rebuild variant; measure host-side overhead only if it shows. (pending)
7. **Q4_K_M → other quants** — only if quality/latency tradeoff warrants; out of scope for first ladder.

## 8. Remaining work

- [ ] finish build, verify ldd + devicequery once driver lands
- [ ] CPU control matrix (build-b1) — can run before driver
- [ ] CUDA ladder once `/dev/nvidia0` + `nvidia-smi` work
- [ ] model load-time measurement
- [ ] 2-GPU drop-in validation (if/when second card appears)
- [ ] final numbers + bottleneck analysis into this file, commit