# Power / performance posture — what is actually controllable on this board

`[MEASURED 2026-12-22]` kernel `6.6.10-cix-build-generic`, DT boot (`acpi=off`, `sky1-evb.dtb`),
GNOME running. Related: [ec-supply-chain.md](ec-supply-chain.md) (the dead EC → no fan control).

## 1. The desktop has no Performance entry because there is nothing to talk to

`powerprofilesctl get` answers `balanced`, and GNOME shows no Performance choice. Mechanism, measured:

- `power-profiles-daemon` exposes a *performance* profile only when it finds a platform backend
  (`/sys/firmware/acpi/platform_profile`, or a vendor driver). We boot with `acpi=off`, so
  `/sys/firmware/acpi/` does not exist — and on arm64 no such backend driver exists anyway.
- Its governor-based profiles are also inert here, because **there is no cpufreq at all**:
  `/sys/devices/system/cpu/cpufreq/` contains no `policy*`. So "balanced" changes nothing.

So the missing UI element is not a GNOME regression and not a settings bug — it is the visible end of
a missing kernel interface.

## 2. CPU frequency control is dead, and why

```
scmi_core: (scmi) Created SCMI device 'scmi_dev.9' for protocol 0x13 (cpufreq)
scmi-cpufreq scmi_dev.9: scmi_cpufreq_probe: registering cpufreq failed, err: -19
```

`-19` = ENODEV: the SCP/SCMI firmware advertises the performance protocol but yields no usable CPU
perf domains, so the driver never registers a cpufreq driver. Two corroborating measurements:

- The live device tree contains **no `operating-points-v2` / `opp-*` table anywhere**, so there is no
  OPP path either — SCMI was the only route to core clocks.
- The CPU core clocks are **not in the common clock framework**: `clk_summary` exposes only
  `cpu_pll0..4` (1.9/1.8/1.9/1.6/1.8 GHz), no per-core mux, so there is nothing to pin via CCF either.

**Actual core clocks, measured under load** with `/usr/share/cix/bin/perf stat -e cycles,task-clock`
(background spinners pinned, sampled while loaded):

| | measured | note |
|---|---|---|
| `cpu0` — Cortex-A720 (big) | **1.900 GHz** | 3 807 240 647 cycles / 2003.84 ms — pinned, no ramp |
| `cpu2` — Cortex-A520 (LITTLE) | **1.747 GHz** | 1 748 994 388 cycles / 1001.10 ms |
| `cpu0` — idle | 0.056 GHz effective | PMU gated while parked; not a frequency |

The firmware's own identity string agrees: `CIX P1 CP8180 CPU @ 1.9GHz`.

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
  frequency is not firmware-locked, the measured operating point is 2.4 GHz, and the only defect is
  the missing OPP **binding** in the booted tree — no `scaling_available_frequencies` capture exists
  because no cpufreq policy registers (see the README CPU note), not because the ladder is absent.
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
| cpufreq | absent | detected and reported, not faked |

Deployed as **`r1-performance.service`** (repo: [`../../bench/r1-performance.sh`](../../bench/r1-performance.sh)
+ [`../../bench/r1-performance.service`](../../bench/r1-performance.service)); idempotent, re-runnable,
and it activates the CPU branch only if a future kernel/firmware restores cpufreq.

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
- **No CPU DVFS means no thermal governor for the CPU** — the only cooling device registered is
  `devfreq-15000000.gpu`. So throttling, if it happens, happens inside the firmware, invisibly.
- Settling the 2600 MHz question needs either the vendor's own device tree/BSP build or firmware that
  registers SCMI perf domains; neither is a settings change.
