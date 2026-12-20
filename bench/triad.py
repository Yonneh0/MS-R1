import numpy as np, time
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