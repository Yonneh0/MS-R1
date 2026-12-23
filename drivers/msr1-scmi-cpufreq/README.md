# msr1-scmi-cpufreq

Loadable cpufreq driver that gives the MS-R1 working CPU DVFS without touching the
shipped kernel or the device tree. It talks to the SCMI PERFORMANCE protocol and
carries its own frequency ladder + core→domain map, so it binds on the **stock
production DTB** with no DTB change and no reboot.

```
make
sudo insmod msr1-scmi-cpufreq.ko        # or: modprobe msr1-scmi-cpufreq
ls /sys/devices/system/cpu/cpufreq/     # policy0 policy1 policy5 policy7 policy9
cat /sys/devices/system/cpu/cpufreq/policy*/scaling_available_frequencies
dmesg | grep -i 'built-in ladder\|freq points'
```

Installed persistently to `/lib/modules/$(uname -r)/extra/` +
`/etc/modules-load.d/msr1-cpufreq.conf`, so it loads at boot.

## Why not the in-tree routes

- stock `scmi-cpufreq` resolves the SCMI PERF domain only through `dev->fwnode`
  (`scmi_dev_domain_id()`); on this 6.6.10 build cpu devices have `fwnode == NULL`
  while `of_node` is valid → -EINVAL on all 12 cpus → `registering cpufreq failed,
  err: -19` (measured by [`../msr1-scmi-probe`](../msr1-scmi-probe/)).
- the booted tree has **no `operating-points-v2`**, and `dev_pm_opp_of_add_table()`
  returns **-517 (EPROBE_DEFER)**, not -ENODEV: vendor `protocol@13` falsely declares
  `#clock-cells`, so the OPP core's `clk_get()` on the cpu `clocks` phandle defers
  forever ([`../../ops/dvfs-validation-ladder.md`](../../ops/dvfs-validation-ladder.md)).

This driver sidesteps both: it never calls into the OPP/clk path for the ladder, and
it resolves the domain from a built-in table, not the DT.

## Ladder and domain map (built-in)

Both live in `msr1-scmi-cpufreq.c` and mirror
[`../../etc/msr1/cpu-ladder.tsv`](../../etc/msr1/cpu-ladder.tsv):

- **Domain map** (PMU-verified): MIDR puts cpu1-4 on Cortex-A520 (0xd80) and cpu0 +
  cpu5-11 on Cortex-A720 (0xd81). A domain never straddles the two micro-architectures:
  `lit=cpu1-4 (dom2)`, `mid0=cpu5,6 (dom5)`, `mid1=cpu7,8 (dom6)`, `big0=cpu9,10 (dom3)`,
  `big1=cpu0,11 (dom4)`. This is the *corrected* pairing; the vendor DT's `clocks`
  phandles use a different (incorrect) one.
- **Ladder**: CIX's published `opp_config_custom.h`
  (`reference/cix_proprietary__cix_firmware/.../opp_config_custom.h`) truncated at the
  **790 mV sustained rail**. Higher points need a vcore the PM firmware cannot raise
  (`PM_PMIC_CONFIG=0`) and are unreachable anyway — the DSU domain is firmware-capped at
  1200 MHz and CIX's validator requires `freq/2 <= dsu`, i.e. ≤ 2400 MHz for any CPU
  domain. Per-domain ceilings: lit 1800, mid0 2100, mid1 1800, big0 2200, big1 2200 MHz.

Domain ids (`enum dvfs_element_idx`, confirmed by the probe's `info_get` names):
`2 lit0_perf`, `3 big0_perf`, `4 big1_perf`, `5 mid0_perf`, `6 mid1_perf`, `7 dsu0_perf`.

## Safety

* Every ladder point is at or below the vendor **790 mV sustained** point, so DVFS can
  never request a voltage the PM cannot deliver. Raising a ceiling is a deliberate,
  separate change (and needs a vcore the firmware currently won't raise).
* On first `init` the driver writes back the level each domain is **already at**
  (`writetest=1`, default) to discover whether this firmware accepts `SET_PERF_LEVEL`
  at all — `DOMAIN_LIMITS` is answered with `-EACCES`, so this is the decisive test.
* No regulator is attached to the OPPs: voltages are recorded, never applied by the host.

## Status

`[MEASURED]` working on the production tree: 5 policies bind (`policy0/1/5/7/9`,
driver `msr1-scmi`, governor `schedutil`); under load `cpu_pll0-4` measure 800 MHz idle
→ 1.8–2.2 GHz. Five `cpufreq-cpuN` cooling devices register with it. See
[`../../docs/platform/power-posture.md`](../../docs/platform/power-posture.md) §2.