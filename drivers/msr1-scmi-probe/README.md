# msr1-scmi-probe

Read-only kernel module that answers *why the vendor stack exposes no CPU DVFS on this board*
(cpufreq itself is provided by `msr1-scmi-cpufreq`), from the running system. Built against the
shipped kernel headers (`/usr/src/linux-headers-6.6.10-cix-build-generic`),
which is a real build directory (`Module.symvers` present), so out-of-tree modules work.

```
make
insmod msr1-scmi-probe.ko
dmesg | grep msr1-scmi-probe
rmmod msr1-scmi-probe
```

It binds the SCMI PERF `cpufreq` device that `scmi-cpufreq` failed and left unbound, then
prints: the 12 performance domains with their limits/level/frequency, per-CPU `of_node` vs
`fwnode` and whether each way of reading the `clocks` phandle works, the OPP ladder the SCMI
PERF protocol would give a CPU, and the reply of the CIX SIP `0xc200000d` that
`CONFIG_DVFS_BOARD_CHECK` gates DVFS behind. It performs no writes.

## What it proved (2026-12-22)

- 12 SCMI PERF domains exist; `limits_get` returns **-EACCES** on all — the shipped PM config
  exposes no ladder (`docs/platform/dvfs-pm-config.md` §1).
- CPU devices have a valid `of_node` but `fwnode == NULL`, so stock `scmi-cpufreq`
  (`scmi_dev_domain_id()`) fails -EINVAL for all 12 cpus → `-19` at registration.
- The CIX SIP `0xc200000d` returns `a0=0`: the `CONFIG_DVFS_BOARD_CHECK` gate would pass.
- No OPP ladder is available over SCMI PERF (`opp_valid` invalid in the PM config).
