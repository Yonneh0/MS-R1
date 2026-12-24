# Mali iGPU / `mali_kbase` — canonical file

The MS-R1's iGPU is an **ARM Mali-G720 (Immortalis-G720) r0p0**, 10 compute units, ACPI
`Device (GPU)` / `_HID "CIXH5000"` (live Q3 DSDT :13339/:13341), driven by the vendor
`mali_kbase` out-of-tree module (CIX DDK `r53p0-00eac0`, CSF firmware
`/lib/firmware/mali_csffw.bin`, firmware git_sha `17edf0fe034e91ac1779419ce5413342a2fb535e`).
This file is the single source for: the crash class and its cause, the mitigation and every
layer of it, the vendor switch, proven vs unproven, the module-recreation path, and the
recovery path. Vendor-facing defect report: `docs/platform/upstream-cix-mali.md`. OpenCL
userspace half: `docs/platform/opencl-mali-on-the-r1.md`. Line-cited crash decode:
`docs/platform/forensics/oops-decode-dec20.md`; live layer audit:
`docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md`.

**Board-safety rule (read first):** never load `mali_kbase` with default parameters on
Q3-generation firmware — it panics the board deterministically (~4.2 s into boot). Any
`mali_kbase.ko` reappearing in the module tree is a board-kill event. The layers below are
a **mitigation for an unfixed defect, not a design choice**. (The §8 shim, once its
measured run is verified, is the one exception — it makes the default-parameter load the
vendor-intended path.)

> **STATUS 2026-12-22 — board is on FACTORY firmware, not Q3; the blacklist is removed and
> `mali_kbase` loads clean.** After the operator's factory reflash, the Q3 `tzgt`
> thermal-zone defect (the panic source above) is gone, and on the DT-nicfix boot the GPU's
> `power_model@0` node reads `thermal-zone = "gpu1-thermal"`, which **exists and is
> registered** (`thermal_zone2 type=gpu1-thermal`), so `thermal_zone_get_zone_by_name()`
> resolves — no `-517`, no NULL-deref, no loop. `module_blacklist=mali_kbase` was stripped
> from the GRUB cmdline (all entries) and the box was rebooted to verify: `mali_kbase`
> binds (`Probed as mali0`), `/dev/mali0` present, `cooling_device0 = devfreq-15000000.gpu`
> now exists, OPP table to 1 GHz, firmware `17edf0fe…` loaded, dmesg clean. The §8 shim and
> the `bench/mali-*` enable scripts are **not** prerequisites here (they were Q3-only, per
> §“Firmware provenance”). The board-safety rule above still governs any future move back to
> Q3 firmware. Backup of the pre-change GRUB.CFG: `/root/GRUB.CFG.pre-mali-unblacklist` on
> the board.

## 1. Hardware identity

- 10 CUs; `clinfo`: OpenCL 3.0, 1 device, **62.3 GiB (66,897,301,504 B)** unified global
  memory, 2 MiB cache, 64 B lines, 32 KiB local, 64-bit addressing. `[MEASURED]`
  — `reports/mali-clinfo-param-off.txt` (pulled from the board capture
  `/root/mali-mod/clinfo-mali.txt`, 2026-12-20).
- 6 OPPs in the module table: **72 / 216 / 350 / 600 / 800 / 1000 MHz** (`init perf
  opp[0..5]`; opp0–2 report `real_freq` 350 MHz). `[MEASURED]` — dmesg in
  `evidence/mali/param-off-state-20261220.txt`.
- Driver identifies the GPU as arch `12.8.7 r0p0 status 0`; DDK `r53p0-00eac0`; note
  `r0p0 status 8 not found in HW issues table; falling back to closest match: r0p0 status 0`.
  `[MEASURED]` — same evidence file.
- Dependencies `memory_group_manager.ko` + `protected_memory_allocator.ko` live in
  `/lib/modules/6.6.10-cix-build-generic/extra/`, are owned by `cix-gpu-driver`, and are
  **not** blacklisted. `[MEASURED]`
- **kbase-vs-panthor:** the vendor kbase binds and enumerates this GPU (`Probed as mali0`,
  `/dev/mali0`, OpenCL platform up) — for this SoC the driver of record is the vendor DDK.
  `[MEASURED]` (binding/enumeration); the "settles the question" reading is `[INFERRED]`
  (from that binding, lead, 2026-12-20).

## 2. The defect — one chain, two faces

### 2.1 Firmware face: an unresolvable thermal-zone binding

The Q3-generation firmware hands the GPU a thermal-zone binding this kernel can never
satisfy. The GPU `_DSD` carries **both halves**: `Package { "tzgt", TZGT }` (an AML
reference to the `ThermalZone (TZGT)` object, DSDT :13414–13417) **and**
`Package { "thermal-zone", "tzgt" }` (the string the driver passes to
`thermal_zone_get_zone_by_name()`, DSDT :13503–13507).

Linux registers every AML thermal zone with type `acpitz`; a by-name lookup for `tzgt`
therefore cannot resolve. Live-verified: the Q3 DSDT contains `tzgt` (2 hits; one visible
as `thermal-zone\0 \x0d tzgt`), and all five registered zones
(`/sys/class/thermal/thermal_zone0..4/type`) read `acpitz` — none is named `tzgt`.
`[MEASURED]` — `evidence/mali/param-off-state-20261220.txt` (zone types); DSDT cites per
`docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md` §7.

The driver's own error, verbatim from the 2026-12-20 param-off probe:
`Error -19 getting thermal zone 'tzgt', not yet ready?` →
`recalculation of power model mali-simple-power-model returned error -517` →
`IPA initialization failed` → `Continuing without devfreq`. `[MEASURED]` —
`evidence/mali/param-off-state-20261220.txt`.

Pre-Q3 firmware binds the same property as `""`; with an empty name the driver takes the
benign branch `No thermal zone specified, will use the default temperature value of 55000`
and probes clean (factory `BIOS 1.0 10/25/2025`: 2 h 20 m uptime, no −517, no crash).
`[MEASURED]` — `docs/platform/forensics/dec18-ramoops.md` §4.

Disambiguation for anyone grepping the raw table: `CLKT` appears adjacent to the `tzgt`
string, but it is **not** part of the thermal binding. `CLKT` is a per-device clock table
(`Name (CLKT, Package …)`, one per device across the table); the GPU's (DSDT :13510–13548)
lists `gpu_clk_core` / `gpu_clk_stacks` / `gpu_clk_200M` / `gpu_clk_400M` against the GPU
object. Clock configuration, not thermal. `[TRACED]`

**Firmware matrix:** factory 10/25/2025 = clean · Q3-generation = poisoned · 0429 = clean
(probe-level, commit a94d18e; the unfilled matrix cell).

### 2.2 Driver face: no guard after failed power-model init

The failed supplier propagates, probe *continues*, and ~8 ms later the vendor work item
fires into the object that was never built:

`sky1_power_wq` → `sky1_power_model_work_handler+0x78` → `kbase_get_real_power_locked+0xc8`
executes `LDR x2,[x22,#0x10]` with **x22 = 0** → level-0 translation fault at VA `0x10` →
Oops in kworker context → `panic()` → `dst` blackbox `reboot reason 0x61` → forced warm
reset → **2–4 s micro-boot loop**. The hard-lockup detector is dead on this kernel (−19),
so pstore/ramoops is the only witness. `[MEASURED]` — instruction-level decode, line-cited:
`docs/platform/forensics/oops-decode-dec20.md`; raw captures `evidence/pstore/`.

The missing NULL/error guard is the actual bug; the firmware property is the trigger.
The guard's absence is `[INFERRED]` (DDK source not on the box); the −517 preamble, the
`LDR x2,[x22,#0x10]` with x22=0, and the forced reset are `[MEASURED]` in pstore and in the
2026-12-20 driver log.

### 2.3 The thermal face — the same defect, second half

`TZGT` is a **real GPU thermal zone**, authored completely in AML:

- `_TMP` (DSDT :2303–2316) reads platform sensor **0x0D** via `PMMX.SENG` (sensor engine
  method at :2972), Celsius→DekKelvin via `C2DK`; sensor map: TZM1=0x08, TZB1=0x09,
  TZM0=0x0A, TZB0=0x0B, **TZGT=0x0D**. `[TRACED]` — `/root/acpi/DSDT-q3-live-20261220.dsl`.
- `_PSL` (passive list, :2299–2302) = `{ GPU }` — it names the GPU's own ACPI device
  (`Device (GPU)` :13339, `_HID "CIXH5000"` :13341). It is the **only** `_PSL` in the table.
  `[TRACED]`
- Trips: `_PSV` 0x0DFE = 358.2 K = **85 °C**, `_CRT` 0x0E80 = 371.2 K = **98 °C** (:2264–2272);
  vendor extras `SWIT` 0x0D68, `SSTP` 0x3A98, `_TSP` 1. `[TRACED]`

The zone **is registered in Linux, and alive**:
`/sys/class/thermal/thermal_zone4/device/path` = `\_SB_.TZGT`, temp **39000 m°C** at idle
(39–40 °C across checks), `trip_point_1` passive **85000 m°C**, `trip_point_0` critical
**98000 m°C**. The other four zones map to `\_SB_.TZB0/TZB1/TZM0/TZM1` with the identical
trip structure. `[MEASURED]` — `evidence/mali/thermal-zone-map-20261220.txt`.

So the failure is **not** a missing sensor and not a missing zone. It is the **name**: every AML
thermal zone registers with type `acpitz` - the in-tree ACPI thermal driver (`CONFIG_ACPI_THERMAL=y`)
hardcodes that string - while `mali_kbase` looks its zone up by a name **the firmware hands it**. The
GPU device's `power_model` firmware child node carries `thermal-zone = "tzgt"` alongside the power-model
coefficients (`static-coefficient 2427750`, `dynamic-coefficient 4687`, `ts.0 20000|ts.1 2000|ts.2 -20`),
and those are the same values live under `/sys/kernel/debug/mali0/mali-simple-power-model/` while the
driver works. `tzgt` is **not** a literal in the shipped module (`strings -a mali_kbase.ko |
grep -ic tzgt` = 0, and 0 for `acpitz`): the name is read at runtime from firmware into
`model_data->tz_name`. The disassembly of `kbase_simple_power_model_recalculate` shows the consequence
- it `strnlen`s a 20-byte buffer at `(*dev + 8) + 0x18` and, only when non-empty, `strscpy`s it into a
stack buffer and calls `thermal_zone_get_zone_by_name()`, which compares the zone **type** with
`strncasecmp`. Empty takes the other branch (`"No thermal zone specified, will use the default
temperature value of %u"`, 55000) and no lookup is attempted at all. So the observed
`Error -19 getting thermal zone 'tzgt'` means exactly: name non-empty, no zone of that type present.
`[MEASURED]` - `evidence/mali/kbase-thermal-zone-name-20261221.txt` (runtime value `tzgt`, the
coefficients, both disassembly windows) and `evidence/mali/thermal-zone-map-20261220.txt`.

**Do not chain this into defect 2.** A failed zone lookup makes `recalculate` return
`-EPROBE_DEFER` (517 - which is what the `recalculation of power model returned -517` log line is)
and leaves `ipa.configured_model` **set**: `kbase_ipa_init` assigns it from the model list without
ever touching a thermal zone. The NULL-deref therefore needs IPA *init* to fail, a different
condition, which is why the r54p1 `if (!kbdev->ipa.configured_model) return;` guard is a separate fix
from the name problem and neither one substitutes for the other. Whether the zone miss on this board
also drives init failure is **not established** - it is a log-ordering question, and `sky1_power_wq`
panics 8 ms after init in the captures. `[SOURCE]` - `reports/cix-source-audit-T9-20261221.md`
(`mali_kbase_ipa.c:293-352`, `ipa_simple.c:291-369`, `mali_kbase_ipa.c:183-220`).

Prediction, untested: CIX `0042` makes the zone type the firmware bus id (`TZGT`) instead of the
hardcoded `acpitz`, and the compare is `strncasecmp`, so the lookup would succeed natively and this
shim stops being load-bearing for name resolution. That is the check a 6.18 trial boot has to make.
`mali_kbase` has **no zone-name
parameter**: 17 module params total (`modinfo -p`), `enable_sky1_power_model` is the only
thermal-adjacent one. `[MEASURED]` — same evidence file.

Two consequences, stated precisely:

- The GPU temperature is **readable but consumed by nothing**: no cooling device is bound
  to the zone (`_PSL { GPU }` is inert in Linux), no zone is bound to the GPU *platform*
  device (expected — acpitz zones bind to their ACPI device, and kbase looks up by name,
  not by device binding), and the component designed to consume the reading — the vendor
  power model — cannot initialise because of the same name gap. One defect, two faces:
  the crash *and* the unused sensor.
- **Is sustained Mali load protected?** Not on the stock vendor stack: with the power
  model on, the driver faults; with it off, nothing consumes the GPU temperature. The gap
  is closable without a vendor fix — `bench/mali-tzgt-shim` (§8) registers a zone named
  exactly `tzgt` backed by the same `_TMP`, so the vendor lookup succeeds unmodified.
  **Verified 2026-12-20:** shim + default parameters (power model on) → clean probe,
  `Probed as mali0` (§3, §8). The driver's power model now consumes the sensor — but
  sustained-load thermal behaviour is still uncharacterised (§6), so compute windows keep
  the rule: **`thermal_zone4` is the GPU — log it, abort at 85 °C (the passive trip).**
  `bench/mali-thermal-gate.sh` is the enforcement layer for that rule (zone resolved by `type`, warn 75 / stop 85, SIGTERM then SIGKILL, CSV log, fail-safe if the sensor disappears; written and **hardware-verified 2026-12-21** — the stop path fired at 41 °C under a `--stop 35` gate → SIGTERM → exit 124, see §3 below — and deployed as `msr1-gpu-thermal-monitor.service`, running `--type tzgt --monitor --fan --interval 5`).
   Whether firmware/SCP throttles the GPU independently of the OS remains unobservable
  from Linux; not assumed either way.

## 3. Current state (2026-12-21 evening)

- `mali_kbase` **loaded** (first load of the boot, default parameters) with `tzgt_shim`
  underneath it; board stable, `clpeak` ran against it afterwards. The Q3 DSDT precondition is
  unchanged. `[MEASURED]` — `evidence/mali/clpeak-full-20261221.txt` header. Earlier in the day the
  board was in the neutral state (`evidence/mali/param-off-state-20261220.txt`).
- **Thermal actuation is still NOT in effect.** The zone resolves, reads, polls and now has a
  cooling device bound that the governor demonstrably calls — but that cooling device cannot yet
  cap the GPU (see §8c). Trips remain decorative until the frequency ladder is supplied.
- **2026-12-20 param-off experiment:** `insmod /root/mali-mod/mali_kbase.ko
  enable_sky1_power_model=0` → probe completes (`Probed as mali0`), `/dev/mali0` created,
  dependencies auto-loaded, `clinfo` enumerates the GPU (1 platform, Mali-G720-Immortalis,
  10 CUs), `rmmod` clean — **no panic, no Oops**. The −19/−517/IPA-fail preamble is
  unchanged: the DSDT is still broken; the parameter only stops the fault. The stack was
  then unloaded; the board sits in the neutralized state. `[MEASURED]` —
  `evidence/mali/param-off-state-20261220.txt`, `reports/mali-clinfo-param-off.txt`.
- The param-on side **without the shim** was not re-run: the historical decoded Oops *is*
  that case (§6), and there is no reason to re-crash the board for evidence already held.
  The param-on side **with the shim** was measured 2026-12-20 (next bullet).
- Q3 boots fine and the V100 works with all of this in force; the Mali iGPU is the only
  casualty (unused headless). `[MEASURED]`
- **Task-4 measured run PASSED (2026-12-20, lead-posted window):** shim loaded (self-test:
  `_TMP` 40050 mdegC via `\_SB_.TZGT`, lookup resolves), then `mali_kbase` with **default
  parameters** (power model on, no crutch): no −19/−517/IPA-fail/devfreq lines,
  `Probed as mali0`, `/dev/mali0` present; unloaded in the documented order, `rmmod`
  clean; board returned to neutral state. `[MEASURED]` — run record
  `evidence/mali/task4-run-record-20261220.txt`; §8. No module loads outside a posted
  window.

**Changed 2026-12-21 — the enablement is no longer a manual, windowed act.**

- **Durable, panic-safe enablement shipped and boot-proven.** `/usr/local/sbin/msr1-mali-enable.sh`
  (+ `msr1-mali-enable.service`) performs the shim → kbase load under systemd. Modes
  `arm|disarm|always|never|status|enable|rearm-check`; verdict written to `/var/lib/msr1/mali-state`.
  The design point is ordering: `/var/lib/msr1/mali-arm` is **consumed before `insmod`**, so a load that
  panics cannot boot-loop — the next boot is clean because nothing is armed. `msr1-mali-rearm.{service,
  timer}` re-arms 180 s after a *healthy* boot, and only while `always` mode is on, so a panic on the
  enabled boot cannot re-arm itself either. End-to-end across a real reboot: `armed … flag consumed,
  proceeding` → `shim up: thermal_zone5 reads 41050 m°C` → `verdict: ok (shim+default-params; Y)` →
  `/dev/mali0` at uptime 61 s; later `always-mode: healthy at 184s, re-armed for next boot`.
  The kbase in use is the factory `.ko`, md5 `55d5669e3bfc29dc0d378c42ed8bd7e4` (§7 anchor), loaded by
  explicit path — which is precisely the one route the blacklist cannot cover (§4.1). `[MEASURED]` —
  `evidence/mali/mali-enable-20261221.txt`.
- **Thermal enforcement is live, and running it found two defects reading had missed.**
  `msr1-gpu-thermal-monitor.service` runs `mali-thermal-gate.sh --type tzgt --monitor --fan --interval 5`
  with CSV to `/var/log/msr1-gpu-thermal.csv`. Verified on hardware: a `--stop 35` gate tripped at
  41 °C → SIGTERM → **exit 124**, and a workload trapping SIGTERM was escalated to **SIGKILL** after 5 s.
  Defect 1: `--type auto` resolved to an `acpitz` board zone every time (the shim zone enumerates last,
  and ties went to the incumbent) — it would have guarded the wrong sensor. Fixed by preferring `tzgt`,
  `acpitz` only as fallback. Defect 2: **the fan kick never held** — a direct write of `performance` to
  `/sys/cix_fan/mode` read back `normal` within one 5 s `cix-fan-policy` pass, so the "GPU heat raises
  the fan" path silently did nothing. Fixed by a demand handshake: the gate writes
  `/run/msr1-fan-demand` (TTL 600 s), `cix-fan-policy` stays the single writer of `mode`, and the gate
  verifies the mode actually changed over a full policy cycle. Now: `fan: normal -> performance (held on
  read-back)`, and restored on exit. A third bug surfaced via systemd: the gate's trap cleaned up but did
  not `exit`, so stopping the unit hung until the 90 s timeout (stop is now instant). `[MEASURED]`
- **First bandwidth numbers.** `clpeak --opencl --global-memory-bandwidth` on the iGPU at 1000 MHz:
  float 42.8 / float2 46.7 / **float4 52.2** / float8 36.2 / float16 15.0 GB/s. The same tool's CPU
  backend on this board: DRAM read 43.5 / copy 43.2 / triad 40.7 GB/s. iGPU and CPU landing in one band
  is what a shared-LPDDR5X fabric predicts, and ~43 GB/s is the figure a CPU-only llama.cpp run here
  is fighting **in this configuration** (not a universal ceiling; controller achievable bandwidth unmeasured). These are single-shot order-of-magnitude fabric numbers — **not** a sustained-load or
  thermal-throttling characterisation of the GPU. `[MEASURED]` —
  `evidence/mali/clpeak-mali-bw-20261221.txt`, `evidence/mali/clpeak-cpu-dram-bw-20261221.txt`.
 - **The thermal cap reaches silicon, and it is cheap for bandwidth-bound work.** Identical OpenCL compute
   load with cooling state 0 vs 2: devfreq targeted and achieved `1000000000` Hz in all 40 samples uncapped,
   and `600000000` Hz in all 40 samples capped - the governor wanted the full clock and was held down, so the
   enforcement is real rather than bookkeeping. That 40 % clock cut costs only float 42.6->42.0, float2
   46.6->45.9, float4 52.2->49.8 GB/s (bandwidth here is fabric-bound), though float8 falls 36.3->30.7 - a
   shallow cap is therefore nearly free for bandwidth-bound inference, which is what this box runs. Two traps
   in reading any GPU number here: clpeak prints `Clock frequency: 1000 MHz` even while `max_freq` and
   `cur_freq` sit at 600000000 (that line is `CL_DEVICE_MAX_CLOCK_FREQUENCY`, the OPP table maximum, not the
   clock), and its single-shot TFLOPS figures are noise-dominated (capped float2 measured *higher* than
   uncapped). `[MEASURED]` - `evidence/mali/loadcap-under-load-20261221.txt`, harness
   `bench/mali-loadcap-test.sh`.
- **New vendor-defect candidate:** with mali loaded, a kernel thread
  `mali-simple-power-model-temp-poll` sits in D state (`wchan` blocked) alongside `bbox_main` and a
  `usb_hub_wq` kworker, pinning loadavg near 2.1 with no CPU consumption. Cosmetic for the GPU, but it
  makes **loadavg useless as a busy signal** while the iGPU is up — every "board is quiet" gate that
  reads `/proc/loadavg` (e.g. `C:\Projects\llama\bench\r1-build.sh`) can wait forever on a box that is idle. `[MEASURED]`
  — `ps -eo pid,stat,wchan:32,comm | awk '$2 ~ /D/'`.

## 4. The mitigation, layer by layer — and why each exists

| # | Layer | What it stops | Why it exists |
|---|---|---|---|
| L1 | `blacklist mali_kbase` (`/etc/modprobe.d/blacklist-mali-v100.conf`) | autoload **by name** (udev/systemd) | baseline |
| L2 | `install mali_kbase /bin/false` (same file) | **explicit** `modprobe mali_kbase`, which ignores `blacklist` | the load-bearing modprobe rule |
| L3 | `.ko` absent from `/lib/modules` | every name- and path-based load, **and** the vendor `insmod`-by-`find` (§4.1) | the strongest layer; also defeats the vendor script |
| L4 | no `CIXH5000` entry in `modules.alias` | the historical autoload mechanism itself (udev modalias match) | belt-and-braces |
| L5 | no `modules-load.d` / `/etc/modules` entry | force-load, which would bypass L1 | |
| L6 | kernel cmdline `module_blacklist=mali_kbase` | **ABSENT on this box** — the only layer that survives a rootfs re-image | open gap; apply at the next planned boot-file touch (`bench/mali-recover.sh`, fixed) |
| L7 | `apt-mark hold cix-gpu-driver` + `dpkg-divert` of the `.ko` path | a package/BSP reinstall restoring the `.ko` | `dpkg -V` reporting it *missing* is expected — do **not** "repair" it |

`blacklist` alone is not enough, and **no layer covers `insmod`**. Boot-load paths on this
box are udev modalias autoload and `systemd-modules-load` only; nothing else modprobes at
boot. `[MEASURED]` — `evidence/mali/vendor-switch-and-boot-paths-20261221.txt` SS1/SS1b (commands and the searched scope are inline: `/etc/modules` and both `modules-load.d` files are comment-only skeletons, and every `modprobe|insmod` hit under `/etc/systemd/system`, `/lib/systemd/system`, `/etc/udev/rules.d`, `/lib/udev/rules.d` is listed).

### 4.1 The one path the blacklist cannot cover

`/usr/share/cix/bin/gpu/check_gpu_driver.sh` (vendor, CIX BSP) runs
`insmod $(find /lib/modules -name mali_kbase.ko)`. `insmod` bypasses `blacklist` **and** the
`install` rule, so against that script the only defense is that `find` returns nothing. It
is not scheduled (no unit/timer/cron) — a manual/tool path, not a boot path. Never "repair"
the missing `.ko` to silence this script or the Mali GL suites beside it; the box dies
instead. `[MEASURED]` — `evidence/mali/vendor-switch-and-boot-paths-20261221.txt` SS2 (the script is quoted in full; `grep -rn check_gpu_driver` over every unit dir and cron dir returns nothing and no `systemctl list-unit-files` entry names it).

**Doctrine for any permanent enable:** `insmod` ignores `modprobe.d` `options`, so restoring
the `.ko` plus an `options mali_kbase enable_sky1_power_model=0` file would still leave the
vendor script loading it *with the model on* — straight back to the panic. Safe pattern: keep
the `.ko` out of the module tree, load explicitly by path with the parameter, and neutralise
`check_gpu_driver.sh` before ever allowing autoload. `[INFERRED]` from the script text +
`insmod` semantics.

## 5. The vendor switch and its default

- `enable_sky1_power_model` is a data symbol with `__param` **and** a sysfs attribute with
  `show`/`store` — module param and runtime toggle. `[MEASURED]` (`nm`/`objdump` on the
  factory `.ko`: `nm` shows `__param_enable_sky1_power_model` in `__param`, `dev_attr_enable_sky1_power_model`, and both `_show` and `_store` in `.text`; the sysfs node is `-rw-rw----`, so the runtime toggle is real. `evidence/mali/kbase-thermal-zone-name-20261221.txt` SS5, SS7.
- `objdump -s -j .data` shows its **default is `0x01` — on**. That is why the vendor's own
  autoload panics: the faulting path is enabled out of the box, with no user action.
  `[MEASURED]` - by byte read, not by eye: `.data` is at file offset `0x888d8` (size `0x5770`), the symbol is at section offset `0x5540`, and `dd bs=1 skip=581144 count=1` of the `.ko` returns `01`. Live value reads `Y`. `evidence/mali/kbase-thermal-zone-name-20261221.txt` SS7
- `nm -u` shows undefined `thermal_zone_get_zone_by_name` and `thermal_zone_get_temp`;
  strings carry `thermal-zone` and `kbase_simple_power_model_recalculate` — **the by-name
  lookup and the power model both live in the module, not the kernel.** `[MEASURED]` - `evidence/mali/vendor-switch-and-boot-paths-20261221.txt` SS5
  2026-12-20).
- Kernel config: `CONFIG_ACPI_TABLE_UPGRADE=y`, `CONFIG_ARCH_HAS_ACPI_TABLE_UPGRADE=y`;
  **no** `CONFIG_ACPI_INITRD_TABLE_OVERRIDE`, **no** `CONFIG_ACPI_CUSTOM_DSDT`. There is no
  kernel-side DSDT-override hatch on this build — the fix has to come from firmware or from
  the module. `[MEASURED]` - `grep -E "ACPI_TABLE_UPGRADE|ACPI_INITRD_TABLE_OVERRIDE|ACPI_CUSTOM_DSDT" /boot/config-$(uname -r)` returns only `CONFIG_ARCH_HAS_ACPI_TABLE_UPGRADE=y` and `CONFIG_ACPI_TABLE_UPGRADE=y`; the other two are absent. `/lib/modules/$(uname -r)/config` does not exist on this kernel, so `/boot/config-...` is the only readable config. `evidence/mali/kbase-thermal-zone-name-20261221.txt` SS6b.

## 6. Proven vs unproven

**Proven (measured):**

- The full crash chain, steps 1–3 verbatim by the driver itself: `tzgt` lookup −19 →
  −517 power-model recalc → IPA init failed → (param-on: NULL-deref at
  `kbase_get_real_power_locked+0xc8`; param-off: `Probed as mali0`). `[MEASURED]`
- The NULL-deref instruction decode (VA 0x10, `LDR x2,[x22,#0x10]`, x22=0) and the `dst`
  forced reset. `[MEASURED]` — `oops-decode-dec20.md`.
- Pre-Q3 empty-string → benign default-55000 branch → clean probe (2 h 20 m factory uptime).
  `[MEASURED]` — `dec18-ramoops.md`.
- The switch default (`0x01`, on) and the module-internal lookup/power-model. `[MEASURED]`
- Param-off load: no panic, `/dev/mali0`, OpenCL enumerates, clean unload. `[MEASURED]`
- The GPU thermal zone exists in AML **and is registered in Linux** (`thermal_zone4` =
  `\_SB_.TZGT`, 39–40 °C idle, 85/98 °C trips); what fails is only the by-name lookup
  (`type=acpitz` vs the requested `"tzgt"`). `[TRACED]` + `[MEASURED]` — §2.3,
  `evidence/mali/thermal-zone-map-20261220.txt`.
- Shim run (2026-12-20): with a `tzgt`-typed zone present, `mali_kbase` probes with
  default parameters (power model on): no −19/−517/IPA-fail lines, `Probed as mali0`,
  `/dev/mali0`, power model configured (`mali-ttix-power-model` + fallback), clean
  documented-order unload. `[MEASURED]` — `evidence/mali/task4-run-record-20261220.txt`.
- `thermal_zone_get_zone_by_name` semantics (standard API; probe module, 2026-12-20):
  matches `tzd->type` exactly (case-sensitive); returns `ERR_PTR(-ENODEV)` when absent
  and `ERR_PTR(-EEXIST)` on multiple identically-typed matches — never NULL; `IS_ERR()`
  is the documented test. Mali's `Error -19 … 'tzgt'` line is this `PTR_ERR`
  surfacing. `[MEASURED]`.

**Unproven / open:**

- That the parameter gates the faulting work handler *and nothing else* — i.e. whether any
  other path dereferences the un-instantiated power model. The param-off run exercised
  probe + one `clinfo` session, not sustained load. `[INFERRED]`
- The param-on side **without the shim** was not re-run on 2026-12-20 (deliberate:
  re-proving it risks the micro-boot storm for evidence the historical Oops already
  provides). The param-on side **with the shim** was run and passed — `[MEASURED]` (proven above).
- Whether firmware/SCP throttles the GPU independently of Linux — not visible from the DSDT,
  not observable from the OS. Unknown, do not assume.
- Sustained-load behaviour: uncharacterised in every configuration — model off (nothing
  consumes the GPU temperature, §2.3) and model on with the shim (the verified runs are
  probe-only). Gate any compute window with `bench/mali-thermal-gate.sh`; log `thermal_zone4`, abort at 85 °C.
- The DDK source is not on the box; the missing-guard reading is inference from the decode
  plus the param-off A/B. `[INFERRED]`

## 7. Recreation path — the factory `.ko`

The exact factory module, recovered and hash-matched:

- Source: `ref/MS-R1-2025101202-0003301.7z` → 34.5 GiB disk image → `loop0p2` (ext4) →
  `/lib/modules/6.6.10-cix-build-generic/extra/mali_kbase.ko` (the running kernel's tree).
- md5 `55d5669e3bfc29dc0d378c42ed8bd7e4` — matches the package md5sums record; re-verified
  on the board 2026-12-20. `[MEASURED]`
- On the board: `/root/mali-mod/mali_kbase.ko` (kept out of `/lib/modules` on purpose).
- Recreation: `7z x` the archive → `losetup -fP --show <image>` → `mount -o ro <loop>p2` →
  copy `extra/mali_kbase.ko` out; verify md5 before use.
- Dependencies `memory_group_manager.ko` / `protected_memory_allocator.ko` ship in the same
  `extra/` directory and are already present on the board (not blacklisted).

## 8. Closing the name gap — the tzgt shim (task-4, verified run 2026-12-20)

`bench/mali-tzgt-shim/` — a ~110-line out-of-tree module (`tzgt_shim.c`, GPL, built
against `/lib/modules/6.6.10-cix-build-generic/build`) that registers a thermal zone whose
 type is exactly `"tzgt"` (trips mirroring firmware **exactly**: critical `98050` / passive `85050` mdegC — the literal `_PSV`/`_CRT` values; an earlier draft carried the in-tree-rounded `98000`/`85000`, fixed 2026-12-21, see `bench/mali-tzgt-shim/README.md` "Units". The in-tree `acpitz` zone legitimately still reads 85000/98000 — the two zones differ by 50 m°C by ACPI rounding, not by error),
backed by `acpi_evaluate_integer` on `_TMP` of `\_SB_.TZGT` (handle resolved at init;
deci-Kelvin → m°C conversion; sensor-failure returns rejected). Registered via
`thermal_zone_device_register_with_trips` **directly** — the vendor
`thermal_tripless_zone_device_register` wrapper oopsed on this tree (2026-12-20: a write
through a read-only caller pointer inside `thermal_zone_device_register_with_trips+0x43c`,
ESR 0x9600004f; trace `tzgt_shim_init → tripless+0x34 → register_with_trips`; captured in
`evidence/mali/task4-run2-console-oops-20261220.txt`). `tzp` carries `no_hwmon=true`, so
no governor and no hwmon entry are added.

Two findings from the measured run, correctly attributed:

1. **API-semantics lesson — ours, not the vendor's.** `thermal_zone_get_zone_by_name`
   returns `ERR_PTR(-ENODEV)` when the name is absent — never NULL — and
   `ERR_PTR(-EEXIST)` when several zones match (probe module, 2026-12-20). That is
   standard Linux thermal-API semantics (`IS_ERR()` is the documented test), not a
   vendor deviation; the first shim revision's truthy pre-check misread the error
   pointer as "zone already exists" and refused to load — the safety property firing
   on a false positive; fixed to IS_ERR-aware checks. Mali's `Error -19 getting
   thermal zone 'tzgt'` line is this `PTR_ERR` surfacing. Deliberately excluded from
   the vendor report: filing it would tell CIX our driver read the wrong manual.
2. **Vendor defect — filed.** The tripless-registration oops above is defect 4 in
   `docs/platform/upstream-cix-mali.md` (assert/ask phrased to survive their first
   response); direct registration with an explicit, writable trips array is the
   working path and the workaround we ship.

Design safety property: **init refuses to keep the zone unless a full end-to-end read
succeeds** (lookup + `_TMP` + sanity bounds). A zone that exists but reads −EIO would fail
mali's power-model recalculation exactly like the missing name does — same crash path — so
a failed self-test unregisters and fails the load.

Run procedure, success criteria, and unload order (`rmmod mali_kbase` **before**
`rmmod tzgt_shim` — mali holds the zone pointer): `bench/mali-tzgt-shim/README.md`.
Success = with default parameters (`enable_sky1_power_model` ships on): no `−19 tzgt`, no
`−517`, no `IPA initialization failed`; `Probed as mali0` present; `/dev/mali0` exists.
**Status: verified 2026-12-20 in a lead-posted window** — all criteria met, clean
documented-order unload, board returned to neutral state. Witness note: pstore/ramoops
proved unreliable on this box (empty after both panics observed, 2/2); the run used a
per-line-synced console capture plus journal. Full record:
`evidence/mali/task4-run-record-20261220.txt`.

Close-out captures (same day, second window): `enable_sky1_power_model = Y` read from
sysfs **while loaded** after a bare `insmod` (no parameters — the fix works with the
vendor power model enabled by default); `/dev/mali0` present; `clinfo` enumerates
1 platform (ARM Platform, OpenCL 3.0 v1.r53p0); two further load/unload cycles, both
rmmods clean in the documented order, nothing left pinning either module.

**Standing framing:** the shim is a stand-in for a defect in the vendor driver's
thermal lookup (defect 1; the wrapper oops it exposed is defect 4), **not intended
behaviour**. Nobody should read this as "the iGPU works" beyond what was measured:
probe + device node + OpenCL enumeration. Sustained load is uncharacterised, and any
display-path claim stays in `docs/platform/mali-display-path.md` with its own gates.

## 8c. Actuation attempt (shim v2.x) — measured status, and two board deaths to explain

v1 of the shim closed the NAME gap only: it registered the zone with `polling_delay = 0` (so sysfs
`mode` read `disabled` and nothing ever evaluated the trips) and bound no cooling device. That made
the 85 °C / 98 °C trips decoration. §2.3 records the firmware side of the same half-gap
(`Name (_PSL, Package (0x01) { GPU })` at DSDT 2299 producing `cdevs=0` on the AML zone).

v2.x added actuation and, in doing so, killed the board twice. Both deaths are mine, and both have
measured Oops signatures in journald (`journalctl -b -2`, `-b -1`). **Only pstore is empty** — the hard
watchdog is off, so *lockups* are silent, but an Oops/panic is journalled on the rootfs: read the dead
boot, not just `/sys/fs/pstore`.

| Time (UTC) | Sequence | Outcome |
|---|---|---|
| 19:08 | `rmmod mali_kbase` → `rmmod tzgt_shim` → `insmod tzgt_shim` **failed its own self-test** (OPP count `4294967277` = −ENODEV) → `insmod mali_kbase` **with no tzgt zone present** | Board dead ~2 s after the insmod; rebooted 19:09. **This is the known failure case, not a new one:** §3 line "The param-on side **without the shim** was not re-run: the historical decoded Oops *is* that case". I re-ran it by sequencing badly. The run's own log carries `platform CIXH5001:00: Unbalanced pm_runtime_enable!` at mali probe. `[MEASURED]` — boot `-2`: `Internal error: Oops: 0000000096000004 [#1] PREEMPT SMP`, `Comm: kworker/u25:0`, **`pc : kbase_get_real_power_locked+0xc8/0x354 [mali_kbase]`** (same `lr`), → `Kernel panic - not syncing: Oops: Fatal exception`. The vendor power-model worker itself faulted. |
| 19:24 | `rmmod mali_kbase` → `rmmod tzgt_shim` → `insmod tzgt_shim` (v2.3, `mode=enabled`, **cooling device bound**, first `set_cur_state` already added a `DEV_PM_QOS_MAX_FREQUENCY` request on `CIXH5000:00`) → `insmod mali_kbase` (second load of that boot) | Connection lost during/at the insmod; rebooted 19:24. `[MEASURED]` — boot `-1` has a **two-stage** fault: `19:23:17 Comm: rmmod`, **`pc : _opp_table_kref_release+0x150/0x158`** (`lr : _opp_table_kref_release+0x74/0x158`); then `19:23:20 Internal error: Oops: 0000000096000004 [#1]`, `Comm: kworker/u24:6`, **`pc : plist_add+0x60/0xc0`**, **`lr : pm_qos_update_target+0x164/0x188`** → `Kernel panic - not syncing`. |

**What is not the explanation.** I first suspected polling armed across mali's probe window. That is
disproved: at 19:26 the *same* v2.3 build, again with `mode=enabled` and polling running, loaded
`mali_kbase` and the board survived — and survived a `clpeak` run afterwards. So it is not
deterministic and not simply "polling + mali".

**Death 2's sequence, measured (was `[UNVERIFIED]` until 2026-12-21).** Read from journald for boot
`-1` in time order (`journalctl -b -1 --no-pager --since "2026-12-21 19:23:10" --until "19:23:21"`,
then filtered — full registers in the journal):

```
19:23:10–15  pid 2854 mali-simple-pow : "Error reading temperature for gpu thermal zone: -19" ×N
                                        ("poll_temperature: 15 callbacks suppressed")
19:23:17     pid 8559 rmmod            : WARNING at drivers/opp/core.c:1613
                                         _opp_table_kref_release+0x150/0x158   (a WARN, not the kill)
                                         Modules linked in: tzgt_shim(O) mali_kbase(O-) …
19:23:17     pid 144  kworker/u24:6    : mali CIXH5000:00 probes AGAIN in the same boot —
                                         "Kernel DDK version r53p0-00eac0" → "sky1_gpu_attach_pd" →
                                         "platform CIXH5001:00: Unbalanced pm_runtime_enable!" →
                                         "GPU identified as 0x0 arch 12.8.7 r0p0" → init perf opp[1..5]
19:23:17–20  pid 144  kworker/u24:6    : Unable to handle kernel paging request at
                                         virtual address fffffffffffffff8  (ESR 0x96000004)
                                         pc : plist_add+0x60/0xc0
                                         lr : pm_qos_update_target+0x164/0x188
                                         Kernel panic - not syncing: Oops: Fatal exception
19:23:20                                NMI backtraces (cpu4, cpu5, …); "SMP: stopping secondary CPUs"
```

Fault is in the **second probe**, not the teardown: the `rmmod` emitted a **WARNING** (OPP refcount
underflow, `core.c:1613`), then the async probe worker re-probed mali in the same boot and took the
fatal `NULL−8` deref in `plist_add` ← `pm_qos_update_target` (OPP/devfreq init). Consistent with an OPP
table torn down with a request still attached — both modules share it, and the shim had put
`DEV_PM_QOS_MAX_FREQUENCY` on that `CIXH5000:00`. One observed chain; not root-caused to a source line.
**Open:** at 19:23:10 mali's poll thread was already getting `−19` on the GPU zone for ≥5 s, so the
shim's zone was not resolvable then — the recorded unload order may be inverted.

**Doctrine.** Never `rmmod` `mali_kbase`, `tzgt_shim` or `linlon_dp`; **load once per boot**; a shim
change means edit → reboot → load once. (`linlon_dp` is independently pstore-proven:
`docs/platform/video-stack.md:34`.) Whether the `mali` unload fault is shim-independent is **not
established** — the shim's PM QoS request sat on the OPP table that faulted — so no `rmmod` test is
licensed even with the shim absent. Earlier "`rmmod` is clean" notes are withdrawn: the surviving
first-loads proved only the safe half.

**AER is not the mechanism for either death.** Both dead boots' journals contain **no AER error events**
— only the boot-init `pcieport …: AER: enabled with IRQ n` lines — and `-1` ends in the Mali/OPP oops
above. (Live `/proc/interrupts` counters at 0 is current-boot-only and not evidence about the dead
boots.) The ported-but-unbuilt AER fix
(`pcie/aer-port/4016-6.6.10-final.patch`; `pcie/aer-port/README.md`) addresses a different failure class
(LTSSM-transition IRQ storms → the V100 retest hangs) and stays relevant *for that*; see
`docs/platform/kernel-upgrade.md`.

**Why the 2026-12-20 verified runs are not counter-evidence against the delta above:** those runs used
v1 — no cooling device bound, no polling, and no PM QoS request on the GPU device — and they recorded
two further load/unload cycles surviving (§8 close-out). The material change in v2.x is precisely the
binding plus a PM QoS request added to `CIXH5000:00`, which is the same device mali's own devfreq
attaches its `user_min/max_freq` requests to. "My request added at shim-init, mali probing that device
afterwards" is a candidate mechanism for death 2, on **one** observation. Not established.

**Proven by these runs** (worth keeping, since it is the point of the whole change):
- The governor reaches the cooling device. `set_cur_state` executed, and the module's own
  `cannot throttle (−19): GPU device or ladder unavailable` line is the witness that
  zone → trip → governor → cooling-device is wired. Before v2.x nothing called it at all.
- `dev_pm_opp_get_opp_count()` on `CIXH5000:00` returns **−ENODEV even with mali loaded**, because
  the GPU's OPP table is registered as `genpd:0:CIXH5000:00` rather than against the device. So the
  ladder must come from `freqs=` (the devfreq OPP list: 72/216/350/600/800/1000 MHz).
- `thermal_class` is **not** exported, so the existing `devfreq-CIXH5000:00` cooling device cannot be
  fetched from a module; `thermal_zone_bind_cooling_device` and `thermal_zone_device_enable` **are**.
- This kernel leaves the sysfs `polling_delay`/`passive_delay` attributes absent for *every* zone, and
  leaves a by-name registered zone `mode=disabled` while all five `acpitz` zones read `enabled`.
  `thermal_zone_device_enable()` is the supported way to arm it.

**Decision taken, and why:** the PM QoS call stays **out** of the in-kernel path until the death-2
mechanism is understood, because a thermal fix that panics the machine under GPU load is worse than
the gap it closes. The throttle is therefore done through the devfreq `max_freq` ABI from userspace in
the existing monitor unit, which is provably safe and can be tested against a forced trip today.
The module keeps the zone, the trips, the polling and the bound cooling device — the plumbing the
governor needs — with actuation behind a parameter defaulting to off.

**Test that closes this out** (needs a reboot, since the shim must precede mali): load shim with the
ladder supplied, load mali, `echo 86000 > /sys/class/thermal/thermal_zone<N>/emul_temp`, and require
`cooling_device<N>/cur_state` to rise **and** `/sys/class/devfreq/CIXH5000:00/max_freq` to drop below
1000000000; then reset `emul_temp` to 0 and require both to return. Until that passes, GAP 2 is open.

**How far away is the trip, actually (measured 2026-12-21):** a bounded OpenCL compute load
(`clpeak --opencl --compute`) took `tzgt` from 37.05 °C to a **40.05 °C plateau** over ~20 s at
GPU 1 GHz, with `cooling_device cur_state` staying 0 and `max_freq` untouched — i.e. nothing
throttled and nothing needed to: the passive trip sits 45 °C above what this workload reaches.
So GAP 2 is a **latent** gap under this class of load, not an active emergency; it stops being
latent for a sustained heavy or ambient-hot case, which is exactly the case this board is for.
Caveat that matters for interpreting that number: `tzgt`/`LNXTHERM:04` is the **PMM/SoC** sensor
that TZGT exposes, not a GPU junction sensor — no GPU-specific hwmon is exposed to Linux at all —
so "40 °C" bounds the package, not the die. `[MEASURED]` — `evidence/mali/clpeak-full-20261221.txt`.

**Units audit of this module** (2026-12-21): four of my own defects/ambiguities found and fixed —
trips rounded 50 m°C below firmware's `_PSV`/`_CRT`, an unsigned intermediate in the deci-K → m°C
conversion that is correct only by two's-complement accident, a `freqs=` parser that silently accepted
MHz (producing a 0 kHz cap), and a log that printed deci-Kelvin next to a Celsius reader's expectations.
The full unit table — including that `SSTP` is **not** a temperature, that the two TZGT zones
legitimately disagree by 50 m°C because the in-tree ACPI path rounds to whole degrees, and that
`emul_temp` is write-only (`--w-------`) so an injected value cannot be read back — is in
`bench/mali-tzgt-shim/README.md` ("Units, and the traps in them").
## 9. Recovery path

- `bench/mali-audit.sh` — read-only layer-by-layer verdict (L0–L7 + crash-precondition +
  canary grep). Exit 0 = neutralized. Run this after any change.
- `bench/blacklist-mali.sh` — (re)applies the two modprobe rules
  (`blacklist` + `install … /bin/false`) and prints the live state.
- `bench/mali-recover.sh` — rescue from any live Linux with the NVMe attached: removes the
  `.ko` from every candidate rootfs, writes the modprobe rules, purges `modules-load.d`,
  package hold + divert, and patches the ESP cmdline (`module_blacklist=mali_kbase` — the
  rootfs-revert-proof layer; the original `sed` no-op bug is fixed, awk rewrite + verify).
- After any suspected crash boot: check `/var/lib/systemd/pstore/` and `/sys/fs/pstore/`
  before the record is lost; `journalctl --list-boots` — a 2–4 s boot lifetime is the
  micro-boot signature.

## 10. Vendor report

Three defects, each reproducible with an artifact pointer, are written up for CIX/HeyMeco in
**`docs/platform/upstream-cix-mali.md`**: (a) the unresolvable thermal-zone binding (with
the inert-GPU-thermal finding folded in), (b) the NULL-deref after failed power-model init
with the switch defaulting on, (c) the vendor `libOpenCL`/`libmali` segfault with no kernel
driver present. That document is the single vendor-facing report; the
`docs/v100/maintainer-package/` copies and `docs/v100/heymeco-field-report-draft.md` are
evidence/field-report material, not competing reports.

## Evidence index

- `evidence/mali/param-off-state-20261220.txt` — board state capture 2026-12-20: module
  unloaded, five `acpitz` zones, modprobe conf, cmdline (no `module_blacklist`), `.ko` md5,
  full dmesg of the param-off probe (`Error -19 … 'tzgt'` → −517 → IPA fail → `Probed as
  mali0` → `clinfo` firmware load → `rmmod`).
- `reports/mali-clinfo-param-off.txt` — `clinfo` under the param-off load (lead's pull of
  `/root/mali-mod/clinfo-mali.txt`).
- `evidence/mali/thermal-zone-map-20261220.txt` — all five zones' `device/path`, type,
  temp, trips; the kbase param list (17); build-tree API verification (2026-12-20).
- `bench/mali-tzgt-shim/` — the name-gap shim (task-4): source, Makefile, run recipe.
- `evidence/mali/task4-run-record-20261220.txt` — the measured run record (pre-state,
  timeline, verbatim criteria lines, unload, witness mechanisms, build-env repairs).
- `evidence/mali/task4-run3-console-20261220.txt` + `task4-run3-dmesg-full-20261220.txt`
  — the successful run's console capture and full dmesg.
- `evidence/mali/task4-run2-console-oops-20261220.txt` — the tripless-wrapper oops
  (run 2), captured by the per-line-synced console witness.
- `evidence/usbdp/rts5453h-genirq-20261220.txt` — task-5 grab: RTS5453H IRQ-141
  contention + role-switch errors (lead's known-issues item).
- `docs/platform/forensics/oops-decode-dec20.md` — line-cited crash decode (the param-on
  case).
- `docs/platform/forensics/dec18-ramoops.md` — factory-firmware control (benign branch).
- `docs/platform/forensics/crash-2026-12-19.md` — journal-era crash-loop forensics.
- `docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md` — live layer audit
  (note: its §3 "no loose copy of the `.ko`" predates the recovery recorded in §7).
- `evidence/pstore/` — raw oops/ramoops captures.
- board reads of 2026-12-20 not separately archived: `nm`/`objdump` symbol +
  default reads, kernel-config reads, hwmon/thermal-dir check (lead's session; corroborated
  where possible by `evidence/mali/param-off-state-20261220.txt`).
- DSDT cites are to the live table `/root/acpi/DSDT-q3-live-20261220.dsl` on the board
  (609 KB, not archived in-repo), same convention as the audit file.

## Firmware provenance of the thermal defect

| firmware image | md5 | `TZGT` zone object | `tzgt` device property | kbase name lookup |
|---|---|---|---|---|
| factory `firmware/r1-spi-backup.bin` | `8f5ac3871a99bf7a92f637f76f64d8e5` | absent | absent | no gap exists |
| `firmware/ms-r1_2026Q3.bin` | `a8706fdc373d6e48b623eaa6732a1ff3` | present (`_PSV`, `_CRT`) | present (`"tzgt"` -> `\TZGT`, `"thermal-zone" = "tzgt"`) | gap present |

- The `thermal_zone_get_zone_by_name("tzgt")` -> `-ENODEV` -> power-model `-517` chain is a property of **Q3 firmware**, not of the platform. On the factory image there is nothing to shim.
- `bench/mali-tzgt-shim/`, `bench/msr1-mali-enable.sh` + units, `bench/mali-mod.sh`, `bench/mali-recover.sh`: required **only** under Q3. On factory firmware they are not prerequisites for Mali.
- Values taken under that stack are Q3-state measurements, not platform constants, and are void unless re-measured on the image the board is left on: iGPU clpeak bandwidth, `clinfo` param-off, the thermal-zone map, the 98/85 C trip values in `tzgt_shim.c`.
- Restore: `FU.efi -f backup.bin` from `r1-spi-backup.bin` (md5 above). Firmware write on a bricking path; console required.
- Method: `tools/uefi-acpi-scan.py` — decompresses the LZMA firmware volume, lists ACPI tables by declared length, counts identifiers.
