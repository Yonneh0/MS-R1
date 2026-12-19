// deviceq.cu -- print CUDA device properties: name, compute capability
// (major.minor), totalGlobalMem, SM count (multiProcessorCount).
//
// Build (on the board):
//   /usr/local/cuda-12.9.2/bin/nvcc -arch=sm_70 -o /tmp/deviceq /tmp/deviceq.cu

#include <cstdio>
#include <cuda_runtime.h>

int main(void)
{
    int count = 0;
    cudaError_t err = cudaGetDeviceCount(&count);
    if (err != cudaSuccess) {
        fprintf(stderr, "cudaGetDeviceCount failed: %s\n",
                cudaGetErrorString(err));
        return 1;
    }
    if (count == 0) {
        fprintf(stderr, "no CUDA-capable device detected\n");
        return 1;
    }

    printf("CUDA devices: %d\n", count);
    for (int i = 0; i < count; i++) {
        cudaDeviceProp p;
        err = cudaGetDeviceProperties(&p, i);
        if (err != cudaSuccess) {
            fprintf(stderr, "cudaGetDeviceProperties(%d) failed: %s\n",
                    i, cudaGetErrorString(err));
            return 1;
        }
        printf("Device %d: %s\n", i, p.name);
        printf("  compute capability (major.minor): %d.%d\n",
               (int)p.major, (int)p.minor);
        printf("  totalGlobalMem: %llu bytes (%.2f GiB)\n",
               (unsigned long long)p.totalGlobalMem,
               (double)p.totalGlobalMem / (1024.0 * 1024.0 * 1024.0));
        printf("  multiProcessorCount (SMs): %d\n", (int)p.multiProcessorCount);
        printf("  clockRate: %d kHz, memoryClockRate: %d kHz, "
               "memoryBusWidth: %d-bit\n",
               (int)p.clockRate, (int)p.memoryClockRate, (int)p.memoryBusWidth);
    }
    return 0;
}