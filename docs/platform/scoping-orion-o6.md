# Scoping — Orion O6 / CIX Sky1 CPU frequency control (Task 3c)

> **Superseded in part (2026-12-25).** The scoping analysis below — vendor architecture, DT
> wiring, the OPP-artifact survey — still holds. Its "what the MS-R1 uses" claims do not:
> stock `scmi-cpufreq` **fails its probe** on the running 6.6.10 build (`-19`, `fwnode ==
> NULL` on the cpu devices), and DVFS is served by the built-in-ladder driver
> [`drivers/msr1-scmi-cpufreq/`](../../drivers/msr1-scmi-cpufreq/) — see
> [power-posture.md](power-posture.md) §2 and [ops/dvfs-validation-ladder.md](../../ops/dvfs-validation-ladder.md).

Question: how does the CIX Sky1 family (incl. **Radxa Orion O6**) get CPU
frequency control — `cpufreq-dt` + DT OPPs, `scmi-cpufreq` + PM levels, or
`arm,scmi-perf-domain`? And: **does any public CIX / FluxOS / Radxa artifact
publish `operating-points-v2` CPU tables for Sky1 (with voltages)?**

Verdict up front, then evidence. All file:line refs are the CIX 6.6 tree
(`/root/src/linux-cix-6.6` = `cixtech/cix_opensource__linux@cix_p1_k6.6_master`,
both 6.6.89) plus the stock DTBs in `ref/dtbs`.

## Verdict

1. **Mechanism = SCMI perf protocol, consumed by `scmi-cpufreq`.** Sky1 cpu
   nodes reference the SCMI DVFS perf provider via `clocks = <&scmi_dvfs N>`;
   `scmi_dvfs` is SCMI `protocol@13` with `#clock-cells = <1>` /
   `#power-domain-cells = <1>`. The cpufreq driver is
   `drivers/cpufreq/scmi-cpufreq.c` (`CONFIG_ARM_SCMI_CPUFREQ=y`). This is the
   vendor-intended path — but on the running 6.6.10 build stock `scmi-cpufreq` **fails its
   probe** (`registering cpufreq failed, err: -19`), and DVFS is actually served by the
   built-in-ladder driver `msr1-scmi-cpufreq` (see the note at the top of this file).
2. **NOT `cpufreq-dt` + DT OPPs.** No `operating-points-v2` exists anywhere in
   the Sky1 DT world (see §3), and `cpufreq-dt-platdev.c` has **no** cix/sky1
   allowlist entry, so `cpufreq-dt` would not bind on this SoC even if OPPs
   existed.
3. **`arm,scmi-perf-domain` is present but is not the cpufreq driver.**
   `CONFIG_ARM_SCMI_PERF_DOMAIN=y` builds `drivers/soc/arm_scmi_perf_domain.c`
   (an OPP/power-domain helper). The actual CPU-freq driver is `scmi-cpufreq`.
4. **No public vendor OPP ladder exists.** The only Sky1 OPP definition CIX
   ships is in the **PM firmware** config (`opp_config*.h`), not in any DTB. So
   there is no DT-sourced ladder to harvest; a ladder must come from the PMCF
   (lead's lane) or be authored.

## 1. How Sky1 CPU freq is wired (DT)

`arch/arm64/boot/dts/cix/sky1.dtsi` — every cpu node uses the SCMI DVFS clock
provider, **not** an OPP table:

```
cpu0@0  { … clocks = <&scmi_dvfs 2>; … }   /* lit  (logical 1-4)  */
cpu4@400{ … clocks = <&scmi_dvfs 5>; … }   /* mid0/gm0 (5,6)      */
cpu6@600{ … clocks = <&scmi_dvfs 6>; … }   /* mid1/gm1 (7,8)      */
cpu8@800{ … clocks = <&scmi_dvfs 3>; … }   /* big0/gb0 (9,10)     */
cpu10@a00{… clocks = <&scmi_dvfs 4>; … }  /* big1/gb1 (0,11)     */
```
(`sky1.dtsi:206-401`; the `N` matches the probe's SCMI perf domain ids.)

The provider, `sky1.dtsi:3754-3769`:
```
firmware {
	ap_to_pm_scmi: scmi {
		compatible = "arm,scmi";
		mbox-names = "tx", "rx";
		mboxes = <&mbox_ap2pm 8>, <&mbox_pm2ap 8>;
		shmem = <&ap2pm_scmi_mem &pm2ap_scmi_mem>;
		...
		scmi_dvfs: protocol@13 {
			reg = <0x13>;
			#clock-cells = <1>;
			#power-domain-cells = <1>;
		};
		scmi_clk: protocol@14 { … };
		scmi_sensor: protocol@15 { … };
		scmi_pm_excp: protocol@81 { … };
	};
};
```
`sky1-evb.dts:2332-2342` enables the transport and the DVFS protocol:
`&ap_to_pm_scmi { status = "okay"; };` and `&scmi_dvfs { status = "okay"; };`.
In the live DT `scmi_dvfs`/`protocol@13` is **phandle `0x0e`** (the cpu
`clocks = <0x0e N>` seen under `/sys/firmware/devicetree`), which is exactly
what `scmi_dev_domain_id()`'s `clocks`-branch resolves
(`drivers/firmware/arm_scmi/perf.c:804-823`).

## 2. The cpufreq drivers present, and what is actually live

| driver | Kconfig | state | why |
|---|---|---|---|
| `scmi-cpufreq` (`drivers/cpufreq/scmi-cpufreq.c`) | `ARM_SCMI_CPUFREQ` | =y, **probe fails** (-19) on this build | the SCMI-perf route above; needs PM levels (PMCF) + the domain-id fix. DVFS today: the `msr1-scmi-cpufreq` built-in ladder |
| `cpufreq-dt` / `cpufreq-dt-platdev` | `CPUFREQ_DT(_PLATDEV)` | =y but inert | DT-OPP route; **no cix/sky1 allowlist entry** in `cpufreq-dt-platdev.c` (`grep -in -e cix -e sky1` → none; 128 `compatible` entries, none CIX), and no DTB has `operating-points-v2` |
| `cix-cpufreq-dt` (`drivers/cpufreq/cix-cpufreq-dt.c`) | `ARM_CIX_CPUFREQ` | **not set** | DT-OPP skeleton (`dev_pm_opp_of_add_table`), `target_index` is a **stub `return 0`**, needs `cix,cpufreq` + `cix,freq-domain` DT nodes that the vendor DT does not provide (see `patches/msr1/dvfs/` + lead Task-1 verdict) |

Running-kernel config (`/boot/config-6.6.10-cix-build-generic`):
`CONFIG_ARM_SCMI_CPUFREQ=y`, `CONFIG_CPUFREQ_DT=y`,
`CONFIG_CPUFREQ_DT_PLATDEV=y`, `CONFIG_ARM_SCMI_PERF_DOMAIN=y`,
`# CONFIG_ARM_CIX_CPUFREQ is not set`. `cix.config` (6.6.89) adds
`CONFIG_DVFS_BOARD_CHECK=y` (SIP gate passes: `a0=0`).

## 3. Public `operating-points-v2` artifacts — **none found**

- **Stock DTBs (`ref/dtbs`, 26 files + 7.9 MB `all_dtbs_dump.txt`):** grep for
  `operating` / `opp-shared` / `opp-table` / `operating-points` across the whole
  decoded dump → **zero hits**. This set includes `SKY1-ORION-O6.DTB` and
  `SKY1-ORION-O6-40PIN.DTB`, so the **Orion O6 DTB itself carries no OPP
  table.** (Count note: 26 `.DTB` here, lead earlier said 27 — the extra is
  likely the custom `sky1-evb-nicfix` the box boots, which is not in `ref/dtbs`.)
- **CIX kernel repo (`cix_opensource__linux@cix_p1_k6.6_master`,
  `arch/arm64/boot/dts/cix/`):** the shared `sky1.dtsi` defines the cpu nodes
  with `clocks = <&scmi_dvfs N>` and **no** `operating-points-v2` (verified in
  the local mirror). The board DTS files (`sky1-evb.dts`, `sky1-orion-o6.dts`,
  `sky1-orangepi-6-plus.dtsi`, `sky1-crb.dts`, `sky1-cloudbook.dts`,
  `sky1-batura.dts`, `sky1-alcor.dts`) inherit it; none of the compiled board
  DTBs in `ref/dtbs` contain an OPP table. (`sky1-orangepi-6-plus.dtsi` /
  `sky1-alcor.dts` are not represented in `ref/dtbs`; they inherit the same
  OPP-less `sky1.dtsi`. If exhaustive certainty is wanted, those two source
  files can be pulled — low expected value, the SCMI design is uniform.)
- **Radxa / FluxOS:** Radxa's Orion O6 is CIX Sky1 silicon; its kernel/DTS
  derive from CIX (Radxa publishes no separate Sky1 `operating-points-v2`
  table that I could locate — the public Radxa material is product/docs, and
  their Orion O6 software stack tracks CIX). **No published vendor OPP ladder
  for Sky1 was found.** (Not exhaustively audited across every Radxa/FluxOS
  branch; flag if you want that drilled.)
- **The one real OPP source = PM firmware config**, not DT:
  `ref/cix-src/common_cix_config_common_pm_config_opp_config.h` and
  `…_opp_config_custom.h` (and `…_cfg_dpm_pwrrail.h`). These define the PM-side
  OPP/DPM tables that `PERF_DESCRIBE_LEVELS` would serve. Every vendor
  `opp_config_custom.h` sets `PM_OPP_TABLE_CONFIG = 0`, and the shipped PMCF
  has `opp_valid = 0xFF` (erased) — which is why the ladder is currently blank
  and why the lead is reconstructing it (`tools/pm-config-patch.py` →
  `opp_table.h`).

## 4. Implication for the lead's lane

Mainline-ish CIX for Sky1 is **SCMI-perf based, not DT-OPP based**. So the
lead's plan — an out-of-tree `scmi-cpufreq`-style module that binds a uniquely
named SCMI PERF device, resolves the domain via
`of_parse_phandle_with_args(cpu_dev->of_node, "clocks", "#clock-cells", 0, …)`,
and supplies OPPs from a generated `opp_table.h` (same ladder as the PMCF) —
**matches the vendor architecture** and sidesteps both the in-tree `fwnode`
bug and the missing DT OPP tables. There is **no vendor DT OPP ladder to
substitute**; the reconstructed `opp_config`-derived ladder is the right source.
The durable in-tree fix (for when a kernel rebuild is acceptable) remains the
`register_cpu()` fwnode backport / `scmi_dev_domain_id()` of_node fallback in
`patches/msr1/dvfs/`.

## 5. Open items / not verified

- `cix-linux-main` (github, branches for 6.18/7.0/7.3 + `patches-6.18/`) is a
  newer, mainline-oriented CIX kernel — **not** the 6.6 running kernel. Its DTS
  were not audited for OPP tables; if the project ever moves to it, re-check
  whether mainline CIX switched to DT OPPs (unlikely given the SCMI design).
- Radxa/FluxOS branches not exhaustively audited (see §3).
- Exact `cix_sysctl_drv.h` constants and the `drivers/soc/cix/Makefile`/`Kconfig`
  wiring are pending R1 (board mid-flash).