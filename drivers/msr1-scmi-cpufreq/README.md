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
[`../../tools/etc/msr1/cpu-ladder.tsv`](../../tools/etc/msr1/cpu-ladder.tsv):

- **Domain map** (PMU-verified): MIDR puts cpu1-4 on Cortex-A520 (0xd80) and cpu0 +
  cpu5-11 on Cortex-A720 (0xd81). A domain never straddles the two micro-architectures:
  `lit=cpu1-4 (dom2)`, `mid0=cpu5,6 (dom5)`, `mid1=cpu7,8 (dom6)`, `big0=cpu9,10 (dom3)`,
  `big1=cpu0,11 (dom4)`. This is the *corrected* pairing; the vendor DT's `clocks`
  phandles use a different (incorrect) one.
- **Ladder**: CIX's published `opp_config_custom.h`
  (`reference/cix_proprietary__cix_firmware/.../opp_config_custom.h`), **full vendor ladder**. The
  earlier "truncated at the 790 mV sustained rail" claim was wrong: measured 2026-12-23, the PM
  firmware accepts the whole ladder over SCMI (a freq_set to 2500/2600 MHz lands `cpu_pll0`/`cpu_pll1`
  at those rates and holds under load). Per-domain ceilings are the vendor tops: lit 1800, mid1 2200,
  mid0 2300, big0 2500, big1 2600 MHz. The DSU domain is firmware-capped at 1200 MHz, but that does
  not bound the CPU domains (big0/big1 run at 2500/2600 with the DSU at 1200).

Domain ids (`enum dvfs_element_idx`, confirmed by the probe's `info_get` names):
`2 lit0_perf`, `3 big0_perf`, `4 big1_perf`, `5 mid0_perf`, `6 mid1_perf`, `7 dsu0_perf`.

## Safety

* The ladder now reaches the vendor tops. Measured 2026-12-23: the PM firmware accepts the full
  ladder over SCMI, so the old "790 mV sustained rail" ceiling was wrong (`PM_PMIC_CONFIG=0` does
  not block the higher points). Voltages are still applied by the PM firmware, never by the host.
* On first `init` the driver writes back the level each domain is **already at**
  (`writetest=1`, default) to discover whether this firmware accepts `SET_PERF_LEVEL`
  at all — `DOMAIN_LIMITS` is answered with `-EACCES`, so this is the decisive test.
* No regulator is attached to the OPPs: voltages are recorded, never applied by the host.

## Status

`[MEASURED]` working on the production tree: 5 policies bind (`policy0/1/5/7/9`,
driver `msr1-scmi`, governor `performance`); `cpu_pll0-4` hold at the vendor tops (lit 1800 /
mid1 2200 / mid0 2300 / big0 2500 / big1 2600 MHz). Five `cpufreq-cpuN` cooling devices register
with it. See [`../../docs/platform/power-posture.md`](../../docs/platform/power-posture.md) §2.
