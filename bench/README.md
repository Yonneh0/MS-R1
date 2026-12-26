# `bench/` — board tooling

Everything here runs on the board; nothing here is a result. Results live in the docs that cite them.

**Performance scoreboard:** [`docs/platform/performance-scoreboard.md`](../docs/platform/performance-scoreboard.md)
(measured per engine, on a stated basis, against the advertised figures).
**NPU:** [`docs/platform/npu-zhouyi.md`](../docs/platform/npu-zhouyi.md) — measured state, the working
`libnoe` call path, and why the shipped graphs cannot carry a TOPS claim.

| Tool | What it does |
|---|---|
| `npu/probe.c` | `AIPU_IOCTL_QUERY_CAP` against `/dev/aipu`: what the KMD itself believes about partitions/clusters/cores/TECs. Build needs the UAPI header from the KMD tree the running module came from (`cp /usr/src/aipu-5.11.0/armchina-npu/include/armchina_aipu.h .`) — a mismatched header yields `ENOTTY`, because `_IOR` encodes the struct size. Board copy `/usr/src/msr1-npucap/` |
| `npu/noe-tops.py` | Times `noe_job_infer_sync` on a `.cix` graph; op basis is an argument or summed from `graph.json`, never baked in. `--dump-out` writes output tensor 0 for comparison with the vendor golden (the only way to tell a computed result from a no-op return). Board copy `/usr/src/msr1-bench/` |
| `npu/make-matmul.py` | Generates an INT8 matmul ONNX graph (`QLinearMatMul` or `MatMulInteger`) whose MAC count and expected output are arithmetic from the shapes, and writes the `.input.npy` / `.ref.npy` golden pair. The point is a graph whose op count we control, because the vendor graphs' counts are not usable (§NPU doc §4) |
| `npu/ort-infer.py` | Times such a graph through ONNX Runtime's `ZhouyiExecutionProvider` **and** the same graph through `CPUExecutionProvider`, because an EP that does not support an op silently leaves it on the host. `--verify` PASSes against the golden either way — the host computes the same answer — so a PASS is not device evidence; see the next row |
| `npu/device-attest.sh` | Decides which device did a run: the child's own `user/real` (device work parks in `ioctl`, so ≪ 1; ≈ `nproc` means the host did it) plus the `aipu` IRQ delta. Measured both ways on the board: `.cix`/`libnoe` `real 0.314 user 0.051` = 0.16 cores with **+10,251 IRQs** over 2,050 inferences → device; ORT `MatMulInteger` `real 15.774 user 185.486` = 11.76 cores with **0** → host. Opening `/dev/aipu` proves nothing (both paths open it). Numbers and rule: [`docs/platform/npu-zhouyi.md`](../docs/platform/npu-zhouyi.md) §5b. Board copy `/usr/src/msr1-bench/device-attest.sh` |
| `r1-performance.sh` (+ `.service`) | Applies and reports the performance posture at boot (accelerators at ceiling, cpufreq policies). Posture only — it measures nothing |
| `triad.py`, `saxpy.cu`, `deviceq.cu` | Memory / device-queue probes |
| `mali-tzgt-shim/`, `mali-thermal-gate.sh`, `usbdp-switch/`, `mali-tzgt-shim` | Driver/workaround sources — see the doc each one is described in |
| `flash-kit/`, `rearm-flash.ps1`, `flash-uefi.nsh`, `postflash*.sh` | Firmware/flash helpers (`firmware/FLASH-HISTORY.md`) |
| `clpeak-*.txt`, `npu/probe.c` outputs | Raw captures cited as evidence by the docs. They are evidence, not the knowledge: the doc line is what gets updated |
