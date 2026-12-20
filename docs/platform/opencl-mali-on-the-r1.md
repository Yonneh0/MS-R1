# OpenCL on the MS-R1 — why `clinfo` / `clpeak` segfault, and what to run instead

Current state of the Mali/OpenCL stack on the R1 (CIX CP8180, Debian 12, Q3 firmware era).
Evidence class: `[MEASURED]` unless noted.

## 1. The crash

`clinfo` and `clpeak` both die with `SIGSEGV` (exit 139) after printing:

```
Could not open module param file '/sys/module/mali_kbase/parameters/large_page_conf'
No mali devices found
```

Neither tool's own code is at fault, and no Mali/OpenCL package is missing. `[MEASURED]`

## 2. Cause

`/etc/ld.so.conf.d/` puts `/opt/cixgpu-pro/lib/aarch64-linux-gnu` on the default search path, so any
binary linking `libOpenCL.so.1` resolves the **vendor's** `libOpenCL` instead of Debian's ICD loader
(`ldd /usr/bin/clinfo` → `/opt/cixgpu-pro/lib/aarch64-linux-gnu/libOpenCL.so.1`). That library is not
a neutral ICD loader: it initialises the CIX/Mali driver (`libmali.so.0.53.0`, same directory)
unconditionally. `[MEASURED]`

`mali_kbase` is blacklisted on this board as a **mitigation for an unfixed defect** — loading it panics
the box (`/etc/modprobe.d/blacklist-mali-v100.conf`: `blacklist mali_kbase` + `install mali_kbase
/bin/false`; root cause in `FACTS.md §6`). With no kernel module there is no `/dev/mali0`, and **the
vendor userspace has no no-device path**: after printing "No mali devices found" it dereferences the
missing device and faults. `[MEASURED]` `[SOURCE]`

There is no Mali entry in `/etc/OpenCL/vendors/` — only `nvidia.icd`. Mali's OpenCL reaches programs
solely through that shadowing `libOpenCL`. `clpeak`'s default backend is Vulkan, and
`/etc/vulkan/icd.d/mali.json` pulls the same `libmali`, which is why it dies on both paths. `[MEASURED]`

## 3. Fix

For diagnostics — run against the standard ICD loader (verified: exit 0, clean output):

```
LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu clinfo          # → Number of platforms 0, exit 0
```

Permanent options, in order of preference:

1. **Leave the system alone and use the env override** for `clinfo`/`clpeak`/audit scripts. Zero risk.
2. Remove or rename `/etc/vulkan/icd.d/mali.json` if the Mali Vulkan driver is not wanted — it stops
   `clpeak`'s Vulkan path loading `libmali`, at the cost of losing Mali Vulkan entirely.
3. **Do not un-blacklist `mali_kbase` to make these tools work.** That restores the crash class that
   cost this board its stability (`FACTS.md §6`); the tools' crash is a vendor userspace defect, not a
   reason to reload the module.

`OCL_ICD_VENDORS` pointing at an empty directory does **not** help: the fault is inside `libmali`
itself, which is loaded as the loader, not as an enumerated ICD. `[MEASURED]`

## 4. What OpenCL compute is actually available here

| Provider | State |
|---|---|
| Mali (iGPU) | **Not loaded.** `mali_kbase` panics the board when the Q3 thermal-zone binding can't resolve (`FACTS.md §6`), so it is blacklisted as a mitigation for an unfixed defect. Firmware blob present (`/lib/firmware/mali_csffw.bin`). `[MEASURED]` |
| NVIDIA V100 | Userspace installed (`libnvidia-opencl.so.580.178.04` + `/etc/OpenCL/vendors/nvidia.icd`) but **no platform** until the V100 opens: no `/dev/nvidia*`, so `clinfo` reports 0 platforms and exits cleanly. Becomes the useful OpenCL device the moment the bring-up in `docs/v100/arm64-nvidia-bringup.md` succeeds. `[MEASURED]` |
| CPU (POCL etc.) | Not installed. `[MEASURED]` |

So today the board has **zero** OpenCL platforms, and `clinfo` under the Debian loader reporting
`Number of platforms 0` is the correct, healthy answer.

## 5. Two side notes

- `clpeak` at `/usr/local/bin/clpeak` is a **patched fork**, not upstream: it accepts
  `--transformer-block` and rejects `--backend OpenCL`. Usual upstream invocations fail for that
  reason, independent of the crash. `[MEASURED]`
- The vendor userspace fault is worth reporting upstream (CIX/HeyMeco): a GPU userspace driver should
  return `CL_PLATFORM_NOT_FOUND_KHR` / exit non-zero with a message when its kernel driver is absent,
  not segfault — as written it takes down every OpenCL client on the box, including ones that would
  have happily enumerated other vendors.
