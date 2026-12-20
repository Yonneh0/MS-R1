# CUDA build & benchmark — Tesla V100 (sm_70) on MS-R1 — Lane B

**Owner:** llamacuda (Lane B). **Task:** shared board `task-2`. **Status:** build COMPLETE + verified; CPU control banked; **driver-blocked** on cuda:0 runs (Lane A fixing 580.159.03-module vs 580.178.04-userspace skew).
**Last updated:** 2026-12-20 ~18:40 board time.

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
| driver | kernel module absent at bench time; userspace `libcuda.so.580.178.04` installed. Lane A building 580.159.03 module → **version skew** (see §3/health-check); fix in progress | measured + lead |
| model | `/root/b60/models/MiniCPM5-1B-Q4_K_M.gguf` — sha256 `01048702…3500d1535`, 688,067,168 B, **1.08 B params / 651.29 MiB** as loaded. NOTE: differs from the UM780 manifest copy (`81b64d05…`, 688,065,920 B) — different conversion vintage; both are "MiniCPM5-1B Q4_K_M" but not byte-identical. | measured |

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
- NCCL absent (single GPU; irrelevant). OpenSSL 3.0.22 found. ccache active. ggml 1.3.0 @ bfc82f02.
- CPU side (from the same configure): the tree's native-march derivation fix (bfc82f02) kicks in —
  `-mcpu=native` "yields no SVE2 here" on gcc 12.2, so it falls back to explicit
  `-march=armv8.4-a+i8mm+dotprod+fp16fml+bf16+sve2 -mtune=neoverse-n2`. This is the F3-class
  fix (gap-analysis) already applied upstream of our build; CPU kernels get the full ISA.
- FlashAttention KV-type combos compiled: `f16-f16; q4_0-q4_0; q8_0-q8_0; bf16-bf16; f8_e4m3-f8_e4m3`
  (the bf16/f8 combos are inert on Volta — no HW support — but harmless).
- Compile flags observed on the nvcc line: `-O3 -DNDEBUG -use_fast_math -extended-lambda
  -compress-mode=size`, `GGML_CUDA_USE_GRAPHS` defined (graphs ON), ccache active.
- Defaults kept: `GGML_NATIVE=ON` (matches build-b1/b2 baseline — CPU path comparable),
  `GGML_CCACHE=ON`, `GGML_CUDA_FA=ON` (flash-attn kernels compiled), `GGML_LTO=OFF` (see §7).

### 2.5 Build status

- **COMPLETE.** `make -j10` finished; all targets linked (`llama-cli`, `llama-bench`, … in
  `/root/b60/build-cuda-v100/bin/`). Verification: `libggml-cuda.so.1` present and linked into
  `llama-bench`; `ldd` resolves `libcudart.so.12`, `libcublas.so.12`, `libcublasLt.so.12` via the
  baked rpath (`/usr/local/cuda/lib`), and `libcuda.so.1 => /lib/aarch64-linux-gnu/libcuda.so.1`
  (Lane A's 580.178.04 userspace lib — present even before the kernel module loads).
  No "not found" entries. Device-side verification (`devicequery`, real `cuda:0`) pending driver.

## 3. Pre-driver verification

- `devicequery.cu` (written to `/root/b60/`) compiles clean with `nvcc -arch=sm_70`
  (only the expected "offline compilation pre-sm_75 deprecated" warning). Runtime probe
  (device count, SM count, clocks, alloc/launch smoke test) **pending driver**.
- `ldd` link verification: **DONE** — `libcudart/libcublas/libcublasLt` via baked rpath; `libcuda.so.1`
  resolves to Lane A's 580.178.04 userspace lib. No missing entries (§2.5).
- CPU-side control: `lad-arm.sh` parity confirmed — established protocol is `llama-cli -m MODEL
  -ngl 0 -t 8 -c 4096 --temp 0 --no-warmup -p <fixed prompt> -n 128`, wrapped in `bq`.
  Our ladder uses `llama-bench` for the pp/tg matrix (same model/prompt discipline, `-t 8 -c 4096`).
- **Volta code paths verified present in THIS tree** (b13514-4 base), not just assumed:
  - `fattn.cu`: explicit `cc == GGML_CUDA_CC_VOLTA` branches + `volta_mma_available()` gating;
    `fattn-mma-f16.cuh` ships the Volta MMA config. Caveat found in-tree: `fattn.cu:1107`
    special-cases head dims 40/72 on Volta — MiniCPM5-1B's head dim could not be read from the
    GGUF with the tools at hand (this build suppresses model-info logs; GGUF v3 alignment broke
    the quick parser) → the `-fa on/off` arms are the empirical answer.
  - `mmvq.cu`: dedicated pre-Ampere quant matmul paths (`__CUDA_ARCH__` VOLTA..AMPERE and
    DP4A branches) → Q4_K_M MMVQ kernels have a Volta route; no int8-TC dependency.
- Model load-time instrumentation: `src/llama-context.cpp:5572` logs `load time = X ms`
  (`LLAMA_LOG_INFO`) → the bench script's load-probe greps it; wall time measured around it.
- **Silent-fallback hazard found + guarded:** with the driver mismatched, the CUDA-enabled binary
  prints `ggml_cuda_init: failed to initialize CUDA: unknown error` and `-ngl 0` runs fine on CPU
  (sanity run: pp512 175.29 / tg32 62.28 — matches build-b1's 174.92 / 62.51 within noise, so the
  new binary's CPU path is sound). But `-ngl 99` under a broken driver could silently degrade —
  the script now has a **preflight**: `llama-bench --list-devices` must show a CUDA device or it
  aborts (exit 3) rather than reporting CPU numbers under a "cuda" label.
- `/root/b60/v100-healthcheck.sh` staged: one-shot read-only readiness probe (nodes, versions,
  ECC mode, persistence, clocks, Clocks Event Reasons, devicequery smoke, list-devices).

## 4. Bench ladder (ready-to-run)

Script: `/root/b60/bench-cuda-v100.sh` (on board). Features:

- `--dev <idx>` → `CUDA_VISIBLE_DEVICES` for device selection; `--t-split "<ts>"` → `--tensor-split`
  (future 2nd V100 on the splitter's dead port is a drop-in: `--t-split "1,1"`; script records which
  devices were used via the smi CSV + log header).
- Arms: main ladder at `-ngl 99` (full offload) × {pp 512,2048} × {tg 32,128}, `-r 3` reps,
  `-t 8`: `fa default` → `fa on` → `fa off` → `-b 512 -ub 256` → `-b 2048 -ub 512` →
  **`-ngl 12` partial-offload cliff arm** (lead: where does tg fall when layers spill over
  Gen3 x4?) → **`cpu-ctrl-newbuild` (`-ngl 0` on the SAME binary** — the honest A/B: identical
  build, only offload differs).
- Pre-ladder captures (lead-mandated): `devicequery` (cc/SMs/clocks/bus-width → theoretical BW
  arithmetic), ECC state, `Clocks Event Reasons` snapshot, and `/root/b60/bandwidth 512 20`
  (D2D + SM-stream + H2D/D2H pinned/pageable) — so theoretical / measured-D2D / llama-achieved
  are all in one log. Post-run: second `Clocks Event Reasons` + temp/power/clocks snapshot.
- `--cpu` mode runs the identical matrix on the build-b1 CPU binary (`-ngl 0`) for continuity
  with the established ladder (m1-plain 59.2 t/s reference point, gap-analysis §canary).
- Telemetry: `nvidia-smi --query-gpu=timestamp,utilization.gpu,memory.used,clocks.sm,clocks.mem,
  power.draw,temperature.gpu --format=csv -l 1` captured to CSV alongside every GPU run.
- Flag audit done against THIS tree's `llama-bench --help`: `-r/-p/-n/-b/-ub/-t/-ngl/-fa` all
  present; **llama-bench has no `-c`** — `n_ctx` is derived as `prompt+gen+depth`
  (`llama-bench.cpp:1279`), so ctx rides along with `-p 2048 -n 128` (≥2176 tokens, enough for
  the 4096-class protocol). Script corrected accordingly; `llama-cli` (load probe) does take `-c`.
- Model load time: measured separately (see §6) — on Gen3 x4 (~3.4 GB/s effective) a 688 MB model is
  ~0.2 s; becomes material with 2B+ models or partial offload.

## 5. Results

### 5.1 CPU control (MiniCPM5-1B-Q4_K_M, build-b1, -ngl 0, -t 8) — bq run `20261220T101103Z-v100-cpu-ctrl2`, status=valid

Model as measured: **1.08 B params, 651.29 MiB** (Q4_K - Medium).

| test | t/s (mean ± sd, r=3) |
|---|---|
| pp512  | **174.92 ± 0.19** |
| pp2048 | **74.55 ± 4.31** |
| tg32   | **62.51 ± 0.23** |
| tg128  | **61.88 ± 0.11** |

- tg ≈ 62 t/s cross-validates the established ladder (gap-analysis m1-plain = 59.2 t/s, same
  order, different build/protocol). NOTE: the "12–19 t/s CPU baseline" quoted in the task brief /
  volta-capability.md does NOT match this model — those figures belong to the 35B-class workload
  (FACTS §5: Qwen4-35B tg128 = 11.31). For MiniCPM5-1B the honest CPU anchors are the table above.
- pp2048 < pp512/2.35× → superlinear decay (quadratic attention term + the ±4.31 spread says the
  2048-prompt arm is less stable on CPU). Expect the GPU arms to compress this ratio.
- Load probe (CPU, mmap): wall 1.15 s incl. 1 token; the `load time =` log line did not surface at
  default verbosity in this build — GPU-side load probe will grep the same pattern; if silent,
  fall back to wall-time deltas.

### 5.2 CUDA cuda:0 (build-cuda-v100, -ngl 99)

**PENDING driver.**

## 6. Analysis

### 6.0 Pre-run ceilings (computed BEFORE measurement, from UM780 card record)

**Methodology (lead directive 2026-12-20): three separate figures, never conflated.**
Reference seed: `C:\Projects\docs\hardware\UM780.md` documents the **same GPU** (GV100GL /
Tesla PG500-216, sm_70, 32 768 MiB HBM2, max SM 1380 MHz / max mem 1107 MHz, ECC off,
250 W cap = default = max, passive cooling) — useful as a plausibility seed only; every
number below gets recomputed from THIS card's live readings. GV100 bus = 4096-bit.
1. **Theoretical** — spec arithmetic from the card's OWN reported clocks: `nvidia-smi -q -d CLOCK`
   + deviceQuery `memoryClockRate` × `memoryBusWidth` (printed by `/root/b60/devicequery`),
   bandwidth = clock × 2 (DDR) × bus/8. The UM780 record (max SM 1380 MHz, max mem 1107 MHz,
   250 W cap) seeds expectations but is NOT the basis — this GPU's live values are.
2. **Measured D2D** — `/root/b60/bandwidth` (compiled, sm_70): cudaMemcpyAsync D2D (copy-engine
   path, bandwidthTest-equivalent) AND an SM streaming kernel (the path llama.cpp matmuls use),
   1 GiB × 20 iters, reports one-way and RW GB/s + % of theoretical. This is the realistic HBM
   ceiling; "at X% of hardware limits" is only defensible against THIS number.
3. **Achieved-by-llama.cpp** — back-computed from bench t/s: achieved GB/s = t/s × bytes/token
   (≈0.69 GB for this model); report as % of (2) and of (1).

Also per lead: `Clocks Event Reasons` (`nvidia-smi -q -d PERFORMANCE`) captured **during** runs
(the smi CSV loop brackets every arm), not just at idle — on a passive 250 W-capped dock,
`SwPowerCap`/`HwSlowdown`/thermal is the difference between "far from limit" and "limit is thermal".

**Anchor correction (lead, 2026-12-20, upstream `nvdriver` data on the SAME card model — x86
hosts, so bounds not comparison targets):** stock `580.178.04` runs HBM2 at **877.5 MHz** →
STREAM Triad 821.85 / D2D copy 819.01 GB/s; opt-in `v100_hbm_ndiv=82` unlock reaches 1107 MHz →
1040.75 / 1018.28 GB/s (≈92% of its 1134 theoretical). **The UM780.md "1107 MHz" is that unlock,
not stock** (lead correcting that record). Adopted here:
- **Decode anchor = ~820 GB/s measured-stock D2D**, not 898 (spec) and not 1134 (unlocked).
- **HBM unlock stays OFF for the baseline** (passive cooling + 250 W cap; separate opt-in arm,
  operator sign-off required — not a bench flag).
- **H2D/D2H measured explicitly** (`/root/b60/bandwidth` items 3–6: pinned + pageable): upstream
  saw 12.37/13.16 GB/s on full-width slots; we are **Gen3 x4** → expect ~half or less
  (~3.4–3.9 GB/s ceiling). Prompt/batch staging crosses this link; a 2nd-V100 story turns on it.
- **Driver-stack clock caveat:** `nvidia_rs` caps GPC boost at 1290 MHz default (stock holds 1530
  under load) — a clock-reading difference between driver stacks is NOT by itself a performance
  finding (upstream still measured +12% prefill / ~96% tg-parity under that cap).

**Memory-bandwidth ceiling** (bytes/s = mem_clock × 2 (DDR) × bus/8):

| mem clock | regime | theoretical |
|---|---|---|
| 877.5 MHz | **stock (our baseline)** | 877.5×2×512 = **898 GB/s**; measured-stock anchor **~820** |
| 1107 MHz | unlocked (`ndiv=82`, NOT our baseline) | 1107×2×512 = **1134 GB/s**; measured ~1040 |

We will read the ACTUAL running `clocks.mem` from the smi CSV and recompute per-run; assume 877
unless the card boosts. ECC state recorded per run (UM780 = off; V100 default = on, which costs a
few % bandwidth + capacity — our board's state is a measurement, not an assumption).

**Decode-bound estimate, MiniCPM5-1B Q4_K_M** (688 MB file; batch-1 reads all weights per token;
KV ≤2K ctx adds only a few MB). Anchored on the **~820 GB/s measured-stock** figure:

- bytes/token ≈ 0.69 GB → at 898 GB/s spec & 100%: ~1300 t/s (unreachable ideal);
- at 820 GB/s measured-D2D & 100%: **~1190 t/s** (the "stream weights at copy-engine speed" bound);
- at 60% of 820 (~492 GB/s): ~710 t/s; at 40%: ~475 t/s; at 25%: ~300 t/s.
- **Overhead reality check:** 24 layers × ~10 kernels ≈ 240+ launches/token; CUDA graphs are ON
  in this build (`GGML_CUDA_USE_GRAPHS`), but replay still costs ~1–2 µs/kernel on this class →
  ~0.3–0.5 ms/token of pure overhead vs ~0.84 ms of ideal 820-GB/s time. Honest expectation band
  for batch-1 decode: **~300–600 t/s**, i.e. 25–50% of the measured-stock anchor. Back-computation
  per run: achieved GB/s = t/s × 0.69; report % of 820 (and of 898 spec).

**Prefill ceiling:** pp512 ≈ 2 × ~1.15 B params × 512 ≈ 1.18 TFLOP. FP16-TC dense peak
~112–125 TF → **~10 ms → ~50k t/s theoretical**. But UM780's settled finding applies: Q4/Q8
dequant is ALU work behind DP4A on CUDA cores (no int8 TC on sm_70), FA runs SIMT tile/vec
kernels → realistic band **~5–15k t/s** (10–25% of TC peak). CPU anchor: FACTS §5 pp 40–60 t/s →
expect **100–300×** pp uplift. UM780 caveat recorded: "smaller is not faster at prompt on this
card" (dequant ALU-bound) — quant choice may not move pp much.

**Link (Gen3 x4, ~3.9 GB/s raw / ~3.4 effective — EXPECTED, splitter topology, not a fault):**
688 MB load ≈ 0.20 s + init. Only matters for load time / partial-offload spill / KV streaming.
Decode and full-offload prefill never cross it. `-ngl` cliff test: document where tg collapses
when layers spill (expected: near-instant fall to CPU-bound ~10–60 t/s range at any spill ≥1 layer
on a model this small — the x4 link makes hybrid configs pointless here; UM780 constraint §"−ngl
99 is not a preference").

**Power/thermal:** 250 W cap is also the max (UM780). 1B decode should sit far below; prefill
bursts may approach it. Watch `Clocks Event Reasons` (`nvidia-smi -q -d PERFORMANCE`) — on a
passive dock, `SwPowerCap`/`HwSlowdown`/thermal reasons are the difference between "far from
limit" and "limit is thermal". No fan telemetry exists; temperature is the only direct signal.

### 6.1 CPU control results

Numbers in §5.1 (bq-valid). Decode ~62 t/s at batch 1 = memory-latency/compute-bound on 12-core
big.LITTLE; the GPU comparison target is therefore ~5–10× on tg and ~30–100× on pp (§6.0 bands).

## 7. Ranked optimizations (status)

1. **Full offload `-ngl 99`** — baseline arm. (pending measure)
2. **flash-attn on/off** — Volta FA path exists but "untuned" (volta-capability §1); measure. (pending)
3. **ubatch/batch sizing** — `-ub 256/512`, `-b` variants for pp. (pending)
4. **KV quant `-ctk/-ctv q8_0`** — arch-independent, works on V100; helps long-ctx pp/decode. (pending, secondary for 1B/4K ctx)
5. **`GGML_CUDA_FORCE_MMQ` / `FORCE_CUBLAS`** — A/B the matmul engine for this shape. (pending)
6. **LTO (`GGML_LTO=ON`)** — rebuild variant; measure host-side overhead only if it shows. (pending)
7. **Q4_K_M → other quants** — only if quality/latency tradeoff warrants; out of scope for first ladder.

## 8. Remaining work

- [x] build complete + ldd verification (rpath resolves toolkit libs)
- [x] CPU control matrix (bq-valid, §5.1)
- [x] bench ladder scripted + validated (`/root/b60/bench-cuda-v100.sh`)
- [ ] driver: Lane A's insmod **failed probe** (error -1 + NVRM BIOS hints) — reported to lead;
      re-run ladder when `/dev/nvidia0` + working `nvidia-smi` exist
- [ ] devicequery runtime smoke (alloc/launch/readback) once driver loads
- [ ] ECC state + `Clocks Event Reasons` capture (§6.0 requirement)
- [ ] model load-time measurement on cuda:0
- [ ] 2-GPU drop-in validation (if/when second card appears)
- [ ] final numbers + bottleneck analysis into this file, commit