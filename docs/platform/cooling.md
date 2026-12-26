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

**The curves are already in the flashed image — this is not a missing-curve problem.** Decoding the PMCF sector of the flashed Q3 image (`python tools/pm-config-decode.py firmware/ms-r1_2026Q3.bin (the temp/pmcf/-3FC000 scratch copy was deleted in the 2026-12-22 cleanup) --all`) shows all three fan slots `fan_valid = valid`, `fan_id` 2 / 1 / 0, `fan_polarity = 2`, `scaleup_margin = 500`, `pwm_freq = 5000` — the tables above, present and valid in what is actually flashed. The Linux-side gap this doc originally described is closed as of 2026-12-22: the vendor `cix-pm-fan@6590000` node (reg `<0x6590000 0x84>`, the vendor's own address) is `status = "okay"` in the nicfix DTB, and the out-of-tree `cix_sysctl_drv` binds it and creates `/sys/cix_scmi_fan/{mode,available_mode}`. Read that provenance as history: on the 2026-12-26 boot the module is **installed**, at `/lib/modules/6.6.10-cix-build-generic/updates/cix_sysctl_drv.ko` (`modinfo -F filename`), and the scratch tree it was first built in (`/root/msr1/fansysctl/`) is gone with the old home. The taint claim is also mis-attributed for today: dmesg on this boot names `msr1_scmi_cpufreq` as the out-of-tree module that taints, and the DTB that booted is `msr1-c5-pptt12` (PROD md5 `73cd00b8…`), not the nicfix blob; measured that day: `mode=normal`, `available_mode=mute normal performance`. `/sys/cix_fan` (the ACPI-only interface) still cannot appear under `acpi=off`. hwmon remains `scmi_sensors` + `mt7921_phy0`; no cooling device binds unless mali loads. The curve itself still lives in PM firmware; Linux only selects among the three tables. Two userspace services write that selection today (§4 item 3); the in-kernel replacement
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

These readings were captured while the CPU was pinned at **1.900 GHz** (before cpufreq bound), so the
thermal load was fixed by the clock ceiling; with DVFS live the profile now follows the governor and
would need re-measuring. Sustained all-core inference load (llama-bench on MiniCPM5-1B,
see `C:\Projects\llama\docs\bench-minicpm5-1b.md`), zones read during the run:

| Condition | loadavg(1m) | cpu-b0 | cpu-b1 | cpu-m0 | cpu-m1 | ddr0 | verdict |
|---|---|---|---|---|---|---|---|
| 4 threads, pp512→pp1024 | 4.18 | 41 °C | 43 °C | 41 °C | 41 °C | 41 °C | far below any trip |
| 4 threads, sustained | 4.61 | 42 °C | 41 °C | 41 °C | 41 °C | — | no trend over minutes |

2026-12-22 15:08 UTC, 8 threads pinned to 0,5-11, MiniCPM5-1B Q4_K_M llama-bench pp512/tg128: **127.80 +/- 0.13 / 58.35 +/- 0.04 t/s** (run `20261222T150803Z-minicpm5-1b-final-8t`); all thirteen thermal zones held 42-43 C at loadavg 3.24 — the shipped NORMAL curve is adequate with wide margin at this clock ceiling.

Full 12-thread rows and the long-run soak are appended to
`C:\Projects\llama\docs\bench-minicpm5-1b.md`; the thermal ceiling that matters
here is the AML's own passive trip, 85 °C (`_PSV = 3582` dK in `Dsdt-Thermal.asl`, critical `_CRT = 3712`
= 98 °C). At ≤ 43 °C with the fan in firmware-auto, the shipped NORMAL curve is **not** the constraint —
the clock ceiling is.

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

`cix-fan-policy.service` and the `/sys/cix_fan/mode` path (ACPI-only `CIXHA024` device) are not part
of the DT boot; the working DT path is item 3.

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

Fan-path instrument inventory, as measured on this boot: `cix_sysctl_drv` (installed at
`/lib/modules/6.6.10-cix-build-generic/updates/cix_sysctl_drv.ko`, bound to
`/sys/devices/platform/soc@0/6590000.cix-pm-fan`) is the only fan owner; hwmon is `scmi_sensors` +
`mt7921_phy0` with **no `fan*` or `pwm*` attribute anywhere**; `4110000.pwm0` and `4111000.pwm1`
exist as platform devices but expose nothing for the fan. Mode-select is therefore the only knob and
temperature the only feedback — which is exactly why §5's userspace guard exists.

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
