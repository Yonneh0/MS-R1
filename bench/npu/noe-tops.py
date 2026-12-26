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
For resnet_v1_50 at 224x224 that count is 3,857,973,248 MACs/image (dense int8, 54 weight layers,
4x bottleneck expansion, every conv of a stage's first block at the post-stride resolution).
Derive it, do not quote it: the arithmetic is in bench/npu/resnet50-macs.py, and it cross-checks
against the shipped blob - 25,502,912 parameters against a 25,458,928-byte int8 aipu.bin. An earlier
version of this docstring carried 2.05e9, the figure you get by halving a FLOP count, and it printed
1.25 TOPS for a graph that measures 5.47.

Two validity gates run before the timed loop when --expect is given, because libnoe returns success
for jobs that did not compute: the output must equal the vendor golden, AND the output must CHANGE
when the input changes. Passing only the first is how a cached graph printed 78.7 TOPS on one core.

Usage (on the board):
    python3 noe-tops.py --graph /usr/share/cix/testdata/npu/tflite_resnet50_3core_3batch/noe.cix \
        --input /usr/share/cix/testdata/npu/tflite_resnet50_3core_3batch/input.bin \
        --macs 11573919744 --expect .../output.bin --iters 500
"""
import argparse
import json
import os
import statistics
import time
import tempfile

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


def read_output(npu, job_id):
    """Output tensor 0 as bytes. This build's signature is noe_get_tensor(job_id, type, tensor)
    -> tuple; the vendor script calls it with a 4th dtype argument this binding rejects."""
    r = npu.noe_get_tensor(job_id, u32("NOE_TENSOR_TYPE_OUTPUT"), 0)
    data = r[1] if isinstance(r, (tuple, list)) and len(r) > 1 else r
    if hasattr(data, "tobytes"):
        return data.tobytes()
    if isinstance(data, (bytes, bytearray)):
        return bytes(data)
    raise SystemExit("noe_get_tensor returned %s, not a buffer" % type(data).__name__)


def verify(npu, job_id, path):
    """Return a one-line verdict comparing the job's output against a golden file.

    This exists because latency alone is not evidence of work: on the 2026-12-26 boot the 1-core
    resnet50 graph returned in 0.098 ms - 78.7 TOPS on ONE core, against the vendor's 28.8 TOPS
    figure for the whole 3-core NPU - with ret == 0 on every call. The runtime is not obliging
    enough to say it skipped the work, so this byte comparison is one of the two validity gates
    every TOPS number from this script passes through. It is NOT sufficient on its own: a stale
    output buffer matches the golden perfectly while nothing runs, which is what reexec_probe()
    below is for.
    """
    try:
        with open(path, "rb") as fh:
            want = fh.read()
    except OSError as exc:
        return "NO-GOLDEN (%s)" % exc
    got = read_output(npu, job_id)
    if len(got) != len(want):
        return "SIZE-MISMATCH got=%d want=%d" % (len(got), len(want))
    same = sum(1 for a, b in zip(got, want) if a == b)
    if same == len(want):
        return "MATCH %d/%d bytes exact -> the job computed" % (same, len(want))
    return ("MISMATCH %d/%d bytes (%.2f%%) -> output != vendor golden, so the latency below is "
            "NOT a throughput measurement" % (same, len(want), 100.0 * same / len(want)))


def reexec_probe(npu, job_id, input_path, before):
    """Load a perturbed copy of the input, run ONE inference, require the output to change.

    Measured 2026-12-26, tflite_resnet50_1core/noe.cix: first inference of a fresh process 2.762 ms,
    every later one 0.13-0.19 ms, ret == 0 throughout. Neither a fresh job (create/load/infer/clean
    per iteration) nor an alternating input file restores the cost - so the answer is cached per
    graph, not per job, and the only way to see it is to ask whether the OUTPUT moves when the INPUT
    moves. The two 3-core graphs pass this probe (2626/3000 and 653/1000 bytes change).

    Returns (verdict, milliseconds_of_that_single_call).
    """
    try:
        with open(input_path, "rb") as fh:
            raw = bytearray(fh.read())
    except OSError as exc:
        return "NO-INPUT (%s)" % exc, None
    raw[7] ^= 0x5A
    fd, tmp = tempfile.mkstemp(prefix="noe-probe-", suffix=".bin")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(bytes(raw))
        if npu.noe_load_tensor_from_file(job_id, 0, tmp) != 0:
            return "LOAD-FAILED (cannot probe)", None
        t0 = time.perf_counter()
        st = npu.noe_job_infer_sync(job_id, -1)
        ms = (time.perf_counter() - t0) * 1000.0
    finally:
        os.unlink(tmp)
    after = read_output(npu, job_id)
    if len(after) != len(before):
        return "SIZE-CHANGED got=%d want=%d (probed anyway)" % (len(after), len(before)), ms
    if after == before:
        return ("STALE - output byte-identical to the previous input's output after a CHANGED "
                "input (ret=%s, %.3f ms): the job did not re-execute, so any steady-state latency "
                "here measures the fast path, not the NPU" % (st, ms), ms)
    changed = sum(1 for a, b in zip(after, before) if a != b)
    return "RE-EXECUTES - %d/%d output bytes changed (%.3f ms)" % (changed, len(after), ms), ms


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
    ap.add_argument("--expect", default=None,
                    help="golden output file (the vendor's output.bin beside the graph). libnoe "
                         "returns success for runs that computed nothing, so a TOPS figure is "
                         "only a throughput result if this matches.")
    args = ap.parse_args()

    if args.graph_json:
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

    # Provenance of what is being timed: the compiler left a sidecar describing the target, the
    # core count it was compiled for and the input shape. Printed always, because a TOPS figure
    # without them is not attributable (and the .cix itself gives no op count).
    gj = os.path.join(os.path.dirname(os.path.abspath(args.graph)), "graph.json")
    if os.path.exists(gj):
        try:
            with open(gj) as fh:
                doc = json.load(fh)
            aux = (doc.get("profile") or {}).get("auxiliary info") or {}
            shapes = [v.get("shape") for v in (doc.get("tensors") or {}).values()
                      if isinstance(v, dict) and v.get("shape")][:1]
            print("graph.json: name=%s target=%s core_num=%s input=%s"
                  % (doc.get("graph_name"), doc.get("platform target"),
                     aux.get("core_num"), shapes))
        except (ValueError, OSError) as exc:
            print("graph.json: unreadable (%s)" % exc)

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

    # Verify BEFORE the timed loop: if this graph is not computing, its timing is worthless and
    # there is no reason to spend iterations on it.
    verdict = probe = None
    if args.expect:
        before = read_output(npu, job_id)
        verdict = verify(npu, job_id, args.expect)
        print("output check after warmup: %s" % verdict)
        probe, _ = reexec_probe(npu, job_id, args.input, before)
        print("re-execution probe:        %s" % probe)
        # The probe loaded a perturbed tensor; put the real one back so the timed loop times the
        # real inference, not a half-written input.
        if npu.noe_load_tensor_from_file(job_id, 0, args.input) != 0:
            raise SystemExit("could not restore the input tensor after the probe")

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
    gates = []
    if verdict:
        gates.append(verdict.startswith("MATCH"))
    if probe:
        gates.append(probe.startswith("RE-EXECUTES"))
    if gates:
        print("RESULT: %s" % (
            "throughput valid - output equals the vendor golden AND the graph re-executes on "
            "changed input" if all(gates) else
            "NOT A THROUGHPUT MEASUREMENT - a validity gate failed above; the runtime returns "
            "success for runs that do not compute, so this latency is not NPU work"))

    if args.dump_out:
        raw = read_output(npu, job_id)
        with open(args.dump_out, "wb") as fh:
            fh.write(raw)
        nz = sum(1 for b in raw if b)
        print("output0: %d bytes, %d non-zero, first8=%s"
              % (len(raw), nz, raw[:8].hex()))

    npu.noe_clean_job(job_id)
    npu.noe_deinit_context()


if __name__ == "__main__":
    main()
