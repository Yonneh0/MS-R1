# msr1-scmi-cpufreq

Loadable cpufreq driver that gives the MS-R1 working CPU DVFS without touching the
shipped kernel. It talks to the same SCMI PERFORMANCE protocol the vendor's
`scmi-cpufreq` was supposed to use, but resolves each CPU's perf domain through the
device tree (`clocks = <&scmi_dvfs N>`) instead of the vendor's `fwnode`-only lookup,
which cannot work on this kernel because cpu devices have `dev->fwnode == NULL`
(measured by [`../msr1-scmi-probe`](../msr1-scmi-probe/): `device_domain_id=-22` on all
12 CPUs, and `cpufreq_register_driver: No CPU initialized for driver scmi` → `-19`).

```
make
sudo insmod msr1-scmi-cpufreq.ko
ls /sys/devices/system/cpu/cpufreq/          # policy0 policy4 policy6 policy8 policy10
cat /sys/devices/system/cpu/cpufreq/policy*/scaling_available_frequencies
dmesg | grep msr1_scmi
```

## Where the ladder comes from

`pmcf-opps.h` is **generated**, by `tools/pm-config-patch.py emitc`, from the exact PMCF
sector written into the PM firmware (`firmware/pmconfig/*.bin`, flashed with
`FUQ.efi -pm`). The PM owns voltage and the actual clock; this driver only names levels,
so kernel and firmware cannot drift: one preset → one CRC'd 4 KiB sector → one header.

> **Correction (source-verified 2026-12-22):** the `pmcf-opps.h` here does **not** come from a real flashed sector — it derives from a **v3.0 hand-built blob that must NOT be flashed** (the PM firmware parses a specific struct version; a v3.0 blob against the v3.1 parser would mismatch — see `pm_export_config.h` `PM_CONFIG_VERSION`). The **authoritative OPP ladder is CIX's published `opp_config_custom.h`** — `reference/cix-src/common_cix_config_common_pm_config_opp_config_custom.h` (vendored at `reference/cix_proprietary__cix_firmware/common/cix_config/common/pm_config/opp_config_custom.h`). This header is to be **regenerated from that CIX table**, not from the hand-built blob.

Domain ids (`enum dvfs_element_idx`, confirmed by the probe's `info_get` names):
`2 lit0_perf`, `3 big0_perf`, `4 big1_perf`, `5 mid0_perf`, `6 mid1_perf`, `7 dsu0_perf`.

## Safety

* Stage-1 ladder is truncated at 1800 MHz with every voltage at or below the vendor
  sustained point (790 mV), so DVFS can never exceed the frequency the cores are pinned
  at today (~1.9 GHz); raising the ceiling is a deliberate second flash.
* On first `init` the driver writes back the level each domain is **already at**
  (`writetest=1`, the default) purely to discover whether this firmware accepts
  `SET_PERF_LEVEL` at all - `DOMAIN_LIMITS` is already answered with `-EACCES`, so this
  is the decisive test. A refusal is logged loudly; it would mean frequency control lives
  in the per-domain MMIO block the vendor's unfinished `cix-cpufreq-dt.c` maps and never
  touches, not in SCMI.
* No regulator is attached to the OPPs: voltages are recorded, never applied by the host.

## Status

<!-- filled in from the first run on the machine; see docs/platform/dvfs-pm-config.md -->
