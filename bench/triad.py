"""triad.py — DRAM triad with a byte count the hardware counters can be divided by.

Two modes, and they answer different questions:

  triad.py                     the original one-shot figure: best of 5 passes over 3x512 MiB.
                               A peak-ish number for comparing boots.

  triad.py SECONDS [MIB]       time-boxed loop (default 256 MiB per array) that prints
                               `bytes_moved` explicitly. This mode exists because a counter
                               reading is only interpretable against an exactly predictable
                               software byte count: perf counts the whole interval, so the
                               workload must report its total traffic, not a best-of. Pair it
                               with the arm_cmn_0 counter set — sbsx_txdat_flitv divided into
                               the read bytes here is what turns a flit count into bytes/flit
                               without trusting a datasheet (docs/platform/memory-ddr.md).

Arrays stay far above the 12 MiB L3 in both modes, so every pass is DRAM traffic.
"""
import sys
import time

import numpy as np

if len(sys.argv) < 2:
    n = 512 * 1024 * 1024 // 4  # 512 MiB of float32
    b = np.ones(n, dtype=np.float32)
    c = np.full(n, 0.5, dtype=np.float32)
    a = np.empty(n, dtype=np.float32)
    best = float('inf')
    for r in range(5):
        t0 = time.perf_counter()
        np.multiply(b, c, out=a)
        dt = time.perf_counter() - t0
        best = min(best, dt)
    print(f"{3 * n * 4 / best / 1e9:.2f} GB/s (best of 5; 3x512MiB traffic)")
    raise SystemExit

secs = float(sys.argv[1])
mib = int(sys.argv[2]) if len(sys.argv) > 2 else 256
n = mib * 1024 * 1024 // 4
b = np.ones(n, dtype=np.float32)
c = np.full(n, 0.5, dtype=np.float32)
a = np.empty(n, dtype=np.float32)
np.multiply(b, c, out=a)                        # first touch, outside the measurement
np.multiply(b, c, out=a)

iters = 0
t0 = time.perf_counter()
while time.perf_counter() - t0 < secs:
    np.multiply(b, c, out=a)
    iters += 1
el = time.perf_counter() - t0
moved = 3 * n * 4 * iters                       # read b, read c, write a
print("arrays_mib=%d iters=%d elapsed_s=%.3f" % (mib, iters, el))
print("bytes_moved=%d" % moved)
print("bandwidth_GBs=%.2f" % (moved / el / 1e9))
