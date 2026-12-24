# MS-R1 (CIX Sky1) — SCMI/DVFS CPU frequency: domain-id fix

Status: **draft patches + analysis.** Target kernel = the running
`6.6.10-cix-build-generic` (NOT the 6.6.89 tree — see "Source tree" below).
Prepared by `audit-machine` for `lead`. Read-only investigation; no firmware
was touched.

## 1. Symptom

On the running kernel the SCMI cpufreq driver never comes up. dmesg (captured
live):

```
cpu cpu9: cpufreq_add_dev: adding CPU9
cpufreq: cpufreq_online: bringing CPU9 online
cpu cpu9: failed to get sharing cpumask
cpufreq: cpufreq_online: 1417: initialization failed
...
cpufreq: cpufreq_register_driver: No CPU initialized for driver scmi
scmi-cpufreq scmi_dev.9: scmi_cpufreq_probe: registering cpufreq failed, err: -19
```

`-19` = `-ENODEV`. Every CPU fails identically at `failed to get sharing
cpumask`, so no policy is ever created and `cpufreq_register_driver()` bails.

## 2. Root cause (chain, with citations)

File/line refs are from the 6.6.89 tree (`/root/src/linux-cix-6.6`, identical
to `cixtech/cix_opensource__linux@cix_p1_k6.6_master`); the running 6.6.10 tree
differs only in the one line noted in §6.

1. `scmi_cpufreq_init()` → `scmi_get_sharing_cpus()`
   (`drivers/cpufreq/scmi-cpufreq.c:162`), which calls
   `perf_ops->device_domain_id(cpu_dev)` (`scmi-cpufreq.c:90`).
2. `device_domain_id` = `scmi_dev_domain_id()`
   (`drivers/firmware/arm_scmi/perf.c:804`, wired at `perf.c:1002`).
3. `scmi_dev_domain_id()` does **fwnode-only** lookups
   (`perf.c:810-819`):
   `fwnode_property_match_string(dev->fwnode, "power-domain-names", "perf")`,
   then `fwnode_property_get_reference_args(dev->fwnode, "clocks", "#clock-cells", …)`.
4. **On the running kernel `dev->fwnode == NULL` for every CPU device** (probe
   readout, §3). `fwnode_property_get_reference_args()` returns `-ENOENT` for a
   NULL/ERR fwnode (`drivers/base/property.c:530-531`:
   `if (IS_ERR_OR_NULL(fwnode)) return -ENOENT;`), so the `if (…)` at
   `perf.c:812` is true → `return -EINVAL` (`perf.c:814`).
5. `scmi_get_sharing_cpus()` sees `domain < 0` and returns it
   (`scmi-cpufreq.c:90-91`) → `scmi_cpufreq_init()` prints
   `"failed to get sharing cpumask"` (`scmi-cpufreq.c:164`) and aborts → no CPU
   initialized → `register_cpufreq_driver` fails `-ENODEV`
   (`scmi-cpufreq.c:361`).

Why `fwnode` is NULL: on 6.6.10 `register_cpu()` sets `dev->of_node` but **not**
`dev->fwnode`. The 6.6.89 tree already fixes this —
`drivers/base/cpu.c` `register_cpu()` contains
`cpu->dev.of_node = of_get_cpu_node(num, NULL);` **and**
`cpu->dev.fwnode = of_fwnode_handle(cpu->dev.of_node);` (back-to-back,
unconditional). `of_fwnode_handle(n)` is `n ? &n->fwnode : NULL`
(`include/linux/of.h:177-182`). The running 6.6.10 kernel predates that second
assignment (probe confirms fwnode=NULL while of_node is valid).

The DT side is fine: every cpu node carries `clocks = <0x0e N>` (phandle 0x0e =
the SCMI `protocol@13` / `scmi_dvfs` node, which has **both** `#clock-cells = <1>`
and `#power-domain-cells = <1>` — `arch/arm64/boot/dts/cix/sky1.dtsi:3765-3769`).
The cpu nodes have **no** `power-domain-names`/`power-domains`, so the
`clocks`-branch of `scmi_dev_domain_id()` is the one that must resolve — and it
would, if `fwnode` were non-NULL.

## 3. Evidence (probe + live)

Lead's probe module (`drivers/msr1-scmi-probe`, bound as `scmi_dev.10`) on the
running kernel:

- `dev->fwnode == 0x0` (NULL) for **all 12** cpu devices; `dev->of_node` valid
  (e.g. `ffff5a89cfff9450`); `r_of = 0`; `device_domain_id = -22` (`-EINVAL`).
- `of` clocks resolve per cpu: `args[0]` = the SCMI perf domain id (see §5).
- `device_opps_add(cpu0) = -22`; `cpu0: opp_count = -19`.
- `limits_get` = **-13 (`-EACCES`, "DENIED") on all 12 domains** — the PM
  refuses `PERF_DOMAIN_LIMITS` outright (see §7).
- SIP `0xc200000d` → `a0=0` → the `CONFIG_DVFS_BOARD_CHECK` gate would pass.

Live DT (running board): `/sys/firmware/devicetree/base/cpus/cpu10@a00/` has
`clocks`, `capacity-dmips-mhz`, `#cooling-cells`, `cpu-idle-states`, etc. — but
**no** `operating-points-v2`, **no** `power-domain-names`, **no**
`power-domains`. `/sys/devices/system/cpu/cpu0/of_node` →
`…/firmware/devicetree/base/cpus/cpu10@a00` (of_node set). The
`firmware_node` sysfs symlink is **ACPI-only** (`drivers/acpi/glue.c:299`) and
absent for every device on this `acpi=off` DT boot, so it is *not* evidence
about `fwnode`.

## 4. The fix — two variants (both drafted in this directory)

| patch | file | what |
|---|---|---|
| `0001-base-cpu-set-fwnode-for-cpu-devices-in-register_cpu.patch` | `drivers/base/cpu.c` | **Recommended (root cause).** Add `cpu->dev.fwnode = of_fwnode_handle(cpu->dev.of_node);` to `register_cpu()` — exactly the line 6.6.89 already carries. Repairs `fwnode` for *every* consumer, not just scmi-perf. |
| `0002-firmware-arm_scmi-perf-fall-back-to-of_node-for-cpu-perf-domain.patch` | `drivers/firmware/arm_scmi/perf.c` | Small-blast-radius alternative: `scmi_dev_domain_id()` falls back to `of_fwnode_handle(dev->of_node)` when `dev->fwnode` is NULL. |

**Recommendation: 0001 (register_cpu backport)** — the durable upstream fix (it
is literally what CIX shipped in 6.6.89), and it fixes the root cause for all
`fwnode` consumers. Caveats:
- 0001 applies only to a tree that *lacks* the line (6.6.10); on 6.6.89 it is
  already present, so applying 0001 there is a no-op/conflict.
- 0002 is the **version-robust** alternative: inert on 6.6.89+ (where
  `register_cpu()` already sets `fwnode`, so the fallback never triggers) and
  fixes 6.6.10 — but it is contained to the SCMI perf driver, so any *other*
  `fwnode` consumer of cpu devices would still see NULL. `perf.c` already
  `#include <linux/of.h>` (`perf.c:15`), so `of_fwnode_handle()` needs no new
  include.

Both patches are **drafts against the 6.6.89 source** and must be re-based /
validated against the actual 6.6.10 tree before building (line numbers shift;
verify with `git apply --check` or `patch -p1 --dry-run`; add `--recount` if a
hunk header is off).

## 5. CPU topology & SCMI perf domain names (corrected, from probe)

Logical CPU → DT node → SCMI perf domain (id / PM name):

| logical | DT node | domain id | PM name | cluster |
|---|---|---|---|---|
| 1,2,3,4 | cpu0@0, cpu1@100, cpu2@200, cpu3@300 | 2 | `lit0_perf` | LITTLE (A520) |
| 5,6 | cpu4@400, cpu5@500 | 5 | `mid0_perf` | MID0 (gm0) |
| 7,8 | cpu6@600, cpu7@700 | 6 | `mid1_perf` | MID1 (gm1) |
| 9,10 | cpu8@800, cpu9@900 | 3 | `big0_perf` | BIG0 (gb0) |
| 0,11 | cpu10@a00, cpu11@b00 | 4 | `big1_perf` | BIG1 (gb1) |

Non-CPU domains (probe): 7 `dsu0_perf`, 8 `npu_dfs`, 9 `vpu_dfs`,
10 `ci700_dfs`, 11 `mmhub_dfs`, plus `gpu_core`/`gpu_top` (ids 0/1 in the
probe's `dom N name=…` listing). **Use these PM names** (`lit0_perf`,
`big0_perf`, `big1_perf`, `mid0_perf`, `mid1_perf`, `dsu0_perf`, `npu_dfs`,
`vpu_dfs`, `ci700_dfs`, `mmhub_dfs`, `gpu_core`, `gpu_top`) — note `gb*` =
`big*`, `gm*` = `mid*`. The freqs below are the PM firmware's boot-state request values at probe
time (same source as `msr1_perf dom*/freq_hz`), **not cpufreq ceilings** — the fused ladder tops
are lit 1800 / mid1 2200 / mid0 2300 / big0 2500 / big1 2600 MHz (`scaling_max_freq` under
`performance`; `docs/platform/power-posture.md` §4). Probe boot-state: lit 1.8 GHz, mid0 1.8 GHz,
mid1 1.6 GHz, big0/big1 1.9 GHz, dsu 1.2 GHz, npu/vpu 1.2 GHz, ci700 1.5 GHz, mmhub 750 MHz.

## 6. Source-tree / version situation (Task 0)

- Running kernel: `6.6.10-cix-build-generic` (built 2026-04-29,
  `svc.swciuser@wuh-build01.cixtech.com`).
- The only CIX kernel source reachable publicly is
  `github.com/cixtech/cix_opensource__linux`, and **every branch and tag is
  6.6.89** (`cix_k6.6.89_2025q4/_2026q2/_2026q3`, `cix_p1_k6.6_master`,
  tags `p1_6.6.89_v1/2/3.0.0`; Makefile `SUBLEVEL = 89`). `cix_p1_ubuntu_adaption_debs`
  ships no kernel package. **No public 6.6.10 source exists.**
- 6.6.89 (both `/root/src/linux-cix-6.6` and GitHub) **already contains the
  `register_cpu()` fwnode fix**; the running 6.6.10 does not. So the fix we are
  backporting is literally what CIX shipped one tree-generation later.
- R1 was unreachable (ssh refused) during the search, so the R1-side check
  (`/usr/src`, apt cache/sources, `apt list --installed | grep linux`, R1's own
  internet) is **pending** — rerun when the board is back.
- Consequence: to keep the shipped `/lib/modules/6.6.10-.../extra/` modules
  (mali_kbase, aipu, …) loadable, the rebuild must stay on the 6.6.10
  vermagic. Either obtain the exact 6.6.10-cix-build source (from CIX / the
  board OS) and apply 0001 or 0002, or move to 6.6.89 and rebuild those extra
  modules against it.

## 7. Sufficiency: NECESSARY, but NOT sufficient on its own

This patch fixes **domain-id resolution only**. It is necessary (without it
`scmi_get_sharing_cpus()` aborts before anything else runs) but **not
sufficient** to get a working cpufreq:

- After the domain id resolves, `scmi_cpufreq_init()` calls
  `perf_ops->device_opps_add()` = `scmi_dvfs_device_opps_add()`
  (`scmi-cpufreq.c:190`). That loops `for (idx = 0; idx < dom->opp_count;
  idx++)` (`perf.c:844`) adding one OPP per firmware level. **If the PM
  firmware exposes zero levels, `opp_count == 0`, the loop adds nothing, and
  the function returns 0 (success)** (`perf.c:861`) — perf.c does *not* error.
- `scmi-cpufreq.c:188-201` then re-reads `dev_pm_opp_get_opp_count()`; if still
  `<= 0` it prints `"%s: No OPPs for this device: %d"` (`scmi-cpufreq.c:198`)
  and returns `-ENODEV`. **That is where a missing OPP ladder becomes a hard
  failure** — not in perf.c.
- The OPP ladder comes from the PM firmware via `PERF_DESCRIBE_LEVELS`
  (`perf.c:407`, `PERF_DESCRIBE_LEVELS = 0x4`). It is currently **blank**
  (PMCF `opp_valid = 0xFF`, every entry erased; every vendor
  `opp_config_custom.h` sets `PM_OPP_TABLE_CONFIG = 0`).
- There is **no DT fallback**: a scan of all 26 stock vendor DTBs in `ref/dtbs`
  (and the 7.9 MB decoded `all_dtbs_dump.txt`) found **zero**
  `operating-points-v2` / `opp-table` on any cpu node. The vendor routes CPU
  freq purely through SCMI perf; there is no DT OPP ladder to recover.

**Therefore:** this patch + the lead's PMCF write (`firmware/pmconfig/
pmcf-dvfs-cpu1800-dsu1300.bin`, the "ladder") are both required. Patch = domain
id (necessary); PMCF = the OPP/level ladder (sufficient only together with the
patch). See `lead`'s `docs/platform/dvfs-pm-config.md` (lead-owned) for the
PMCF side.

Also note `limits_get = -13 (DENIED)` on all 12 domains (§3): the PM refuses
`PERF_DOMAIN_LIMITS`. That is **not** on the `scmi_cpufreq_init()` path shown
above (which uses `device_opps_add` + sharing-cpumask), so it should not block
basic registration — but flag it for any energy-model / `est_power_get` /
limits-based logic, and confirm after the PMCF write whether limits become
available.

## 8. Kernel config / cpufreq routes (Task 3d)

Running kernel (`/boot/config-6.6.10-cix-build-generic` + `/proc/config.gz`):
`CONFIG_ARM_SCMI_CPUFREQ=y`, `CONFIG_CPUFREQ_DT=y`,
`CONFIG_CPUFREQ_DT_PLATDEV=y`, `CONFIG_ARM_SCMI_PERF_DOMAIN=y`,
`CONFIG_ARM_SCMI_PROTOCOL=y`, `CONFIG_CPU_THERMAL=y`,
`CONFIG_CPU_FREQ_THERMAL=y`, `CONFIG_THERMAL_OF=y`,
`CONFIG_SCHED_THERMAL_PRESSURE=y`, `CONFIG_ARM_PSCI_CPUIDLE=y`;
**`# CONFIG_ARM_CIX_CPUFREQ is not set`**. `cix.config` (6.6.89 tree) adds
`CONFIG_DVFS_BOARD_CHECK=y`, `CONFIG_CIX_THERMAL=y`,
`CONFIG_DEVFREQ_GOV_PERFORMANCE=y` (DVFS_BOARD_CHECK not seen in the running
config grep — re-verify on R1).

Three cpufreq routes exist in this tree; **all are currently blocked**:
1. **scmi-cpufreq** (`ARM_SCMI_CPUFREQ=y`, the active one) — needs SCMI perf
   levels (PMCF) → blank today; and hit the domain-id bug fixed here.
2. **cpufreq-dt / cpufreq-dt-platdev** (`CPUFREQ_DT(_PLATDEV)=y`) — DT-OPP
   based; `drivers/cpufreq/cpufreq-dt-platdev.c` has **no cix/sky1 allowlist
   entry** (`grep -in -e cix -e sky1` → no match; the file carries 128
   `compatible` entries, none CIX), so it will not bind on this SoC. And no
   DTB has `operating-points-v2` anyway.
3. **cix-cpufreq-dt** (`ARM_CIX_CPUFREQ`, `drivers/cpufreq/cix-cpufreq-dt.c`,
   Kconfig.arm:290) — **disabled**; DT-OPP based (`dev_pm_opp_of_add_table()`,
   `cix-cpufreq-dt.c:28`), so it also needs a DT OPP table that no DTB ships.

Net: the only viable route on this hardware is **scmi-cpufreq + a populated PMCF
ladder** (+ the domain-id fix here). Enabling `ARM_CIX_CPUFREQ` or
cpufreq-dt-platdev would additionally require authoring DT OPP tables, which
the vendor never shipped.

## 9. Verification steps (after obtaining a 6.6.10 tree)

1. Apply `0001-*.patch` (or `0002-*.patch`) — `git apply --check` first; both
   are drafted against 6.6.89 and may need re-basing.
2. Rebuild the kernel keeping `CONFIG_LOCALVERSION`/vermagic at
   `6.6.10-cix-build-generic` so `/lib/modules/.../extra/` modules still load.
3. Boot; confirm dmesg no longer shows `failed to get sharing cpumask`.
4. With the PMCF ladder flashed (lead's lane), confirm
   `device_opps_add` populates OPPs (no `No OPPs for this device`), and
   `cpufreq-info` / `/sys/devices/system/cpu/cpu*/cpufreq/` show policies.
5. Re-run the probe module: `device_domain_id` should now return the domain
   (≥0) instead of `-22`, and `limits_get` may still be `-13` (watch it).
