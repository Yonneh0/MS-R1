# Power / performance posture — what is actually controllable on this board

`[MEASURED 2026-12-22]` kernel `6.6.10-cix-build-generic`, DT boot (`acpi=off`, `sky1-evb.dtb`),
GNOME running. Related: [ec-supply-chain.md](ec-supply-chain.md) (the dead EC → no fan control).

## 1. The desktop has no Performance entry because there is nothing to talk to

`powerprofilesctl get` answers `balanced`, and GNOME shows no Performance choice. Mechanism, measured:

- `power-profiles-daemon` exposes a *performance* profile only when it finds a platform backend
  (`/sys/firmware/acpi/platform_profile`, or a vendor driver). We boot with `acpi=off`, so
  `/sys/firmware/acpi/` does not exist — and on arm64 no such backend driver exists anyway.
- Its governor-based profiles ride on cpufreq, which **now binds** (§2): `/sys/devices/system/cpu/cpufreq/`
  carries `policy0/1/5/7/9` under driver `msr1-scmi` + `schedutil`. Whether `powerprofilesctl` surfaces a
  Performance entry is a platform-profile-backend question, not a missing-cpufreq one.

So the missing UI element is not a GNOME regression and not a settings bug — it is the visible end of
a missing kernel interface.

## 2. CPU frequency control — live via msr1-scmi-cpufreq (built-in ladder)

`/sys/devices/system/cpu/cpufreq/` carries `policy0 policy1 policy5 policy7 policy9`, driver
`msr1-scmi`, governor `schedutil`; under load `cpu_pll0-4` measure 800 MHz idle → 1.8–2.2 GHz
[MEASURED]. The ladder and the core→domain map are built into the driver
([`drivers/msr1-scmi-cpufreq/`](../../drivers/msr1-scmi-cpufreq/)) from
[`etc/msr1/cpu-ladder.tsv`](../../etc/msr1/cpu-ladder.tsv) (CIX `opp_config_custom.h` truncated at the
790 mV sustained rail) and the PMU-verified MIDR pairing, so it binds on the **stock production DTB** —
no DTB change, no reboot. Installed to `/lib/modules/.../extra` +
`/etc/modules-load.d/msr1-cpufreq.conf`.

Why the in-tree routes stay dead, and why the built-in ladder is the workaround:

- stock `scmi-cpufreq` resolves the SCMI PERF domain only through `dev->fwnode`
  (`scmi_dev_domain_id()`); on this 6.6.10 build cpu devices have `fwnode == NULL` while `of_node` is
  valid, so it returns -EINVAL for all 12 cpus → `registering cpufreq failed, err: -19`.
- the booted tree has **no `operating-points-v2`**, and `dev_pm_opp_of_add_table()` returns **-517**
  (EPROBE_DEFER), not -ENODEV: vendor `protocol@13` falsely declares `#clock-cells`, so the OPP core's
  `clk_get()` on the cpu `clocks` phandle defers forever
  ([ops/dvfs-validation-ladder.md](../../ops/dvfs-validation-ladder.md)).
- the `full` DTB that would carry OPP tables + cache nodes **panics at boot** (open issue); cpufreq no
  longer depends on it.

The CPU core clocks are not per-core CCF muxes: `clk_summary` shows `cpu_pll0..4`, which the SCMI perf
domains drive. Firmware identity string: `CIX P1 CP8180 CPU @ 1.9GHz`.

## 3. Idle states (measured, and what we do about them)

`cpuidle` driver `psci_idle`, governor `menu`:

| state | latency | disposition |
|---|---|---|
| `WFI` | 1 µs | kept enabled |
| `cpu-sleep-1` | 110 µs | **disabled** by the posture |
| `cluster-sleep-0` | 145 µs | **disabled** by the posture |

Disabling the two deep states removes 110–145 µs of wake latency for latency-sensitive work. 20
state files are switched off (one per CPU × 2 states).

## 4. Correcting our own prior claims

- `docs/b60/MSR1-BRIEF.md:12` (brief since removed from this repo, 2026-12-22) attributed CPU frequency control to **`cppc_cpufreq`**. On this image
  the path is **`scmi-cpufreq`** (SCMI protocol `0x13`), and it fails with ENODEV. The CPPC story
  belongs to the vendor BSP/ACPI build, not to this one.
- The same line lists A720 domains at **2600/2500/2300/2200 MHz**. The vendor OPP ladder tops at
  `.level = 2600` (`opp_config_custom.h`), and the live board runs at **2.4 GHz** via
  `echo 2400000000 > /sys/kernel/msr1_perf/dom03/freq_hz` (`clk_summary` reads `cpu_pll0 = 2400000000`).
  The earlier "1.9 GHz ceiling / firmware-locked / 2.6 GHz `[UNVERIFIED]`" posture is superseded:
  frequency is not firmware-locked and the ladder is not absent; cpufreq now binds via the built-in
  ladder (§2), so `scaling_available_frequencies` is populated per policy.
- The prior posture tooling (`/etc/msr1/power.conf`, `r1-performance.service`,
  `cix-fan-policy.service`) is **gone from the current image** — that, plus the missing cpufreq, is
  why performance mode looked "missing this round".

## 5. What we do control, and the deployed posture

Devfreq **is** functional, and it was sitting on demand governors:

| device | before | after |
|---|---|---|
| `15000000.gpu` (Mali) | `simple_ondemand`, 72 MHz idle | `performance`, **1.0 GHz** (ceiling) |
| `14230000.vpu` | `simple_ondemand`, 150 MHz | `performance`, **1.2 GHz** (ceiling) |
| `14260000.aipu` | `userspace`, 1.2 GHz | `min_freq` pinned to the 1.2 GHz ceiling |
| deep idle (20 files) | enabled | disabled, WFI kept |
| cpufreq | absent (0 policies) | **live**: 5 policies, `msr1-scmi` + `schedutil` (§2) |

Deployed as **`r1-performance.service`** (repo: [`../../bench/r1-performance.sh`](../../bench/r1-performance.sh)
+ [`../../bench/r1-performance.service`](../../bench/r1-performance.service)); idempotent, re-runnable,
and it activates the CPU branch when cpufreq is present (it is, via §2).

```sh
install -m 755 r1-performance.sh /usr/local/bin/
install -m 644 r1-performance.service /etc/systemd/system/
systemctl enable --now r1-performance.service
/usr/local/bin/r1-performance.sh status        # or: cat /run/r1-performance.stamp
```

`[MEASURED]` enabled + active, and it re-applied itself across the 2026-12-22 reboot.

## 6. Limits and watch-items

- **Fan is unmanaged from Linux.** No fan in any hwmon (`scmi_sensors`, `mt7921_phy0` only), because
  the EC does not respond — see [ec-supply-chain.md](ec-supply-chain.md). Baseline thermals before
  this posture were 37–38 °C across all 13 zones, and 39 °C peak with it applied at idle, i.e. very
  cool headroom — but sustained-load thermals still want re-checking before long runs, since the
  firmware's fan policy is the only thing acting and we cannot read it.
- **CPU cooling devices are registered but not bound — no kernel CPU throttling yet.** Binding cpufreq
  (§2) registered 5 CPU cooling devices (`cpufreq-cpu0/1/5/7/9`, one per policy) alongside
  `devfreq-15000000.gpu`. But the `cpu-*-thermal` zones show **zero** bound cooling devices (measured:
  `ls <zone>/cooling_device*` is empty), so they do not throttle the CPU; `msr1-guard.sh` (thresholds in
  [`etc/msr1/thermal.conf`](../../etc/msr1/thermal.conf)) stays the only active CPU throttle for the
  60/85 °C passive trips. Wiring the cpufreq cooling devices into the CPU zones' cooling-map is the
  remaining step to make CPU thermal throttling kernel-driven.
- Settling the 2600 MHz question needs either the vendor's own device tree/BSP build or firmware that
  registers SCMI perf domains; neither is a settings change.
