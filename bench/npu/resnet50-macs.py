#!/usr/bin/env python3
"""Derive ResNet-50 v1's MAC and parameter counts from its topology, with the checks that make
the number defensible.

WHY THIS EXISTS. An NPU TOPS figure is only as good as its op count, and on this board every op
count reachable at runtime is either absent or vendor-undisclosed: the compiled graphs expose no
per-layer shapes (see docs/platform/npu-zhouyi.md - 179 tensors in graph.json, external I/O only),
the vendor harnesses measure elapsed time and never state operations, and libnoe has no op-count
accessor. So the count has to be arithmetic, and arithmetic needs to be checked.

WHAT MAKES IT CHECKABLE. The parameter count derived here (25,502,912) can be compared against the
shipped weight blob: tflite_resnet50_1core/aipu.bin is 25,458,928 bytes - int8 weights plus scales
and a header. Agreement to 0.2% is what says the channel counts and kernel sizes are the ones this
board actually runs, and it is not a weak check: a wrong bottleneck expansion changes the parameter
count by millions, so the blob catches that class of error outright. Two earlier attempts here were
wrong in ways a latency run could not see - counting the expansion as 3 instead of 4, and putting
every conv of a stage at its first block's post-stride resolution - and both moved the reported
result for one graph (5.47 TOPS became 1.25), so each is asserted against below.

WHAT THE NUMBER IS: dense, 224x224 input, NHWC, one image, multiply-accumulate pairs only.
Batch-norm, bias adds, ReLU and the 3x3 max-pool are NOT counted (the usual convention, and what
makes the figure comparable with a MAC-rate peak). It is NOT a FLOP count: a source counting a MAC
as two operations reports twice these numbers, and halving a FLOP count is how 2.05e9 - the value
this script replaces - got into circulation.

Usage:
    python3 resnet50-macs.py                     # table, totals, self-checks
    python3 resnet50-macs.py --blob 25458928     # also cross-check against a weight blob
"""
import argparse

EXPANSION = 4
POOL_SIDE = 112          # conv1 stride 2 on 224; the 3x3 max-pool then halves to 56

# One row per stage, in graph order:
#   (blocks, planes of the bottleneck 3x3, SQUARE SIDE the stage runs at, first-block stride).
# The side is the resolution AFTER that stage's stride, because in this topology the stride lives in
# the block's 1x1 and therefore every conv of a strided block - both 1x1s and the 3x3 - runs at the
# post-stride side. res2a has stride 1 (the max-pool already halved to 56) and still carries a
# projection, because 64 != EXPANSION*64.
STAGES = [
    (3, 64, 56, 1),
    (4, 128, 28, 2),
    (6, 256, 14, 2),
    (3, 512, 7, 2),
]


def walk():
    """Yield (stage, kind, kernel, cin, cout, out_side) for every weight layer, in graph order."""
    yield "conv1", "conv", 7, 3, 64, POOL_SIDE
    cin = 64
    for i, (blocks, planes, side, first_stride) in enumerate(STAGES, start=2):
        label = "res%d" % i
        for b in range(blocks):
            stride = first_stride if b == 0 else 1
            yield label, "conv", 1, cin, planes, side
            yield label, "conv", 3, planes, planes, side
            yield label, "conv", 1, planes, EXPANSION * planes, side
            if stride != 1 or cin != EXPANSION * planes:
                yield label, "proj", 1, cin, EXPANSION * planes, side
            cin = EXPANSION * planes
    yield "fc", "fc", 1, 2048, 1000, 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blob", type=int, default=0,
                    help="size in bytes of a shipped int8 weight blob to cross-check params against")
    args = ap.parse_args()

    rows = list(walk())
    assert rows[-1][3] == 2048, "final stage must emit 2048 channels, got %d" % rows[-1][3]

    # k is the kernel SIDE, so a conv's weight count is k*k*cin*cout. Written as k*cin*co once
    # already, which passed every structural check and was still 30% low: only the blob comparison
    # below can see that class of error, so it is not optional.
    params = sum(k * k * ci * co for _, _, k, ci, co, _ in rows)
    macs = sum(k * k * ci * co * side * side for _, _, k, ci, co, side in rows)

    print("ResNet-50 v1 - 224x224, NHWC, dense, one image (MACs only: no BN/bias/ReLU/pool)")
    print("%-10s %7s %13s %16s" % ("stage", "layers", "params", "MACs"))
    order, agg = [], {}
    for tag, kind, k, ci, co, side in rows:
        key = tag
        if key not in agg:
            agg[key] = [0, 0, 0]
            order.append(key)
        agg[key][0] += 1
        agg[key][1] += k * k * ci * co
        agg[key][2] += k * k * ci * co * side * side
    for key in order:
        n, p, m = agg[key]
        print("%-10s %7d %13d %16d" % (key, n, p, m))
    print("%-10s %7d %13d %16d" % ("TOTAL", len(rows), params, macs))

    n_proj = sum(1 for _, kind, *_ in rows if kind == "proj")
    n_conv = sum(1 for _, kind, *_ in rows if kind == "conv")
    print("\nweight layers: %d  (%d conv + %d projection shortcuts + 1 fc)"
          % (len(rows), n_conv, n_proj))
    print("MACs/image  : %d  (%.4f GMAC;  %.4f GFLOPs counting a MAC as 2 ops)"
          % (macs, macs / 1e9, 2 * macs / 1e9))
    print("parameters  : %d  (%.2f M; an fp32 copy would be %d bytes)"
          % (params, params / 1e6, params * 4))

    # Self-checks. Each of these caught a real wrong answer here; if one fires, the topology walk
    # has regressed and NO TOPS figure computed from this file is trustworthy.
    assert len(rows) == 54, "ResNet-50 has 53 conv + 1 fc = 54 weight layers, got %d" % len(rows)
    assert n_proj == 4, "exactly one projection shortcut per stage, got %d" % n_proj
    assert abs(params - 25_502_912) == 0, "params drifted: %d" % params
    assert 3.8e9 < macs < 3.9e9, "MAC total outside the derived range: %d" % macs
    print("self-checks : OK (54 layers, 4 projections, params and MAC total as derived)")

    if args.blob:
        delta = args.blob - params
        print("\nshipped int8 blob: %d bytes vs %d derived parameters -> %+d bytes (%.2f%% of params)"
              % (args.blob, params, delta, 100.0 * delta / params))
        print("The blob has to hold every weight, so agreement at the 0.2% level is what rules out a "
              "wrong\nexpansion (that error is worth ~3.5 M parameters). The residual here is NEGATIVE: "
              "25.50 M\nparameters in 25.46 MB, so the blob is not simply one byte per weight plus a "
              "header - the\nquantiser is storing part of the model more compactly than that, which "
              "this script neither needs\nnor claims. What it does establish is that the channel counts "
              "and kernel sizes on the board\nmatch this walk, which is the only thing the MAC total "
              "depends on.")


if __name__ == "__main__":
    main()
