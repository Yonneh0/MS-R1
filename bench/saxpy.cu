// saxpy.cu -- minimal SAXPY (y = a*x + y) with host-side verification.
//
// Build (on the board):
//   /usr/local/cuda-12.9.2/bin/nvcc -arch=sm_70 -o /tmp/saxpy /tmp/saxpy.cu
// Run:
//   /tmp/saxpy     prints PASS/FAIL and achieved GB/s; exit 0 only on PASS
//
// N = 1<<24 floats per vector. Bytes counted for GB/s: read x, read y,
// write y => 3 * N * 4 per kernel invocation.

#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <cuda_runtime.h>

#define N     (1 << 24)
#define BLOCK 256

#define CUDA_CHECK(call)                                                     \
    do {                                                                     \
        cudaError_t _err = (call);                                          \
        if (_err != cudaSuccess) {                                          \
            fprintf(stderr, "CUDA error %s (%s) at %s:%d\n",                \
                    cudaGetErrorString(_err), #call, __FILE__, __LINE__);   \
            exit(1);                                                        \
        }                                                                   \
    } while (0)

__global__ void saxpy_kernel(int n, float a, const float *x, float *y)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n)
        y[i] = a * x[i] + y[i];
}

static float *alloc_pinned(size_t bytes)
{
    void *p = NULL;
    CUDA_CHECK(cudaMallocHost(&p, bytes));
    return (float *)p;
}

int main(void)
{
    const int    n     = N;
    const float  a     = 2.0f;
    const size_t bytes = (size_t)n * sizeof(float);

    float *hx   = alloc_pinned(bytes);
    float *hy   = alloc_pinned(bytes);
    float *href = alloc_pinned(bytes);   /* host reference result */

    srand(1234);
    for (int i = 0; i < n; i++) {
        float v = (float)((rand() % 2000) - 1000) / 500.0f;   /* [-2, 2) */
        hx[i]   = v;
        hy[i]   = v * 0.5f;
        href[i] = a * hx[i] + hy[i];
    }

    float *dx = NULL, *dy = NULL;
    CUDA_CHECK(cudaMalloc(&dx, bytes));
    CUDA_CHECK(cudaMalloc(&dy, bytes));
    CUDA_CHECK(cudaMemcpy(dx, hx, bytes, cudaMemcpyHostToDevice));
    CUDA_CHECK(cudaMemcpy(dy, hy, bytes, cudaMemcpyHostToDevice));

    const int grid = (n + BLOCK - 1) / BLOCK;

    /* warm-up run (not timed) */
    saxpy_kernel<<<grid, BLOCK>>>(n, a, dx, dy);
    CUDA_CHECK(cudaDeviceSynchronize());

    cudaEvent_t t0, t1;
    CUDA_CHECK(cudaEventCreate(&t0));
    CUDA_CHECK(cudaEventCreate(&t1));
    CUDA_CHECK(cudaEventRecord(t0));
    saxpy_kernel<<<grid, BLOCK>>>(n, a, dx, dy);
    CUDA_CHECK(cudaEventRecord(t1));
    CUDA_CHECK(cudaEventSynchronize(t1));
    float ms = 0.0f;
    CUDA_CHECK(cudaEventElapsedTime(&ms, t0, t1));

    CUDA_CHECK(cudaMemcpy(hy, dy, bytes, cudaMemcpyDeviceToHost));

    /* host-side verification */
    const float eps = 1e-4f;   /* generous vs float rounding / FMA diffs */
    int bad = 0;
    for (int i = 0; i < n; i++) {
        float expect = href[i];
        float got    = hy[i];
        float scale  = fabsf(expect) > 1.0f ? fabsf(expect) : 1.0f;
        if (fabsf(got - expect) > eps * scale) {
            if (bad < 5)
                fprintf(stderr, "mismatch i=%d expect=%.9g got=%.9g\n",
                        i, (double)expect, (double)got);
            bad++;
        }
    }

    const double gb  = 3.0 * (double)bytes / 1.0e9;
    const double gbs = (ms > 0.0f) ? gb / ((double)ms / 1000.0) : 0.0;

    printf("SAXPY N=%d a=%g %s %.2f GB/s (%.3f ms, %.3f GB moved)\n",
           n, (double)a, (bad == 0) ? "PASS" : "FAIL", gbs, ms, gb);

    CUDA_CHECK(cudaFree(dx));
    CUDA_CHECK(cudaFree(dy));
    CUDA_CHECK(cudaFreeHost(hx));
    CUDA_CHECK(cudaFreeHost(hy));
    CUDA_CHECK(cudaFreeHost(href));

    return (bad == 0) ? 0 : 1;
}