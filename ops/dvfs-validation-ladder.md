# DVFS validation ladder — one variable per step

The CPU-frequency defect has at least three independent suspects: the device tree (new builder,
never booted), the out-of-tree cpufreq driver (rewritten this session), and the perf-domain binding
(`clocks = <0x0e N>` pointing at SCMI PERF, which is not a clock provider). Booting a new DTB and
loading the new module in the same step cannot tell them apart. Each step below changes exactly one
thing, has an observable pass criterion, and a named rollback. Nothing is promoted until the step
after it has passed.

## Baseline (known good, this boot, already measured)

* Production tree `SKY1-EVB-PROBE.DTB`, entry 0 is the standing default.
* `ls /sys/devices/system/cpu/cpufreq/` → empty, 0 policies.
* `/sys/kernel/msr1_perf/dom*/freq_hz` → dom02 1.8, dom03 1.9, dom04 1.9, dom05 1.8, dom06 1.6 GHz.
* `msr1-scmi-cpufreq.ko` (DT-OPP version) builds clean against `/usr/src/linux-headers-6.6.10-cix-build-generic`
  and on load prints for all 12 cpus: `domain N: failed to read OPP table: -517` (-EPROBE_DEFER).
  Domain resolution itself is correct: cpu0→4, cpu1-4→2, cpu5/6→5, cpu7/8→6, cpu9/10→3.
* Rollback for every step below: boot entry 0 (untouched default) and reload nothing.

## S1 — validate the builder's tree alone (no new module)

Build `full`, stage it, boot it **once**, load nothing new.
Pass: board reaches userspace; `/proc/device-tree` shows the five `opp-*` tables and the cpu
`operating-points-v2` references; `ls /sys/firmware/acpi/tables` still 0; NIC, NVMe, display and
the touchscreen chain all enumerate as in the baseline; `dmesg` shows no new failures vs baseline.
Fail criterion: anything missing or any new error → do not continue; capture the diff vs
`/proc/device-tree` of a baseline boot, then boot entry 0.
Note: `cpufreq` stays empty in this step by design (stock scmi-cpufreq still hits the fwnode bug).
An empty cpufreq here is NOT a failure of S1.

## S2 — one delta: the perf-domain binding

Only change vs S1: cpu nodes carry `cix,scmi-perf-domain = <N>` instead of `clocks = <0x0e N>`, and
protocol@13 stops declaring `#clock-cells` (PERF is not a clock provider; that false declaration is
what makes `of_clk_get()` in the OPP core return -EPROBE_DEFER forever, because a node that looks
like a provider but never registered one is the textbook defer case). `protocol@14` keeps
`#clock-cells` - it is the real clock provider.
Pass: as S1, plus the property present and `clocks` absent on the cpu nodes, and no new peripheral
regressions (check anything else that referenced protocol@13 before removing the cell count).

## S3 — then, and only then, the module

Load `msr1-scmi-cpufreq.ko` on the S2 tree.
Pass: `policy0..policy4` exist, `scaling_driver` reads `msr1-scmi`, `scaling_available_frequencies`
shows the measured ladder for each domain, and under load `perf stat -e cycles,task-clock` shows the
A720 clusters reaching 2.5/2.6 GHz with `/sys/kernel/msr1_perf/dom03,dom04/freq_hz` following.
If S3 fails, the tree is already proven by S1+S2, so the fault is the module - and only the module.

## Why not test the defer hypothesis without booting

`-EPROBE_DEFER` from the OPP layer with no OPP-table problem is what
`of_clk_get_hw_from_of_phandle()` returns when the referenced node declares `#clock-cells` but no
clk provider is registered for it, which is exactly the `protocol@13` case. There is no userspace
lever to remove a `clk_get()` from inside `dev_pm_opp_of_add_table()`, so the DTB has to change to
test it - hence S2 rather than a cheaper probe.

## Standing rules while executing this

* Keep `default=0` (production) as the standing default. Use the one-shot arm path so a bad tree
  falls back by itself; do not make an untested tree the default.
* `/sys/kernel/msr1_perf/dom*/freq_hz` is a request; confirmed frequency comes from
  `perf stat -e cycles,task-clock` or `scaling_cur_freq`, never from the request file.
* Guard service must be active and its watchdog armed before any load test (`systemctl is-active
  msr1-guard`, `cat /sys/class/watchdog/watchdog0/state`).
