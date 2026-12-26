# OpenCL on the MS-R1 — why `clinfo` / `clpeak` segfault, and what to run instead

Current state of the Mali/OpenCL stack on the R1 (CIX CP8180, Debian 12). The board runs Q3
firmware (`dmidecode` `1.0` / `11/17/2026`); on the DT boot `mali_kbase` loads and runs
(measured 2026-12-26) and `clinfo` enumerates the GPU — the segfault below is the no-device
path only. Evidence class: `[MEASURED]` unless noted.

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

The trigger is the **absence** of the kernel module: with no `mali_kbase` there is no
`/dev/mali0`, and **the vendor userspace has no no-device path** — after printing "No mali
devices found" it dereferences the missing device and faults. `[MEASURED]` `[SOURCE]`
Whether the module is loaded is boot-conditional: the DT boot loads it, and the ACPI path is
where the `tzgt` thermal-zone defect bites (`docs/platform/mali-kbase.md`); the segfault itself
reproduces whenever the module is not loaded.

Prerequisite (measured 2026-12-26): OpenCL needs `mali_kbase` loaded → `/dev/mali0`, plus the
vendor `libOpenCL.so.1.0.0` + `libmali.so.0.53.0` in `/opt/cixgpu-pro/lib/aarch64-linux-gnu/`.
With the module loaded on the live DT boot, `clinfo` returns **1 platform, `ARM Platform`,
`OpenCL 3.0 v1.r53p0-00eac0`, `FULL_PROFILE`**, exit 0; the segfault is purely the no-device
path. `[MEASURED]` — capture archived at `evidence/mali/param-off-state-20261220.txt` (the
`/root/mali-mod` listing, `mali_kbase.ko` md5 `55d5669e…`, and the `clinfo` platform head,
lines 123-163); the on-board `/root/mali-mod/` directory no longer exists.

There is no Mali entry in `/etc/OpenCL/vendors/` — only `nvidia.icd`. Mali's OpenCL reaches programs
solely through that shadowing `libOpenCL`. `clpeak`'s default backend is Vulkan, and
`/etc/vulkan/icd.d/mali.json` pulls the same `libmali`, which is why it dies on both paths. `[MEASURED]`

## 3. Fix

For diagnostics — run against the standard ICD loader. Its output through a pipe looks clean
(`Number of platforms 0`), but **the exit code was never observed for this state** — the run
was piped, and a pipe's exit status is not the program's:

```
LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu clinfo
```

The verified exit 0 belongs to the **device-present** state (§2: param-off run — redirect to
file, then `echo exit=$?` → 0, one platform enumerated; capture archived at
`evidence/mali/param-off-state-20261220.txt`).
The no-device exit code is **pending re-measurement** — exact command, not yet run (no board
window): with Mali not loaded,
`LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu timeout 60 clinfo > /tmp/clinfo-nodev.txt 2>&1; echo exit=$?`.
Do not cite an exit code for the no-device state until that run exists.

Permanent options, in order of preference:

1. **Leave the system alone and use the env override** for `clinfo`/`clpeak`/audit scripts. Zero risk.
2. Remove or rename `/etc/vulkan/icd.d/mali.json` if the Mali Vulkan driver is not wanted — it stops
   `clpeak`'s Vulkan path loading `libmali`, at the cost of losing Mali Vulkan entirely.
3. **Do not un-blacklist `mali_kbase` / do not restore autoload to make these tools work.** With
   default parameters that restores the crash class that cost this board its stability
   (`docs/platform/mali-kbase.md` §2). The tools' crash is a vendor userspace defect, not a reason to
   reload the module.
4. If Mali compute is actually wanted, the demonstrated safe paths are: factory
   `.ko` kept out of the module tree, loaded explicitly by path with
   `enable_sky1_power_model=0` (`docs/platform/mali-kbase.md` §4–§5), **or** with the
   tzgt shim loaded (`bench/mali-tzgt-shim`) at default parameters — the shim's measured
   run (2026-12-20) probed clean with the power model on (`Probed as mali0`).
   **Gate (both paths):** sustained load is uncharacterised; any compute window must run under `bench/mali-thermal-gate.sh`, which logs
   `thermal_zone4` and abort at 85 °C (the passive trip).

`OCL_ICD_VENDORS` pointing at an empty directory does **not** help: the fault is inside `libmali`
itself, which is loaded as the loader, not as an enumerated ICD. `[MEASURED]`

## 4. What OpenCL compute is actually available here

| Provider | State |
|---|---|
| Mali (iGPU) | **Boot-conditional**: on the DT (NORMAL) boot `mali_kbase` loads and `/dev/mali0` is present (root `README.md`; the 2026-12-21 `msr1-mali-enable` + rearm-timer + thermal-monitor stack is **retired**, `FACTS.md` §6). Live answer is a command: `lsmod \| grep -i mali` · `ls /dev/mali0`. Demonstrated load paths: (a) `enable_sky1_power_model=0`, explicit by-path `insmod` — 1 platform, Mali-G720-Immortalis, 10 CUs, exit 0, but **no thermal oversight of the GPU**; (b) tzgt shim + default params — clean probe with the power model on, measured 2026-12-20 (`docs/platform/mali-kbase.md` §8; the shim is needed only on Q3 firmware). Sustained compute thermally uncharacterised in both; gate any compute window with `bench/mali-thermal-gate.sh`. Firmware blob present (`/lib/firmware/mali_csffw.bin`). `[MEASURED]` |
| NVIDIA V100 | Userspace installed (`libnvidia-opencl.so.580.178.04` + `/etc/OpenCL/vendors/nvidia.icd`); `nvidia_rs` is loaded and creates `/dev/nvidia-rs-*` nodes, but as of 2026-12-20 `clinfo` enumerates no NVIDIA platform (measured with `nvidia_rs` loaded: 1 platform total, ARM/Mali). The V100's OpenCL device rides on the bring-up in `docs/v100/arm64-nvidia-bringup.md`. `[MEASURED]` |
| CPU (POCL etc.) | Not installed. `[MEASURED]` |

So platform count tracks whether `mali_kbase` is loaded: loaded → **1** platform (Mali-G720-Immortalis, 10 CUs); unloaded → **zero**, and `clinfo`
under the Debian loader reporting `Number of platforms 0` is the correct, healthy answer.

## 5. Two side notes

- `clpeak` at `/usr/local/bin/clpeak` is a **patched fork**, not upstream: it accepts
  `--transformer-block` and rejects `--backend OpenCL`. Usual upstream invocations fail for that
  reason, independent of the crash. `[MEASURED]`
- The vendor userspace fault is filed upstream (CIX/HeyMeco) as defect 3 of
  `docs/platform/upstream-cix-mali.md`: a GPU userspace driver should return
  `CL_PLATFORM_NOT_FOUND_KHR` / exit non-zero with a message when its kernel driver is absent,
  not segfault — as written it takes down every OpenCL client on the box, including ones that
  would have happily enumerated other vendors.
