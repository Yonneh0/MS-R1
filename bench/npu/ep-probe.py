#!/usr/bin/env python3
"""Probe which ONNX op forms the vendor Zhouyi EP actually takes AND prepares on this board.

An EP accepting a node is not enough, twice over. A graph can be accepted and die during prepare
(int8 `QLinearMatMul`: `aipuold: error: undefined symbol: start_and_wait_aiff` -> `PrepareGraphs`
error 29, with `AIPULIB_PATH` set so the kernel blobs themselves open fine -- mechanism in
docs/platform/npu-link-analysis.md), and a graph can be accepted, run, and return a *correct* answer
that the CPU computed. So each form is tested end to end (accept -> prepare -> run -> compare to an
exact numpy result) AND against the `aipu` interrupt line, whose delta is reported per case: a nonzero
delta is the only thing here that says the NPU did the work (+10,251 over 2,050 `.cix` inferences is
what a real device run looks like; docs/platform/npu-zhouyi.md §5b).

Not benchmarking: shapes stay small so a failing form fails fast.
Run it as root (or with permission to read /proc/interrupts, which is world-readable).
Needs the vendor EP on the path: `PYTHONPATH=/usr/src/msr1-bench/ort python3 ep-probe.py` -- the
system python3 has no `onnxruntime` (the EP ships as wheels in /usr/share/cix/pypi/).
"""
import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
import onnxruntime as ort
import re

M = K = N = 64


def aipu_irq():
    """Sum the per-CPU counters on the `aipu` line of /proc/interrupts; None if there is no such line."""
    try:
        with open("/proc/interrupts") as f:
            for line in f:
                if re.search(r"aipu\s*$", line):
                    return sum(int(x) for x in line.split()[1:] if x.isdigit())
    except OSError:
        pass
    return None


def mk(op, inits, node_inputs, iname, itype, ishape, oname, otype, oshape):
    g = helper.make_graph([helper.make_node(op, node_inputs, [oname], name="g0")],
                          "probe", [helper.make_tensor_value_info(iname, itype, ishape)],
                          [helper.make_tensor_value_info(oname, otype, oshape)], initializer=inits)
    m = helper.make_model(g, opset_imports=[helper.make_opsetid("", 13)])
    m.ir_version = 8
    onnx.checker.check_model(m)
    return m


def cases():
    rng = np.random.default_rng(3)
    a32 = rng.random([M, K]).astype(np.float32)
    b32 = rng.random([K, N]).astype(np.float32)
    yield "MatMul-fp32", mk("MatMul", [numpy_helper.from_array(b32, "B")], ["A", "B"],
                            "A", TensorProto.FLOAT, [M, K], "Y", TensorProto.FLOAT, [M, N]), \
        {"A": a32}, a32 @ b32
    # Gemm with transA=transB=0 computes Y = A @ B, and B is initialised with b32.T, so the expected
    # value is A @ b32.T -- writing A @ b32 here produced a 6.5 maxdiff that looked like an EP defect
    # and was the probe's own.
    yield "Gemm-fp32", mk("Gemm", [numpy_helper.from_array(b32.T, "B")], ["A", "B"],
                          "A", TensorProto.FLOAT, [M, K], "Y", TensorProto.FLOAT, [M, N]), \
        {"A": a32}, a32 @ b32.T
    yield "Add-fp32", mk("Add", [numpy_helper.from_array(b32[:M], "B")], ["A", "B"],
                         "A", TensorProto.FLOAT, [M, N], "Y", TensorProto.FLOAT, [M, N]), \
        {"A": a32}, a32 + b32[:M]
    a8 = rng.integers(-127, 128, [M, K]).astype(np.int8)
    w8 = rng.integers(-127, 128, [K, N]).astype(np.int8)
    acc = a8.astype(np.int64) @ w8.astype(np.int64)
    ys = float(np.abs(acc).max()) * 0.0001 * 1.002 / 127.0
    z = lambda nm: numpy_helper.from_array(np.array(0, dtype=np.int8), nm)
    yield "QLinearMatMul-i8", mk("QLinearMatMul",
                                 [numpy_helper.from_array(np.float32(0.01), "a_scale"), z("a_zp"),
                                  numpy_helper.from_array(w8, "B"),
                                  numpy_helper.from_array(np.float32(0.01), "w_scale"), z("w_zp"),
                                  numpy_helper.from_array(np.float32(ys), "y_scale"), z("y_zp")],
                                 ["A", "a_scale", "a_zp", "B", "w_scale", "w_zp", "y_scale", "y_zp"],
                                 "A", TensorProto.INT8, [M, K], "Y", TensorProto.INT8, [M, N]), \
        {"A": a8}, np.clip(np.round(acc * 0.0001 / ys), -127, 127).astype(np.int8)
    # Conv: input NCHW 1xCxHxW, weight MxCx1x1 (1x1 keeps MACs = H*W*M*C exactly)
    C = H = W = 16
    xin = rng.random([1, C, H, W]).astype(np.float32)
    w = rng.random([C, C, 1, 1]).astype(np.float32)
    yield "Conv-fp32-1x1", mk("Conv", [numpy_helper.from_array(w, "W")], ["A", "W"],
                              "A", TensorProto.FLOAT, [1, C, H, W], "Y", TensorProto.FLOAT,
                              [1, C, H, W]), {"A": xin}, \
        np.einsum("mc,chw->mhw", w[:, :, 0, 0], xin[0])[None]


for name, model, feeds, expect in cases():
    path = "/tmp/probe_%s.onnx" % name.replace("-", "_")
    onnx.save(model, path)
    so = ort.SessionOptions()
    so.log_severity_level = 2
    irq0 = aipu_irq()
    try:
        s = ort.InferenceSession(path, so, providers=["ZhouyiExecutionProvider"])
        got = s.run(None, feeds)[0]
        e = np.asarray(expect)
        md = float(np.abs(got.astype(np.float64) - e.astype(np.float64)).max())
        irq = aipu_irq()
        delta = "-" if (irq is None or irq0 is None) else str(irq - irq0)
        # get_providers()[0] only repeats what we asked for; it says nothing about placement.
        print("%-20s session ok  maxdiff=%.6g  aipu_irq_delta=%s" % (name, md, delta))
    except Exception as exc:  # noqa: BLE001 - the failure IS the result
        irq = aipu_irq()
        delta = "-" if (irq is None or irq0 is None) else str(irq - irq0)
        msg = str(exc).replace("\n", " ")[:160]
        print("%-20s FAILED aipu_irq_delta=%s: %s" % (name, delta, msg))
