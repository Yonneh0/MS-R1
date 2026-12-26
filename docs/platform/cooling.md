# Cooling — how the MS-R1 fan is actually controlled, and what "fixed" means

`[MEASURED 2026-12-22]` board MS-R1 (firmware board codename **MGP1WSB**), kernel
`6.6.10-cix-build-generic`, **Device-Tree boot** (`acpi=off sky1-evb-nicfix.dtb`), after the
factory re-flash. Firmware source of record: [`cixtech/bios`](https://github.com/cixtech/bios)
(`cix_p1_dev`), vendored here under
[`../../ref/q3-research/edk2-cix-sky1/`](../../ref/q3-research/edk2-cix-sky1).
Repo inventory: [cix-repos.md](cix-repos.md).

> **Doctrine:** the fan's RPM curve lives in PM firmware; Linux only selects among the three
> modes via `/sys/cix_scmi_fan/mode`. Two userspace services write that node today —
> `msr1-fanctl.service` (steady-state target from the max of the four `cpu-*-thermal` zones,
> polled every 5 s with readback re-assert) and `msr1-guard.service` (`performance` on its
> warn/crit paths only) — because the in-kernel replacement, a thermal cooling device bound
> to the CPU zones, does not exist yet: no DT cooling-map names a fan
> ([`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md)). Neither writer ever
> writes `mute`.

## 1. The fan is firmware-owned: three paths, one table

**The curve (the real knob).** `edk2-project/Platform/CIX/Sky1/MGP1WSB/pm_config/user_config.h` →
`fan_config[MAX_FAN_NUM]`, serialised into the PM payload by `pm_config/csupm_bin_config.c`
(`check_fan_table()` at line 422 is the validator a hand-edited table has to satisfy; struct +
`fan_mode_t` in `pm_config/pm_export_config.h`). Three fans are declared, and the `fan_id` field names
the PWM+tach pair, not an index:

| Entry | Role | `fan_id` | sensor | PWM freq | Tables shipped |
|---|---|---|---|---|---|
| `[0]` | **CPU** | 2 | `0xff` (aggregate) | 5 kHz | NORMAL 8 pts · PERFORMANCE 4 · QUIET 4 |
| `[1]` | PCIe | 1 | `13` | 5 kHz | **NORMAL only** (PERF/QUIET bits `PM_CONFIG_INVALID`) |
| `[2]` | SSD | 0 | `14` | 5 kHz | **NORMAL only** |

`rpm_table[]` entries are `{target_rpm, temp_increase_threshold, temp_decrease_threshold}` — a
closed-loop target with hysteresis, with `scaleup_margin=500` rpm for coarse catch-up, and
`fan_polarity=2` (tach counts per minute ÷ 2 = rpm). The CPU table as shipped:

| Mode | RPM steps (°C at which the step is taken) |
|---|---|
| `FAN_MODE_NORMAL` | 0 · 1500@40 · 2000@50 · 2400@60 · 2600@65 · 2800@72 · 3000@78 · 3200@82 (hysteresis down at 25/46/56/62/67/74/78) |
| `FAN_MODE_PERFORMANCE` | 0 · 5000@10 · 5100@50 · 5500@72 — effectively always near full |
| `FAN_MODE_QUIET` | 0 · 1100@90 · 1600@95 · 2700@100 — **the fan barely runs below 90 °C** |

Two consequences that matter more than any tuning: `QUIET` is a *thermal* hazard rather than a quiet
profile (on the CPU fan it holds ~0 rpm until 90 °C, above the 85 °C passive trip), and the PCIe/SSD
fans have no PERFORMANCE or QUIET table at all, so a mode change does not move them.

**The curves are already in the flashed image — this is not a missing-curve problem.** Decoding the PMCF sector of the flashed Q3 image (`python tools/pm-config-decode.py firmware/ms-r1_2026Q3.bin (the temp/pmcf/-3FC000 scratch copy was deleted in the 2026-12-22 cleanup) --all`) shows all three fan slots `fan_valid = valid`, `fan_id` 2 / 1 / 0, `fan_polarity = 2`, `scaleup_margin = 500`, `pwm_freq = 5000` — the tables above, present and valid in what is actually flashed. The Linux-side gap this doc originally described is closed as of 2026-12-22: the vendor `cix-pm-fan@6590000` node (reg `<0x6590000 0x84>`, the vendor's own address) is `status = "okay"` in the nicfix DTB, and the out-of-tree `cix_sysctl_drv` binds it and creates `/sys/cix_scmi_fan/{mode,available_mode}`. Read that provenance as history: on the 2026-12-26 boot the module is **installed**, at `/lib/modules/6.6.10-cix-build-generic/updates/cix_sysctl_drv.ko` (`modinfo -F filename`), and the scratch tree it was first built in (`/root/msr1/fansysctl/`) is gone with the old home. The taint claim is also mis-attributed for today: dmesg on this boot names `msr1_scmi_cpufreq` as the out-of-tree module that taints, and the DTB that booted is `msr1-c5-pptt12` (PROD md5 `73cd00b8…`), not the nicfix blob; measured that day: `mode=normal`, `available_mode=mute normal performance`. `/sys/cix_fan` (the ACPI-only interface) still cannot appear under `acpi=off`. hwmon remains `scmi_sensors` + `mt7921_phy0`; which cooling devices do bind, and which zones have none at all, is inventoried in §6 rather than left to a rule of thumb. The curve itself still lives in PM firmware; Linux only selects among the three tables. Two userspace services write that selection today (§4 item 3); the in-kernel replacement
([`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md)) is written and now **builds and
links against the running kernel** (clean, `vermagic` exact, sole thermal import
`devm_thermal_of_cooling_device_register` resolved with a CRC) but is **not loaded**: its cooling map
needs `#cooling-cells` in the tree, and until §Verify 0 settles which mailbox window and which mode
numbering the PM's fan service honours, loading it would report success without proving the fan moves.

**Mode selection at boot (this is the supported knob).** `Drivers/SetupManagerDxe/` exposes
**Platform Menu → “EC Fan Mode”** (`PlatformMenu/Platform.uni:136` “Select the default EC fan mode.”),
defaulted by `gCixPlatformTokenSpaceGuid.PcdEcDefaultFanMode|0x00`
(`edk2-platforms/Platform/CIX/Sky1/Sky1.dec:140`, `# 0: auto mode, 1: performance mode`).
At every boot `Library/PlatformEnvHookLib/PlatformEnvHookLib.c:84` `InitEcDefaultSetting()` reads that
setup variable and issues `EC_COMMAND_SET_THERMAL_AUTO_FAN_CTL` to the EC with
`EC_FAN_MODE_AUTO` / `EC_FAN_MODE_PERF` (line 104-117). **No OS component participates, and the setting
is re-asserted every boot** — which is also why an OS-side change cannot persist here.

**Runtime mode change.** `ACPI/AcpiPlatfomTables/HardwareMonitor.asl` declares device `HWMN`
(`\_HID "CIXHA024"`) whose `SFAT`/`SFMT`/`SFPF` methods call `\_SB.SPFA/SPFM/SPFP` — and in this board's
AML the **EC branch is commented out**, so the CPU fan goes to the **PM**:
`Drivers/AcpiSocTables/Dsdt-Thermal.asl:134-156` → `\_SB.PMMX.SFMD(1|0|2)`
(`1` = auto/normal, `0` = mute, `2` = performance). Kernel-side that is the vendor driver
`drivers/soc/cix/acpi/cix-fan-mode.c` ([`cixtech/cix_opensource__linux`](https://github.com/cixtech/cix_opensource__linux)),
which exposes `/sys/cix_fan/{mode,available_mode}`.

## 2. Why there is no fan interface on the live boot (measured, not assumed)

```
$ ls /sys/cix_fan                    → No such file or directory
$ grep cix_fan /proc/kallsyms        → t cix_fan_mode_init / t cix_fan_mode_exit
$ grep fan-mode /lib/modules/$(uname -r)/modules.builtin
                                     → kernel/drivers/soc/cix/acpi/cix-fan-mode.ko
```

The driver **is** in the running kernel — and it is an **ACPI** driver matching `CIXHA024`. The live
boot is Device Tree with `acpi=off`, so nothing ever binds it, `SFMD` is unreachable, and
`/sys/cix_fan` is never created. `available_mode` likewise does not exist, so the mode string cannot be
read from Linux on this boot at all.

> **Settled — which sysfs node the fan driver creates.** `/sys/cix_scmi_fan/{mode,available_mode}`, from the kobject registered by `drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c` (`compatible = "cix,pm-fan-mode"`); `drivers/msr1-pm-fan/README.md` records the same name and agrees. It was absent when this doc was first written; as of 2026-12-22 it is **present**: the nicfix DTB carries `cix-pm-fan@6590000` with `status = "okay"` and the module binds it (installed today under `/lib/modules/6.6.10-cix-build-generic/updates/`; the scratch build dir named here in 2022-era form no longer exists, and the out-of-tree taint line on this boot names `msr1_scmi_cpufreq`) — `/sys/cix_scmi_fan/mode` reads `normal`, `available_mode` reads `mute normal performance`. The vendor tree's `status = "disabled"` in `sky1.dtsi` is why stock boots lack it. `/sys/cix_fan` is the *ACPI* interface (`drivers/soc/cix/acpi/cix-fan-mode.c`) and cannot appear here — `cix_has_fan_control_device()` fails under `acpi=off`. **The string `/sys/cix_sysctl_fan` never existed on this machine and is deleted from the repo wherever it appeared**; it was my own misread, not a real path.

The EC path is missing for a second, independent reason documented in
[ec-supply-chain.md](ec-supply-chain.md) §1: the DT we boot is the **CIX EVB** tree, whose
`cros-ec-i2c` instance points at `6-0076` — the MS-R1's EC does not live there and never ACKs
(`i2c transfer failed: -6` → `cannot register EC` → no gpiochip, no fan hwmon). So on the DT boot both
Linux-visible routes are pointing at the wrong board, while the firmware itself programs the EC correctly
at boot through the UEFI EC protocol.

**What Linux *can* see is the silicon.** Under the DT boot the thermal framework registers 13 properly
named zones (under the old ACPI boot they all came up as `acpitz`, which is why the fleet card said five
`acpitz` zones — that statement is ACPI-only and now historical):

```
vpu gpu0 gpu1 cpu-m0 cpu-b0 cpu-m1 cpu-b1 trc brc ddr0 ddr1 ci700 npu   (°C = temp/1000)
$ for z in /sys/class/thermal/thermal_zone*; do printf '%s=%s ' "$(cat $z/type)" "$(cat $z/temp)"; done
```

Registered cooling devices depend on boot conditions. The **GPU** device `devfreq-15000000.gpu` appears
only on a boot with `mali_kbase` loaded (absent under `module_blacklist=mali_kbase`). With cpufreq live
([power-posture.md](power-posture.md) §2), `msr1-scmi-cpufreq` also registers `cpufreq-cpu0/1/5/7/9`
(one per policy) — but they are **not bound** to the `cpu-*-thermal` zones (measured: zero
`cooling_device*` links on all four), so they do not throttle the CPU yet. `msr1-guard.sh` remains the
only active CPU throttle, and load-thermals are still measured directly rather than inferred from a
governor. Binding the cpufreq cooling devices via the cooling-map is the step that would make CPU
throttling kernel-driven.

## 3. Measurements: is the shipped curve adequate at machine level?

The **12-core row at the bottom of the table is the strongest reading here** and was taken 2026-12-26
with DVFS live at the full ladder (`bench/sustained-thermal.sh`, capture
[`bench/sustained-thermal-20261226.txt`](../../bench/sustained-thermal-20261226.txt)). The two rows
above it predate cpufreq binding: they were captured with the CPU pinned at **1.900 GHz**, so their
thermal load was fixed by that clock ceiling. They are kept as the low end, not folded into the new
row. Sustained all-core inference load (llama-bench on MiniCPM5-1B,
see `C:\Projects\llama\docs\bench-minicpm5-1b.md`), zones read during the run:

| Condition | loadavg(1m) | cpu-b0 | cpu-b1 | cpu-m0 | cpu-m1 | ddr0 | verdict |
|---|---|---|---|---|---|---|---|
| 4 threads, pp512→pp1024 | 4.18 | 41 °C | 43 °C | 41 °C | 41 °C | 41 °C | far below any trip |
| 4 threads, sustained | 4.61 | 42 °C | 41 °C | 41 °C | 41 °C | — | no trend over minutes |
| 12 workers, 55 s, full ladder | 12 held | 42 °C | 42 °C | 41 °C | 40 °C | — | no clock lost; 18 °C margin |

The 12-worker row is not just a temperature reading, and the difference matters for what it licenses:
with the `performance` governor, any drop in `scaling_cur_freq` or `scaling_max_freq` under load could
only have come from the thermal core. Across all eleven samples every policy sat at its
`cpuinfo_max_freq` (2600/1800/2300/2200/2500 MHz), the **minimum** `scaling_max_freq` seen during the
load equals `cpuinfo_max` for all five policies, every cooling device stayed at `cur_state` 0, the fan
never left `normal`, and the hottest zone reached 42 °C — **18 °C below the 60 °C CPU trip**. The
per-sample worker count is in the capture for a reason: an earlier long run of this script looked like a
cooling trend because its load had been killed mid-run, and nothing in the temperature columns could
say so.

What this does **not** settle is the true steady state. 55 s is short against the box's ~1 min thermal
time constant, and §6's plateau figures (48-49 °C in `normal` with fanctl stopped, 46 °C falling to
38 °C in `performance`) are the better estimate of where a long load lands — still 11-14 °C under the
first trip. It also loaded CPU only; the GPU and NPU have their own zones and were not exercised.

2026-12-22 15:08 UTC, 8 threads pinned to 0,5-11, MiniCPM5-1B Q4_K_M llama-bench pp512/tg128: **127.80 +/- 0.13 / 58.35 +/- 0.04 t/s** (run `20261222T150803Z-minicpm5-1b-final-8t`); all thirteen thermal zones held 42-43 C at loadavg 3.24 — the shipped NORMAL curve is adequate with wide margin at this clock ceiling.

Full 12-thread rows and the long-run soak are appended to
`C:\Projects\llama\docs\bench-minicpm5-1b.md`; the thermal ceiling that matters
here is the AML's own passive trip, 85 °C (`_PSV = 3582` dK in `Dsdt-Thermal.asl`, critical `_CRT = 3712`
= 98 °C). At ≤ 43 °C with the fan in firmware-auto — and now ≤ 42 °C at the full ladder under 12-core
load — the shipped NORMAL curve is **not** the constraint; the clock ceiling is.

Two trip-point sources, scoped differently (both correct): the `_PSV`/`_CRT` above are the **ACPI/AML** thresholds; on the current **Device-Tree boot** the thermal-zone trip points live in sysfs — `cat /sys/class/thermal/thermal_zone{8,9,10,11}/trip_point_0_temp` reads **60000** (60 °C) for the `cpu-m1`/`cpu-b1`/`cpu-m0`/`cpu-b0` zones, while every non-CPU zone reads 85000-95000.

**Open observation, recorded honestly.** Once (2026-12-22 ~06:30 UTC) `cat /sys/cix_fan/mode` answered
`mute` with `available_mode` = `mute normal performance`, and two minutes later the same path was
`No such file or directory` in the **same boot** (uptime identical, no reboot, `machine-id`
`e1b5ef6c5c2d`). That read is not reproducible and cannot be explained by the ACPI-only driver above;
no mount or shim covers `/sys/cix_fan` (`/proc/mounts` shows only the plain sysfs). Treat the value as
unverified, not as evidence of a persisted `mute` — and note that a persisted mute is in any case
structurally unlikely: `InitEcDefaultSetting()` re-asserts the setup-menu mode at every boot.

## 4. What “fixed” means here, and the real knobs

**Fixed =** (a) no OS component pretends to own the fan, (b) the shipped PM curve is verified adequate
under the workload the box actually runs, and (c) the way to change cooling behaviour is documented down
to the file and menu item, with the reboot/flash cost stated.

1. **UEFI setup — Platform Menu → EC Fan Mode** (`auto` ⟷ `performance`; default `auto` from
   `PcdEcDefaultFanMode`). One-time, reversible, no code, applied by firmware at every boot. Use this if
   sustained load ever argues for the 5000-5500 rpm PERFORMANCE table. Cost: one attended reboot (the box
   is headless and the IP-KVM is portable — see the fleet card).
2. **PM firmware curve** — edit `MGP1WSB/pm_config/user_config.h` `fan_config[0].rpm_table[FAN_MODE_NORMAL]`
   and rebuild the PM payload with [`cixtech/cix_package-tool`](https://github.com/cixtech/cix_package-tool),
   then flash that region. This changes the curve itself rather than picking one of three. Cost: a firmware
   flash with the usual verified-fallback rules ([../platform/recovery-runbook.md](recovery-runbook.md));
   it is not warranted by §3, so it is **not** done.
3. **Kernel-side mode control, deployed (DT boot)** — the driver in
   [`drivers/msr1-pm-fan/`](../../drivers/msr1-pm-fan/) (`cix_sysctl_drv`, direct AP↔PM mailbox at
   `0x06590000`, message `0x802`; no rpm readback and no duty control exist in the mailbox) binds the
   `cix,pm-fan-mode` node and exposes **`/sys/cix_scmi_fan/mode`** = `mute | normal | performance`.
   That node is an enablement of ours: it is absent from all 26 stock firmware DTBs, and vendor
   `sky1.dtsi:3734` ships it `status = "disabled"` with no board override — see
   [`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md).
    The PM firmware never rewrites the mode itself (measured: a forced `performance` at idle 31 °C
   held unchanged across a 150 s window with no other writer) — the writers are ours:
    * **`msr1-fanctl.service`** ([`tools/msr1-fanctl/`](../../tools/msr1-fanctl/)) owns the
      steady-state target from the max of the four `cpu-*-thermal` zones every 5 s: `performance` at
      the ON threshold, back to `normal` after cooling below OFF for a dwell. **The live thresholds
      are not the script's defaults.** `/etc/msr1/fanctl.conf` (read 2026-12-26, mtime 2026-12-24
      22:50) is `ON=46000 OFF=41000 POLL=5 DWELL=90`; `tools/msr1-fanctl/msr1-fanctl.sh` ships
      `ON=60000 OFF=50000 POLL=5 DWELL=60`. The deployed `/usr/local/bin/msr1-fanctl.sh` is
      byte-identical to that repo file (`md5 3d190677c84b64117e706e09c7cf4c3b`), so every difference
      is the conf, which was changed on 2026-12-24. A 5 °C band sitting on a ~41 °C idle means the
      loop lives at its own switching point: the journal is full of `cpu 46C: mode 'normal' != target
      'performance' -> performance` re-assertions, which is expected behaviour and not a race.
      Every pass compares the **file readback** to the target and re-asserts on mismatch, journalled —
      so no other writer can pin the mode (verified: a manual `performance` write was overridden
      within one poll). Read that precisely: `mode` reports the last value the *driver* successfully
      wrote, because there is no PM "get fan mode" command
      ([`../sources/cix-source-map.md`](../sources/cix-source-map.md) §5, `cix_sysctl_drv.c`), so a
      readback match proves the frame was accepted, **not** that the fan changed. That the fan
      changes is now measured separately — §6. History: `journalctl -u msr1-fanctl`.
   * **`msr1-guard.service`** ([`tools/msr1-guard/`](../../tools/msr1-guard/), the thermal guard
     of §5) forces `performance` on its warn/crit paths only. Its former **unconditional
     `fan_perf` at startup was the "fan forced to performance at boot/GUI start" symptom**: every
      boot pinned the mode when graphical came up. Removed from the startup path; warn/crit stays.
    `mute` is never written automatically.

    **Retired here: "measured context (full 12-core CPU load, no GPU/NPU): cpu zones plateau at
    42 °C, so a CPU-only load deliberately stays under the step — the ramp answers genuinely hot
    silicon."** That plateau was sampled while this loop was already holding `performance`, so it
    measured the ramp's output rather than the board's response. With `msr1-fanctl` stopped and the
    mode pinned (§6), `normal` reaches **48–49 °C** under 8 × `sha256sum /dev/zero` — above the live
    `ON=46`. Ordinary CPU load *does* fire the step on the machine as configured since 2026-12-24;
    the design intent "stay silent under CPU-only work" is not what the conf now does, and it is
    nobody's accident but a conf edit that did not come back to this section.

    **Settled: (ii) the wire mode numbering, in the direction that mattered.** This section warned
    that the PM's `fan_mode_t` is `NORMAL=0 / PERFORMANCE=1 / QUIET=2` (`pm_export_config.h:91-95`)
    while every AP-side source says `mute=0 / normal=1 / performance=2`, and that an unchanged
    pass-through would make a request for performance request **quiet** — wrong in the dangerous
    direction. §6 measures the AP-side value `2` cooling the board by 8–10 °C relative to value `1`
    under identical load. Whatever the PM calls its internal enum, the frame the driver writes
    (`PAYLOAD` = the AP-side enum index, `cix_sysctl_drv.c:109-130`) yields *more* cooling, so the
    inversion risk is closed by thermal response without needing the PM's own names or its console.

    **Still open: (i) the mailbox base** (`0x06590000` for this driver vs the AML fan frame at
    `0x065D0000`, `PMMX` / `_HID "CIXHA000"`, `ref/acpi/dsdt.dsl:2168`) — §6 shows *a* channel works
    from Linux but does not identify it against the AML, and the DT boot never loads that AML anyway.
    **Still open: the acoustic character** of the three modes (no rpm telemetry on the AP side — the
    PM firmware reads tach and prints it on its own console, `fan <mask> get_stat`, but nothing
    exposes it to Linux). §6 is thermal, not acoustic, so the four-outcome attended listen in
    [`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md) §Verify 0 remains unrun and
    remains a gate before any fan controller is retired.

4. **In-kernel cooling device (`drivers/msr1-fan/`) — built, load-tested, wired in a staged tree, and
   NOT BOOTED.** It registers the same PM mailbox transaction as a thermal **cooling device** (states
   `0 → normal`, `1 → performance`; `mute` deliberately unreachable, see
   [`drivers/msr1-fan/README.md`](../../drivers/msr1-fan/README.md) state model), which is the shape
   that lets the trip, the ramp and the dwell live in DT instead of in the loop of item 3. State, as
   measured 2026-12-26 rather than read off a status line:
   * **It compiles and it loads.** `make` against `/lib/modules/$(uname -r)/build` (the running
     kernel's headers — never `/usr/src/linux-cix-6.6`, which is 6.6.89 with no `Module.symvers` for
     this kernel) produces `msr1_fan.ko` with nothing beyond this image's universal Arm-vs-Debian
     compiler banner. `insmod` then `rmmod` both succeed and it does **not** take the node away from
     `cix_sysctl_drv` (`/sys/cix_scmi_fan/mode` still read `normal` afterwards) — which is the
     expected outcome while the vendor alias is present, and the reason §Load blacklists it. This
     retires the file's long-standing "NOT COMPILED" status, which had outlived the build.
   * **It could not bind on any tree staged before today**: `#cooling-cells` is absent from
     `cix-pm-fan@6590000` in every tree in this repo, including the booted one (read from the live
     blob: that node carries only `compatible`, `reg`, `status`).
   * **`dtb/msr1-c10.dts` is the tree that changes that** — c5 plus the fan and nothing else, so a
     failure it produces is attributable. The fan node gains `#cooling-cells = <2>` and a
     `msr1,sky1-fan`-only compatible: listing the vendor `cix,pm-fan-mode` alias alongside it — which
     an earlier version of the README recommended — would let `cix_sysctl_drv` claim the same device,
     so the one-writer rule is enforced as a property of the tree instead of as a hope about load
     order. Each of the four CPU zones gains a `map-fan` at **46 °C with 5 °C hysteresis**, i.e. the
     live `/etc/msr1/fanctl.conf` ON/OFF pair, deliberately *not* the vendor's 60 °C `trip-point-0`
     (reusing it would delay the fan by 14 °C on the very path this replaces, and 46 °C is below the
     frequency trips, which is the point: the fan is the first responder and frequency is what gives
     way if the fan is not enough). `make check-c10` passes, and the gate now verifies that wiring
     instead of assuming it — `fan-provider`, `fan-cooling-cells`, `fan-single-writer`, `fan-mapped`,
     `fan-trip-scope`, with `dtb/test_gate_models.py` exercising all of them including the shapes that
     must fail. Booting it still needs the grubenv one-shot or a person at entry 5, and it also needs
     `cix_sysctl_drv` blacklisted and `msr1-fanctl.service` off, in that order.

`cix-fan-policy.service` and the `/sys/cix_fan/mode` path (ACPI-only `CIXHA024` device) are not part
of the DT boot; the working DT path is item 3 today — item 4 is the intended successor and is not
booted, so nothing here retires item 3 yet.

## 6. What the three modes are worth: a three-phase thermal differential (measured 2026-12-26)

Needed because §4 item 3's readback proves only that the driver accepted a frame, and because the
numbering question above was flagged as dangerous-but-unmeasured. Method, so it is repeatable and its
limits are visible: stop `msr1-fanctl.service` (otherwise the loop re-asserts and the experiment
measures the loop, not the fan); for each mode in turn write `/sys/cix_scmi_fan/mode`, wait 2 s and
read it back; run 8 × `taskset -c N sha256sum /dev/zero` for 75 s while sampling the max of the
`cpu*/gpu*/soc*/ddr*/vpu*` thermal zones every 5 s; kill the load, wait 5 s, next mode. Restore
`normal` and restart the service — confirmed afterwards: `active`, mode `normal`. Capture:
[`bench/fan-mode-thermal-20261226.txt`](../../bench/fan-mode-thermal-20261226.txt).

| mode written | start °C | peak °C | last sample (t+75 s) |
|---|---|---|---|
| `mute` | 42 | 48 | 47, still climbing |
| `normal` | 46 | 49 | 46 |
| `performance` | 46 | 47 at t+5 s, then monotone down | **38** |

What this supports, and what it does not:

* **The mailbox actuates a real fan.** `mode` is a cached string, so it can be doubted; a 47 → 38 °C
  slide under constant load cannot. That is the end of "does writing this node do anything".
* **`normal` vs `performance` is the apples-to-apples pair** — both phases started at 46 °C. `mute`
  started 4 °C cooler and still finished hotter than `normal`, so ordering does not flatter it.
* **`mute` ≈ `normal` at this load** (peaks 48 vs 49, samples overlapping). That is *not* "mute does
  nothing": the modes differ in the PM's own curve and this load may simply not reach where they
  separate. What it does establish is a bound on the risk of silence — 8 cores of sha256 in `mute`
  peaked 48 °C, under the guard's WARN=55 and far under CRIT=70 / PARK=80 (`/etc/msr1/thermal.conf`).
* **Resolution is ~1 °C on a ~1 min time constant.** Big effects only; this cannot rank small duty
  changes, and it makes no acoustic claim anywhere. §Verify 0 stays open.
* `msr1-guard` stayed running through it; its `fan_perf()` needs WARN=55, which no phase held, so
  the guard is not a hidden variable in these samples.

Fan-path instrument inventory, measured on the 2026-12-26 boot (`msr1-c5-pptt12`,
`6.6.10-cix-build-generic`): `cix_sysctl_drv` (installed at
`/lib/modules/6.6.10-cix-build-generic/updates/cix_sysctl_drv.ko`, bound to
`/sys/devices/platform/6590000.cix-pm-fan` — the node is at the DT **root**, so this is not under
`soc@0`, and `/proc/device-tree`'s symlink defeats `find`, so read `/sys/firmware/devicetree/base`) is
the only fan owner; hwmon is `scmi_sensors` + `mt7921_phy0` with **no `fan*` or `pwm*` attribute
anywhere**; `4110000.pwm0` and `4111000.pwm1` exist as platform devices but expose nothing for the fan.
Mode-select is therefore the only knob and temperature the only feedback — which is exactly why
§4 item 3's userspace guard exists.

**Cooling links, same boot — read the links, not the DT phandles.** The thermal core names a zone's
cooling links `cdev0`, `cdev1`, … (plus `cdevN_trip_point` / `cdevN_weight` files), so a survey done
with a `cooling_device*` glob under sysfs returns nothing and looks like "nothing is bound"; that
misread was made here on 2026-12-26 and corrected by reading the `cdev*` links themselves. The actual
state: **5 of 13 zones command a cooling device**, each on both of its trips (60 °C, 85 °C), one
device per zone —

| zone | cooling device | zone | cooling device |
|---|---|---|---|
| `cpu-m0-thermal` | `cpufreq-cpu5` | `cpu-b1-thermal` | `cpufreq-cpu0` |
| `cpu-b0-thermal` | `cpufreq-cpu9` | `gpu1-thermal` | `devfreq-15000000.gpu` |
| `cpu-m1-thermal` | `cpufreq-cpu7` | | | |

and eight zones have none: `vpu`, `gpu0`, `trc`, `brc`, `ddr0`, `ddr1`, `ci700`, `npu`. Six cooling
devices are registered and five are in use; `cpufreq-cpu1` is bound to nothing (`max_state` 1 against 5-6 for the others is not an anomaly but a
 clue: it is the little quad's device, whose ladder has two OPPs, so it offers exactly one throttle
 step - which is also why it read as uninteresting)`. Every `cur_state` read 0 at idle, so nothing was being throttled while these
figures were taken. Two things follow. CPU and GPU frequency throttling are **live today** — the
vendor maps are not dead, which an earlier reading of this doc implied — and the fan is the one
actuator in the whole tree with no in-kernel controller, which is the gap §4 item 4 closes. It is
also why that tree maps the fan at 46 °C while these zones' own trips are 60 °C and 85 °C: the fan
should move before silicon gives up frequency, not at the same moment.

**The unbound device is the little cluster, and the reason is worth two sentences.** `cpufreq-cpu1`
carries `affected_cpus = 1 2 3 4` on a 2-OP ladder (hence `max_state 1`, which is what made it easy to
read as uninteresting), and no thermal zone names it — so four of the twelve cores have no thermal
frequency ceiling at all on the production tree. `map-fan` does not change that; it is a separate gap in
the vendor maps, recorded here rather than silently absorbed into the fan work.

**The numbering trap those columns sit in, and a claim of mine that fell into it.** The cpu columns in
the table are kernel **logical** ids, while a device tree is written in **node** (`reg`) order, and on
this board the two are not the same order: the kernel numbers the core it booted on as logical 0
(`dmesg`: `Booting Linux on physical CPU 0x0000000a00 [0x410fd811]` - node `cpu10@a00`) and then fills
1-11 by ascending `reg`. `readlink /sys/devices/system/cpu/cpuN/of_node` publishes the result:
logical 1-4 are nodes `cpu@0`-`cpu@300`, and logical {0,5,6,7,8,9,10,11} are nodes `cpu@400`-`cpu@b00`.
The tree's little set is therefore the four A520s, its big set the eight A720s, and the MIDR sweep
agrees with it cell for cell. `docs/platform/cpu-cache.md` §5 is canonical on the two spaces; it already
carried the map, the four independent channels that confirm it, and the warning this section ignored.

An earlier version of this section, written today from a MIDR table alone, said the opposite: that the
booted tree gives cpu0 the little cells because cpu0 is logically first, that a real A720 therefore
carries a 403/1024 capacity while a real A520 carries 1024, and that EAS is misled. **That was wrong and
is withdrawn.** It compared a logical id with a node name - exactly the error the canonical section
exists to prevent. Nothing in the deployed trees' CPU cells needs changing, and rewriting them to match
a logical-id reading would break `lit-chain`, `big-chained` and the SCMI domain checks, which agree with
each other and with the silicon. EAS on this boot is healthy: `sched_energy_aware=1`, per-logical
capacities 279/866/905/984/1024 in the right order, and no deployed userspace configuration pins by cpu
number (the `/etc/msr1/*.conf` files key on zone and domain names).

What does survive from that paragraph is about tooling, not silicon, and it is why the mistake was easy
to make:

* `gate.py`'s `cpu-groups` grades `capacity-dmips-mhz` against the tree's own `i-cache-size` cells, so
  it can only ever confirm a tree against itself. Hardware truth lives in `dtb/check_tree.py` and
  `tools/dtb-cpu-map-check.py`, which carry the permutation as a named constant and convert before
  comparing - and neither runs in the `make %.gate` path. A hand tree therefore reaches a boot candidate
  without ever being asked whether its little set sits on the right *cores*.
* `gate.py`'s output spells node ids as if they were logical ids (`"cpu0-3 chain L1 -> L3"`).
  It now prints `nodes 0-3 (logical 1-4)`, because that string is where a reader crosses the spaces.
* `drivers/msr1-scmi-cpufreq` carried the same misreading in two comments, accusing the booted tree of
  "placing the A720 cpu0 in the LITTLE domain". Its built-in domain table is not a correction of the
  DT: it is the DT's own `clocks` pairing with the permutation applied, keyed by logical index because
  that is what cpufreq hands it. Correct today, and silently wrong if a different core ever boots first -
  which the comments now say instead of blaming the tree.

**How the existing CPU maps actually bind, now that the phandles are readable.** `thermal_of` accepts a
map only where the node its phandle names is the node the cooling device registered under
(`drivers/thermal/thermal_of.c:310,343` in the 6.6.10 tree this board boots), and each cpufreq device
registers under its own policy head. Composed with the permutation, all four vendor CPU maps are right,
one per mid/big domain, and the pairing was verified in both directions on this boot: `&cpu4@400` is the
of_node of logical 5, throttled by `cpufreq-cpu5` (policy 5,6); `&cpu6@600` ↔ policy7 (7,8);
`&cpu8@800` ↔ policy9 (9,10); `&cpu10@a00` ↔ policy0 (0,11). Read from the DT alone, without composing,
they name the wrong cores - which is how this file came to call them dead. The little quad is the domain
nobody mapped: its policy head is node `cpu@0`, and no map names it.

## 7. The guard's sensor credibility self-test had been running no load at all (fixed 2026-12-26)

`msr1-guard.sh` opens with a credibility check: ~12 s of all-core load, then every `CPU_*` gate zone
must respond. Since the board moved out of `/root` the load line had been path-sed to
`/usr/src/msr1/bench/cpuloop`, and **that directory does not exist** (`/usr/src/msr1` has no `bench`
entry; the binary lived in `build/series/` and its source `cpuloop.c` is in neither the repo nor the
board). Every child died into `/dev/null`, so on *every* boot: `STALE: CPU_B0 unchanged at 41000
through 12 s of full load`, same for `CPU_B1` and `CPU_M1`, and `/var/lib/msr1/sensor-state` read
`degraded` — permanently, on a board whose sensors move perfectly well. `CPU_M0` passed, by **falling**
one quantisation step (41000 → 40000) with nothing loaded: the criterion was "changed", not "rose".
Verified by diff before touching anything: the installed guard differed from repo `HEAD` by exactly
that one sed'ed line, so no board-only fix was at risk.

The degrade path itself is right and was not the bug — log loudly, keep running, arm the watchdog
anyway, because every action in the unit is downward. The damage is that a signal reading `degraded`
on a healthy board cannot flag an unhealthy one, and the one question this test exists to answer —
"did the sensor path survive that kernel/DT change" — it had silently stopped answering.

Fixed in [`tools/msr1-guard/msr1-guard.sh`](../../tools/msr1-guard/msr1-guard.sh): the load is now
`taskset -c N sha256sum /dev/zero` per core (coreutils, so there is no binary to ship or to lose),
children are tracked and killed by PID, a load that cannot start is logged as an explicit failure
(`sensor-state=unknown`) instead of looking like dead sensors, and the criterion is a **rise of at
least one 1 °C step** with the delta printed. Measured on the installed unit after deploying:
`live: CPU_B0 40000 -> 43000 (+3000 milli-deg)`, `CPU_B1 +4000`, `CPU_M0 +3000`, `CPU_M1 +2000`,
`sensor check passed`, state file absent, `active`, `NRestarts=0`, watchdog `state=active timeout=30`.
Previous install kept as `/usr/local/bin/msr1-guard.sh.bak-20261226T120430Z`.

Two traps hit while fixing it, both cheap to avoid once known, both recorded in the source comments:
`pkill -f "sha256sum /dev/zero"` matches the *invoking* shell if that string is in its command line —
it killed the session that was testing the fix; and `$(seq 0 $(( $(nproc) - 1 ) ))` is not arithmetic
at all, because the space before the closing parens means bash never sees `))`, so it parses as `$(` +
subshell, executes nproc's output as a command (`12: command not found`) and hands `seq` one argument:
one core loaded, reported as 0/12. A green syntax check (`bash -n`) passed all of that.
