# `bench/` — board tooling

Everything here runs on the board; nothing here is a result. Results live in the docs that cite them.

**Performance scoreboard:** [`docs/platform/performance-scoreboard.md`](../docs/platform/performance-scoreboard.md)
(measured per engine, on a stated basis, against the advertised figures).
**NPU:** [`docs/platform/npu-zhouyi.md`](../docs/platform/npu-zhouyi.md) — measured state, the working
`libnoe` call path, and why the shipped graphs cannot carry a TOPS claim.
**Why that NPU row has no peak number:** [`docs/platform/npu-link-analysis.md`](../docs/platform/npu-link-analysis.md)
— the `start_and_wait_aiff` symbol map, the `strace` proof that the definer is never opened, the full
list of runtime knobs, and the verdict (needs a vendor artifact, not a board change).

| Tool | What it does |
|---|---|
| `npu/probe.c` | `AIPU_IOCTL_QUERY_CAP` against `/dev/aipu`: what the KMD itself believes about partitions/clusters/cores/TECs. Build needs the UAPI header from the KMD tree the running module came from (`cp /usr/src/aipu-5.11.0/armchina-npu/include/armchina_aipu.h .`) — a mismatched header yields `ENOTTY`, because `_IOR` encodes the struct size. Board copy `/usr/src/msr1-npucap/` |
| `npu/noe-tops.py` | Times `noe_job_infer_sync` on a `.cix` graph; op basis is an argument or summed from `graph.json`, never baked in. `--dump-out` writes output tensor 0 for comparison with the vendor golden (the only way to tell a computed result from a no-op return). Board copy `/usr/src/msr1-bench/` |
| `npu/make-matmul.py` | Generates an INT8 matmul ONNX graph (`QLinearMatMul` or `MatMulInteger`) whose MAC count and expected output are arithmetic from the shapes, and writes the `.input.npy` / `.ref.npy` golden pair. The point is a graph whose op count we control, because the vendor graphs' counts are not usable (§NPU doc §4) |
| `npu/ort-infer.py` | Times such a graph through ONNX Runtime's `ZhouyiExecutionProvider` **and** the same graph through `CPUExecutionProvider`, because an EP that does not support an op silently leaves it on the host. `--verify` PASSes against the golden either way — the host computes the same answer — so a PASS is not device evidence; see the next row |
| `npu/device-attest.sh` | Decides which device did a run: the child's own `user/real` (device work parks in `ioctl`, so ≪ 1; ≈ `nproc` means the host did it) plus the `aipu` IRQ delta. Measured both ways on the board: `.cix`/`libnoe` `real 0.327 user 0.053` = 0.16 cores with **+10,251 IRQs** over 2,050 inferences → device; ORT `MatMulInteger` `real 16.060 user 185.735` = 11.57 cores with **0** → host. Opening `/dev/aipu` proves nothing (both paths open it). Its timing source is chosen deliberately — `/usr/bin/time` is absent and the `dash` builtin ignores `TIMEFORMAT`, producing numbers that parse but mean nothing — so it validates every value and prints `NOT MEASURED` instead of a verdict when the measurement is nonsense. Numbers and rule: [`docs/platform/npu-zhouyi.md`](../docs/platform/npu-zhouyi.md) §5b. Board copy `/usr/src/msr1-bench/device-attest.sh` |
| `npu/ort-models-attest.sh` | Runs **all 9** vendor int8/QDQ models from `/usr/share/cix/testdata/npu/onnxruntime/` through the vendor `run_model.py -e ZHOUYI`, each wrapped in `device-attest.sh`, one line per model: exit / IRQ delta / real+user. Result was 9 for 9 with **IRQ 0**: 8 die inside `session.run` (`aipu_finish_job_umd:113`), the one that exits 0 computes on 4.33 cores. Needs `PYTHONPATH` at an unpacked copy of the vendor wheels (`ORT_PY=…`) — see [`docs/platform/npu-zhouyi.md`](../docs/platform/npu-zhouyi.md) §5. Board copy `/usr/src/msr1-bench/ort-models-attest.sh` |
| `npu/ep-probe.py` | Five single-node ONNX forms (`MatMul`, `Gemm`, `Add`, `QLinearMatMul`, `Conv` 1×1), each created, prepared, run and compared against an exact numpy result, **with the `aipu` IRQ delta of that run printed per case**. Acceptance is not execution and correctness is not device evidence; this is the fast form of that distinction. Current state: fp32 `MatMul`/`Gemm` `maxdiff=0` IRQ **0**, the rest `PrepareGraphs` error 29 |
| `r1-performance.sh` (+ `.service`) | Applies and reports the performance posture at boot (accelerators at ceiling, cpufreq policies). Posture only — it measures nothing |
| `triad.py`, `saxpy.cu`, `deviceq.cu` | Memory / device-queue probes |
| `mali-tzgt-shim/`, `mali-thermal-gate.sh`, `usbdp-switch/`, `mali-tzgt-shim` | Driver/workaround sources — see the doc each one is described in |
| `flash-kit/`, `rearm-flash.ps1`, `flash-uefi.nsh`, `postflash*.sh` | Firmware/flash helpers (`firmware/FLASH-HISTORY.md`) |
| `clpeak-*.txt`, `npu/probe.c` outputs | Raw captures cited as evidence by the docs. They are evidence, not the knowledge: the doc line is what gets updated |
| `clpeak-percore.sh` | Re-runs the per-core-class sweep behind the A720/A520 row of the scoreboard (`clpeak --cpu` under `taskset`, one little core + three big ones, plus an unpinned `all` pass). Check its header before trusting a run: clpeak must print `1 usable` core, and this taskset has no `-f` flag |
