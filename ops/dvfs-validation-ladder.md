# DVFS validation ladder — one variable per step

> **Status: cpufreq is solved without any DTB change.** The driver carries a built-in, PMU-verified
> ladder + core→domain map and binds on the stock production tree (`policy0/1/5/7/9`, driver
> `msr1-scmi` + `performance` governor; tops lit 1800 / mid1 2200 / mid0 2300 / big0 2500 / big1
> 2600 MHz — [`../docs/platform/power-posture.md`](../docs/platform/power-posture.md) §2). The
> `-517` / false-clock-provider diagnosis is confirmed. S1/S2/S3 remain only as the route to
> OPP-in-DT. Cache topology shipped later and separately, on two blobs that differ on purpose:
> PRODUCTION `msr1-c5-pptt12` (`../dtb/msr1-c5.dts`) is **PPTT**-faithful (including the fabricated
> size-0 little-L2 nodes), TEST `msr1-c7-hwcache` (`../dtb/msr1-c7.dts`, gate PASS, booted +
> verified 2026-12-25) is **hardware**-true (no little L2, 8 private L2, shared L3) — both booted.
> Cache geometry is measured, not inferred: [`../docs/platform/cpu-cache.md`](../docs/platform/cpu-cache.md). `full` (OPP-in-DT) has never booted; open issue, needs serial/IP-KVM console
> (pstore/ramoops never armed for it). Lesson held: never graft nodes onto a re-ordered cpu-node
> tree — the panicking Dec-23/24 blobs carried permuted `clocks`/`cpu-idle-states`/
> `capacity-dmips-mhz` across cpu nodes; a vendor byte base with additions-only excludes that class
> by construction. Do not boot `full` expecting cpufreq; it is not required.

The CPU-frequency defect has at least three independent suspects: the device tree (new builder,
never booted), the out-of-tree cpufreq driver (rewritten this session), and the perf-domain binding
(`clocks = <0x0e N>` pointing at SCMI PERF, which is not a clock provider). Booting a new DTB and
loading the new module in the same step cannot tell them apart. Each step below changes exactly one
thing, has an observable pass criterion, and a named rollback. Nothing is promoted until the step
after it has passed.

## Baseline (known good, this boot, already measured)

* Production tree `SKY1-MSR1-PROD.DTB`, entry 0, frozen standing default.
* `ls /sys/devices/system/cpu/cpufreq/` → empty, 0 policies (as the ladder was written; with
  `msr1-scmi-cpufreq` loaded the live read shows five policies — status block above).
* `/sys/kernel/msr1_perf/dom*/freq_hz` → PM **boot-state request** values, not ceilings: dom02 1.8,
  dom03 1.9, dom04 1.9, dom05 1.8, dom06 1.6 GHz.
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

* `default=0` (NORMAL) is frozen. Iterate in the TEST slot: `msr1-dt-deploy.py stage --variant V` →
  manual `set default=5` → boot → `boot-check --variant V` → back to `0`. `panic=20` on the TEST
  entry falls back by itself; an untested tree never becomes the standing default.
* `/sys/kernel/msr1_perf/dom*/freq_hz` is a request; confirmed frequency comes from
  `perf stat -e cycles,task-clock` or `scaling_cur_freq`, never from the request file.
* Guard service must be active and its watchdog armed before any load test (`systemctl is-active
  msr1-guard`, `cat /sys/class/watchdog/watchdog0/state`).

## Validated state (each line re-checkable)

* **DT side fixed and gated.** `make check-full` → `GATE: PASS full id=msr1-full-6d77d206`, and the
  gate prints the ladder the artifact actually carries:
  `max MHz [('opp-gb0', 2500), ('opp-gb1', 2600), ('opp-gm0', 2300), ('opp-gm1', 2200), ('opp-lit', 1800)]`
  with distinct points up to `opp-2600000000`. The `opp-capped` variant produced
  `1900/1900/1900/1800/1800` for the same five tables, which is the whole defect in one line: the
  deleted 2400/2500/2600 points were the CPU speed the board never got to use.
* **The invented cap cannot come back.** `derive.py --variant opp-capped` with no `--cap` now exits 1:
  `FAIL: --variant opp-capped needs an explicit --cap MHz ... 1900 is unsourced.`
* **Module side.** Builds clean against the shipped headers; on the production tree it resolves all
  12 domain ids correctly and then fails at the OPP layer with -517 (the `#clock-cells` false
  provider). That is S2's target, and S3's diagnosis is therefore already bounded.
* Re-check any of it from the board home — `cd /usr/src/msr1 && make check-<variant>` — but read
  `Makefile:50-54` before believing red output: `make cache` and `make full` **fail on this master by
  design**, on two things the gate is right about (the cpu-node shift, and the vendor 4 GiB memory
  node), so a failure there is the known state of the tree and not something this change caused.
  `identity` is the variant whose gate is meant to pass. `check-full` is a real target
  (`VARIANTS := identity cache full` feeding the `check-%` rule) — it just is not a green one, and an
  instruction that quotes it without saying so sends an operator chasing a phantom regression.
  For the live half: `systemctl is-active msr1-guard; cat /sys/class/watchdog/watchdog0/state;
  ls -d /sys/devices/system/cpu/cpufreq/policy* | wc -l`.
