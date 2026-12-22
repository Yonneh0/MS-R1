# msr1-scmi-probe

Read-only kernel module that answers *why the MS-R1 has no CPU DVFS*, from the running
system. Built against the shipped kernel headers (`/usr/src/linux-headers-6.6.10-cix-build-generic`),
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

<!-- filled in from the first run on the machine; see docs/platform/dvfs-pm-config.md -->

