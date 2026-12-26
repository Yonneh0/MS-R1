# NPU device-link analysis — `start_and_wait_aiff` and the `QLinearMatMul` compile failure

**Verdict:** the link is **not closable board-side with the shipped SDK.** The Zhouyi EP builds a fixed
per-op kernel set for `QLinearMatMul`-int8 that references `start_and_wait_aiff` but omits its only
definer; every environment knob on the runtime is a *search path for named opens*, not a way to add a
member to the link line; and the standalone toolchain that would perform a complete self-contained link
(`cixbuild` / `aipuold`) is absent and supplied by no installed or apt package. §6 names what a fix
would require.

Companion to [`npu-zhouyi.md`](npu-zhouyi.md) §5 (the failure stage-table); this file is the mechanism
and the solvability answer. All claims tagged; commands are read-only, run on R1 against
`/usr/src/msr1-bench/aipu-lib/` (722 extracted `.bin`), `/usr/share/cix/lib/onnxruntime/`, and the
`onnxruntime_zhouyi` wheel.

## 1. The failure, in order

`QLinearMatMul` (int8) is accepted by `ZhouyiExecutionProvider`, then fails at `PrepareGraphs`:

```
aipuold: error: undefined symbol: start_and_wait_aiff
>>> referenced by aiffcl_common_using_api_z5.cl
>>>               /usr/src/msr1-bench/aipu-lib/aiffcl_common_using_api_x2.bin:(aiff_common_kernel)
[ONNXRuntimeError] : 1 : FAIL : zhouyi_model_impl.cc:211 PrepareGraphs ... Error code: 29
```

`[MEASURED]` — reproduced with a 64×64×64 int8 `QLinearMatMul` session created under
`PYTHONPATH=/usr/src/msr1-bench/ort AIPULIB_PATH=/usr/src/msr1-bench/aipu-lib`. The messages after it
(`Cannot find layerlib`, `Cannot get valid operators library`, `linker_v2.cpp:174 Build Subgraph error`)
are downstream of the failed link, not a second independent blocker. `[MEASURED]` ordering above;
consistent with `npu-zhouyi.md` §5 step 4.

## 2. Symbol map — one definer, many referencers, and a family

- `start_and_wait_aiff` has exactly **one definer** in the extracted set: `aiffcl_common_x2.bin`,
  `00000040 T` — a 288-byte `FUNC GLOBAL DEFAULT`, section 2. `[MEASURED]` — `nm` / `readelf -sW` over
  every `*.bin`.
- **30** of the 722 extracted kernels reference it **undefined**; the strace names the immediate
  referencer as `aiffcl_common_using_api_x2.bin:(aiff_common_kernel)`. `[MEASURED]` — per-file `nm`
  loop; strace §3.
- `aiff_fc_x2.bin` defines a *different* symbol, `start_and_wait_aiff_fc` — not a second definer of the
  missing one. `[MEASURED]` — `nm`.
- This is a **family**, not a one-off: many helper symbols are undefined-but-defined-in-a-sibling-`.bin`,
  each definer a dedicated `*_common_*`/`*_utils_*` kernel — `start_aiff`, `dma_copy`, `dma_3d_move`,
  `start_dma_3d_move`, `wait_dma_3d_move`, `dma_copy_ddr2sm`, `dma_3d_move_sm2ddr`,
  `start_dma_3d_move_with_mode` (← `aiffcl_common_x2.bin`); `rsqrt_ngamma_only_shift`,
  `mean_rsqrt_ngamma` (← `rsqrt_ngamma_x2.bin`); `get_int64_sum`, `accumulate` (←
  `int64_sum_utils_x2.bin`); `scale_func`, `shuffle_func` (← `shuffle_block_common_x2.bin`);
  `get_variance_of_channel_base` (← `channel_base_utils_x2.bin`); `mean_quant`, `mean_quant_only_shift`
  (← `mean_quant_x2.bin`); `eltwise_mul` (← `gru_utils_x2.bin`); `div_32bit` (← `div_32bit_x2.bin`);
  `int_div_on_lm` (← `div_x2.bin`). `[MEASURED]` — undefined∩defined cross-tab over the same set. The
  SDK keeps common helpers in separate archive members that a given op's link line may or may not
  include; `QLinearMatMul`-int8's line omits the one it needs.

The definer **is shipped**: `aiffcl_common_x2.bin` is a member of `aiffcllib_x2.a` (64 members).
`[MEASURED]` — `ar t /usr/share/cix/lib/onnxruntime/operator/aiffcllib_x2.a`. So this is a
link-composition omission, not a missing file.

## 3. The link-line proof (strace)

A single `QLinearMatMul`-int8 session under `strace -f -e trace=openat`, with `AIPULIB_PATH` set to the
722-file extraction, opens **exactly two** `.bin`:

| opened | times | role |
|---|---|---|
| `tpcc_transpose_i8u8_x2.bin` | 1 | the lowering's transpose kernel |
| `aiffcl_common_using_api_x2.bin` | 2 | the referencer of `start_and_wait_aiff` |
| `aiffcl_common_x2.bin` (**the definer**) | **0** | never requested |

`[MEASURED]` — `strace … 2>&1 | grep -oE '[A-Za-z0-9_./-]+\.bin' | sort | uniq -c`; definer count `0`.

This is the decisive fact: `AIPULIB_PATH` is honoured (the referencer **is** found and opened there), so
the failure is **not** a search-path problem. The definer is simply never placed on the link line, and a
search-path knob cannot add a member that is never requested.

**Shape-independent** (`[MEASURED]`): the same two opens, the same zero opens of the definer, and the same
`undefined symbol` at the same `PrepareGraphs` stage, for `QLinearMatMul` int8 at **64×64×64** and at
**64×4096×4096** (`bench/npu/make-matmul.py --op QLinearMatMul --m 64 --k 4096 --n 4096`, run through
`bench/npu/ort-infer.py` under `strace -f -e trace=openat`). So it is the op's kernel set, not a
coincidence of one small graph.

**What the EP does accept** (`[MEASURED]`, `bench/npu/ep-probe.py`, which runs each single-node form
end to end and reports the `aipu` interrupt delta for that run): `MatMul` fp32 and `Gemm` fp32 both
complete with `maxdiff=0` and **`aipu_irq_delta=0`**; `Add` fp32, `Conv` fp32 (1×1) and
`QLinearMatMul` int8 all die in `PrepareGraphs` with error 29, also with **0**. Two shapes of success
and three of failure, and not one interrupt: the accepted forms are computed by the host, and the
int8 matmul — the one form that would have produced a controllable op count — cannot be prepared.

## 4. Knobs — what is configurable, and what is not

Environment-variable-like tokens across every `/usr/share/cix/lib/onnxruntime/*.so*`
(`strings -a | grep -aE '^[A-Z][A-Z0-9_]{4,}$'`, deduped):

| knob | kind | can it add the definer to the link? |
|---|---|---|
| `AIPULIB_PATH` | search path for named `.bin` opens | no — strace §3 |
| `OPERATOR_PATH` | search path (operator / layerlib dir) | no |
| `GRAPH_PATH`, `INTERMIDIATE_PATH`, `SIMULATOR_PATH` | input / output / simulator paths | no |
| `DUMP_FILE` | debug dump output | no (diagnostic only) |
| `UMD_LOG_LEVEL`, `UMD_LOG_TIMESTAMP` | logging | no |

`[MEASURED]` — the sweep above; these are the only env-shaped tokens in the runtime libs. **There is no
extra-path, load-order, or preload variable.** The op→kernel selection is compiled into the EP
(`libonnxruntime.so.1.19.0`; the `onnxruntime_zhouyi` wheel is a standard ONNX Runtime python package
with no kernel-list config), so it is not user-editable. `[MEASURED]` — wheel `namelist()`; no
`getenv`-reachable kernel list.

Residual: a disassembly-level audit of every `getenv` call would make "no knob" airtight; the string
surface is conclusive for a practical verdict but is not a proof against a dynamically-constructed name.
`[INFERRED]` boundary, stated for honesty.

## 5. The toolchain that could do a complete link is absent

`aipuold` is **not a program on this system**: `command -v aipuold` and `find / -name 'aipuold*'` are
empty, and `dpkg -S aipuold` finds no owner. The `aipuold:` prefix and the `undefined symbol` /
`>>> referenced by` strings are emitted **in-process** by `libaiputoolchain_core.so` (the 96 MB
LLVM-based toolchain library); `libaipu_buildingtool.so` carries `Can NOT find aipuold in PATH`.
`[MEASURED]` — `command -v`, `find`, `dpkg -S`, `strings`.

No package or wheel supplies a compiler: `apt-cache search cixbuild/aipu/zhouyi` is empty; the four
`/usr/share/cix/pypi/*.whl` are runtime-only (`ZhouyiOperators_x2`, `libnoe`, `noe_engine`,
`onnxruntime_zhouyi`); `find / -name 'cixbuild*' -o -name '*aipuold*'` is empty. `[MEASURED]`.

So the in-process link is the only link this image has, and it is the one that fails.

## 6. Verdict, and what would have to be true to close it

**Not solvable board-side with the shipped SDK.** Mechanism: the EP's per-op kernel set for
`QLinearMatMul`-int8 omits `aiffcl_common_x2.bin`, the sole definer of `start_and_wait_aiff`; the
runtime's knobs are search paths, not link-line additions; and the standalone toolchain that would do a
complete self-contained link is absent and unpackageable.

For route (a) to exist, **one** of these would have to be true — none is, on this image:

1. The EP's op→kernel dependency table for `QLinearMatMul`-int8 included `aiffcl_common_x2.bin` (a
   vendor fix inside `libonnxruntime` / `libcompass_runtime_midware`, not reachable by config).
2. A link-time knob existed that appends a definer to the subgraph link line (none found; §4).
3. The generation-matched `cixbuild` / `aipuold` toolchain were installed (absent; §5).

The next input is therefore a **vendor artifact, not a board change**: either a corrected
`cix-npu-onnxruntime` / EP build whose `QLinearMatMul` lowering links `aiffcl_common_x2.bin`, or the
`cixbuild` / `aipuold` toolchain for this AIPU generation. Neither is in the shipped image or in apt.
The only places such an artifact could originate are the CIX org repos already flagged unread in
[`../sources/cix-source-map.md`](../sources/cix-source-map.md) §6 (`cixtech/ai_model_hub`,
`cix_p1_ubuntu_adaption_debs`) or a vendor SDK drop — none is on the board.

Note (separate, downstream): even a closed link would still face the genuinely-absent
`libaipu_operator.so` (`npu-zhouyi.md` §5 step 4). That is a second vendor artifact, not something this
analysis resolves; it is recorded so the verdict is not over-read as "closing the link is sufficient".
Its absence is now a filesystem measurement, not an assumption: `find / -xdev -name 'libaipu_operator*'`
returns nothing, and no `libaipu_ir*` / `libnoeapi*` / `libedge*` exists either, while `/usr/src/npu-upstream`
(the driver tree) contains no `.so` at all. What does ship — `/opt/cix` demos, the `/opt/ltp` AITF suite
(whose `model_build.py` needs the absent `AIPUBuilder`), and the `graph.json` + `aipu.bin` model set in
`/usr/share/cix/testdata/npu` — is inventoried with each part's verdict in
[`npu-zhouyi.md`](npu-zhouyi.md) §4b, which also records that `libnoe` is runtime-only (`nm -D` shows
`noe_create_job`/`noe_add_batch`/`noe_set_freq`, no graph-building symbol). The consequence for this
document is that the Zhouyi EP link is the **only** remaining route to a compiled exact-MAC graph: there
is no on-board compiler to fall back to.

## 7. Reproduce (read-only)

```sh
# symbol map: who defines / references start_and_wait_aiff
cd /usr/src/msr1-bench/aipu-lib
for f in *.bin; do nm "$f" 2>/dev/null | awk -v F="$f" '$3=="start_and_wait_aiff"{print F": "$0}'; done
ar t /usr/share/cix/lib/onnxruntime/operator/aiffcllib_x2.a | grep -x aiffcl_common_x2.bin

# link-line proof: which .bin a QLinearMatMul session actually opens.
# make-matmul.py writes the int8 graph; ort-infer.py creates the session and runs it once.
python3 /usr/src/msr1-bench/make-matmul.py --op QLinearMatMul --m 64 --k 4096 --n 4096 --out /tmp/q.onnx
strace -f -e trace=openat -qq -o /tmp/q.str timeout 100 \
  env PYTHONPATH=/usr/src/msr1-bench/ort AIPULIB_PATH=/usr/src/msr1-bench/aipu-lib \
  python3 /usr/src/msr1-bench/ort-infer.py --model /tmp/q.onnx --macs 1 --iters 1 --warmup 0 \
        --no-cpu-compare --loglevel 3 >/tmp/q.out 2>&1
grep -oE '/[A-Za-z0-9_./-]+\.bin' /tmp/q.str | sed 's#.*/##' | sort | uniq -c   # -> 2 files, not the definer
grep -oE 'undefined symbol: [a-zA-Z_]+' /tmp/q.out                               # -> start_and_wait_aiff
# which single-node forms the EP prepares at all, each with its aipu IRQ delta:
env PYTHONPATH=/usr/src/msr1-bench/ort AIPULIB_PATH=/usr/src/msr1-bench/aipu-lib \
  python3 /usr/src/msr1-bench/ep-probe.py

# knobs present in the runtime
strings -a /usr/share/cix/lib/onnxruntime/*.so* | grep -aE '^[A-Z][A-Z0-9_]{4,}$' | sort -u
```
