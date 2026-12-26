# msr1-fan

Kernel **thermal cooling device** for the MS-R1 chassis fan. It owns the CIX PM mailbox
IPC transaction directly and lets the thermal framework decide when the fan goes to
performance — no shell loop, no polling thread, no read-back re-assert dance.

> **Status: written and API-reviewed, NOT COMPILED, NOT RUN.** The build host (R1) was down while this was
> written, so nothing below is verified on hardware. Treat the code as a reviewed design
> until the gate in §Verify has passed once.

## API review (by reading, not building)

Checked against the 6.6 API table in `temp/audit/fan-driver-research.md` §4/§7.5 and the vendor
driver source. Three findings, all fixed in the file as it stands:

- **`devm_ioremap`, not `devm_ioremap_resource`.** The fan window overlaps the SCMI shared-memory
  reservation, so `request_mem_region()` inside `ioremap_resource` would fail the probe outright;
  the vendor driver uses the same call for the same reason. This is still a *sole writer* rule — the
  vendor module stays blacklisted (§Load), because two writers of one mailbox frame is not coexistence.
- **The cooling-device `type` string is a `static char[]`, not a stack array.** The 6.6 signature
  takes a non-const `char *` and the core may retain the pointer, so a stack array would dangle.
- **`__maybe_unused` on the resume path**, not `#ifdef CONFIG_PM_SLEEP`: `DEFINE_SIMPLE_DEV_PM_OPS`
  references the callback unconditionally, so a guard would break a `!PM_SLEEP` build instead of
  avoiding the "defined but not used" warning it was meant to silence.

Everything else here is claim-checked, not compile-checked: registration and ops signatures, `%pe`
error formatting, `pm_sleep_ptr`, and the doorbell offset fitting the DT `reg` size (`0x80 < 0x84`).
Only the build in §Verify settles those.

## What it replaces

| Incumbent | Why it goes away |
|---|---|
| `tools/msr1-fanctl/msr1-fanctl.sh` + `msr1-fanctl.service` | A userspace loop reimplementing a thermal governor: poll zones, compare thresholds, write the mode node, read it back, re-assert, plus a `DWELL` for hysteresis (60 s default, `/etc/msr1/fanctl.conf` override). All four jobs belong to the thermal framework (trips + `hysteresis` in DT, `step_wise` governor); `docs/platform/cooling.md` §4 documents both current writers and why they exist. |
| `drivers/msr1-pm-fan/` — our rehomed copy of the vendor `cix_sysctl_drv` (module name `cix_sysctl_drv`, compatible `cix,pm-fan-mode`, exposes `/sys/cix_scmi_fan/mode`) | Same MMIO frame, but it registers **no cooling device** (`thermal_cooling_device_register()` appears nowhere in its 355 lines), so the fan is invisible to thermal — which is precisely why the shell loop had to exist. Two writers of one mailbox + one MMIO window is unsafe, so it must be off when this loads (§Load). Retiring it also **removes `/sys/cix_scmi_fan/mode`**, which is a userspace ABI — see the dependency below. |
| the fan write inside `tools/msr1-guard/msr1-guard.sh` | `docs/platform/cooling.md` §5 records that guard forces `performance` on its warn/crit thermal paths (its former *unconditional* startup `fan_perf` was the "fan pinned at boot" bug). Once map-fan is bound, an in-kernel hot/passive trip does exactly that: the 85 °C passive trip + cooling-map **is** the emergency boost, with no poller. Until binding is proven, guard's write path stays — so the retirement order below is not optional. |

So: **two writers today** (`msr1-fanctl` steady state, `msr1-guard` warn/crit), both onto a
write-cache sysfs node; after this lands, **one owner** — the thermal core.

"the jky fan script" (objective wording) — **identification open**: nothing in this repo is
named `jky`; the in-repo incumbents are `msr1-fanctl` + `msr1-guard`'s fan write onto
`msr1-pm-fan`'s node. If a vendor `jky*` fan daemon also exists on the board
(`ls /usr/lib*/jky* /usr/bin/jky* 2>/dev/null; systemctl list-unit-files | grep -i jky`), it
must be disabled by the same §Load step and its curve folded into the trip table. Do **not**
assume it is the same thing as `msr1-fanctl`.

## Hardware path (this is **not** SCMI)

The fan is a raw CIX PM mailbox transaction at `0x06590000` (attr `0xc7f`, header `0x802`,
payload = mode, `FAN_ID=0`, doorbell at `+0x80`), sequenced claim → fill → **verify by
read-back** → `wmb` → doorbell → wait-free, with release-on-every-failure so the shared
channel never stays wedged. Provenance and the full register table:
[`temp/audit/fan-driver-research.md`](../../temp/audit/fan-driver-research.md) §2.4 — the
sequence is ported from the vendor `cix_pm_fan_set_mode()`, including its theft check.
The SCMI core enumerates protocols `0x10/0x11/0x13/0x14/0x15/0x81` on this board and **none
of them is the fan** (measured, same file §5) — so there is no `scmi_protocol.h` here.

## State model — and why `mute` is not a governor state

PM modes are `0 = mute / 1 = normal / 2 = performance`. The cooling device exposes
**`max_state = 1`**: state `0 → normal`, state `1 → performance`. `mute` is deliberately
unreachable: [`docs/platform/cooling.md`](../../docs/platform/cooling.md) measures the mute
curve holding ~0 rpm until **90 °C**, which is *above* the 85 °C passive trip. Handing that to
a governor would be a thermal hazard, not a quiet-profile feature.

`get_cur_state` returns the last mode **this driver wrote**. There is no PM mode readback in
the ABI at all — that is a hardware/interface limit, documented so nobody later mistakes
`cur_state` for a sensor.

## What the DT must carry (this is the part that makes it bind)

`thermal_of` in 6.6 binds a cooling map **only** by `cooling_spec.np == cdev->np`, so a
cooling device registered without a DT node can never bind. (Precision, from the tree we boot: the
six maps that exist are *not* dead phandles — they name `gpu@15010000` and four CPU nodes that all
carry `#cooling-cells`, so they are bindable, and whether they did bind at runtime is a read-back:
`NEEDS-R1: ls /sys/class/thermal/thermal_zone*/cdev*`. What is missing is that **no map names a
fan**, which is the gap this module plus the DT edit closes.) Required edits (they belong to DT
**c8**):

```dts
/* 1) the fan node: our compatible + the mandatory #cooling-cells */
cix_pm_fan: cix-pm-fan@6590000 {
	compatible = "msr1,sky1-fan", "cix,pm-fan-mode";
	reg = <0x0 0x6590000 0x0 0x84>;
	#cooling-cells = <2>;              /* without this the maps never bind */
	status = "okay";
};

/* 2) bind it to the four CPU zones, alongside the existing cpufreq maps
 *    (a trip crossing then throttles CPU *and* ramps the fan - intended).
 *    THERMAL_NO_LIMIT == 0xffffffff. Reuse the existing 60 C passive trip phandles. */
cpu_b0_thermal: cpu-b0-thermal {
	cooling-maps {
		map-fan {
			trip = <&cpu_b0_trip0>;
			cooling-device = <&cix_pm_fan 0xffffffff 0xffffffff>;
		};
	};
};
/* ... same for cpu-m0-thermal / cpu-b1-thermal / cpu-m1-thermal ... */
```

Zone/trip node names and phandles (`cpu-*-thermal` trips `0xd8/0xda/0xdc/0xde`) are in
[`dtb/msr1-c7.dts`](../../dtb/msr1-c7.dts); reference nodes, never hard-code numbers.
No new sensor or zone is needed — the fan hangs off the existing CPU zones, and the
governor needs no DT entry (`step_wise` is the compiled default).

## What the booted device tree actually says (measured 2026-12-25 in `dtb/msr1-c7.dts`)

This settles the open question the retire order below was gating on, read from the tree we boot
(id `msr1-c7-hwcache`) rather than assumed:

- **`#cooling-cells = <0x02>` is already present on all 12 CPU nodes** (`msr1-c7.dts:202-411`) and on
  `gpu@15010000` (`:3749`). CPU-frequency cooling is therefore referenceable today; it was never the
  missing piece.
- **No thermal zone references any fan.** Twelve zones exist (`:5117-5422`); only six have
  cooling-maps — `gpu1-thermal` → `0xd6` (the GPU) and the four `cpu-*-thermal` zones → `0x06/0x08/
  0x0a/0x0c`, which resolve to `cpu4@400`, `cpu6@600`, `cpu8@800`, `cpu10@a00` (the four A720 pairs).
  `vpu`/`brc`/`ddr0`/`ddr1`/`ci700`/`npu`/`trc` have trips and no maps at all. **That is the
  mechanism behind the userspace poller**: the thermal framework has no fan to command, so something
  in userspace had to. It also means the DT change here is mandatory, not cosmetic.
- The vendor node `cix-pm-fan@6590000` (`:4921-4925`) has `compatible`, `reg` and `status="okay"` —
  and **no `#cooling-cells`, no phandle**. Nothing could point at it even though it is enabled, which
  matches the vendor driver registering no cooling device.
- **Watch the false positive:** `pwm-fan` (`:1257-1262`) *does* carry `#cooling-cells` +
  `cooling-levels`, so `find /sys/firmware/devicetree/base -path '*fan*' -name '#cooling-cells'`
  prints a line and proves nothing about our node — its I²C parent `ec@76` (`google,cros-ec-i2c`) is
  `status="disabled"` (`:1248`), so neither the `google,cros-ec-pwm` provider nor `pwm-fan` ever
  probes. Query the specific node instead (command in §Load).
- The four CPU zones already have two maps each, and **both** trips are phandled — `0xd8`/`0xd9`
  (cpu-m1), `0xda`/`0xdb` (cpu-b1), `0xdc`/`0xdd` (cpu-m0), `0xde`/`0xdf` (cpu-b0), at 60 °C and
  85 °C passive respectively. So `map-fan` is a **third** map per zone, and there is a design choice
  to state rather than inherit: a cooling-map fires at the trip it names, so the snippet below maps
  the **60 °C** trip (fan starts early, quiet steady state) while `msr1-guard`'s emergency boost
  today fires at its warn/crit path — closer to the 85 °C trip. Mapping **both** (two entries, the
  second one only reaching higher states) is what reproduces "early ramp + emergency boost" in one
  mechanism; decide that on the first bound boot, with `cur_state` observed, not from the log.
- Unrelated but recorded while measuring: no zone maps the little cluster (cpu0-3), so the A520 quad
  has no cpufreq cooling bound to it. Whether that matters on this package is not established here.

## Load / retire order (the order is not optional)

```sh
make                                      # KDIR defaults to the running kernel
modinfo -F vermagic msr1_fan.ko           # must match `uname -r` exactly

# 0. PROVE the DT carries the binding on OUR node, BEFORE touching any service.
#    Without #cooling-cells this module loads happily, registers a cooling device,
#    and binds nothing - then the fan has NO controller once the services are off.
#    Do NOT use `find ... -path '*fan*' -name '#cooling-cells'`: the dead pwm-fan
#    node matches it (see the measured section), so it passes on an unbound tree.
ls /proc/device-tree/*fan*/#cooling-cells          # must name the msr1 fan node, not pwm-fan
tr -d '\0' < /proc/device-tree/msr1-dtb-id         # say which blob this answer is for

# 1. install + load; confirm it is the only owner
cp msr1_fan.ko /lib/modules/$(uname -r)/extra/ && depmod -a
printf 'blacklist cix_sysctl_drv\n' > /etc/modprobe.d/msr1-fan.conf       # one writer only
modprobe msr1-fan
cat /sys/class/thermal/cooling_device*/type        # expect a line: msr1-fan
cat /sys/class/thermal/thermal_zone*/cdev*/cur_state   # must exist, else NOT BOUND - stop

# 2. retire the userspace steady-state loop, then re-verify the ramp under load (§Verify 3)
systemctl disable --now msr1-fanctl.service

# 3. retire guard's fan override ONLY now, and only because the hot/passive trip does it
#    in-kernel: comment the fan write in /usr/local/bin/msr1-guard.sh (leave every other
#    duty of the guard alone). Verify first by heating to the hot trip and watching
#    cur_state go to 1 without any userspace write.
```

`msr1-pm-fan`'s `/sys/cix_scmi_fan/mode` **disappears** with the blacklist: anything scripted
against it (including `msr1-guard`, and any operator habit) must move to
`/sys/class/thermal/cooling_deviceN/cur_state` — `0` = normal, `1` = performance. There is no
`mute` (see state model), so the escape hatch the old node gave an operator ("shut the fan
off") is intentionally gone; if that capability is genuinely wanted it should be a separate,
clearly-labelled interface, not a governor state.

Never retire `msr1-fanctl.service` on a kernel whose DT lacks `#cooling-cells`: the module
loads happily, registers a cooling device, and **binds nothing** — the fan would then sit in
firmware default with no controller at all. The gate is the `cdev*/cur_state` lookup above.

## Verify (the gate, per objective: no "documented as benign" shortcuts)

1. `dmesg | grep msr1-fan` → one registration line, no channel timeouts.
2. Binding: the `cdev*/cur_state` file exists under each `cpu-*-thermal` zone.
3. Drive it: `stress-ng --cpu 12` and watch `cat /sys/class/thermal/cooling_deviceN/cur_state`
   go `0 → 1` at the trip, then back after load ends — and confirm the return happens only
   after `hysteresis`, i.e. the DT replaces the userspace `DWELL`.
4. **Multi-zone semantics (open):** with one fan bound to four zones the thermal core is
   expected to apply the **hottest** zone's request. That is standard behaviour but it has
   not been re-verified on this exact `6.6.10-cix` build — check by heating one cluster and
   confirming `cur_state` tracks it. If the core instead lets instances fight, bind the fan
   to a single aggregate zone.
5. Failure injection: hold the mailbox busy (heavy SCMI traffic) and confirm the driver logs
   `channel stolen…` / `not free…`, releases the channel, and the next write succeeds.
6. Suspend/resume: whether this board uses S3/S4 at all is still open (always-on mini-PC).
   The resume path re-asserts the cached mode defensively; if sleep states are unused it is
   dead code that must not be mistaken for tested code.

## Known limits (hardware's, not ours)

- No mode readback, no PWM/duty, no tach — the PM firmware owns the RPM curve per mode.
  Anything wanting true RPM needs a different (unavailable) interface.
- `set_cur_state` can block up to 2 s waiting for the mailbox. Legal (all callers are
  sleepable process context) but means the governor's work item can stall that long.
- The theft check (read-back before doorbell) is detection, not exclusion. This driver must
  be the **only** writer of `0x6590000`.
