# Zhouyi NPU (AIPU) — measured state, how to drive it, and what the advertised TOPS means

> The NPU is the single largest performance item on this board: the vendor markets **45 TOPS combined,
> 28.8 TOPS from the NPU alone** ([Minisforum MS-R1 product page](https://www.minisforum.com/products/ms-r1),
> verbatim `45 TOPS (NPU 28.8 TOPS)`). **It executes inference here today** — shipped graphs load, run,
> and return outputs that match their golden files (§3). What is missing is a measurement vehicle whose
> work is hand-computable, so **no NPU TOPS number is defensible yet** (§4). This file is the measured
> state, the driver-side mechanism, the working call path, and the metric basis for the target.

## 1. Board-safety rule — read before touching NPU registers

**Do not read NPU (or any SoC device) MMIO from userspace while its power domain is off.**
`CONFIG_STRICT_DEVMEM=y` with `IO_STRICT_DEVMEM` unset makes `/dev/mem` reads *look* safe: implemented
offsets return clean values. An offset in an **unpowered partition never completes** and the board
**self-reboots through an SError** — measured twice on this platform, once on the V100's BAR space
(`docs/v100/arm64-nvidia-bringup.md` §"Reading GPU BARs from userspace") and once on the NPU's own
region, which is how the 2026-12-26 07:10→07:17 UTC hard reset happened: `devmem 0x14261200` (an
undefined offset inside `14260000.aipu`'s `reg = <0 0x14260000 0 0x10000>`, with `npu_top_pd`,
`npu_core0_pd`, `npu_core1_pd`, `npu_core2_pd` all reported `off-0` by
`/sys/kernel/debug/pm_genpd/pm_genpd_summary`) produced no output, the SSH channel dropped, and the
next journal begins a new boot with no shutdown record — the watchdog (`watchdog0`, `state=active
timeout=30`) reset the board. `pstore` stays empty and `CONFIG_HARDLOCKUP_DETECTOR` is not set
(`dmesg-triage.md`), so there is no stack to read afterwards.

**Read a register inside a driver**, where it runs under the driver's own power state, ordering and
timeout. There is no safe userspace offset set in these vendor regions. Everything in §2-§3 below was
obtained through the driver's own ABI (`ioctl`) or through `libnoe`, never by MMIO from userspace.

## 2. Loaded stack, and what the driver itself reports

```sh
lsmod | grep -E '^aipu|memory_group'          # aipu 98304 0 ; memory_group_manager 20480 1
ls -l /dev/aipu                                # 10:115
dmesg | grep 14260000.aipu                     # the whole probe transcript
cat /sys/class/devfreq/14260000.aipu/{governor,cur_freq,max_freq,available_frequencies}
cd /usr/src/msr1-npucap && ./msr1-npucap       # the capability read below (source: bench/npu/probe.c)
```

| Fact | Value |
|---|---|
| DT node | `aipu@14260000`, `compatible = "armchina,zhouyi"`, `status = "okay"` in every tracked tree (`dtb/msr1-c8.dts:3737`, and c5/c7/master/factory-EVB); the same node is `status="disabled"` in the stock firmware blobs |
| KMD | `AIPU KMD (v5.11.0)`, loaded from `/lib/modules/…/extra/aipu.ko` (md5 `1cfa9be5…`); the DKMS 6.0.1 build (`3282ff23…`) is `built`, **not installed**. `v3.h` is byte-identical between the two trees |
| UMD / pkgs | `libaipudrv.so.5.10.0`, `libnoe.so.0.6.0`, `libnoe` python binding `…/python3.11/dist-packages/libnoe/`; installed set is the **25Q3 generation**: `cix-noe-umd 2.0.4`, `cix-npu-driver 2.0.2`, `cix-npu-umd 1.0.0`, `cix-npu-onnxruntime 1.0.0`, `cix-llama-cpp 1.0.0` |
| Clock | devfreq `14260000.aipu`, `gov=userspace`, `cur=max=1200000000`, available `400/600/800/1200 MHz` — **already at the ceiling**, so clock is not the limiter |
| Capability (`AIPU_IOCTL_QUERY_CAP` on `/dev/aipu`) | `partitions=1 asid_cnt=32 is_homogeneous=1 gm0=4194304 gm1=0 dtcm_size=0`; `partition id=0 arch=0 isa_version=5 config=0 reg_base=0x14260000 cluster_cnt=1`; **`cluster0 core_cnt=3 en_core_cnt=3 tec_cnt=4`** |
| Probe transcript | `Adding to iommu group 5` → `sky1_npu_probe: NPU core num is 3` → `AIPU KMD (v5.11.0) probe start...` → `GM policy is shared` → `AIPU is behind an IOMMU` → 6× `init MEMORY region done: iova [0…` → `set ASID 0..5 done` → `configure cluster #0 done: en_core_cnt 0 (0x1014)`. That last line is a device open/release artifact (§3), **not** the device's core count |
| Power domains | `npu_top_pd` / `npu_core0_pd` / `npu_core1_pd` / `npu_core2_pd` exist in genpd, all `off-0`; `/sys/bus/platform/devices/14260000.aipu/power_domain` **does not exist** — nothing attached the device to them. Jobs still execute, so these domains are not on the inference path |

## 3. `en_core_cnt 0` is not the blocker — read it correctly

`configure cluster #0 done: en_core_cnt N (0x…)`, printed by `armchina-npu/zhouyi/v3.c:38`
(`zhouyi_v3_enable_core_cnt`), reports the **argument the job manager passed**, not a hardware readout
of capability. Decoding `0x1014` against the *control* register layout in `zhouyi/v3.h:39-45`
(`[17:16] partition | [12] enable | [11:8] cores enabled | [7:4] AIFF | [3:0] TEC`) gives
`enable=1, cores=0, AIFF=1, TEC=4, partition=0`.

Three facts make the zero harmless:

- **The capability field is a different register.** `v3.h:23-26` documents `CLUSTER_CONFIG_REG`
  (+0x0) as *"A1.1.1 Cluster Configuration Register (**Read-Only**) … [11:8] number of **available**
  AIPU cores"*; the `"[11:8] number of cores enabled (should be > 0)"` text at `v3.h:43` belongs to
  `CLUSTER_CONTROL_REG` (+0x4), which is what `CONFIG_CLUSTER` writes. `v3_priv.c:48-51` reads the
  **Read-Only** register and seeds `core_cnt` and `en_core_cnt` from it — that read says **3**.
- **The line fires on device open and release.** Opening `/dev/aipu` and issuing one `QUERY_CAP`
  produced two more `configure cluster … en_core_cnt 0` lines with my own pid beside them, so a
  client coming and going without submitting work writes 0 into the control field
  (`aipu_job_manager.c:1636-1652` → `enable_core_cnt(partition, idx, cfg->clusters[idx].en_core_cnt)`
  on a default cfg, then `atomic_set(&manager->is_suspend, !en_count)`).
- `aipu_priv.c:202` answers the ioctl from `atomic_read(&…en_core_cnt)`, and it returns **3**.

Things that *look* like the core count and are not:

- **`sky1_npu_probe: NPU core num is 3` is a compile-time constant** — `sky1.c:346` prints
  `CIX_NPU_PD_NUM`, not a hardware read. It is *right* here, but by construction.
- DT `core_mask = <0x03>` feeds the partition↔cluster pairing and power-domain count
  (`sky1.c:335-344`), never a core count.
- The `[7:4] AIFF=1`, `[3:0] TEC=4` in the printed word come from `GET_AIFF_NUM`/`GET_TEC_NUM` of the
  Read-Only config register (`v3.c:25-27`), i.e. they are capability values: **4 TECs per core**,
  consistent with the compiler target `X2_1204MP3`.

**Driver dispatch, settled:** the compatible string selects nothing — `sky1.c:518-534` has no `.data`.
Version comes from a hardware revision-ID register (`aipu_priv.c:79` → `zhouyi.c:107-134`) and picks
ops under `CONFIG_ARMCHINA_NPU_ARCH_V3`/`_V3_2`. ISA 5 = `AIPU_ISA_VERSION_ZHOUYI_V3` → v3 ops, which
is correct for this part. v3 and v3_2 place the cluster register at the *same* offset
(`0xC00 + 0x20*id`), so no mis-dispatch could move the core-count field; a bad revision instead fails
probe loudly (`"unidentified hardware version number"`).

## 4. Inference works here; the shipped graphs are not a valid TOPS vehicle

Working call path (this binding; the vendor script `/usr/share/cix/bin/npu/noe_sanity.py` is stale
against it and cannot run — it indexes tuples as dicts, passes a third argument to `noe_create_job`
and a fourth to `noe_get_tensor`):

```python
npu = libnoe.NPU(); npu.noe_init_context()            # -> 0
gid = npu.noe_load_graph("…/noe.cix")[1]              # -> (0, graph_id)
cfg = libnoe.noe_create_job_cfg_t()                    # dict -> cast error; omitted -> SIGSEGV
job = npu.noe_create_job(gid, cfg)[1]
npu.noe_load_tensor_from_file(job, 0, "input0.bin")
npu.noe_job_infer_sync(job, -1)                        # -> 0
out = npu.noe_get_tensor(job, libnoe.NOE_TENSOR_TYPE_OUTPUT, 0)[1]
```

Harness: **`bench/npu/noe-tops.py`** (board copy `/usr/src/msr1-bench/`); it takes the op basis as an
argument or from `graph.json`, and `--dump-out` writes output tensor 0 for comparison against the
shipped golden `output.bin`.

Measured, `/usr/share/cix/testdata/npu/`, kernel `6.6.10-cix-build-generic`, DT boot, NPU at 1.2 GHz:

| Graph | compiler target | convs | batch | median ms | output vs golden |
|---|---|---|---|---|---|
| `tflite_resnet50_1core` | `X2_1204` | 54 | 1 | **0.120** | byte-exact MATCH |
| `onnx_resnet50_3core` | `X2_1204MP3` | 90 | 1 | **3.322** | byte-exact MATCH |
| `tflite_resnet50_3core_3batch` | `X2_1204MP3` | 162 | 3 | **4.319** (1.44/img) | byte-exact MATCH |
| `tflite_alexnet_1core` | `X2_1204` | — | 28×28 input (784 B) | 0.127 | not checked |
| `tflite_alexnet_3core` | `X2_1204MP3` | — | 28×28 input (784 B) | 1.327 | not checked |

Correctness was checked two ways: the output for the shipped `input0.bin` is byte-identical to the
vendor's `output.bin`, **and** the output changes when the input is replaced with random or zero data
(so the job computes rather than replaying a canned buffer). Results are deterministic across repeats,
and reading the output 300 ms after `noe_job_infer_sync` returns identical bytes, so the sync call is
not returning before the write lands.

**None of these may be converted into a TOPS claim**, for two independent reasons:

- **The compiler's `ops_count` is not work.** Summing per-node `ops_count` gives 14.83 G for
  `onnx_resnet50_3core` and 13.97 G for `tflite_resnet50_1core`, i.e. **~7× the canonical ResNet-50
  224² MAC count (~2.05 GMAC)** — it counts lowered/tiled ops, and `profile.freq` in that file says
  1000 MHz, not the 1.2 GHz the device runs at.
- **The same model in two builds differs 27× in time** (0.120 ms vs 3.322 ms). Taken at face value the
  faster one implies ~34 TOPS on *one* core — above the whole-NPU advertised 28.8 — while the batch-3
  build implies 2.85 TOPS. A set that self-inconsistent cannot calibrate a peak. The 90-conv `MP3`
  build also carries 42 `Crop` nodes and per-H tiling, i.e. layout/shipping overhead the 54-conv build
  does not, which is where the gap lives; which of the two is representative is **unresolved**.
- **The two op-count fields in one `graph.json` disagree by exactly 2×, and its shapes belong to a
   different model.** For `tflite_resnet50_1core`: `noe-tops.py --macs 0` takes the graph-level figure
   **13,967,713,232**, while summing `nodes[0].internal_nodes[].ops_count` in the same file gives
   **6,983,856,616** — exactly half, so the graph total is an "ops = 2 × MAC"-style convention applied
   to a number whose own unit is undefined. For `tflite_alexnet_1core` the internal sum is
   **227,867,744** against ~824 M MACs from first principles on a 224²×3 input (which is what its
   `input0.bin` is: 150,528 B = 1·224·224·3), and the per-layer ratios are not even constant (conv1
   111×, conv2 7×, fc8 31×) — so it is not a scaled MAC count in any unit. The same file names tensors
   `alexnet_v2/conv3/Relu_0` while giving them shapes like `[1,12,5,5,32]` and declares
   `Placeholder_0` as `[1,28,28,1]` (784 B), which is not the input the runtime accepts. **`graph.json`
   is not the metadata of the executed graph** — the layout comes from the `.cix` itself — so an op count
   taken from it is decoration, and `--macs 0` must never feed a published figure.

So the NPU row of the scoreboard stays **"executes, no defensible peak figure"**, and the next
measurement step is a graph whose MAC count is hand-computable (§5 is why the obvious route is blocked).
What §4 *does* establish, now with device attestation (§5b), is the **submission floor**: 2000 back-to-back
`noe_job_infer_sync` calls of the 25 MB `tflite_resnet50_1core` graph run at `best 0.096 / median 0.116 ms`
with **57 ms of host CPU for the whole 2050 submissions** (~28 µs host-side each) and **+10,251 `aipu`
interrupts** over the run (~5 per inference). Any device work completing in under ~0.1 ms is therefore
overhead-bound on the submission path, not on the tensor cores — a bound no TOPS figure may ignore.

## 5. Getting a real peak number: the graph, the compiler, and the version trap

`noe_load_graph` needs a `.cix` from the vendor compiler **`cixbuild`** (ONNX + `build.cfg`).

- **`.cix` files do exist on the board** (§4 table, `/usr/share/cix/testdata/npu/*/noe.cix`) — earlier
  notes claiming otherwise were wrong.
- **`cixbuild` itself is not installed**: `command -v cixbuild` is empty, and
  `dpkg -L cix-npu-onnxruntime` ships `libaiputoolchain.so` + `libaiputoolchain_core.so` in
  `/usr/share/cix/lib/onnxruntime/` but no `cixbuild` binary.
- **Generation trap.** The community's working triple is KMD 6.1.0 / `libnoe 3.1.0` /
  `cix-noe-umd 3.1.2` / `cixbuild 6.1.3753` (`cixtech/cix-linux-main#34`), while this board is the
  25Q3 generation (`libnoe 0.6.0`, KMD 5.11.0, `cix-noe-umd 2.0.4`). A `.cix` built by 6.1.x is
  **unverified** against this runtime — mixing generations is a silent-wrong-answer risk, so acquire
  the 25Q3-era compiler or move the whole stack (KMD+UMD+compiler) together.
- **The dense-GEMM recipe** (from `cix-linux#34`, verbatim cfg): ONNX
  `torch.nn.Linear(4096, 4096, bias=False)` with input `[64,4096]`, `[Optimizer]`
  `activation_bits = 8`, `weight_bits = 8`, `bias_bits = 32`, `[GBuilder] target = X2_1204MP3`.
  MACs = M·K·N = 64·4096·4096 = **1,073,741,824**, so TOPS = 2·MACs/time is exact. Their measured
  INT8 was 2.63 ms → 0.82 TOPS, with `soms_scheduler not found!` at inference time and all work
  landing on one core — a **single-core fallback**, unresolved as compiler-side vs KMD/UMD-side
  (the thread asks CIX and gets no answer). A single-core ceiling caps any such measurement at ~1/3 of
  the NPU, so that attribution must be stated whenever the number is quoted.

**The ORT route: how far the compile gets, and where it stops.** ONNX Runtime +
`ZhouyiExecutionProvider` compiles at session creation, so `bench/npu/make-matmul.py` can generate a
graph whose MAC count is shape arithmetic — which is exactly the vehicle §4 says the vendor `.cix`
files are not. `QLinearMatMul` fails in `PrepareGraphs` (error 29). Driving that failure down stage
by stage (each stage verified, and it corrected an earlier wrong claim of mine in this section):

| step | what the runtime does | state on this board |
|---|---|---|
| 1 | `aipuold:` opens operator kernel blobs **by name** — `tpcc_transpose_i8u8_x2.bin`, `aiffcl_common_using_api_x2.bin`, … | **present, but packed**: `dpkg -S` gives `cix-npu-onnxruntime` → `/usr/share/cix/lib/onnxruntime/operator/tpccllib_x2.a` (8,809,526 B, 658 members, 623 `*_x2.bin`, including `tpcc_transpose_i8u8_x2.bin`, `tpcc_cast_fp_x2.bin`, `tpcc_eltwise_fp16_x2.bin`) and `aiffcllib_x2.a`. `find /` cannot see them because they are archive members, so "no `tpcc_*_x2.bin` anywhere" was **wrong** |
| 2 | the search path for those blobs is **`AIPULIB_PATH`**; with it unset the `openat` is **bare-relative to cwd** (`openat(AT_FDCWD, "tpcc_transpose_i8u8_x2.bin")`, seen under `strace -f`) | measured: extract both archives into one dir (`/usr/src/msr1-bench/aipu-lib/`, 722 `.bin`) and set `AIPULIB_PATH` there → **zero failed `.bin` opens remain** |
| 3 | the AIPU **device link** then runs, and fails on one symbol | `aipuold: error: undefined symbol: start_and_wait_aiff` / `>>> referenced by aiffcl_common_using_api_z5.cl` / `>>> aiffcl_common_using_api_x2.bin:(aiff_common_kernel)`. The symbol **is** shipped: `readelf -sW` on the extracted members shows `aiffcl_common_x2.bin` defining it (`00000040 288 FUNC GLOBAL DEFAULT 2`) while ~20 other `aiffcl_*` members list it `UND`. So the member that defines it is simply **not on the subgraph link line** |
| 4 | everything after that is downstream of the failed link | `init:145 Cannot find layerlib under path: ./operator:./:./lib` → `compass_runtime_midware_init:34 Cannot get valid operators library!` → `linker_v2.cpp:174 Build Subgraph error!` → error 29. The `libaipu_operator.so` that `libcompass_runtime_midware.so` `dlopen`s is genuinely **absent** (no `*operator*.so*` under `/usr/share/cix`, `/usr/src/msr1-bench`, `/usr/lib/aarch64-linux-gnu`, `/opt`), and `dpkg -V cix-npu-onnxruntime cix-npu-umd cix-noe-umd cix-npu-driver` is **clean** — so nothing was lost; the image as shipped cannot complete the link. `libaipu_layerlib.so` *is* shipped and copying it into `./`, `./operator/`, `./lib/` changes nothing |
| 5 | could `dsl_op_lib.a` be turned into it? | **no.** Its 223 members are ELF relocatable, **32-bit, machine `0x29a`** = AIPU-side device code, not an aarch64 host library |

**Correction of an earlier claim in this section.** It previously asserted that the missing
`libaipu_operator.so` was *the* blocker. The measured order says otherwise: the device link fails
first, and the operator-library message follows it. Both facts stand (the library is absent, the link
line is incomplete); which one the vendor considers the defect is not knowable from the board.

**Is the link solvable here? No, and the mechanism is settled.** [`npu-link-analysis.md`](npu-link-analysis.md)
maps the symbol across all 722 extracted kernel blobs (exactly **1** definer —
`aiffcl_common_x2.bin`, a member of `aiffcllib_x2.a`'s 64 — against **30** referencers), proves with
`strace` that the definer is *never opened* while the referencer is, shows the same result at 64³ and
64×4096×4096, enumerates every environment knob the runtime exposes (all search/output/debug paths —
none can add a member to a link line), and establishes that the standalone toolchain that performs a
complete self-contained link (`cixbuild` / `aipuold`) is absent and supplied by no installed or apt
package. Closing it needs a vendor artifact, not a board change. `bench/npu/ep-probe.py` is the durable
version of the probe: five single-node forms, each run end to end with its `aipu` IRQ delta — `MatMul`
and `Gemm` fp32 prepare and run with `maxdiff=0` and IRQ **0**, `Add` fp32, `Conv` fp32-1×1 and
`QLinearMatMul` int8 die in `PrepareGraphs` error 29, also IRQ 0.

**`MatMulInteger` compiles — and that is a trap, not a result.** `make-matmul.py --op MatMulInteger`
(int8 in, int32 out) is accepted by the EP, runs, and its output matches the numpy golden
byte-exactly: `(64,4096) int32, mismatches=0, maxdiff=0`, at `median 10.125 ms` = **0.212 TOPS**.
That number is **not** an NPU figure, and correctness could never have told us: the CPU computes the
same model exactly. The instrument that does is the process's own CPU time —
`real 2.469 user 27.254` for the Zhouyi run = **11.0 cores busy**, against `real 2.456 user 27.260`
for the same graph forced to `CPUExecutionProvider` (median `10.120 ms`, **0.212 TOPS**), with IRQ 245
(`PDCv1 … aipu`) counting **0 on all twelve CPUs** before and after. The graph never left the CPU: the
EP accepted it because it never had to compile it. `bench/npu/ort-infer.py` compares the two EPs for
exactly this reason; the comparison must be *quoted with the number* or the number is meaningless.

**All nine vendor ORT models, attested.** Reasoning about one op is weak evidence; the board ships nine
int8/QDQ models under `/usr/share/cix/testdata/npu/onnxruntime/` *for this EP*, so the question
"can the ORT route yield a defensible NPU figure on this image?" is answered by running every one of
them. `bench/npu/ort-models-attest.sh` does exactly that — each model through the vendor
`/usr/share/cix/bin/npu/run_model.py -e ZHOUYI`, wrapped in `device-attest.sh`:

| model | exit | `aipu` IRQ delta | real s / user s (user÷real) |
|---|---|---|---|
| `QLinearAdd_uint8` | **0** | **0** | 0.550 / 2.379 (4.33) |
| `bvlcalexnet-12-int8` | 1 | 0 | 1.831 / 4.113 (2.25) |
| `bvlcalexnet-12-qdq` | 1 | 0 | 2.042 / 4.223 (2.07) |
| `caffenet-12-int8` | 1 | 0 | 1.873 / 4.129 (2.20) |
| `caffenet-12-qdq` | 1 | 0 | 2.031 / 4.309 (2.12) |
| `mnist-12-int8` | 1 | 0 | 0.548 / 2.496 (4.55) |
| `mobilenetv2-12-int8` | 1 | 0 | 1.119 / 3.434 (3.07) |
| `resnet50-v1-12-int8` | 1 | 0 | 1.851 / 4.133 (2.23) |
| `vgg16-12-int8` | 1 | 0 | 4.212 / 6.308 (1.50) |

**9 for 9: zero interrupts.** Not one of the vendor's own demo models raises the `aipu` line. The eight
failures die *later than* the link above — they clear `PrepareGraphs` and die inside
`ort_session.run`, at `sequential_executor.cc:516 ExecuteKernel` with
`[UMD ERR] …/umd/src/device/aipu/aipu.cpp:206` followed by
`[ERROR][aipu_finish_job_umd:113][UMD].This API call here is invalid.` — a rejected job submission.
The one that exits **0** (`QLinearAdd_uint8`, printing `Total errors: 0`) computes on 4.33 cores with
IRQ 0: a pass on the host. So the ORT route has *two* failure modes here (prepare-time link failure for
`QLinearMatMul`-style graphs, run-time UMD job rejection for the shipped models) plus one success that
is not on the device, and no arrangement of them produces a device number.

**Node support is not execution.** The EP's verbose log is the trap: for `QLinearAdd` it prints
`IsZhouyiNodeSupport: QLinearAdd` (`zhouyi_model_wrapper.cc:137`) and
`Node supported: [1] index: [0] name: [node_QLinearA…]` (`zhouyi_execution_provider.cc:166`), which is
exactly what a person reads as "running on the NPU". What that log line licenses is *placement*, and
placement plus a byte-exact output is still compatible with the host having done everything (§5b). Read
the interrupt line, never the placement log.

**The failure stage is not stable; the interrupt count is.** Re-running one of these model files
occasionally reaches execution where the run before it reported the `undefined symbol` link error, and
the `strace` of that run opens **zero** `.bin` — so a diagnosis that quotes one error string from one
run will not reproduce for the next person. The invariant across every attempt above is IRQ 245
delta = 0, which is why §5b makes the interrupt line, not the message text, the thing a figure must be
quoted with.

**Launch gotcha that makes the vendor examples look broken.** `/usr/share/cix/bin/npu/run_model.py`
cannot be run as documented: `python3 -c "import onnxruntime"` fails with `ModuleNotFoundError`, because
the EP ships as **wheels** in `/usr/share/cix/pypi/` (`onnxruntime_zhouyi-1.19.0-cp311-cp311-linux_aarch64.whl`,
`ZhouyiOperators_x2-24.12.16-py3-none-any.whl`) and nothing installs them. Use an unpacked copy on
`PYTHONPATH` (`/usr/src/msr1-bench/ort`, holding `onnxruntime/` + `ZhouyiOperators/`); the C++
`libonnxruntime.so.1.19.0` under `/usr/share/cix/lib/onnxruntime/` is a separate, already-installed copy
and does not help the python import.

### 5b. Device attestation — the two tests every NPU figure must pass

`bench/npu/device-attest.sh [-n NCORES] -- CMD…` measures both, for any command:

1. **`/proc/interrupts` IRQ `aipu` summed over all CPUs**, before and after the timed loop.
2. **`user` ÷ `real`** across the loop. Device execution parks in `ioctl`/`poll`, so ≪ 1 core-second
   per wall second is expected; ≈ the core count means the host did the work.
   `-n` overrides `nproc` for that band when the command is deliberately single- or few-threaded.

Both numbers come from one shell (`bash` where present) and every value is validated before a verdict
is printed, because the obvious implementations are wrong here in ways that *look* plausible:
`/proc/stat` totals include idle, so their delta is ≈ `nproc × real` for every command; `/usr/bin/time`
is not installed; and under `dash` `TIMEFORMAT` is ignored, so `time` prints `real 0m11.000s` and a
three-number parser returns `real=0.000 user=11.000` — self-consistent nonsense that once got read as
"consistent with device execution" for a process that had died in 0 s. A measurement that does not
parse prints **`NOT MEASURED`**, never a verdict. The child's stderr is kept off the timing channel
(FD 3), or a traceback's last line becomes the timing line.

Applied, both sides measured (`bench/npu/device-attest.sh`, board):

| run | `real` | host `user` | ratio | IRQ `aipu` delta | verdict |
|---|---|---|---|---|---|
| ORT `MatMulInteger`, 2000 iters | 20.970 s | 247.186 s | **11.79** (nproc 12) | 0 | **host** |
| `.cix` `tflite_resnet50_1core`, 2050 infer | 0.293 s | 0.057 s | **0.19** | **+10,251** | **device** |

The IRQ line therefore moves for real device work (~5 per inference on the `.cix` path), which is what
makes IRQ 0 during the ORT run affirmative evidence that nothing reached the device. Note what does
**not** distinguish them: `strace -f` shows the ORT path opens `/dev/aipu` exactly like the `noe` path
does (one `openat("/dev/aipu…") = fd` in each) — **opening the device is not submitting to it.** Never
quote an NPU TOPS figure that has not passed the CPU-time test, and never call the IRQ test a
*refutation* on a machine where the driver may poll: on this one it is decisive only because the same
line is measured to move for known device work.

## 6. What the advertised numbers actually mean

| Figure | Source | Dtype stated? |
|---|---|---|
| `45 TOPS (NPU 28.8 TOPS)` | Minisforum MS-R1 product page | **No** — no INT8/INT4/INT2, no dense/sparse qualifier anywhere on the page, and **no decomposition of the 45** |
| `Arm-China Zhouyi, 30 TOPS — Supports INT4/INT8/INT16/FP16/TF32` | [SBCwiki CD8180/P1](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/) | **No** — the dtype list is what the NPU *supports*, not the basis of the 30 |

No reachable source decomposes the 45, and none states the dtype or sparsity of either figure.
The figure shapes are consistent with the board's measured clock, which is the only arithmetic
justification available (`TOPS = cores × MACs/cycle × 2 ops × clock`, NPU at 1.2 GHz, 3 cores):

| Claim | implied MACs/cycle/core (3 cores @ 1.2 GHz) | per TEC (4 TEC/core) |
|---|---|---|
| 28.8 TOPS | **4000** (exact) | 1000 |
| 30 TOPS | 4167 | 1042 |

The exactness of 4000 is suggestive of a round MAC-array geometry, but it does **not** identify the
dtype: if 28.8 were INT4 or 2:4-sparse, INT8 dense would be ≈14.4 TOPS; if it is INT8 dense, INT4 is
≈57.6. Until a real INT8 dense GEMM runs on the device, the dtype of the vendor number is
**unresolved** and no scoreboard line may attribute one. (Data point, not proof of the marketing basis:
CIX's own model zoo deploys INT8 — every `build.cfg` in `cixtech/ai_model_hub` sets
`activation_bits = 8`.) Independent corroboration of the geometry, not of the dtype: the compiler target
`X2_1204MP3` in every shipped `graph.json`, decoded as 3 cores × 4 TECs, matching the driver's
`core_cnt=3 tec_cnt=4`.

## 7. Bandwidth that bounds what any engine can sustain

Do not confuse these with peak TOPS: the `ci700_gclk0` fabric is fixed at 1.5 GHz → ~44 GB/s CPU↔DRAM
(`community-intel.md`, cixtech/bios#3; 1.7 GHz → 48 GB/s, ≥1.8 GHz → watchdog resets under GPU load),
and the NPU's own memory port is ~23-24 GB/s (`npu_memclk` 750 MHz). The NPU's value is therefore
compute-dense work (prefill), not weight-streaming decode.
