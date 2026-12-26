# msr1-pm-fan — CIX Sky1 PM fan-mode driver: source, mechanism, build recipe

**This directory holds the vendor driver source itself.** `cix_sysctl_drv.c` (355 lines) is tracked here
and is byte-identical (file hash, 2026-12-25) to the mirror at
`ref/vendor-kernel/drivers_soc_cix_cix_sysctl_cix_sysctl_drv.c`; the upstream home is
`drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c` in the CIX 6.6 tree (`/usr/src/linux-cix-6.6`). This file
used to open with "this directory holds only this README — no driver source", which was false while the
source sat next to it, and it was the kind of sentence someone would re-fetch or re-derive from. Nothing
here builds or loads on its own: §3 and §9 are a recipe for compiling this source out-of-tree against the
running kernel's headers, so the fan can be driven from a DT boot **without** patching the kernel. No
firmware was modified.

> **Compile-verified on R1 (2026-12-22):** the driver builds cleanly as an
> out-of-tree module against the running kernel's headers
> (`/lib/modules/6.6.10-cix-build-generic/build` →
> `/usr/src/linux-headers-6.6.10-cix-build-generic`), producing
> `cix_sysctl_drv.ko` with **vermagic `6.6.10-cix-build-generic SMP preempt
> mod_unload modversions aarch64`** (exact match to the running kernel). Whether it
> is loaded is board state, read with `lsmod | grep cix_sysctl_drv` and
> `ls /sys/cix_scmi_fan/` `[UNVERIFIED]`. One benign warning: the on-box Debian
> `gcc 12.2.0` differs from the kernel's build toolchain (Arm GNU Toolchain 12.3.Rel1)
> — see §7.

## 0. What this driver is NOT, and why that is the whole fan problem

This is the mechanism behind every fan workaround on this board, so it is stated before the recipe.

* **It is not a thermal cooling device.** It registers a bare kobject —
  `kobject_create_and_add("cix_scmi_fan", NULL)` (`cix_sysctl_drv.c:295`) with two attributes,
  `mode` RW (`:240`) and `available_mode` RO (`:258`). `thermal_cooling_device_register()` does not
  appear in this file, in `drivers/msr1-*`, or anywhere in the vendor tree's fan path. Consequences,
  all measured in the booted tree: the DT thermal zones have no `cdev*` to bind, so `#cooling-cells`
  is absent from `cix-pm-fan@6590000` not because the property is forbidden but because **nothing in
  the kernel would read it**, and `tools/msr1-fanctl` has to write `/sys/cix_scmi_fan/mode` on a timer
  as the only writer that exists. The fix is therefore a cooling device over this same mailbox —
  `drivers/msr1-fan/` — not another poller.
* **The vendor's other two fan drivers cannot help us.** `drivers/soc/cix/acpi/cix-fan-mode.c`
  implements the same three modes but drives them through
  `acpi_evaluate_object(handle, fmode->set_method, …)` (`cix-fan-mode.c:90`) — we boot **DT with
  `acpi=off`**, so there is no handle and that path can never execute here.
  `drivers/platform/chrome/cix_ec/cix_ec_fan.c` sits behind the `google,cros-ec-i2c` `ec@76` node,
  which is `status = "disabled"`, so it never probes. Anyone comparing fan options across the vendor
  tree should read those two facts before spending a day on them.
* **Thermal-framework config, from `ref/kernel-config-6.6.10-cix-build-generic`:** `CONFIG_THERMAL=y`,
  `CONFIG_CPU_THERMAL=y`, `CONFIG_DEVFREQ_THERMAL=y`; governors are `STEP_WISE` and
  `POWER_ALLOCATOR` only — no `USER_SPACE`, no `BANG_BANG`. There is **no `CONFIG_CIX_THERMAL` or
  `CONFIG_CIX_SCMI_ENERGY_MODEL` line at all** in the shipped config, even though the 6.6.89 branch
  carries `drivers/thermal/cix/` (CPU IPA + SCMI energy model); so the IPA path is not what runs here.
* **One node, one owner — this is a live hazard, not a theory.** Our `msr1_fan.c:378-379` matches
  `"msr1,sky1-fan"` **and** `"cix,pm-fan-mode"`; the vendor `cix_sysctl_drv.c:339` matches
  `"cix,pm-fan-mode"`. If both modules are loaded and a node still lists the vendor compatible, the
  platform bus gives the device to whichever probes first and the other one silently gets nothing —
  two candidate writers of the same PM mailbox, with the winner depending on module load order. For
  `c8` the fan node therefore gets `compatible = "msr1,sky1-fan"` **only**; `"cix,pm-fan-mode"` stays
  in the tree for the vendor module and is never listed alongside ours. Who owns the node today is
  board state: `NEEDS-R1: ls -l /sys/bus/platform/devices/6590000.cix-pm-fan/driver 2>/dev/null;
  lsmod | grep -E 'cix_sysctl|msr1_fan'; ls /sys/cix_scmi_fan/ 2>/dev/null`.

## 1. What it is

A small platform driver that exposes the board's fan **mode** (mute / normal /
performance) over sysfs by talking **directly AP↔PM over a shared mailbox IPC
window** — *not* via an SCMI protocol hook. Header comment
(`cix_sysctl_drv.c:2-8`):

```
 * CIX PM fan mode sysfs driver — direct AP<->PM IPC (no SCMI common hooks).
 * Wire format matches ACPI SFMD / UEFI MTL_POLL / FW poke:
 *   +0x00=0xc7f, +0x04=0(busy), +0x14=8, +0x18=0x802,
 *   +0x1c=mode(0/1/2), +0x20=fan_id(0), +0x80 doorbell.
```

- Compatible: `"cix,pm-fan-mode"` (`cix_sysctl_drv.c:339`).
- Driver name `cix-pm-fan`, registered with `module_platform_driver()`
  (`:344-352`), `MODULE_LICENSE("GPL v2")`.
- Single instance (static `cix_pm_fan *`, `:40`); a mutex serialises IPC + the
  mode cache (`:35`).

## 2. Device-tree node (DT-boot story)

SoC-level node, `arch/arm64/boot/dts/cix/sky1.dtsi:3730-3738`:

```dts
	/*
	 * Direct AP->PM fan-mode IPC (same PA as ap2pm shmem + doorbell@0x80).
	 * Shares the physical channel with ap_to_pm_scmi; enable per board.
	 */
	cix_pm_fan: cix-pm-fan@6590000 {
		compatible = "cix,pm-fan-mode";
		reg = <0x0 0x06590000 0x0 0x84>;
		status = "disabled";
	};
```

- `reg` = PA `0x06590000`, size `0x84`. This is the **same physical window** as
  the AP→PM SCMI shared memory (`ap2pm_scmi_mem`, `sky1.dtsi:3722-3728`,
  `reg = <0x0 0x06590000 0x0 0x80>`) plus the doorbell at `+0x80`. The driver
  therefore **shares the channel with `ap_to_pm_scmi`** (the SCMI mailbox) and
  must arbitrate (see §5).
- `status = "disabled"` by default; a board DTS must set `status = "okay"` (and
  the matching `cix-mailbox` / `arm,scmi-shmem` nodes) for it to probe.
- The driver uses `devm_ioremap()` (not `ioremap_resource()`) specifically to
  avoid an exclusive-region conflict with `cix-mailbox` / `arm,scmi-shmem`
  (`cix_sysctl_drv.c:284-291`).

### Other fan-related DT (for completeness — the "DT-boot story")

These are *different* mechanisms from the `cix,pm-fan-mode` IPC driver above;
recorded so the full fan picture is unambiguous:

- **`cix_fan: pwm-fan`** — `arch/arm64/boot/dts/cix/sky1-evb.dts:1925-1931`:
  `compatible = "pwm-fan"`, `cooling-levels = <0 150 200 255>`,
  `#cooling-cells = <2>`, `pwms = <&cros_ec_pwm 0>`, `status = "disabled"`.
  A stock Linux `pwm-fan` cooling device driven by the **ChromeOS EC PWM**
  (`cros_ec_pwm: ec-pwm`, `compatible = "google,cros-ec-pwm"`,
  `#pwm-cells = <1>`, `sky1-evb.dts:1919-1923`, also `disabled`).
- **`cix_ec_fan`** — `sky1-evb.dts:1976-1979`: `compatible = "cix,cix-ec-fan"`,
  `status = "okay"` (a CIX EC fan device, separate from pwm-fan).
- **Fan pinmux** — `sky1-evb.dts:652-668`: `pinctrl_fch_fan0/1/2` mux the
  FAN_OUT pins: `CIX_PAD_UART1_TXD_FUNC_FAN_OUT0`,
  `CIX_PAD_UART1_CTS_FUNC_FAN_OUT1`, `CIX_PAD_UART0_CTS_FUNC_FAN_OUT2`
  (all `PULL_DOWN|ST|DS_LEVEL7`).
- **Thermal zones** — `sky1.dtsi:4005` `thermal_zones: thermal-zones { … }`
  (SCMI-sensor based, e.g. `CPU_M1/B1/M0/B0_TEMP_SENSOR_ID` at
  `sky1-evb.dts:2412/2448/2484/2520`), with cooling-maps to `&gpu`
  (`sky1.dtsi:4213-4220`). These bound CPU/GPU via SCMI sensors, not the fan
  mode switch.

So on this board the **fan-mode** control path is the `cix,pm-fan-mode` IPC
driver (§1-§2); the `pwm-fan`/EC path is an alternative cooling device that is
`disabled` by default.

## 3. Kconfig / build

`drivers/soc/cix/cix_sysctl/Kconfig` (verbatim):

```
menuconfig CIX_SYSCTL
	bool "Cix PM fan mode sysctl"
	default n
	depends on ARCH_CIX
	help
	  Say yes here to support CIX PM fan mode control via a vendor
	  driver that talks AP<->PM IPC directly (same wire format as
	  ACPI SFMD: attr 0xc7f / msg 0x802). Does not require SCMI
	  protocol 0x82 or PM_EXCEPTION_PROTOCOL.

if CIX_SYSCTL

config CIX_SYSCTL_DRIVER
	bool "Enable CIX PM fan mode sysfs driver"
	default n
	help
	  Expose /sys/cix_scmi_fan/{mode,available_mode}. Enable the
	  matching DT node (cix,pm-fan-mode) on boards that need it.

endif #CIX_SYSCTL
```

- Both symbols are `bool` (built-in only — **not** a tristate/module as shipped).
  `depends on ARCH_CIX`. The in-tree Makefile is
  `obj-$(CONFIG_CIX_SYSCTL_DRIVER) += cix_sysctl_drv.o`. To get a loadable
  `.ko` without a kernel rebuild, build it as an external module (§7) — that
  bypasses Kconfig with `obj-m`.
- Parent menu: `drivers/soc/cix/Kconfig` (`menu "Cix Dst drivers"`, entries
  `depends on ARCH_CIX`).

## 4. sysfs ABI

Created under `/sys/cix_scmi_fan/` (kobject name `cix_scmi_fan`,
`cix_sysctl_drv.c:295`):

| file | mode | meaning |
|---|---|---|
| `mode` | RW | Fan mode. Write one of `mute` / `normal` / `performance` (`fan_available_mode[]`, `:42-46`). Read returns the **last successfully written** value — there is **no PM get-fan-mode command** (`:187-208`), so read is a cache of the last write, not hardware state. |
| `available_mode` | RO | Space-separated list `mute normal performance` (`:242-258`). |

Mode encoding sent to the PM: `MUTE_MODE`/`NORMAL_MODE`/`PERF_MODE` index
`fan_available_mode[]`; `NORMAL_MODE` is the probe default (`:272`).

## 5. IPC wire format & sequence (the interesting part)

Register window at `base` (= `0x06590000`), offsets from `cix_sysctl_drv.h`
(**values confirmed** against the header on R1):

| off | field | value / notes |
|---|---|---|
| `+0x00` | `MSG_INFO` (attr) | written `0xc7f` (`CIX_FAN_MSG_ATTR`) |
| `+0x04` | `CHAN_STAT` | `FREE = BIT(0)`, `ERROR = BIT(1)` (`CIX_FAN_CHAN_STAT_FREE/ERROR`) |
| `+0x10` | `FLAGS` | written `0`; polled for completion (`CIX_FAN_OFF_FLAGS`) |
| `+0x14` | `LENGTH` | `8` (`CIX_FAN_MSG_LEN`; header+mode, fan_id at +0x20) |
| `+0x18` | `MSG_HDR` | `0x802` (`CIX_FAN_MSG_ID`) |
| `+0x1c` | `PAYLOAD` | fan mode (0/1/2) |
| `+0x20` | `FAN_ID` | `0` (`CIX_FAN_ID`) |
| `+0x80` | `DOORBELL` | write `BIT(0)` (`CIX_FAN_DB_INT_BIT`) to ring |

`CIX_FAN_REG_SIZE = 0x84` (matches the DT `reg` size); `CIX_FAN_TIMEOUT_MS =
2000`. Mode enum: `MUTE_MODE=0`, `NORMAL_MODE=1`, `PERF_MODE=2`,
`FAN_MODE_MAX=3`.

TX sequence (`cix_pm_fan_set_mode()`, `:109-185`), all under `fan->lock`:
1. `cix_pm_fan_wait_free()` — poll `CHAN_STAT` for `FREE` up to
   `CIX_FAN_TIMEOUT_MS` (`usleep_range(100,200)`), else `-ETIMEDOUT` (`:58-75`).
2. Mark busy: `CHAN_STAT=0`, `FLAGS=0`, then `LENGTH=8`, `MSG_INFO=0xc7f`,
   `MSG_HDR=0x802`, `PAYLOAD=mode`, `FAN_ID=0` (`:124-130`).
3. **Read-back before doorbell** (`:137-159`): re-read `CHAN_STAT`/`MSG_HDR`/
   `PAYLOAD`/`FAN_ID`. If `FREE` is already set again → another client (usually
   `ap_to_pm_scmi`) stole the channel → `-EBUSY`. If `hdr != 0x802` or
   `pay != mode` or `fan_id != 0` → frame corrupted → `-EIO` (and release).
4. `wmb()` then ring the doorbell (`+0x80`) (`:161-164`).
5. `cix_pm_fan_wait_free()` again; if `CHAN_STAT` has `ERROR` → `-EIO`
   (`:166-177`).
6. On any failure path, `cix_pm_fan_release_channel()` writes `CHAN_STAT=FREE`
   so the shared SCMI channel is not left wedged (`:95-103`, `:182-184`).

**Shared-channel contention** is the key operational caveat: this window is the
same PA as the AP→PM SCMI shmem + doorbell, and `ap_to_pm_scmi` (the SCMI
transport) uses it too. The driver detects theft/corruption via the read-back
and bails rather than corrupting an in-flight SCMI message. In practice, avoid
hammering fan-mode writes while SCMI traffic is heavy.

## 6. Failure modes

| symptom | cause | code |
|---|---|---|
| `timeout waiting for free channel (stat=0x…)` | channel never frees (PM busy / other client holds it) | `-ETIMEDOUT` (`:73-74`) |
| `channel stolen before doorbell` | `ap_to_pm_scmi` (or another client) re-set FREE mid-frame | `-EBUSY` (`:146-151`) |
| `frame corrupted before doorbell` | read-back hdr/pay/fan_id mismatch | `-EIO` (`:153-158`) |
| `PM channel error after set mode` | PM set `ERROR` in `CHAN_STAT` | `-EIO` (`:172-176`) |
| probe fails | missing/too-small `reg` (`< CIX_FAN_REG_SIZE`), or `ioremap` fail | `-EINVAL` / `-ENOMEM` (`:278-291`) |

Debug: module param `debug` (`module_param(debug, bool, 0644)`, `:22-24`)
enables `fan_dbg` traces + `cix_pm_fan_dump_regs()` pre/post-tx register dumps
(`:77-93`). Load with `debug=1` to see the full IPC trace.

## 7. Build recipe (out-of-tree) — VERIFIED on R1, compile-only

The driver ships built-in-only (`bool`), but it builds cleanly as an external
module against the running kernel's headers. **Verified on R1 2026-12-22 —
compiled**; load state is board state, read with `lsmod | grep cix_sysctl_drv`
and `ls /sys/cix_scmi_fan/` `[UNVERIFIED]`. Staged at `/usr/src/msr1/drivers/msr1-pm-fan/` on R1 (scratch).

```sh
# sources (from the 6.6.89 tree on R1)
S=/usr/src/linux-cix-6.6/drivers/soc/cix/cix_sysctl
D=/usr/src/msr1/drivers/msr1-pm-fan
mkdir -p $D
cp $S/cix_sysctl_drv.c $S/cix_sysctl_drv.h $D/   # .c + .h (the .h was NOT in ref/vendor-kernel/)
printf 'obj-m += cix_sysctl_drv.o\n' > $D/Makefile   # minimal external-module Makefile

# compile only — against the RUNNING kernel's build dir
make -C /lib/modules/$(uname -r)/build M=$D modules
```

Result (`EXIT=0`):

```
CC [M]  cix_sysctl_drv.o
MODPOST Module.symvers
CC [M]  cix_sysctl_drv.mod.o
LD [M]  cix_sysctl_drv.ko            # 351424 bytes
```

`modinfo cix_sysctl_drv.ko`:

```
name:       cix_sysctl_drv
license:    GPL v2
depends:    (none)
vermagic:   6.6.10-cix-build-generic SMP preempt mod_unload modversions aarch64
```

vermagic **matches the running kernel exactly**, so the module would load on it
(if `insmod`'d — not done here). `depends:` is empty and it uses only
VFS/IO/mutex/OF APIs, so there are no extra symbol dependencies.

**Caveats / implications:**
- **Toolchain warning (benign here):** `make` warns *"the compiler differs from
  the one used to build the kernel"* — the kernel was built with
  `aarch64-none-linux-gnu-gcc (Arm GNU Toolchain 12.3.Rel1) 12.3.1`, but the
  on-box build used Debian `gcc 12.2.0`. It compiled and linked fine, but for a
  production module prefer the kernel's own toolchain (install Arm GNU Toolchain
  12.3.Rel1 and pass `CC=`/`CROSS_COMPILE`) to avoid any ABI/optimisation drift.
  This is a toolchain note, **not** a source/Kconfig error.
- **No 6.6.89↔6.6.10 source gap for this driver:** the 6.6.89 tree's
  `cix_sysctl_drv.c` compiles **unmodified** against the 6.6.10 headers — the
  APIs it uses are stable across those trees. Reassuring for the lead's
  SCMI/cpufreq module, which uses a similar vintage of APIs.
- In-tree build is gated by `CONFIG_CIX_SYSCTL_DRIVER` (`bool`); the external
  Makefile bypasses Kconfig with `obj-m`.
- Do **not** `insmod` until the DT node `cix,pm-fan-mode` is `status = "okay"`
  **and** the shared-SCMI-channel contention (§5) is understood; otherwise probe
  fails or fights `ap_to_pm_scmi`.
- In-tree alternative (kernel rebuild, which the lead is avoiding): set
  `CONFIG_CIX_SYSCTL=y` + `CONFIG_CIX_SYSCTL_DRIVER=y` + DT `status = "okay"`.

## 8. Sources / provenance

- Driver: `drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c` (355 ln) +
  `cix_sysctl_drv.h` (39 ln) + `Kconfig` (21 ln) — CIX 6.6 tree; local mirror
  `ref/vendor-kernel/drivers_soc_cix_cix_sysctl_cix_sysctl_drv.c` and
  `…_Kconfig`. The `.h` is **not** mirrored locally; it lives only in the tree
  (`/usr/src/linux-cix-6.6/.../cix_sysctl_drv.h`) and was copied to
  `/usr/src/msr1/drivers/msr1-pm-fan/` on R1 for the build.
- DT: `arch/arm64/boot/dts/cix/sky1.dtsi` (`cix_pm_fan` @3734, `thermal_zones`
  @4005) and `sky1-evb.dts` (`cix_fan`/`pwm-fan` @1925, `cros_ec_pwm` @1919,
  `cix_ec_fan` @1976, `pinctrl_fch_fan0/1/2` @652-668) — local mirror
  `ref/vendor-kernel/arch_arm64_boot_dts_cix_sky1*.dts*`.
- ACPI counterpart (for reference): `drivers/soc/cix/acpi/cix-fan-mode.c`
  (mirror `ref/vendor-kernel/drivers_soc_cix_acpi_cix-fan-mode.c`) — the
  same wire format is used under ACPI (SFMD); this package covers the DT path.
