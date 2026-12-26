#!/usr/bin/env python3
"""Measure a graph on the NPU through ONNX Runtime's Zhouyi execution provider.

WHY THIS EXISTS. The direct `libnoe` path (bench/npu/noe-tops.py) can only run graphs compiled by
the vendor's `cixbuild`, which is not installed - so every number it produces comes from a vendor
model whose arithmetic we cannot check. ONNX Runtime with `ZhouyiExecutionProvider` compiles at
session creation, so a graph generated here (bench/npu/make-matmul.py) can have a MAC count that
is pure shape arithmetic:

    MACs = M * K * N          TOPS = 2 ops/MAC * MACs * runs / seconds

THE FAILURE THIS GUARDS AGAINST. An ORT EP that does not support an op silently leaves it on the
CPU, and the run is then a CPU benchmark wearing an NPU label. Two checks, both run by default:
the session reports the providers it actually created, and the same graph is timed on
CPUExecutionProvider for comparison. Similar times = the accelerator is not executing it, and the
script says so instead of publishing the number.

Environment (measured on this board): the provider comes from the wheel
/usr/share/cix/pypi/onnxruntime_zhouyi-1.19.0-cp311-cp311-linux_aarch64.whl, installed without
touching system python:

    python3 -m pip install --no-index --no-deps --target /usr/src/msr1-bench/ort \
        /usr/share/cix/pypi/onnxruntime_zhouyi-1.19.0-*.whl \
        /usr/share/cix/pypi/ZhouyiOperators_x2-*.whl
    PYTHONPATH=/usr/src/msr1-bench/ort python3 ort-infer.py --model /tmp/mm.onnx --macs 1073741824

Usage:
    python3 ort-infer.py --model /tmp/mm_64_4096_4096.onnx --macs 1073741824 --iters 200
"""
import argparse
import statistics
import time

import numpy as np
import onnxruntime as ort


def timed(sess, feeds, iters, warmup):
    for _ in range(warmup):
        sess.run(None, feeds)
    samples = []
    for _ in range(iters):
        t0 = time.perf_counter()
        sess.run(None, feeds)
        samples.append((time.perf_counter() - t0) * 1000.0)
    return samples


def report(label, samples, macs, runs):
    best, med = min(samples), statistics.median(samples)
    print("%-22s ms: best %.3f  median %.3f  mean %.3f  p95 %.3f"
          % (label, best, med, statistics.mean(samples),
             sorted(samples)[int(len(samples) * 0.95) - 1]))
    for name, ms in (("best", best), ("median", med)):
        print("%s TOPS[%s]: %.3f  = 2 x %d MACs x %d / %s %.3f ms"
              % (label, name, 2 * macs * runs / (ms / 1000.0) / 1e12, macs, runs, name, ms))
    return best


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--macs", type=int, required=True,
                    help="multiply-accumulates per run of this graph (make-matmul.py prints it)")
    ap.add_argument("--runs", type=int, default=1, help="graph invocations per timed sample")
    ap.add_argument("--iters", type=int, default=100)
    ap.add_argument("--warmup", type=int, default=10)
    ap.add_argument("--ep", default="ZhouyiExecutionProvider")
    ap.add_argument("--no-cpu-compare", action="store_true")
    ap.add_argument("--verify", default=None,
                    help="stem of the .input.npy/.ref.npy pair from make-matmul.py")
    ap.add_argument("--loglevel", type=int, default=3,
                    help="ORT severity floor: 0 = verbose. The Zhouyi EP prints the number of "
                         "nodes it accepted, which is the only direct evidence of where the "
                         "graph actually ran (ORT otherwise falls back to CPU silently).")
    args = ap.parse_args()

    so = ort.SessionOptions()
    so.log_severity_level = args.loglevel
    so.log_verbosity_level = max(0, args.loglevel)
    sess = ort.InferenceSession(args.model, so, providers=[args.ep])
    print("session providers: %s" % sess.get_providers())
    for i in sess.get_inputs():
        print("  in  %s %s %s" % (i.name, i.type, i.shape))
    for o in sess.get_outputs():
        print("  out %s %s %s" % (o.name, o.type, o.shape))

    iname = sess.get_inputs()[0].name
    itype = sess.get_inputs()[0].type.lower()
    ishape = [d if isinstance(d, int) else 1 for d in sess.get_inputs()[0].shape]
    feeds = {}
    if args.verify:
        # Exact pair from make-matmul.py: feed the saved input, compare against the saved product.
        feeds[iname] = np.load(args.verify + ".input.npy")
        expect = np.load(args.verify + ".ref.npy")
    else:
        rng = np.random.default_rng(7)
        if "int8" in itype:
            feeds[iname] = rng.integers(-127, 128, size=ishape).astype(np.int8)
        else:
            feeds[iname] = rng.random(ishape).astype(np.float32)
        expect = None

    if expect is not None:
        got = sess.run(None, feeds)[0]
        same_shape = got.shape == expect.shape
        g, e = (got.astype(expect.dtype), expect) if same_shape else (None, None)
        ok = same_shape and np.array_equal(g, e)
        bad = int(np.count_nonzero(g != e)) if same_shape else -1
        maxd = int(np.abs(g.astype(np.int64) - e.astype(np.int64)).max()) if same_shape else -1
        print("verify: %s  got %s %s  expected %s %s  mismatches=%d maxdiff=%d"
              % ("PASS" if ok else "FAIL", got.shape, got.dtype, expect.shape, expect.dtype, bad, maxd))
        if not ok:
            print("NOT PUBLISHABLE: the result is wrong, so any timing is timing of the wrong work."
                  " maxdiff of 1 is a requantizing-rounding difference, not a compute failure - "
                  "judge it, do not average it away.")

    best = report(args.ep, timed(sess, feeds, args.iters, args.warmup), args.macs, args.runs)

    if not args.no_cpu_compare:
        so2 = ort.SessionOptions()
        so2.log_severity_level = 3
        cpu = ort.InferenceSession(args.model, so2, providers=["CPUExecutionProvider"])
        cbest = report("CPUExecutionProvider", timed(cpu, feeds, args.iters, args.warmup),
                       args.macs, args.runs)
        ratio = cbest / best if best else float("inf")
        print("accelerator speedup vs CPU: %.1fx" % ratio)
        if ratio < 2:
            print("SUSPECT: less than 2x the CPU path - the graph is probably NOT executing on the "
                  "NPU (an unsupported node stays on CPU silently). Do not publish this as an NPU "
                  "number.")

    # Deliberately no explicit cleanup: libnoe aborts ("pure virtual method called") when its
    # context is torn down from python, and the exit status of the measurement process would then
    # be 134 even though every timing above is valid.
    print("(exiting without deinit)")


if __name__ == "__main__":
    main()
