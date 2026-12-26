# Zhouyi NPU (AIPU) — state, why it enables zero cores, and what the advertised TOPS means

> The NPU is the single largest performance item on this board: the vendor markets **45 TOPS combined,
> 28.8 TOPS from the NPU alone** ([Minisforum MS-R1 product page](https://www.minisforum.com/products/ms-r1),
> verbatim `45 TOPS (NPU 28.8 TOPS)`). **The NPU currently contributes zero.** This file is the current
> state, the mechanism that blocks it, and the metric basis for the target number.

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
timeout. There is no safe userspace offset set in these vendor regions.

## 2. What is loaded and what it says

```sh
lsmod | grep -E '^aipu|memory_group'          # aipu 98304 0 ; memory_group_manager 20480 1
ls -l /dev/aipu                                # 10:115
dmesg | grep 14260000.aipu                     # the whole probe transcript
cat /sys/class/devfreq/14260000.aipu/{governor,cur_freq,max_freq,available_frequencies}
```

| Fact | Value |
|---|---|
| DT node | `aipu@14260000`, `compatible = "armchina,zhouyi"`, `status = "okay"` in every tracked tree (`dtb/msr1-c8.dts:3737`, and c5/c7/master/factory-EVB); the same node is `status="disabled"` in the stock firmware blobs |
| KMD | `AIPU KMD (v5.11.0)`, loaded from `/lib/modules/…/extra/aipu.ko` (md5 `1cfa9be5…`); the DKMS 6.0.1 build (`3282ff23…`) is `built`, **not installed** |
| UMD | `/usr/share/cix/lib/libaipudrv.so.5.10.0`, `libnoe.so.0.6.0`; pkgs `cix-npu-driver 2.0.2`, `cix-npu-umd 1.0.0`, `cix-npu-onnxruntime 1.0.0` |
| Clock | devfreq `14260000.aipu`, `gov=userspace`, `cur=max=1200000000`, available `400/600/800/1200 MHz` — **already at the ceiling**, so clock is not the blocker |
| Probe transcript | `Adding to iommu group 5` → `sky1_npu_probe: NPU core num is 3` → `GM policy is shared` → `AIPU is behind an IOMMU` → 6× `init MEMORY region done: iova [0…` → `set ASID 0 done` → **`configure cluster #0 done: en_core_cnt 0 (0x1014)`** |
| Power domains | `npu_top_pd` / `npu_core0_pd` / `npu_core1_pd` / `npu_core2_pd` exist in genpd, all `off-0`; `/sys/bus/platform/devices/14260000.aipu/power_domain` **does not exist** — nothing attached the device to them |

## 3. The zero-core mechanism (from the vendor KMD source, `/usr/src/aipu-5.11.0`)

`configure cluster #0 done: en_core_cnt 0 (0x1014)` is printed by
`armchina-npu/zhouyi/v3.c:38` (`zhouyi_v3_enable_core_cnt`). Decoding the printed `0x1014` against the
register layout documented in `zhouyi/v3.h:39-45`:

```
Cluster Control Register: [17:16] partition ID | [12] cluster enable | [11:8] cores enabled
                          [7:4] AIFF enabled per core | [3:0] TEC enabled per core
0x1014 → enable=1, cores=0, AIFF=1, TEC=4, partition=0
```

The vendor comment on that field is `"[11:8] number of cores enabled (**should be > 0**)"`. So the
driver enabled the cluster with **zero cores** — and it did so because it got that zero from the
hardware:

```c
/* zhouyi/v3.c:24-26 — the AIFF and TEC counts come from the device's own config register */
u32 nums = GET_NUMS(aipu_read32(partition->reg, CLUSTER_CONFIG_REG(cluster_id)));
u32 en_aiff_cnt = GET_AIFF_NUM(nums);   /* -> 1 */
u32 en_tec_cnt  = GET_TEC_NUM(nums);    /* -> 4 */
u32 config = CONFIG_CLUSTER(partition->id, en_core_cnt, en_aiff_cnt, en_tec_cnt);
```

and the value it passed for `en_core_cnt` is `partition->clusters[...].core_cnt`, which is assigned in
exactly one place, `zhouyi/v3_priv.c:49`:

```c
val = aipu_read32(partition->reg, CLUSTER_CONFIG_REG(clusters[2*iter]));
partition->clusters[cluster_cnt - 1].core_cnt = GET_AIPU_CORE_NUM(val);   /* (val >> 8) & 0xF */
atomic_set(&partition->clusters[cluster_cnt - 1].en_core_cnt, GET_AIPU_CORE_NUM(val));
```

**`[11:8]` is a control field, not a capability field.** Reading it back at probe time therefore
reports what is enabled (reset value 0), not what exists — and the only writer of a non-zero core count
is `zhouyi_v3_enable_core_cnt` itself, whose input is that same read-back. Through this driver's
own paths the count can never become non-zero: it is a closed loop that starts at 0. The AIFF=1/TEC=4
values prove the register is answering, so this is not a dead bus read.

Two things that *look* like the core count and are not:

- **`sky1_npu_probe: NPU core num is 3` is a compile-time constant.** It is
  `armchina-npu/sky1/sky1.c:346` printing `CIX_NPU_PD_NUM`, not a hardware read. Do not quote it as
  evidence that three cores were detected.
- The DT `core_mask = <0x03>` and `cluster-partition = <0x00 0x00>` cells feed the **partition↔cluster
  pairing** loop (`v3_priv.c:43`, `partition->id == clusters[2*iter+1]`), not a core count.

**What has to supply a non-zero count, and is not doing so:** something must set `[11:8]` before this
read — firmware/SCP powering the cluster, or a KMD that writes the count from a real capability source
(the power-domain list, `ID_AA64…`, an eFuse, or DT). Given all four `npu_*_pd` domains sit `off-0` and
the device has no `power_domain` attachment, the strong candidate is **cluster power/management
ownership**: the domain is never turned on, so the cluster's own state never advertises its cores.
That is the line to work, and it must be done **in the driver** (§1), not with `devmem`.

Still open, in order: (a) find any writer of the control field in the newer 6.0.1 KMD
(`/usr/src/aipu-6.0.1`) — if 6.0.1 has a capability source, installing the already-built 6.0.1 module
is the cheap test; (b) determine who owns `npu_top_pd`/`npu_core*_pd` (SCMI `protocol@11`, phandle
`0x5e`) and what the vendor expects to power the cluster; (c) only then measure.

## 4. What the advertised numbers actually mean

| Figure | Source | Dtype stated? |
|---|---|---|
| `45 TOPS (NPU 28.8 TOPS)` | Minisforum MS-R1 product page | **No** — no INT8/INT4/INT2, no dense/sparse qualifier anywhere on the page |
| `Arm-China Zhouyi, 30 TOPS — Supports INT4/INT8/INT16/FP16/TF32` | [SBCwiki CD8180/P1](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/) | **No** — the dtype list is what the NPU *supports*, not the basis of the 30 |

No reachable source decomposes the 45, and none states the dtype or sparsity of either figure.
The figure shapes are consistent with the board's measured clock, which is the only arithmetic
justification available (`TOPS = cores × MACs/cycle × 2 ops × clock`, NPU at 1.2 GHz, 3 domains):

| Claim | implied MACs/cycle/core (3 cores @ 1.2 GHz) | per TEC (4 TEC/core) |
|---|---|---|
| 28.8 TOPS | **4000** (exact) | 1000 |
| 30 TOPS | 4167 | 1042 |

The exactness of 4000 is suggestive of a round MAC-array geometry, but it does **not** identify the
dtype: if 28.8 were INT4 or 2:4-sparse, INT8 dense would be ≈14.4 TOPS; if it is INT8 dense, INT4 is
≈57.6. Until a real INT8 dense GEMM runs on the device, the dtype of the vendor number is
**unresolved** and no scoreboard line may attribute one. (Data point, not proof of the marketing basis:
CIX's own model zoo deploys INT8 — every `build.cfg` in `cixtech/ai_model_hub` sets
`activation_bits = 8`.)

**Measurement requires a compiled graph.** The runtime path is `libnoe`
(`noe_init_context → noe_load_graph → noe_job_infer_sync`), and `noe_load_graph` takes a `.cix` binary
produced by the vendor compiler **`cixbuild`** from an ONNX model + `build.cfg` (per
`cixtech/ai_model_hub`, e.g. `cixbuild cfg/build.cfg`). No `.cix` is on the board, and no published
AIPU/Sky1 TOPS or latency figures were found in that zoo (its `## Performance` sections are empty), so
there is nothing external to sanity-check against yet. Whether the SDK ships a synthetic
GEMM/conv self-test is unverified — settle with:

```sh
ls /usr/share/cix/bin/npu/; ls /usr/share/cix/lib/ | grep -i -E 'bench|gemm'
python3 -c "import libnoe; print([x for x in dir(libnoe) if 'bench' in x.lower() or 'gemm' in x.lower()])"
```

## 5. The rest of the scoreboard (measured, same 2-ops basis)

| Engine | Measured | Ceiling/basis |
|---|---|---|
| CPU | **21.4 TOPS int8** (SVE2 `SMMLA`, MT); 2.66 ST; fp32 SVE2 345 GFLOPS MT | 1024 int8 ops/cycle/core on A720 (derived from 2.66 TOPS ÷ 2.6 GHz); aggregate core-clock 4×2.6 + 4×2.4 + 4×1.8 = 27.2 GHz → 27.9 TOPS bound ⇒ **21.4 is ~77 %**. A520 SMMLA rate assumed equal — unverified |
| Mali Immortalis-G720 MC10 | **8.04 TOPS int8** (`int8_dp`), **4.49 TFLOPS fp16** (OpenCL) / 4.93 TFLOPS (Vulkan `half4`), fp32 2.3 TFLOPS | 10 shader cores @ **1.0 GHz** (devfreq ceiling; `clpeak` capture `evidence/gpu/clpeak-20261222.txt`) ⇒ ~804 int8 ops/cycle/core |
| NPU | **0** | see §2-§3 |

So the demonstrated machine total today is **≈29 TOPS**, and the operator's benchmark of "4.9" is the
**Mali fp16 TFLOPS** figure — which is a different unit from TOPS int8 and not the machine's best
number. Closing to the advertised 45 means enabling the NPU, not tuning the CPU or GPU.

**Bandwidth caps that bound what any of these engines can sustain** (do not confuse with peak TOPS):
the `ci700_gclk0` fabric is fixed at 1.5 GHz → ~44 GB/s CPU↔DRAM (`community-intel.md`, cixtech/bios#3;
1.7 GHz → 48 GB/s, ≥1.8 GHz → watchdog resets under GPU load), and the NPU's own memory port is
~23-24 GB/s (`npu_memclk` 750 MHz). The NPU's value is therefore compute-dense work (prefill), not
weight-streaming decode.
