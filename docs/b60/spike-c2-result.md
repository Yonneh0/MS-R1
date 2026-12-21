# C2 spike — command_graph regime proof (R9, 2026-12-19 03:22 UTC)

Standalone `icpx -fsycl` program, `~/b60eff/spike/spike.cpp` on R9. Pinned to ONE device
(`ONEAPI_DEVICE_SELECTOR=level_zero:0`) per lead (graphs are single-device). Ran alongside
idle :8081 prod (tiny kernels, own queue). CAT errors after: 0 (baseline 2; dmesg rotated).
strata 512%, MemAvailable 32 GiB.

## Setup
- 200 tiny kernels (`parallel_for` over 256 floats, `buf[i]=buf[i]*1.001+1`), 5 reps, mean.
- Device: Intel(R) Arc(TM) Pro B60 Graphics.
- Variant A: regular per-kernel `q.parallel_for(...)` submits (async enqueue, then `q.wait()`).
- Variant B: `sycl::ext::oneapi::experimental::command_graph` record(200 kernels)->finalize,
  then replay via `q.ext_oneapi_graph(exec)`.

## Raw results (mean of 5)
```
A regular      : host_submit_ms=0.734  gpu_wait_ms=0.004  total_ms=0.739  host_per_kernel_us=3.67
B graph rec+fin : host_ms=2.241  gpu_wait_ms=0.001
B graph replay  : host_submit_ms=0.004  gpu_wait_ms=0.244  total_ms=0.248  host_per_kernel_us=0.02
host_submit speedup replay vs regular: 175.71x
EXTRAP 900 kernels/pass host_submit_ms: regular=3.305  graph_replay=0.019
```

## Interpretation (honest)
- **Host submit cost per tiny kernel: ~3.67 us** (regular). GPU execute per kernel ~1.2 us
  (from graph replay: 0.244 ms / 200). So for small kernels the HOST is the pacer
  (3.67 us host > 1.2 us GPU) — this is the regime that matches "main thread 99.9% CPU, GPU ~80% idle."
- **command_graph replay cuts host submit to ~0.02 us/kernel (175x less)**, shifting the pacer to
  the GPU. End-to-end for these tiny kernels: ~3.67 us/kernel (host-bound) -> ~1.2 us/kernel
  (GPU-bound) ≈ **~3x wall-time headroom for small-kernel-dominated work**, IF the graph can be
  replayed (needs single-device + no host-wait ops — see blockers below).
- Graph record+finalize is a one-time 2.24 ms per 200 kernels; llama.cpp's existing SYCL graph code
  amortizes it (warmup + GGML_SYCL_GRAPH_RECORD_THRESHOLD) — but it is DISABLED on our stack
  (multi-device gate ggml-sycl.cpp:7323 + MoE mul_mat_id host-wait :7356 + GGML_SYCL_ENABLE_GRAPH=0).
- Extrapolation to a ~900-kernel pass: regular host-submit ~3.3 ms/pass vs graph-replay ~0.019 ms/pass.
  3.3 ms is the removable host-submit overhead per pass.

## Caveats (must state in report)
1. Synthetic microbench (256-float kernels). Real ggml-sycl submits have larger host-side setup
   (buffer binding, ESIMD lookup); true per-submit host cost may be higher than 3.67 us.
2. Pure enqueue overhead alone (~3.3 ms/pass) is small vs a ~4 s pp2048 pass — so host enqueue is
   NOT the whole "GPU 80% idle" story. Likely contributors: blocking sync points (the
   mul_mat_id host-wait that also blocks graph recording), per-node host setup, CPU-side ops
   (-ot per_layer_token_embd=CPU PLE), quant/dequant. The per-op breakdown (Phase B item 5) is
   needed to localize where host time actually goes.
3. inferzero's recorded-list replay gave ZERO gain on B60 (their regime GPU-bound). Ours is
   host-bound, so a gain is plausible but must be proven on the real model, not assumed.
4. The 175x is host-SUBMIT cost reduction, not end-to-end. End-to-end for tiny kernels ~3x;
   for GEMM-dominated passes the win shrinks toward the small-op fraction.

## Verdict for lead
Regime proof CONFIRMS: (a) host submit is ~3.67 us/kernel and dominates tiny-kernel wall time;
(b) command-graph batching removes ~all of it on the host side (175x) and can shift the pacer to
the GPU (~3x end-to-end for small-op workloads). This justifies pursuing the command-graph path
FOR OUR HOST-BOUND REGIME — but the realizable win is bounded by the small-op fraction and is
blocked today by the multi-device + MoE-host-wait gates in ggml-sycl.cpp. Next: localize host time
with the per-op breakdown, then decide single-device pinning vs workaround for the gates.