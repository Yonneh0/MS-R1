#!/usr/bin/env python3
"""Measure the Zhouyi/AIPU NPU on a prebuilt .cix graph, with the arithmetic basis stated.

Why this exists: the vendor script `/usr/share/cix/bin/npu/noe_sanity.py` is stale against the
shipped `libnoe` binding (it indexes tuples as dicts, passes a third argument to `noe_create_job`,
and a fourth to `noe_get_tensor`), so it cannot run at all. The functions it needs do exist -
`noe_load_graph`, `noe_get_tensor_count`, `noe_get_tensor_descriptor`, `noe_create_job`,
`noe_load_tensor_from_file`, `noe_job_infer_sync` - so the inference path is exercised directly
here, without the broken wrapper and without touching MMIO from userspace.

TOPS is reported from an explicit MAC count, never a baked-in constant, because the vendor figure
is on an unstated basis (see docs/platform/npu-zhouyi.md):

    TOPS = 2 ops/MAC x macs_per_inference x inferences / seconds

`--macs` is per single inference at the graph's own batch; pass `--batch` if the graph batches.

Usage (on the board):
    python3 noe-tops.py --graph /usr/share/cix/testdata/npu/onnx_resnet50_3core/noe.cix \
        --input /usr/share/cix/testdata/npu/onnx_resnet50_3core/input0.bin \
        --macs 2050000000 --iters 500
"""
import argparse
import statistics
import time

import libnoe as L


def u32(*names):
    """Module-level enum values differ between binding builds; resolve defensively."""
    for n in names:
        v = getattr(L, n, None)
        if v is not None:
            return v
    return None


def driver_view(npu):
    """What the UMD/driver says about cores. Absent accessors are reported, not guessed."""
    out = []
    for name in ("noe_get_partition_count", "noe_get_cluster_count", "noe_get_core_count"):
        fn = getattr(L, name, None) or getattr(type(npu), name, None)
        if fn is None:
            out.append("%s=n/a" % name.replace("noe_get_", ""))
            continue
        try:
            r = fn(npu) if not isinstance(fn, type(L)) else fn()
        except TypeError:
            try:
                r = fn()
            except Exception as exc:  # noqa: BLE001 - report, never mask
                r = "err:%s" % exc.__class__.__name__
        out.append("%s=%s" % (name.replace("noe_get_", "").replace("_count", ""), r))
    tgt = getattr(L, "noe_get_target", None)
    if tgt is not None:
        try:
            out.append("target=%s" % tgt())
        except Exception:  # noqa: BLE001
            out.append("target=n/a")
    return " ".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--graph", required=True, help="path to a compiled .cix graph")
    ap.add_argument("--input", required=True, help="raw input tensor file")
    ap.add_argument("--macs", type=int, default=0,
                    help="multiply-accumulates per inference (0 = take ops_count from --graph-json)")
    ap.add_argument("--batch", type=int, default=1, help="batch the graph itself runs")
    ap.add_argument("--iters", type=int, default=200)
    ap.add_argument("--warmup", type=int, default=10)
    ap.add_argument("--partition", type=int, default=0)
    ap.add_argument("--graph-json", default=None,
                    help="compiler graph.json; sums per-node ops_count as the op basis")
    ap.add_argument("--dump-out", default=None,
                    help="write output tensor 0 here after the timed loop (compare with the "
                         "vendor's golden output.bin to prove the job computed)")
    args = ap.parse_args()

    if args.graph_json:
        import json
        with open(args.graph_json) as fh:
            doc = json.load(fh)

        def sum_ops(node):
            total = node.get("ops_count", 0) or 0
            for child in node.get("internal_nodes") or []:
                total += sum_ops(child)
            return total

        nodes = doc.get("nodes") or []
        ops = sum(sum_ops(n) for n in nodes if isinstance(n, dict))
        prof = doc.get("profile") or {}
        print("graph.json: target=%s nodes=%d ops_count_sum=%d profile_freq=%s prof_unit=%s"
              % (doc.get("platform target"), len(nodes), ops,
                 prof.get("frequency"), prof.get("prof_unit")))
        if args.macs <= 0:
            args.macs = ops
            print("op basis: compiler ops_count (vendor does not state its unit)")

    npu = L.NPU()
    ret = npu.noe_init_context()
    if ret != 0:
        raise SystemExit("noe_init_context failed: %s" % ret)
    print("context: ok  %s" % driver_view(npu))

    r = npu.noe_load_graph(args.graph)
    if r[0] != 0:
        raise SystemExit("noe_load_graph failed: %s" % (r,))
    graph_id = r[1]
    print("graph: loaded id=%d" % graph_id)

    in_t = u32("NOE_TENSOR_TYPE_INPUT")
    cnt = npu.noe_get_tensor_count(graph_id, in_t)
    print("input tensors: %s" % (cnt[1],))
    desc = npu.noe_get_tensor_descriptor(graph_id, in_t, 0)
    print("input0: size=%s data_type=%s" % (getattr(desc, "size", "?"),
                                            getattr(desc, "data_type", "?")))

    # This binding needs a real cfg object: calling with graph_id alone SIGSEGVs inside libnoe, and
    # passing a plain dict raises "Unable to cast ... noe_create_job_cfg_wrapper_t" (both measured).
    # noe_create_job_cfg_t() default-initialises every field (partition_id/qos_level/dbg_*/fm_idxes).
    cfg = L.noe_create_job_cfg_t()
    cfg.partition_id = args.partition
    r = npu.noe_create_job(graph_id, cfg)
    if r[0] != 0:
        raise SystemExit("noe_create_job failed: %s" % (r,))
    job_id = r[1]
    print("job: created id=%s" % job_id)

    ret = npu.noe_load_tensor_from_file(job_id, 0, args.input)
    if ret != 0:
        raise SystemExit("noe_load_tensor_from_file failed: %s" % ret)

    for _ in range(args.warmup):
        ret = npu.noe_job_infer_sync(job_id, -1)
        if ret != 0:
            raise SystemExit("warmup inference failed: %s" % ret)

    times = []
    for _ in range(args.iters):
        t0 = time.perf_counter()
        ret = npu.noe_job_infer_sync(job_id, -1)
        t1 = time.perf_counter()
        if ret != 0:
            raise SystemExit("inference failed: %s" % ret)
        times.append((t1 - t0) * 1000.0)

    mean_ms = statistics.fmean(times)
    med_ms = statistics.median(times)
    best_ms = min(times)
    ops_per_inf = 2 * args.macs * args.batch
    print("inferences: %d  warmup %d" % (args.iters, args.warmup))
    print("latency ms: best %.3f  median %.3f  mean %.3f  p95 %.3f"
          % (best_ms, med_ms, mean_ms, sorted(times)[int(0.95 * len(times)) - 1]))
    for label, ms in (("best", best_ms), ("median", med_ms), ("mean", mean_ms)):
        tops = ops_per_inf / (ms / 1000.0) / 1e12
        print("TOPS[%s]: %.3f   (2 x %d MACs x batch %d / %s %s ms)"
              % (label, tops, args.macs, args.batch, label, "%.3f" % ms))

    if args.dump_out:
        # This build's signature is noe_get_tensor(job_id, type, tensor) -> tuple; the vendor
        # script calls it with a 4th dtype argument, which this binding does not accept.
        out_t = u32("NOE_TENSOR_TYPE_OUTPUT")
        r = npu.noe_get_tensor(job_id, out_t, 0)
        data = r[1] if isinstance(r, (tuple, list)) and len(r) > 1 else r
        if hasattr(data, "tobytes"):
            raw = data.tobytes()
        elif isinstance(data, (bytes, bytearray)):
            raw = bytes(data)
        else:
            raw = str(data).encode()
        with open(args.dump_out, "wb") as fh:
            fh.write(raw)
        nz = sum(1 for b in raw if b)
        print("output0: %d bytes, %d non-zero, first8=%s"
              % (len(raw), nz, raw[:8].hex()))

    npu.noe_clean_job(job_id)
    npu.noe_deinit_context()


if __name__ == "__main__":
    main()
