# CIX / HeyMeco — five defects on MS-R1 (CP8180 "Sky1"), 2026Q3 firmware + build environment

Defect report, filed 2026-12-20. Board: Minisforum MS-R1, CIX CP8180 ("Sky1"), aarch64,
UEFI/ACPI. Firmware: `2026Q3-w20261116` (DMI release date 11/17/2026). Kernel:
`6.6.10-cix-build-generic #2` (vendor Debian 12 image). GPU module: `mali_kbase`, CIX DDK
`r53p0-00eac0`, out-of-tree, from `cix-gpu-driver`. iGPU: ARM Mali-G720 (Immortalis-G720)
r0p0, 10 CUs, ACPI `Device (GPU)` / `_HID "CIXH5000"`.

Each item below is reproducible from the artifacts cited. We are not asking you to endorse
any local workaround; we mitigated on our side because the defects are unfixed.

> **PROVENANCE, established 2026-12-21 — read before relying on defect 1.** Defect 1 is a
> regression introduced by the `2026Q3` image relative to the firmware this board shipped with. The
> factory SPI backup (`firmware/r1-spi-backup.bin`, md5 `8f5ac3871a99bf7a92f637f76f64d8e5`) contains
> **no `TZGT` object and no `tzgt` device property at all**; `2026Q3` contains both (4 occurrences:
> the `TZGT` zone object with `_PSV`/`_CRT`, and the GPU device properties `"tzgt"` → `\TZGT` and
> `"thermal-zone" = "tzgt"`). Both images were decompressed and searched with
> `tools/uefi-acpi-scan.py`, which finds `DSDT`/`SSDT`/`APIC`/`MCFG`/`FACP` in each, so the tables
> were compared like-for-like. It is still your code and still a real defect in `2026Q3` — but the
> board did not ship broken, and we flashed the affected image onto it. Defects 2–5 are not covered
> by this statement and stand as written.

> **TWO CITATION QUALIFIERS on defect 1, added 2026-12-25 (they do not change its substance).**
> First, boot mode: everything in defect 1 depends on the ACPI tables being read, and the board was
> booted `acpi=force` for these captures. On the `acpi=off` device-tree boot this machine normally
> runs, the GPU's thermal-zone name comes from the DTB (`gpu1-thermal`, declared in every stock blob
> we hold) and the `-19 → -517` chain cannot start — so the defect is real in `2026Q3` ACPI boot, and
> dormant on a DT boot with the stock blob. Second, the DSDT *line numbers* quoted below
> (`:13414-13417`, `:13503-13507`, `:2262`) are from a `2026Q3`-generation disassembly that is **not**
> the factory dump in our reference tree (which has four thermal zones and no `TZGT`, as above); they
> are offered as locations in the `2026Q3` DSDT, and `acpidump -b && iasl -d dsdt.dat` on the affected
> image regenerates them.

---

## Defect 1 — The GPU thermal zone is published under a name the kernel's zone lookup cannot resolve

**What ships.** The Q3 DSDT gives the GPU device a `_DSD` containing both halves of a
thermal binding:

- `Package { "thermal-zone", "tzgt" }` (DSDT :13503–13507) — the string the driver passes
  to `thermal_zone_get_zone_by_name()`;
- `Package { "tzgt", TZGT }` (DSDT :13414–13417) — an AML reference to the
  `ThermalZone (TZGT)` object (:2262).

(Not part of this binding, though it sits next to it in the raw table: the GPU device also
carries a `Name (CLKT, …)` clock table at :13510–13548 — `gpu_clk_core`, `gpu_clk_stacks`,
`gpu_clk_200M`, `gpu_clk_400M`. Clock configuration, unrelated to the thermal property.)

`TZGT` is a complete, genuine GPU thermal zone: its `_TMP` (:2303–2316) reads platform
sensor 0x0D via `PMMX.SENG`; its `_PSL` (:2299–2302) names `GPU` — the GPU's own ACPI
device (`Device (GPU)` :13339, `_HID "CIXH5000"` :13341); trips `_PSV` = 358.2 K (85 °C),
`_CRT` = 371.2 K (98 °C). It is the only zone in the table with a passive list.

**What is NOT broken: the zone itself.** Linux registers `TZGT` and it is live — measured
2026-12-20: `/sys/class/thermal/thermal_zone4/device/path` = `\_SB_.TZGT`, temperature
39–40 °C at idle, `trip_point_1` (passive) 85000 m°C and `trip_point_0` (critical) 98000
m°C present in sysfs. The sensor reads; the trips exist; the ACPI plumbing works.

**What IS broken: the name contract.** Every AML thermal zone registers with type
`acpitz` — a string hardcoded by the in-tree ACPI thermal driver (`CONFIG_ACPI_THERMAL=y`).
The DSDT publishes the binding name `"tzgt"`. `mali_kbase` resolves its zone with
`thermal_zone_get_zone_by_name("tzgt")`, which compares the zone's *type* — and no zone of
that type exists. −ENODEV → −517, and the driver logs, verbatim:

```
Error -19 getting thermal zone 'tzgt', not yet ready?
mali CIXH5000:00: recalculation of power model mali-simple-power-model returned error -517
mali CIXH5000:00: IPA initialization failed
mali CIXH5000:00: Continuing without devfreq
```

`mali_kbase` offers no zone-name parameter to work around this (17 module parameters total;
`enable_sky1_power_model` is the only thermal-adjacent one).

**What pre-Q3 shipped.** The same property bound as `Package { "thermal-zone", "" }`. With
an empty name the driver takes a benign branch — `No thermal zone specified, will use the
default temperature value of 55000` — and probes clean (factory `BIOS 1.0 10/25/2025`:
2 h 20 m uptime, no −517, no crash). The Q3 change from `""` to `"tzgt"` is what turned a
working path into a crash path (with defect 2) — but note the empty-string path is not a
thermal fix either: it substitutes a fixed 55 °C default for a real reading.

**Consequence, stated precisely.** The GPU temperature is readable in sysfs but consumed by
nothing. The component designed to consume it — the IPA power model — cannot initialise
because of the same name gap; with the model disabled the GPU runs with no consumer of its
temperature, and with it enabled the board crashes (defect 2). (An earlier framing of ours
said the GPU is "thermally unmonitored"; that was wrong — the sensor is live and readable.
The defect is resolution, not sensing.)

**Reproduce.** Flash `2026Q3-w20261116`; boot the vendor image; let the GPU stack load.
The four-line preamble above appears in `dmesg`/journal on every boot, while
`cat /sys/class/thermal/thermal_zone4/device/path` shows `\_SB_.TZGT` registered and
`thermal_zone4/temp` reading normally — the zone is there; the name lookup is not.

**Ask.** Make the published name resolvable, in whichever layer prefers:

1. **Register ACPI thermal zones under their AML name** (or provide a name-/path-based zone
   lookup API) so a by-name consumer can find `TZGT`. The upstream fix belongs in
   `drivers/acpi/thermal.c`; we record it rather than attempt it — the driver is built into
   the vendor kernel and we have headers only, no vendor source.
2. **Or give `mali_kbase` a resolution fallback**: a zone-name module parameter, an
   ACPI-path-based lookup, or resolution via the `_DSD` reference it is already handed.
3. Firmware may keep publishing `"tzgt"` once (1) or (2) exists. Reverting to the pre-Q3
   `""` avoids the crash but still provides no real thermal input; the complete fix is
   resolvable naming, not the revert.

We closed the gap locally to prove the point: a shim module registers a zone named exactly
`tzgt` backed by the same `_TMP` evaluation, and the vendor driver then works unmodified —
the lookup succeeds, and the failure was never in the driver's use of the zone.

**Evidence.** DSDT line cites above (live table, Q3 build); driver log verbatim (our board,
2026-12-20); pre-Q3 benign-branch log (factory firmware, pstore capture); the registered-zone
map (`thermal_zone4` = `\_SB_.TZGT`, live temp, both trips in sysfs) and the shim that closes
the gap (our repo: `evidence/mali/thermal-zone-map-20261220.txt`, `bench/mali-tzgt-shim/`).
Internal decode: `docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md`
§7, `docs/platform/forensics/oops-decode-dec20.md`.

---

## Defect 2 — NULL dereference after failed power-model init, on a path enabled by default

**What happens.** When the power-model recalculation fails (defect 1), probe logs
`Continuing without devfreq` and *continues* — but ~8 ms later the vendor work item fires
into the power-model object that was never instantiated:

```
Workqueue: sky1_power_wq sky1_power_model_work_handler [mali_kbase]
pc : kbase_get_real_power_locked+0xc8/0x354 [mali_kbase]
Unable to handle kernel NULL pointer dereference at virtual address 0000000000000010
```

Faulting instruction `f9400ac2` = `LDR x2, [x22, #0x10]` with `x22 = 0` (register dump).
Path: `sky1_power_model_work_handler+0x78` → `kbase_get_real_power_locked+0xc8`. Oops →
panic → vendor `dst` blackbox forces a warm reset (`reboot reason 0x61`). On Q3 firmware
this is deterministic at ~4.2 s into every boot: a 2–4 s micro-boot loop in which the board
never reaches userspace. The hard-lockup detector is disabled on this kernel (−19), so
pstore/ramoops is the only witness.

**The aggravating factor: the faulting path is on by default.** The module exports
`enable_sky1_power_model` (module param and sysfs attribute, `show`/`store`). `objdump -s
-j .data` on the factory `mali_kbase.ko` shows its default is `0x01` — **on**. A firmware
or provisioning error therefore becomes a board-killer at autoload, with no user action and
no way to boot the box to diagnose it.

**Proof that the guard is the whole fix.** On the same board, same Q3 DSDT, loading with
`enable_sky1_power_model=0`:

- the identical preamble appears (`Error -19 … 'tzgt'` → −517 → `IPA initialization failed`
  → `Continuing without devfreq`) — the firmware defect is untouched;
- then instead of the work-handler fault: `Probed as mali0`, `/dev/mali0` created,
  dependencies (`memory_group_manager`, `protected_memory_allocator`) auto-loaded, OpenCL
  enumerates the GPU (1 platform, Mali-G720-Immortalis, 10 CUs), and `rmmod` is clean.
  No panic, no Oops.

So the crash is entirely in the un-guarded error path: a driver whose power-model init
failed must not enter code that assumes the model exists.

**Reproduce.** Q3 firmware + vendor image, default parameters, any load path that reaches
`mali_kbase` (the vendor's own autoload, or `modprobe`). Deterministic panic ~4 s into
boot. With `enable_sky1_power_model=0` the same boot completes (see above).

**Asks.**

1. Guard the work handler: when the power model was not instantiated (recalculation failed
   / IPA init failed), `sky1_power_model_work_handler` must bail out — NULL/`IS_ERR` check,
   or simply do not queue the work when init failed.
2. Make failed power-model init abort probe rather than continue into a state the rest of
   the driver cannot tolerate.
3. Reconsider the `enable_sky1_power_model` default (`on` → `off`), or at minimum document
   it: as shipped, a firmware-side error bricks the board at boot.
4. Packaging: `/usr/share/cix/bin/gpu/check_gpu_driver.sh` runs
   `insmod $(find /lib/modules -name mali_kbase.ko)`. `insmod` ignores `modprobe.d`
   (`blacklist`, `install`, `options`), so a script that loads a module which panics on
   current firmware bypasses every safety mechanism the OS offers. Either drop the insmod
   path, or make it pass the safe parameter / check firmware generation first.

**Evidence.** pstore console capture (instruction-level decode, register dump, call trace,
`dst` blackbox); param-off probe log (our board, 2026-12-20); `nm`/`objdump` reads of the
factory module. Internal: `docs/platform/forensics/oops-decode-dec20.md`,
`docs/platform/mali-kbase.md` §5–6.

---

## Defect 3 — vendor `libOpenCL`/`libmali` segfaults when its kernel driver is absent

**What happens.** `/etc/ld.so.conf.d/` places `/opt/cixgpu-pro/lib/aarch64-linux-gnu`
ahead of the system paths, so any binary linking `libOpenCL.so.1` resolves the vendor
library, which unconditionally initialises `libmali.so.0.53.0`. With no `/dev/mali0`
(kernel driver absent — blacklisted, not loaded, or failed), the library prints:

```
Could not open module param file '/sys/module/mali_kbase/parameters/large_page_conf'
No mali devices found
```

and then **SIGSEGVs (exit 139)** — taking down every OpenCL client on the box, including
clients that would have happily enumerated other vendors' platforms. `/etc/vulkan/icd.d/
mali.json` pulls the same `libmali`, so Vulkan clients die identically.

**Proof it is solely the missing-device path.** With the kernel driver loaded (defect 2's
param-off load), the same binaries enumerate cleanly — no fault, correct platform. The
crash is not in the clients and not in the ICD enumeration; it is `libmali` dereferencing a
device that is not there.

**Reproduce.** Any board where `mali_kbase` is not loaded (the stock condition on a Q3
image with our mitigation, or any board where the driver failed to bind): run `clinfo`.
Exit 139 after the two lines above.

**Ask.** When no Mali kernel device exists, return `CL_PLATFORM_NOT_FOUND_KHR` (OpenCL) /
no ICD (Vulkan) and exit cleanly with a message. A userspace driver must not crash the
process that asks it a question, and must not take unrelated vendors' platforms down with
it.

**Evidence.** Measured on our board (exit codes, stderr, `ldd` resolution); the clean
enumeration under the param-off load. Internal: `docs/platform/opencl-mali-on-the-r1.md`.

---

## Defect 4 — `thermal_tripless_zone_device_register()` oopses on this tree

**What we did.** While building a workaround for defect 1 (an out-of-tree helper
module that registers a thermal zone named `tzgt` so `mali_kbase`'s by-name lookup
resolves), we called the documented tripless registration API exactly as declared
in this tree's `include/linux/thermal.h`:

```c
thermal_tripless_zone_device_register("tzgt", NULL, &ops, &tzp);
```

**What happened.** The `insmod` oopsed the kernel, 2026-12-20 (vendor kernel
`6.6.10-cix-build-generic #2`, aarch64):

```
Internal error: Oops: 000000009600004f [#1] PREEMPT SMP
pc : thermal_zone_device_register_with_trips+0x43c/0x5f4
lr : thermal_zone_device_register_with_trips+0x158/0x5f4
Call trace:
  thermal_zone_device_register_with_trips+0x43c/0x5f4
  thermal_tripless_zone_device_register+0x34/0x44
  <our module init>+0x154/0x1000
```

ESR `0x9600004f` is a data abort, write; the faulting instruction is
`STR x0, [x21, #0x58]` with `x21` pointing into the caller's read-only `.rodata`.
Oops → `Kernel panic - not syncing: Oops: Fatal exception` → forced reset. Full
trace + register dump captured (console capture; available on request).

**What works.** Calling `thermal_zone_device_register_with_trips()` **directly**,
with an explicit writable trips array (critical 98000 / passive 85000 m°C, mirroring
the firmware's `_CRT`/`_PSV`) and the same ops/tzp, registers cleanly — and the GPU
driver then probes with default parameters (defect 1's workaround, verified).

**The ask — please confirm the intended contract; we are not asserting the exact
defect.** The trace is consistent with a write through a caller-supplied trips
pointer (or a similarly caller-owned structure) that the tripless wrapper does not
set up the way `thermal_zone_device_register_with_trips` expects:

1. Is the trips array intended to be writable / caller-owned under this API contract?
2. Does `thermal_tripless_zone_device_register()` have a working caller on this
   tree? If so, may we see the call shape? (Ours matches the shipped header exactly.)

For completeness, our two revisions: (A) tripless API as above → oops; (B) direct
`register_with_trips` with explicit trips → works. The field workaround is (B).

---

## Defect 5 — the kernel-headers package cannot build any module as delivered

**What ships.** `linux-headers-6.6.10-cix-build-generic` (Debian 12 image,
`/usr/src/linux-headers-6.6.10-cix-build-generic`) on an aarch64 board:

- `scripts/kconfig/conf` is an **x86-64 ELF** — `file`: "ELF 64-bit LSB pie
  executable, x86-64, …, interpreter /lib64/ld-linux-x86-64.so.2, …,
  BuildID[sha1]=b3a63db68d5d850f1a63ec83f39fd6365c4ef815", 151048 bytes, dated
  Oct 11 2025. It cannot execute on the architecture the package ships for:
  every kconfig target dies with "cannot execute binary file".
- `include/generated/autoconf.h` is absent and the Kconfig tree is stripped (no
  top-level `Kconfig`), so `make oldconfig` / `make prepare` / `make
  modules_prepare` all fail, and any out-of-tree module build stops at:
  "ERROR: Kernel configuration is invalid. include/generated/autoconf.h or
  include/config/auto.conf are missing."

**Impact.** No customer can build a module against this kernel as delivered; the
build environment must be hand-repaired. We had to rebuild kconfig natively from
the shipped sources and generate `autoconf.h` mechanically from the shipped
`.config` (md5 `e19f4012ccaa0934322f131400d54bf4`, identical to
`/boot/config-6.6.10-cix-build-generic`); the original binary was preserved as
`conf.x86-64.bak`. (The x86-64 `conf` binary's md5 will be supplied on our next
board contact; BuildID + size + `file` output recorded above.)

**Ask.** Ship a headers package in which `make -C /lib/modules/$(uname -r)/build
M=$PWD modules` works out of the box: correct-architecture host tools plus the
generated config artifacts (or a documented, scripted prepare step).

---

## Summary of asks

| # | Component | Ask |
|---|---|---|
| 1 | ACPI thermal / DSDT / `mali_kbase` | Resolve the zone-name contract: register AML thermal zones under their AML name (or provide name-/path-based lookup), or give `mali_kbase` a zone-name parameter / path-based fallback. The `TZGT` zone and sensor are live; only the name fails to resolve. Reverting to `""` avoids the crash but still provides no thermal input. |
| 2 | `mali_kbase` | NULL/error guard in the sky1 power-model work path; abort probe on power-model init failure; revisit the `enable_sky1_power_model=on` default; fix or guard `check_gpu_driver.sh`'s bare `insmod`. |
| 3 | `libOpenCL` / `libmali` | Return `CL_PLATFORM_NOT_FOUND_KHR` / no-device instead of SIGSEGV when the kernel driver is absent. |
| 4 | thermal core: `thermal_tripless_zone_device_register()` | Confirm the intended ownership/writability contract for the caller-supplied trips structure, or name a working caller of the tripless API on this tree. Our documented-shape call oopsed (trace + ESR supplied); direct `register_with_trips` works. |
| 5 | `linux-headers-6.6.10-cix-build-generic` package | Ship a headers package whose build works as delivered (correct-arch host tools + generated config artifacts, or a documented prepare step). As shipped it cannot build any module. |

All five were observed on the same board in the same week. Defects 1 and 2 are two halves
of one failure (the unresolvable zone name both crashes the driver's power-model path and
leaves the vendor thermal management uninitialised — the sensor itself is live and
readable), and defect 3 is what the userspace does while 1 and 2 leave the kernel side
empty. Defect 4 surfaced while building the workaround for defect 1 on the same tree;
defect 5 is packaging, found while reproducing that workaround.
