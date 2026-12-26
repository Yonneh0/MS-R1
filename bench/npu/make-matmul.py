#!/usr/bin/env python3
"""Generate a dense INT8 matrix-multiply ONNX model whose MAC count and expected output are both
arithmetic.

WHY: no NPU TOPS figure is defensible on this board yet, because every compiled graph reachable
through `libnoe` is a vendor model whose arithmetic cannot be checked - the shipped graphs' own
`ops_count` is ~7x canonical ResNet-50 MACs and two builds of "the same" model imply 34 vs 1.23
TOPS (docs/platform/npu-zhouyi.md sec.4). The only way out is a graph whose operation count comes
from its shape:

    MACs = M * K * N        TOPS = 2 ops/MAC * MACs * runs / seconds

Both numbers are then arithmetic, not interpretation, and the expected output is computed here in
int64 so a "fast" result can be told apart from a wrong one.

OP FORM MATTERS. `MatMulInteger` is rejected by the vendor runtime, verbatim from the EP's own log:
"Operators of type `MatMulInteger` are not supported by ZHOUYI. MatMulInteger node `gemm` will not
be assigned to ZHOUYI." - such a session still runs, on the CPU, and reports identical timings.
`QLinearMatMul` (fully quantized, int8 in / int8 out) is the form the accelerator is expected to
take; verify placement with bench/npu/ort-infer.py --loglevel 0 before believing any number.

Default shape 64 x 4096 x 4096 is the one the community NPU report used
(cixtech/cix-linux-main issue 34, which reported 0.82 TOPS for it), so results are comparable:
MACs = 64*4096*4096 = 1073741824 = 1.073741824 GMAC.

Usage:
    python3 make-matmul.py --op QLinearMatMul --out /tmp/qlmm.onnx
    python3 ort-infer.py --model /tmp/qlmm.onnx --macs 1073741824 --verify /tmp/qlmm.onnx
"""
import argparse

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

X_SCALE, W_SCALE = 0.01, 0.01


def build(m, k, n, op, seed):
    """Return (model, input A, expected int8/int32 output)."""
    rng = np.random.default_rng(seed)
    a = rng.integers(-127, 128, size=(m, k), dtype=np.int8)
    b = rng.integers(-127, 128, size=(k, n), dtype=np.int8)
    acc = a.astype(np.int64) @ b.astype(np.int64)   # the exact product, before any requantizing

    inputs = [helper.make_tensor_value_info("A", TensorProto.INT8, [m, k])]

    if op == "MatMulInteger":
        # Zero points 0 keep the arithmetic exactly the int8 dot product: MACs stay M*K*N with no
        # correction term. Output is the int32 accumulator.
        init = [numpy_helper.from_array(b, "B"),
                numpy_helper.from_array(np.zeros([1], dtype=np.int8), "a_zero"),
                numpy_helper.from_array(np.zeros([n], dtype=np.int8), "b_zero")]
        node_inputs = ["A", "B", "a_zero", "b_zero"]
        out, out_type = acc.astype(np.int32), TensorProto.INT32
    elif op == "QLinearMatMul":
        # y = clamp(round(acc * x_scale * w_scale / y_scale) + y_zp). y_scale is derived from the
        # real accumulator range so the int8 result neither saturates nor collapses to zero: the
        # real product magnitude is acc * x_scale * w_scale, and that range must map to ~[-127,127].
        real_max = float(np.abs(acc).max()) * X_SCALE * W_SCALE
        y_scale = real_max * 1.002 / 127.0
        zp_a = numpy_helper.from_array(np.array(0, dtype=np.int8), "a_zp")
        zp_w = numpy_helper.from_array(np.array(0, dtype=np.int8), "w_zp")
        init = [numpy_helper.from_array(np.array(X_SCALE, dtype=np.float32), "a_scale"), zp_a,
                numpy_helper.from_array(b, "B"),
                numpy_helper.from_array(np.array(W_SCALE, dtype=np.float32), "w_scale"), zp_w,
                numpy_helper.from_array(np.array(y_scale, dtype=np.float32), "y_scale"),
                numpy_helper.from_array(np.array(0, dtype=np.int8), "y_zp")]
        node_inputs = ["A", "a_scale", "a_zp", "B", "w_scale", "w_zp", "y_scale", "y_zp"]
        requant = acc * (X_SCALE * W_SCALE / y_scale)
        out = np.clip(np.floor(np.abs(requant) + 0.5) * np.sign(requant), -127, 127).astype(np.int8)
        out_type = TensorProto.INT8
    else:
        raise SystemExit("op %r not implemented" % op)

    node = helper.make_node(op, node_inputs, ["Y"], name="gemm")
    graph = helper.make_graph([node], "dense_int8_gemm", inputs,
                             [helper.make_tensor_value_info("Y", out_type, [m, n])], initializer=init)
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)])
    model.ir_version = 8
    onnx.checker.check_model(model)
    return model, a, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--m", type=int, default=64)
    ap.add_argument("--k", type=int, default=4096)
    ap.add_argument("--n", type=int, default=4096)
    ap.add_argument("--op", default="QLinearMatMul", choices=["QLinearMatMul", "MatMulInteger"])
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    model, a, expect = build(args.m, args.k, args.n, args.op, args.seed)
    onnx.save(model, args.out)

    macs = args.m * args.k * args.n
    # Products printed separately: the count is the argument, so it must be checkable by eye.
    print("wrote %s  op=%s ir=%d opset=13" % (args.out, args.op, model.ir_version))
    print("A=[%d,%d] B=[%d,%d] -> MACs = %d x %d x %d = %d (%.9f GMAC)"
          % (args.m, args.k, args.k, args.n, args.m, args.k, args.n, macs, macs / 1e9))
    print("TOPS = 2 x %d x runs / seconds" % macs)
    np.save(args.out + ".input.npy", a)
    np.save(args.out + ".ref.npy", expect)
    print("fixed input -> %s.input.npy   expected Y %s -> %s.ref.npy  sum=%d absmax=%d"
          % (args.out, expect.dtype, args.out, int(expect.sum()), int(np.abs(expect).max())))


if __name__ == "__main__":
    main()
