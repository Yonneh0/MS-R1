> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# CUDA build & benchmark — Tesla V100 (sm_70) on MS-R1 — Lane B

**Owner:** llamacuda (Lane B). **Task:** shared board `task-2`. **Status:** build COMPLETE + verified; CPU control banked; **driver-blocked** on cuda:0 runs (Lane A fixing 580.159.03-module vs 580.178.04-userspace skew).
**Last updated:** 2026-12-20 ~18:40 board-local time.

Scope: compile llama.cpp with the CUDA backend tuned for this exact target (aarch64 / CIX CP8180 "sky1" /
Tesla PG500-216, sm_70), prove the binary is real CUDA, prepare the bench ladder, and — once Lane A's
driver lands — measure MiniCPM5-1B on `cuda:0` vs the CPU baseline and drive it toward the hardware limit.
Companion docs: `volta-capability.md` (capability inventory), `C:\Projects\llama\docs\gap-analysis.md` (CPU ledger),
`FACTS.md` §5/§8.

---

## 1. Environment (measured, not assumed)

| item | value | source |
|---|---|---|
| board | Minisforum MS-R1, CIX CP8180 (sky1), aarch64 | `uname -a` |
| kernel | 6.6.10-cix-build-generic (vendor, SMP PREEMPT) | `uname -a` |
| CPU | 8×A720 (cpu 0,1,6–11) + 4×A520 (cpu 2–5), 12 logical | FACTS §1 |
| RAM | 62 GiB LPDDR5 @ 5500 (stock), no ECC, no swap | FACTS §1/§4 |
| GPU | `<domain>:c1:00.0` GV100GL [Tesla PG500-216] [10de:1df0], CC 7.0, **32 GB HBM2** — probe the domain first (`lspci -d 10de: -D`; domains 0000–0004 occur across boots, FACTS §8). Operator inspection of the card; `lspci` prints no size and the 32 GiB BAR1 is an aperture, so the software read is `nvidia-smi -q -d MEMORY` once a driver binds | `lspci` (ID/name), operator, FACTS §8 |
| link | Gen3 x4 negotiated — **expected/correct**: card sits on a 2-port OCuLink splitter fed from the board's x8 (DT-boot mode: port LnkCap x8; a Q3/ACPI boot can instead strap x4 via NUML — FACTS §2). Not a fault; do not chase width. unrecorded 2026-12-20 (lead). | lead msg |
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

**Correctness gate (fires before any benchmark, every session; adopted 2026-12-20):**
`/root/b60/v100-correctness-gate.sh` → runs `/root/b60/correctness_gate` (compiled sm_70) plus
pre/post NVML captures. Checks, named on failure, non-zero exit:
- **CHECK-1/3**: seeded 64 MiB byte pattern (xorshift64* + deterministic edge fill),
  H2D → D2D → H2D, byte-exact vs original — run **twice** (pass 2 catches state-dependent
  corruption). Device buffers poisoned (0xA5/0x5A) before each pass.
- **CHECK-2**: deterministic int32 matmul 256×256, entries in [−8,8], fixed accumulation order;
  host reference computed in the SAME order → **exact equality required** (integer arithmetic, no
  fp tolerance); FNV-1a fingerprint of the result printed so the log carries a checkable constant.
- **CHECK-4** (wrapper): uncorrectable-ECC count (volatile+aggregate sum) must not increase
  across the gate run; `PAGE_RETIREMENT` / `ROW_REMAPPER` captured pre/post (ROW_REMAPPER is
  expected "not supported" on Volta — handled, not a failure).
- **CHECK-5** (wrapper, lead addition): `LnkSta` captured before AND after the gate; any change
  (retrain to Gen2 / width drop mid-run) fails the gate with both readings — a link that moved
  during the run would otherwise surface later as an unexplained throughput gap.
- Gate output prints live clocks + temp pre/post → doubles as the baseline row (R0/R1 satisfied
  by the gate itself).
- **Temperature is not NVML-or-nothing:** a driverless BAR0 path exists and is measured —
  BAR0 `+0x020460` (nouveau `gp100_temp_get`, covers Volta; FACTS.md V100 chapter) read 52–53 °C
  idle during bring-up (arm64-nvidia-bringup.md §3 closed-items table). NVML is the path when a
  driver is up; BAR0 is the path when it is not.
Status: built + compiled + syntax-checked; **held for all-clear** (no GPU probes until then).

Script: `/root/b60/bench-cuda-v100.sh` (on board). Features:

- `--dev <idx>` → `CUDA_VISIBLE_DEVICES` for device selection; `--t-split "<ts>"` → `--tensor-split`
  (a 2nd V100 on the splitter's second port is a drop-in — both halves measured training a clean x4: `--t-split "1,1"`; script records which
  devices were used via the smi CSV + log header).
- Arms: main ladder at `-ngl 99` (full offload) × {pp 512,2048} × {tg 32,128}, `-r 3` reps,
  `-t 8`: `fa default` → `fa on` → `fa off` → `-b 512 -ub 256` → `-b 2048 -ub 512` →
  **`-ngl 12` partial-offload cliff arm** (question: where does tg fall when layers spill over
  Gen3 x4?) → **`cpu-ctrl-newbuild` (`-ngl 0` on the SAME binary** — the honest A/B: identical
  build, only offload differs).
- Pre-ladder captures (standard): `devicequery` (cc/SMs/clocks/bus-width → theoretical BW
  arithmetic), ECC state, `Clocks Event Reasons` snapshot, and `/root/b60/bandwidth 512 20`
  (D2D + SM-stream + H2D/D2H pinned/pageable) — so theoretical / measured-D2D / llama-achieved
  are all in one log. Post-run: second `Clocks Event Reasons` + temp/power/clocks snapshot.
- `--cpu` mode runs the identical matrix on the build-b1 CPU binary (`-ngl 0`) for continuity
  with the established ladder (m1-plain 59.2 t/s reference point, gap-analysis §canary).
- Telemetry — **continuous, source-abstracted sampler** (`/root/b60/gpu-sampler.sh` on the board;
  repo-side implementation `C:\Projects\llama\bench\gpu-sampler.sh` — board deploy waits on board access; 1 Hz):
  `epoch,clocks_sm,clocks_mem,temp_c,power_w,util_pct,mem_used,reasons` for the whole session
  (incl. pre-ladder captures), with `clocks_event_reasons.active` when the driver build exposes
  it (fallback: without). Source is pluggable: NVML when a driver is up, or driverless BAR0
  reads (the path bring-up itself used — 52–53 °C measured, arm64-nvidia-bringup.md §3); the
  ladder doesn't change either way.
  Per-arm stats are sliced from `WINDOW` markers the ladder writes around every run:
  `SAMPLER-ROW <arm>: n=… sm_min/max/mean, temp_max, power_max [THROTTLE-SUSPECT]` — the
  suspect flag = >10% of samples <300 MHz AND min <60% of max (unit-tested: catches a synthetic
  150 MHz throttle episode, does not false-positive on an idle ramp). Boundary `temp_probe`
  samples + boundary `link_health` + `Clocks Event Reasons` pre/post snapshots bracket each arm.
  Note: with NVML down, the temperature path is driverless BAR0 reads — the same path bring-up
  used to measure 52–53 °C idle (arm64-nvidia-bringup.md §3). Board ambient sensors (~40 °C)
  are unrelated to the card.
- **Link-health logger**: `lspci -vvv` LnkCap/LnkSta/DevSta + AER counters for the
  endpoint (`c1:00.0`) and root port (`c0:00.0`) + sysfs `current_link_speed/width`, sampled
  **before and after every arm** under the same run ID. Read-only config-space/sysfs sources
  only — no GPU ioctls. Baseline at staging time: `LnkSta: Speed 8GT/s, Width x4 (downgraded)`,
  `DevSta` clean, sysfs `8.0 GT/s / 4`. Any pre→post change voids the row (rule R4).
- Flag audit done against THIS tree's `llama-bench --help`: `-r/-p/-n/-b/-ub/-t/-ngl/-fa` all
  present; **llama-bench has no `-c`** — `n_ctx` is derived as `prompt+gen+depth`
  (`llama-bench.cpp:1279`), so ctx rides along with `-p 2048 -n 128` (≥2176 tokens, enough for
  the 4096-class protocol). Script corrected accordingly; `llama-cli` (load probe) does take `-c`.
- Model load time: measured separately (see §6) — on Gen3 x4 (~3.4 GB/s effective) a 688 MB model is
  ~0.2 s; becomes material with 2B+ models or partial offload.

## 4.5 PCIe bandwidth-efficiency campaign (lead task, relaxed priority)

**Frame (lead, 2026-12-20):** the link can never exceed Gen3 ×4 — 8 GT/s × 4 × 128/130 ≈
**3.938 GB/s raw**. The whole available win is *efficiency* (protocol/config loss), measured
as % of that ceiling — never against other machines' x16 numbers. FACTS budgets ~3.4 GB/s
effective; target band ~3.8. (Driver context: R580 remains the ceiling for sm_70 — no newer
driver exists; the open-module SEC2 reference is Lane A's ACR business, not ours.)

**Current state — read-only config-space dump (both ends, `lspci`/`setpci`). DevCap/DevCtl/MRRS refreshed from the operator's 2026-12-22 `lspci -vvv -s c1:00.0`; 2026-12-20 values kept where they differ:**

| item | endpoint `c1:00.0` (GV100) | root port `c0:00.0` | meaning |
|---|---|---|---|
| DevCap MaxPayload | **256 B** | 512 B | the capability this endpoint advertises; the value actually in use is 128 B (DevCtl, next row) |
| DevCtl MPS | **128 B (enc 0)** — operator `lspci -vvv`, 2026-12-22 (the 2026-12-20 dump read enc 1 = 256 B, DevCtl 0x293f bits 7:5) | enc 1 = 256 B (0x393f, 2026-12-20) | **128 B is the value in use**, so the earlier "already at 256 B / 128 B waste does not apply" reading is superseded; 512 B is illegal (DevCap-bounded). Assignment is host/firmware-side; `setpci` is a manual override, not a config we own |
| DevCtl MRRS | **512 B (enc 2)** — operator `lspci -vvv`, 2026-12-22 (the 2026-12-20 dump read enc 4 = 2048 B, bits 11:9) | enc 4 = 2048 B (2026-12-20) | read-request size in use is 512 B |
| DevCtl RO (bit 4) | **set** | **set** | relaxed ordering already enabled in config space — the driver-param arms (0/1/2) test against this known state |
| ASPM | LnkCap "ASPM not supported" (endpoint); LnkCtl ASPM Disabled | LnkCap L0s/L1; cmdline `pcie_aspm=off` | **verified off, not assumed** |
| LnkSta | 8 GT/s × 4 "(downgraded)" (x16 cap — splitter, expected) | 8 GT/s × 4 | stable baseline |

MPS/MRRS field masks cross-validated against the lspci decode of the live values before any
write logic was trusted (current: enc 0 ↔ 128 B, enc 2 ↔ 512 B; the 2026-12-20 dump read enc 1 ↔ 256 B, enc 4 ↔ 2048 B).

**Harness (built, compiled, held for all-clear):**
- `/root/b60/pcie_sweep` (sm_70): per-direction DMA sweep, sizes 1→512 MiB doubling (the size
  curve separates latency-bound small transfers from protocol/ceiling large ones), H2D/D2H/D2D,
  pinned default + `--pageable` comparison arm, `--streams N` for outstanding-depth concurrency,
  reports GB/s **and % of the 3.938 ceiling** per size; auto iters (~≥50 ms of work per point).
- `/root/b60/pcie-tunables.sh` modes: `dump` (read-only), `baseline`, `verify`,
  `mps128-control` (NEGATIVE control: both ends → 128 B, sweep, restore — quantifies the
  payload-size effect even though we're already at max), `streams` (2/4-stream arms), `full`.
  Every arm: `dump_state` → AER+LnkSta pre → sweep → AER+LnkSta post → **gate-fail on any
  change** (AER counter movement or link retrain voids the arm — rule R4). State-changing
  arms log the exact `setpci` command (read-modify-write, both ends together, restore-after).
  Preflight refuses to run without a working GPU.
- **RO arm:** `enable_pcie_relaxed_ordering=0/1/2` is a module parameter →
  requires a module reload = **Lane A's operation**, not mine (hard rule: no module loads).
  The script logs the arm spec; Lane A applies the reload; I sweep before/after. Note config
  space already shows RO enabled on both ends — arm `=0` is the real delta; `=1/2` may be
  no-ops vs current state unless the parameter changes more than the DevCtl bit.
- **Never:** lane-width, equalization, forced-speed experiments (dock fragility, lead rule).
- Item 6 (patterns: batch sizes, concurrency, readahead) = the `streams` arms + whatever the
  baseline curve says is latency-bound; application-side levers measured only after the
  config arms are exhausted.

**Expected outcome shaping:** with MPS already at max and MRRS generous, the realistic wins
are (a) RO ordering (if the parameter delta matters on this Arm root port — lead: "frequently
the single largest read-throughput win"), (b) outstanding-depth/concurrency patterns, (c)
small-transfer latency shaping. If the baseline already sits at ~85-90% of 3.938 at large
sizes, the honest finding is "the link is at its protocol ceiling; remaining loss is TLP
overhead, not configuration."

**Lead follow-up (post-dump), all three incorporated:**
1. **Negative control confirmed worth running** (`mps128-control`): even though it can only
   make things worse, it converts "we measured X% of ceiling" into "payload size is worth N%
   here, and we are already capturing it" — the ceiling claim becomes evidenced, not asserted.
2. **RO arm reframed:** with the bit already set in config space, the interesting delta is the
   driver's `=0` setting; if `=1`/`=2` prove config-space no-ops, say so plainly — the
   parameter is then decorative on this host, which saves a cycle. (Reload = Lane A's op;
   sequencing owned by lead.)
3. **Model-load wall-clock added as a first-class metric** (`/root/b60/load-probe.sh`): with
   32 GB HBM the link carries the model in ONCE and then mostly idles — load time, not
   steady-state GB/s, is the number a user feels. Harness measures reported `load time =`
   (`-lv 1`) + wall + derived effective rate (file size / load time, compare vs ~3.4 GB/s)
   for MiniCPM5-1B and -2B Q4_K_M across load modes (auto/mmap/mmap+mlock/dio/none), warmup
   run absorbs first-client driver-init, persistence-mode state recorded. Lead's pinned-
   staging/concurrent-chunk idea maps onto llama.cpp's internal load path (not user-tunable
   via `--streams`); the honest test is whether ANY exposed load mode moves the needle — if
   none does and effective rate ≈ wire speed, "load is already at the link ceiling" is the
   finding.
4. **In-run correctable-error sampling added** to every `pcie-tunables.sh` arm: 1 Hz series
   of `aer_dev_correctable` totals (endpoint + root port) + CESta during the sweep, logged
   raw, with a first-vs-last delta line. A rising correctable rate during sustained reads is
   a different story than clean counters — and could explain a throughput cap nobody can
   account for on a splitter-fed link.

## 4.6 Predictions — arithmetic only, NOT measurements

> **Label rule:** everything in this section is computed from file sizes and GGUF metadata,
> not from runs. It exists so that when `load-probe` / sweep / ladder numbers arrive they can
> be compared against a pre-registered expectation instead of being fitted after the fact.
> Do not cite any number here as evidence of performance.

**Model metadata (read from GGUF headers — this part IS fact, not prediction):**

| model | file (B) | layers | emb | FFN | heads | kv-heads | K/V dim | vocab | ctx | KV/token (fp16) |
|---|---|---|---|---|---|---|---|---|---|---|
| MiniCPM5-1B Q4_K_M | 688,067,168 | 24 | 1536 | 4608 | 16 | 2 | 128 | 130560 | 131072 | 2×24×2×128×2 B = **24 KiB** |
| MiniCPM5-2B Q4_K_M | 1,561,318,368 | 42 | 2048 | 6144 | 16 | 2 | 128 | 130560 | 131072 | 2×42×2×128×2 B = **42 KiB** |
| Qwen4-35B-A3B IQ4_XS (ref) | 32,036,540,704 (2 shards) | 41 | 2048 | — (256 experts, 8 used, ffn 512) | 16 | 2 | **256** | — | **1,048,576** | 2×41×2×256×2 B = **82 KiB** |

KV/token formula: 2 (K+V) × layers × kv-heads × head-dim × 2 B (fp16).

### P1. Predicted model-load times (wire-bound assumption)

load ≈ size ÷ bandwidth. Rates: **3.4 GB/s** = measured effective link; **3.94 GB/s** = Gen3×4 raw ceiling.

| model | size (GB) | @3.4 | @3.94 |
|---|---|---|---|
| 1B Q4_K_M | 0.688 | **0.202 s** | 0.175 s |
| 2B Q4_K_M | 1.561 | **0.459 s** | 0.396 s |
| 35B IQ4_XS (ref, out of ladder) | 32.04 | 9.42 s | 8.13 s |

Cold-cache caveat: GGUF is read from NVMe; a Gen4×4 drive does ~3.5–6 GB/s effective, i.e. the
same order as the link, and llama.cpp pipelines read→copy, so predicted load ≈ max(disk, link)
≈ link-bound either way. Warm page-cache: purely link-bound.
**Interpretation guide for load-probe results:** measured ≈ predicted → wire-bound, as modeled;
measured < predicted → staging effects (pinned/concurrent) beat the wire — report the delta;
measured ≫ predicted → something else dominates (cold disk, per-tensor sync, init) — do NOT
attribute to the link without checking.

### P2. Steady-state PCIe traffic per generated token

**Case A — weights + KV resident in HBM (the ladder's operating point, -ngl 99):**
host↔device traffic per token ≈ logits copy only: vocab 130560 × 4 B (fp32) ≈ **0.52 MB/token**
(less if fp16/top-k sampling path). At 3.4 GB/s that is **0.15 ms/token** — under 1% of a 16.7 ms
(60 t/s) token budget. Decode is HBM-read + kernel-overhead bound, **not link bound**.
→ The published expectation for the benchmark is therefore: **link-insensitive after load.**
The one user-visible link number is load time (P1). This is the "say it plainly" statement.

**Case B — KV spilled to host, weights resident (attention streams K+V for the whole context
every token; no caching possible):** PCIe/token ≈ (L+1) × KV/token; time = bytes ÷ 3.4 GB/s.

| context L | 1B (24 KiB/tok) | → ceiling | 2B (42 KiB/tok) | → ceiling |
|---|---|---|---|---|
| 2 048 | 50 MB | 14.8 ms → **67 t/s** | 88 MB | 25.9 ms → **39 t/s** |
| 8 192 | 201 MB | 59 ms → **17 t/s** | 352 MB | 104 ms → **9.7 t/s** |
| 32 768 | 805 MB | 237 ms → **4.2 t/s** | 1.41 GB | 414 ms → **2.4 t/s** |
| 131 072 | 3.22 GB | 948 ms → **1.1 t/s** | 5.63 GB | 1.66 s → **0.6 t/s** |

**Crossover** (spill cost = HBM-resident decode budget ≈ 16.7 ms/token): 1B stays free to
**L ≈ 2 300**, 2B to **L ≈ 1 300**. Beyond that, KV spill degrades decode in inverse proportion
to context. (Upper bound on tolerance — real spill also pays kernel-side inefficiency.)

**Case C — weights/experts also spill (partial offload):** spilled bytes re-cross PCIe every
token. Half the 1B (~0.34 GB) → 101 ms/token → 9.9 t/s ceiling; half the 2B (~0.78 GB) →
230 ms → 4.3 t/s. For the 35B-A3B MoE: active experts ≈ 3B params × ~4.25 bpw ≈ **1.6 GB/token
if streamed** → 470 ms/token → **2.1 t/s — catastrophic**. Computed in place on CPU DRAM
(~44 GB/s, an unverified bandwidth assumption) the same 1.6 GB is 36 ms → ~27 t/s ceiling (measured 11–19 t/s in the gap analysis —
consistent). **Rule: MoE experts must be computed where they live; never stream them over x4.**

### P3. The regime where the constrained link actually bites (identified pre-benchmark)

**35B-class × long context × host KV** is the one regime in this program where x4 materially
matters, and it bites hard: qwen4exp KV/token = 82 KiB (256-dim K/V!), so at L=32K the attention
stream is 2.75 GB/token → 0.81 s/token → **1.2 t/s**; at L=128K → 0.31 t/s. And it cannot be
fixed by keeping KV on the GPU either (see P4). This regime is **out of ladder scope** (35B is
excluded) but is flagged here so nobody "discovers" it in results: if a 35B-class run
ever appears on this box, its numbers will be link-dominated, not compute-dominated.

### P4. Fit in 32 GB HBM, with usable KV room

Usable budget: 32 GiB physical − ~1.5–2.5 GiB (CUDA context, compute buffers, driver) ≈
**29.5–30.5 GiB** for weights+KV.

| model | weights (GiB) | KV room left | full-ctx (131072) sequences | verdict |
|---|---|---|---|---|
| 1B Q4_K_M | 0.64 | ~29 GiB ≈ 1.25M KV slots | ~9.5 | fits with huge room — meaningful pure-GPU runs |
| 2B Q4_K_M | 1.45 | ~28 GiB ≈ 680k slots | ~5.2 | fits with room — meaningful pure-GPU runs |
| 35B IQ4_XS | **29.84** | **≈ 0** | 0 | **does not fit** — hybrid mandatory → P3 regime |
| 35B Q4_K_M | 32.77 | negative | 0 | does not fit at all |

**Implication for which runs are meaningful:** the 1B/2B ladder measures the link-insensitive
regime (P2-A) — their GPU numbers say nothing about the link except load time. Any run that
would make the link matter (35B, KV spill, weight spill) is either out of scope or a deliberate
negative control. The benchmark's honest scope statement: *steady-state decode on this card is
a compute/HBM story; PCIe matters exactly twice — model load, and (hypothetically) spill.*

## 4.7 Per-model prediction table — pre-registered, arithmetic only

> Same label rule as §4.6: predictions, not measurements. Mechanisms from §4.6 + GGUF-parsed
> architectures; **provenance for every architecture claim: `/root/b60/ggparse.py`** (GGUF v3
> header parse — note the parser desyncs at the tokenizer special-tokens array, but all
> `llama.*`/`qwen4exp.*` keys are captured before that point, so no number here is affected).

**Headline, stated before results land:** the GPU wins **decisively on 1B and 2B** — it holds
the whole model plus gigabytes of KV room, and the CPU control is DRAM-bandwidth-bound. On
**35B it is neutral-to-negative as a full-offload citizen** (29.84 GiB of weights leaves zero
KV headroom; the hybrid path is bandwidth-bound by construction) — but the commissioned
n-gpu-layers ramp (§4.7 arm below) turns that into an honest quantitative sentence: **the V100
helps the 35B by roughly 2–3× via partial offload, peaking near ngl≈20–24, and can never be a
full-offload device for it on 32 GB.**

| model | mechanism | predicted decode band | predicted winner | basis / confidence |
|---|---|---|---|---|
| 1B Q4_K_M (0.688 GB) | GPU-resident, -ngl 99 | **300–700 t/s** (§5.2 band = 20–47% of the 1018 GB/s D2D figure carried from upstream records - never reproduced on this card); pp512 5–15k t/s | **GPU, 5–11× over measured CPU control** (tg 62.5/61.9 t/s, pp 174.9) | high — HBM read is 0.7–0.8 ms/token; band is latency-bound, already pre-registered in §5.2 |
| 2B Q4_K_M (1.561 GB) | GPU-resident, -ngl 99 | **~130–310 t/s** (same 20–47%-of-D2D logic at 2.27× the bytes); pp ~2.2–6.6k | **GPU ~5–12× over CPU** — CPU now MEASURED: tg 26.1–26.3 t/s (§5.1b, bq valid); DRAM-scaling estimate had said 27.5 | medium-high — band scales cleanly; CPU control measured, estimate retro-validated within 5% |
| 35B-A3B IQ4_XS, ngl=0 | CPU-only, experts in place | **~12–22 t/s** (ceiling 27.5 = 1.6 GB active ÷ 44 GB/s; gap-analysis measured 11–19 on the same path) | internal control for the ramp arm | medium-high — the 44 GB/s fabric wall and 1.6 GB/token are both established |
| 35B, ramp ngl 8→32 | partial offload; experts split GPU/host by layer | **rise ~27 → ~50–60 t/s peaking ngl≈20–24, gentle decline after, CLIFF at 41** | ramp optimum beats CPU-only **~2–3×** | mechanism: per-token time ≈ max(CPU-expert time (1−N/41)·1.6 GB ÷ 44 GB/s, GPU HBM weight-read (N/41)·29.84 GiB ÷ ~0.95 TB/s). Crossover at N≈24 where HBM-read (~18 ms) overtakes CPU-expert (~15 ms). Cliff: 29.84 GiB + KV + buffers > ~30 GiB usable → expect clean OOM at 41, log it, don't fight it |
| 35B, attn-heavy (-ngl 41 + all routed experts→CPU) | attention/dense/shared on GPU (~2–3 GiB), experts in place on CPU | **flat ~18–27 t/s at any context** | ties CPU-only on throughput; **wins on context capacity** (only config with no HBM cliff) | experts never cross PCIe (§4.6 P2-C rule); GPU side is tiny; 32K KV = 2.75 GB fits with room |
| 35B Q4_K_M (32.77 GiB) | — | — | **dead on arrival for any ngl>0** (weights alone exceed HBM); CPU-only possible but pointless here | out of scope; noted for completeness |

> **Dependency note:** the CPU-side t/s figures in the table above rest on the ~44 GB/s CPU-bandwidth assumption, which is **unverified** — this machine's memory-controller achievable bandwidth was never measured (see `FACTS.md` §4 and `C:\Projects\llama\docs\bench-minicpm5-1b.md` §"What we have never measured"). Treat these projections as **modelling, not measurement**.

**The one regime where x4 bites** (§4.6 P3, restated as a design rule): 35B-class × long
context × host-side KV — 82 KiB/token (256-dim K/V) makes attention PCIe-bound at any practical
context (1.2 t/s at 32K, 0.31 t/s at 128K) and it cannot be fixed by KV-in-HBM either (P4).
The ngl-ramp arm never enters this regime (llama.cpp splits residency, it never streams
experts), which is exactly why the arm is safe to run and why its numbers mean what they mean.

**Arm (built, held):** `/root/b60/ngl-ramp-35b.sh` — family A: plain ramp {0,8,16,24,32,41},
llama-bench `-p 2048 -n 128 -r 2 -t 8` (**ctx ≈ 2.2K stated** — the 4096-class protocol; at
this ctx the cliff is weight-driven, not KV-driven, and the script says so); family B: attn-heavy
`-ot ".ffn_(gate|up|down)_exps=CPU"` (tensor names verified from the GGUF: routed experts are
`ffn_{gate,up,down}_exps`, shared are `*_shexp` and stay on GPU); family C: KV-reservation
probes via llama-cli `-c 32768 -n 64` at ngl {24,32,41,B} — the 2.2K protocol cannot show the
KV-pressure regime, so C states a 32K reservation explicitly. Same telemetry conventions as the
ladder (sampler + WINDOW markers + link_health/temp_probe per arm). Preflight aborts on: no GPU,
missing shards, MemAvailable < 36 GiB — a **chosen guard threshold**, not a measurement; it sits above the **~30 GiB** CPU-resident-expert RAM figure, which is an **estimate derived from the model's active-parameter count** (box has 61 GiB today).
**Scope flag → lead ruling (2026-12-20):** the all-clear, when it comes, covers gate + 1B/2B
ladder + PCIe sweep + load probe only. The 35B ramp is **deferred, runs last** (if at all) —
after the headline numbers are banked. The grounds are the ones we hold: an x4 Gen3 link and
32 GB mean every arm is already constrained, and this card has **never run under load with any
driver at all** — so its thermal behaviour under sustained load is **unknown**, which is a stronger
reason for care than any assumed ceiling, not a weaker one. A design-rule experiment does not need
to be first to be useful. **confirmation required; default is "not yet."** If cleared, family C
(KV-pressure probes) is prioritized over the full ngl sweep — that is where the constrained link
and the small HBM actually bite, the regime the 2.2K protocol cannot show at all.

## 5. Results

### 5.1 CPU control (MiniCPM5-1B-Q4_K_M, build-b1, -ngl 0, -t 8) — bq run `20261220T101103Z-v100-cpu-ctrl2`, status=valid
DRAM state at measurement: 5500 stock per FACTS §4 (6400 achieved 2026-12-19, rolled back the same day; no re-apply recorded since) — not independently re-verified at run time.


Model as measured: **1.08 B params, 651.29 MiB** (Q4_K - Medium).

| test | t/s (mean ± sd, r=3) |
|---|---|
| pp512  | **174.92 ± 0.19** |
| pp2048 | **74.55 ± 4.31** |
| tg32   | **62.51 ± 0.23** |
| tg128  | **61.88 ± 0.11** |

> **CAVEAT — RESOLVED 2026-12-21 as to the board's CURRENT rate; still open for the individual runs below.** The board now reads 6400 on two independent interfaces (DMI `Configured Memory Speed` ×4 + `ddrc0..3_dficlk` 800 MHz / `aclk` 1066), settling the SMBIOS-vs-recorded contradiction — see `FACTS.md` §4. What is NOT settled is which rate each run in this file executed at (none captured it), so every number below keeps "rate unconfirmed". Original caveat: memory speed unconfirmed (SMBIOS 6400 vs recorded 5500). Every CPU-side
> number in this table (and any future CPU control) is being compared against a DRAM rate we have
> not independently proven. See "Open discrepancy" below; do not treat CPU↔CPU deltas across
> sessions as meaningful until the rate is confirmed.

- tg ≈ 62 t/s cross-validates the established ladder (gap-analysis m1-plain = 59.2 t/s, same
  order, different build/protocol). NOTE: the "12–19 t/s CPU baseline" quoted in the task brief /
  volta-capability.md does NOT match this model — those figures belong to the 35B-class workload
  (FACTS §5: Qwen4-35B tg128 = 11.31). For MiniCPM5-1B the honest CPU anchors are the table above.
- pp2048 < pp512/2.35× → superlinear decay (quadratic attention term + the ±4.31 spread says the
  2048-prompt arm is less stable on CPU). Expect the GPU arms to compress this ratio.
- Load probe (CPU, mmap): wall 1.15 s incl. 1 token; the `load time =` log line did not surface at
  default verbosity in this build — GPU-side load probe will grep the same pattern; if silent,
  fall back to wall-time deltas.
- **Post-reboot verification** (board cold-rebooted ~19:13 board-local time during Lane A's driver work;
  bq run `20261220T114951Z-v100-cpu-verify-postreboot`, status=valid): pp512 **174.58 ± 0.45**,
  pp2048 **77.17 ± 0.09**, tg32 **62.17 ± 0.13**, tg128 **61.76 ± 0.05** — all within noise of the
  pre-reboot table (pp2048's pre-reboot ±4.31 was measurement scatter; post-reboot is the tighter
  value). CPU truth confirmed unchanged across the reboot.
- **Memory-speed discrepancy — OPEN, recorded not resolved** (read-only
  investigation only; no flash tooling, no memconfig dump, no reboot to chase it; resolution is
 /lead's call at the next boot opportunity):
  - `dmidecode -t 17`, full picture: **every bank reports `Speed: 6400 MT/s` AND
    `Configured Memory Speed: 6400 MT/s`** (4×16 GB entries, "Top - on board").
  - `dmidecode -t 16`: Maximum Capacity 64 GB; "Error Correction Type: Single-bit ECC" —
    **contradicts the known hardware** (FACTS: LPDDR5, no ECC), i.e. this platform's SMBIOS
    carries boilerplate it does not verify.
  - Boot dmesg: **no DDR/training-rate line exists** to consult.
  - Measurement cannot arbitrate: STREAM is fabric-limited in the measured configuration (~44 GB/s at both rates, FACTS §4; not a universal ceiling).
  - Reading A: SE writes both fields from the CDCB memconfig → 6400 is still applied → **FACTS
    §4 is stale** (per the decision framework, all-banks Max+Configured 6400 is meaningful
    evidence for this reading). Reading B: SE writes design/derated values regardless of the
    trained rate → board runs 5500 stock and SMBIOS simply never reflects training (supported by
    the type-16 ECC boilerplate). **Undecidable from inside the OS** — the authoritative object
    (CDCB memconfig) is firmware-domain and off-limits to this lane.
  - Consequence: the STANDING CAVEAT above applies to every CPU-side number here. The lead will
 confirm visually at the next boot; if the record changes, it changes there.

### 5.1b CPU control, 2B (MiniCPM5-2B-Q4_K_M, build-b1, -ngl 0, -t 8) — bq run `20261220T124812Z-v100-cpu-ctrl-2b`, status=valid
DRAM state at measurement: 5500 stock per FACTS §4 (6400 achieved 2026-12-19, rolled back the same day; no re-apply recorded since) — not independently re-verified at run time.


Commissioned by lead 2026-12-20: "an estimated number in a table that also contains measured ones
is how comparisons quietly rot." Ran while the GPU was dark — zero thermal cost. Model as
measured: **2.52 B params, 1.45 GiB** (Q4_K - Medium).

| test | t/s (mean ± sd, r=3) |
|---|---|
| pp512  | **76.13 ± 0.05** |
| pp2048 | **38.71 ± 0.03** |
| tg32   | **26.28 ± 0.08** |
| tg128  | **26.07 ± 0.01** |

**Retro-validation, stated explicitly:** the §4.7 table contained exactly one
unmeasured estimate — 2B CPU tg ≈ 27.5 t/s, DRAM-scaled from the 1B control (62.5 × 0.688/1.561).
Measurement landed at **26.1–26.3 — within 5% of the estimate, made before the measurement
existed.** That is the credibility anchor for the whole prediction table: the same scaling
mechanism produced the 1B/2B GPU bands and the 35B ramp's max() shape, and it just survived
contact with hardware it had never seen.

Cross-validation against the 1B control (§5.1) and the §4.7 prediction:
- tg 26.1–26.3 vs DRAM-scaling estimate 27.5 (62.5 × 0.688/1.561) — **within 5%**; the estimate
  that §4.7 flagged as unmeasured is retro-validated.
- pp512 ratio to 1B: 76.13/174.92 = 0.435 vs byte ratio 0.441 — consistent.
- tg128 ≈ tg32 (−0.8%): no drift over the longer decode; the CPU ceiling is flat, as expected
  for a DRAM-bandwidth-bound regime under the standing memory-speed caveat (SMBIOS 6400 vs
  recorded 5500 — both CPU controls share it, so 1B-vs-2B ratios are unaffected).
- Load-path wall probe (CPU, same run): 1.68 s for the 2B (process start + load; llama.cpp's
  `load time` line not emitted at default verbosity — the §6 load-probe with `-lv 1` is the
  instrumented version of this measurement).

### 5.2 CUDA cuda:0 results — TABLE SKELETON + INTERPRETATION RULES (fill on run)

Every published row MUST carry all of these columns (adopted 2026-12-20 — a row that
cannot fill a column is not publishable):

| # | arm (config) | test | t/s (r=3) | clocks: sm min/max/mean + mem max | temp max °C (curve) | event reasons (during) | DERATE | driver stack@commit | engines | LnkSta pre→post | rated→D2D→achieved | verdict |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| — | TEMPLATE | tg128 | — | — / — / — / — | — (CSV curve) | none/… | yes/no | …@… | graphs/FA-path/MMQ-vs-cuBLAS | 8GT x4 → 8GT x4 | 1134 → (measured) → (t/s×0.69) | which limit bound this row |

Column semantics:
- **clocks**: per-row **min/max/mean SM clock + max mem clock + max temp** from the continuous
  sampler window (R0/R1) — not boot values, not a single spot reading. A row without them is void.
- **temp start→end**: explicit boundary probes per arm + 1 Hz CSV as the curve (R8). A row whose
  curve shows throttling must say so in the verdict — throttling is a result.
- **event reasons**: `Clocks Event Reasons` sampled during the run (pre/post snapshots bracket
  every arm in the ladder log). Non-empty ⇒ quoted in verdict (R5).
- **DERATE**: YES iff the run's mem clock sat at the driver's 877.5 MHz safety default (<1000 MHz
  observed). Derate rows never headline (R2).
- **driver stack@commit**: which driver stack was live (stock `nvidia` vs `nvidia_rs`, version,
  and the build commit of the llama.cpp tree) — numbers are not comparable across stacks (R7).
- **engines**: active runtime paths — ggml-cuda graphs on/off, FA kernel path (MMA-Volta /
  tile / vec / disabled), matmul engine (MMQ-DP4A vs cuBLAS), KV dtype.
- **LnkSta pre→post**: `link-health` samples around every arm; ANY speed/width change between
  them voids the row (R4). Error-counter deltas annotated.
- **rated→D2D→achieved**: the three-step chain in one cell: rated (1134 GB/s) → D2D measured on
  THIS rig (from `/root/b60/bandwidth`, per driver-stack/clock regime) → achieved = t/s × 0.69 GB.

**Interpretation rules (binding):**
- **R0 — thermal-throttle precaution (unverified ceiling; NOT a planning threshold).** The figures
  "hard-throttles at 84 °C down to ~150 MHz (~9× collapse from 1380 MHz); >80 °C means already
  throttling" are an **unverified assumption** — never measured on this card (it has never run under
  load), backed by no dated in-repo artifact (they trace only to docs commit `535a9f1`), and they do
  **not** gate bench planning (lead adjudication D1, 2026-12-20). The sampling consequences below are
  kept as **precautionary** hygiene, not as responses to a known hard limit.
  Consequences: (a) every row carries **min/max/mean SM clock + max temp** from the continuous
  sampler — a headline t/s without them is void; (b) a row whose min SM clock is well below its
  mean (sustained sub-300 MHz samples >10% of the window) **is a throttled row and gets labelled
  as such whatever its t/s looks like**; (c) if throttling is the binding ceiling, the answer is
  **cooling, not configuration** — "why is prefill low" has a different answer than "the link is
  x4"; (d) throttle-reason strings must be correlated when it fires: does 84 °C trip
  `Sw Thermal Scaling` / `HW Thermal Slowdown`, at what clock does it settle, and is the 150 MHz
  floor a hardware protection state or a software governor? (determines whether a cooling fix is
  even reachable on this dock). Context: the dock fan was **found disconnected and only just
  restored** (2026-12-20); duration unknown — earlier campaign stages may have run uncooled.
- **R1 — no clocks, no row.** A measurement without its SM+mem clocks is void; never publish.
- **R2 — DERATE rows never headline.** If a run happened at the 877.5 MHz default, the row is
  flagged and cannot be the headline number for a config; if ALL rows are derate, the headline
  must say "measured under driver default (derate)".
- **R3 — decode vs prefill are judged against different chains.** Decode rows are judged against
  the BANDWIDTH chain (rated 1134 → measured D2D → achieved, anchor = this rig's measured D2D).
  Prefill rows are judged against COMPUTE at 1380 MHz SM / sm_70 tensor cores. Never judge a
  prefill row by bandwidth or a decode row by compute; never compare the two against each other.
- **R4 — link integrity gates the row.** LnkSta changed pre→post (renegotiation/retrain) or AER
  counters moved ⇒ the row is void, re-run. (Gen3 x4 through an OCuLink splitter + dock has never
  been verified to hold under sustained load; this is the check.)
- **R5 — event reasons are load-bearing.** Non-empty `Clocks Event Reasons` during a row must be
  quoted; `SwPowerCap`/`HwSlowdown`/thermal means the binding limit is power/thermal, not
  software — say so in the verdict.
- **R6 — ideal never travels alone.** Every ceiling is published as ideal arithmetic AND the
  realistic band side by side (decode: "~1475 t/s at 100% of the upstream 1018 GB/s D2D figure, never measured here; honest band 300–700").
- **R7 — provenance or void.** A row without driver-stack + engines + build commit is not
  publishable; two rows from different stacks/driver defaults are not directly comparable.
- **R8 — temperature curve is mandatory; throttling is a result.** Every arm carries temp at
  start and end (explicit probes) + the 1 Hz `temperature.gpu` CSV as the middle curve. The dock
  fan was found **DISCONNECTED** on 2026-12-20 and restored only hours before first runs; the
  card may have run uncooled during earlier campaign stages. A row throttled at 85+ °C looks
  identical to an unthrottled one without the curve — capture it, and if throttling appears,
  **report it as the finding**, not as a nuisance to filter.
- **R9 — upstream V100 figures bound the silicon, not this rig.** Upstream's published numbers
  come from cards on active SXM2 baseboards with known-good cooling. Ours is a 32 GB part on a
  third-party PCIe adapter in an enclosure whose fan was unplugged until recently. Our first CUDA
  numbers must NOT be compared against upstream figures as a fairness check; a legitimate
  thermal/clock shortfall here is a rig property, not a software defect.

**Data rows: PENDING driver all-clear** (Lane A bring-up in progress; no-probe until lead says go).

## 6. Analysis

### 6.0 Pre-run ceilings (computed BEFORE measurement, from UM780 card record)

**Methodology (adopted 2026-12-20): three separate figures, never conflated.**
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

Also captured: `Clocks Event Reasons` (`nvidia-smi -q -d PERFORMANCE`) captured **during** runs
(the smi CSV loop brackets every arm), not just at idle — on a passive 250 W-capped dock,
`SwPowerCap`/`HwSlowdown`/thermal is the difference between "far from limit" and "limit is thermal".

**Anchor — card identity and rated memory clock (settled):**
our card `10de:1df0` = **Tesla V100S PCIe 32 GB**. Its **rated memory clock is 1107 MHz**
(→ 1107×2×512 = **~1134 GB/s rated**). The 877.5 MHz figure circulating in `nvdriver` data is
that driver's **family-wide safety default** (aimed at low-power SXM2 modules) — on THIS card it
is a **~26% derate, not "stock"**. **External upstream V100 measurement — never reproduced on this card:** a V100 at 1107 MHz measured **~1040 GB/s Triad / ~1018 GB/s D2D ≈ 92% of rated**; cited as the realistic-achievable-ceiling reference, **not as our card's measured ceiling** (ours has never run a driver, so no on-card D2D/Triad exists). SM side: the
UM780-recorded max for the same card model is **1380 MHz** (our card has never run a driver —
no measured clock exists for it); `nvidia_rs` default caps GPC boost at **1290 MHz**
(~6.5% under). Rules adopted:

- **Three-step chain, always published together:** rated (~1134) → measured D2D on THIS rig →
  achieved-by-llama.cpp (back-computed from t/s × 0.69 GB/token).
- **Every measurement row records the clocks it ran at** (smi CSV has clocks.sm/clocks.mem per
  second; pre/post `Clocks Event Reasons` snapshots bracket the ladder). A token-rate number
  without its clocks is meaningless.
- **A row measured at 877.5 MHz HBM is a DERATE row** and must be labeled as one — never let
  "driver default" masquerade as "stock".
- **First hypothesis for modest CUDA numbers = the driver is running the card below spec**
  (mem −26%, SM −6.5% under nvidia_rs defaults), NOT "the dock is slow".
- HBM "unlock" framing corrected: 1107 MHz is the RATED clock; if a run lands there it is
  on-spec, not overclocked. (No opt-in flag needed for the baseline — just don't let the driver
  silently sit at its 877.5 safety default; verify per-row clocks.)
- **H2D/D2H measured explicitly** (`/root/b60/bandwidth` items 3–6: pinned + pageable): upstream
  saw 12.37/13.16 GB/s on full-width slots; we are **Gen3 x4** → expect ~half or less
  (~3.4–3.9 GB/s ceiling). Prompt/batch staging crosses this link; a 2nd-V100 story turns on it.

**Memory-bandwidth regimes** (bytes/s = mem_clock × 2 (DDR) × bus/8):

| mem clock | regime | theoretical | measured-achievable |
|---|---|---|---|
| 1107 MHz | **rated (V100S PCIe)** — on-spec target | **1134 GB/s** | ~1018 D2D / ~1040 Triad (92%, upstream) |
| 877.5 MHz | nvdriver safety default — **~26% derate** | ~898 GB/s | ~820 GB/s |

We read the ACTUAL running `clocks.mem` per run from the smi CSV and label each row with its
regime. ECC state recorded per run (our board's state is a measurement, not an assumption).

**Decode-bound estimate, MiniCPM5-1B Q4_K_M** (688 MB file; batch-1 reads all weights per token;
KV ≤2K ctx adds only a few MB). Bytes/token ≈ 0.69 GB:

- at 1134 rated & 100%: ~1640 t/s (ideal-of-ideal);
- at ~1018 GB/s (upstream D2D figure, never measured on this card) & 100%: **~1475 t/s** (the "stream at copy-engine speed" bound);
- at 60% of 1018 (~611 GB/s): ~885 t/s; 40%: ~590 t/s; 25%: ~370 t/s.
- **Overhead reality check:** 24 layers × ~10 kernels ≈ 240+ launches/token; CUDA graphs ON in this
  build, but replay still costs ~1–2 µs/kernel on this class → ~0.3–0.5 ms/token overhead vs
  ~0.68 ms of ideal 1018-GB/s time. Honest expectation band for batch-1 decode:
  **~300–700 t/s** (20–47% of the measured-D2D ceiling — 300×0.69/1018 = 20%, 700×0.69/1018 = 47%;
  same band as §4.7). Back-computation per run: achieved GB/s =
  t/s × 0.69; report % of rated (1134) and of measured-D2D.

**Prefill ceiling:** pp512 ≈ 2 × ~1.15 B params × 512 ≈ 1.18 TFLOP. FP16-TC dense peak
~112–125 TF → **~10 ms → ~50k t/s theoretical**. But UM780's settled finding applies: Q4/Q8
dequant is ALU work behind DP4A on CUDA cores (no int8 TC on sm_70), FA runs SIMT tile/vec
  kernels → realistic band **~5–15k t/s** (10–25% of TC peak). CPU anchor: FACTS §5 pp512 37.2 t/s
  (measured) → expect **~130–400×** pp uplift (5–15k / 37.2). UM780 caveat recorded: "smaller is
  not faster at prompt on this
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

### 6.2 Diagnostic negative space — closed explanations (as of 2026-12-20)

The driver bring-up (Lane A) has **closed six candidate explanations** for the card's non-probe
state, each with evidence (lead enumeration 2026-12-20; per-item evidence lives in Lane A's
bring-up record — this section deliberately does not re-state detail this lane has not seen):

1. **Firmware image source** — closed.
2. **Firmware provenance** — closed.
3. **DMA domain** — closed.
4. **Interrupt delivery** — closed.
5. **Engine power state** — closed.
6. **MMIO access width** — closed.

**Why the negative space is itself a result:** the hypothesis space for "why the GV100 does not
probe" has shrunk by six evidenced closures (whatever remains is Lane A's to characterize, not
this section's to guess). Two consequences the bench side carries:

- The correctness gate (§4, CHECK-1..5) is the bench-side answer to whatever the residual
  explanation is: **no number is trusted until the device proves bit-exactness on this card**,
  regardless of which bring-up path produced it. A closed list makes the gate more important,
  not less — the residual hypothesis space is exactly where a subtle device fault would hide.
- The ladder's interpretation rules (§5.2) are written to be mechanism-agnostic: clocks, ECC,
  link state, and AER are captured around every arm, so if the residual explanation turns out
  to be performance-relevant, it shows up in the existing telemetry rather than requiring a
  new measurement campaign.

Provenance note: this section synthesizes the lead's 2026-12-20 message enumerating the closed
items; it is a status snapshot, not a substitute for Lane A's evidence record.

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
- [x] bench ladder scripted + validated (`/root/b60/bench-cuda-v100.sh`): preflight, pre-ladder
      captures (devicequery/ECC/CLOCK/event-reasons/bandwidth), link-health around every arm,
      post-ladder captures; results-table skeleton + binding interpretation rules in §5.2
- [ ] driver: Lane A bringing up `nvidia_rs` (stage-0 insmod + first-open trigger); **no-probe
      territory until lead's all-clear** — my earlier `nvidia-smi -L` polls (~10:11–10:18) were
 mine, acknowledged; the ~10:21 nvlink rmmod was neither lane's (lead → ).
      Diagnostic status: six explanations closed with evidence — see §6.2 (negative space).
- [ ] devicequery runtime smoke (alloc/launch/readback) once driver loads
- [ ] ECC state + `Clocks Event Reasons` capture (§6.0 requirement)
- [ ] model load-time measurement on cuda:0
- [ ] 2-GPU drop-in validation (if/when second card appears)
- [ ] final numbers + bottleneck analysis into this file, commit
