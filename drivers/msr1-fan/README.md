# msr1-fan

Kernel **thermal cooling device** for the MS-R1 chassis fan. It owns the CIX PM mailbox
IPC transaction directly and lets the thermal framework decide when the fan goes to
performance — no shell loop, no polling thread, no read-back re-assert dance.

> **Status: written, API-reviewed, frame-audited against the firmware, and it COMPILES AND LINKS
> against the running kernel. NOT RUN.** Built native on the board
> (`/usr/src/msr1-fan`, `make` against `/lib/modules/$(uname -r)/build`): clean rebuild, zero compiler
> diagnostics, `vermagic = 6.6.10-cix-build-generic SMP preempt mod_unload modversions aarch64` —
> exactly `uname -r` — and `nm -u` shows its only thermal-framework import is
> `devm_thermal_of_cooling_device_register`, which `modpost` resolved **with a modversions CRC**, so
> the §API-review claim about that signature is no longer a reading exercise. The only build warning is
> the generic one (`kernel built by Arm 12.3.1, you are using Debian 12.2.0`), which applies to every
> out-of-tree module on this image.
> 2026-12-25: both sides of the mailbox contract were read (`§Frame checked…`) — the frame and
> handshake match what the shipped AML and UEFI use, and two code defects found by that review are
> fixed in-tree (probe now asserts the idle mode; `mode_cache` is read with `READ_ONCE`). **What the
> 2026-12-26 thermal differential settles** (`docs/platform/cooling.md` §6): writing `performance`
> through this mailbox cools the board 8-10 °C more than `normal` under identical load, so the
> window is live and the numbering is not inverted in the direction that mattered. **What it cannot
> settle** is loudness - which is what §Verify 0 asks for - so the attended listen remains the gate,
> and loading the module is not a test of it: without `#cooling-cells` on the node the module
> registers a cooling device that binds nothing (§Load).

## API review (by reading, not building)

Checked against the 6.6 thermal headers (repo convention `path@version:line`, vendor branch
`cix_p1_k6.6_master` of `cixtech/cix_opensource__linux`, fetched 2026-12-25):
`include/linux/thermal.h@6.6-cix:349-352` (the `devm_thermal_of_cooling_device_register`
signature), `drivers/thermal/thermal_core.c@6.6-cix:1013` (it exists on this tree),
`drivers/thermal/thermal_of.c@6.6-cix:310,343` (the `cooling_spec.np == cdev->np` bind rule)
and the vendor driver source. Three findings, all fixed in the file as it stands:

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
channel never stays wedged. The sequence is ported from the vendor driver in this repo
([`drivers/msr1-pm-fan/cix_sysctl_drv.c`](../msr1-pm-fan/cix_sysctl_drv.c), 355 lines,
`cix_pm_fan_set_mode()` including its theft check); its field table is
[`drivers/msr1-pm-fan/README.md`](../msr1-pm-fan/README.md) §wire.
The SCMI core enumerates protocols `0x10/0x11/0x13/0x14/0x15/0x81` on this board and **none
of them is the fan** (measured, same README) — so there is no `scmi_protocol.h` here.

## Frame checked against the firmware that speaks this mailbox (2026-12-25)

A frame that is merely *shaped* like the vendor's is not evidence the fan moves: the failure
mode here is a transaction that returns success while nothing changes. So both sides of the
contract were read. Verdict: **shape and handshake verified; the window and the mode numbers
are not**, and those are the two that matter.

**Verified** — `PMMX.SFMD` (`ref/acpi/dsdt.dsl:2663-2725`, factory-generation AML; see
[`docs/platform/dmesg-triage.md`](../../docs/platform/dmesg-triage.md) C0 for the generation
rule) writes the same fields we do, in the same order: mutex → clear `CERR` → wait `CFRE==1`
→ set attr (`MSGA`) → payload → `LENG=8` → `MHED=0x802` → clear `CFRE` → `BEEL=1` → wait
`CFRE==1` → read response → restore attr. `CFRE` bit 0 / `CERR` bit 1 (`:2172-2173`) match
`MSRFAN_CHAN_FREE`/`_ERROR`; `LENG` at `+0x14`, `MHED` at `+0x18`, payload at `+0x1c`,
`BEEL` at `+0x80` (`:2177-2186`) match our offsets; `attr 0xc7f` is the same word the AML
saves and restores. UEFI agrees on the layout: `MTL_MAILBOX` in
`ref/q3-research/edk2-cix-sky1/.../CixMtlLib.h:21-35` is 1:1 with our offsets, and its PCD
puts the doorbell at `0x06590080` (`CixPkg.dec:86`) — i.e. `+0x80` on a `0x6590000` base.
Completion is "the PM sets FREE again"; there is no separate ACK word, and we do not read the
response buffer (neither does the vendor driver).

**Not verified — which window the PM's fan service listens on.** Our node, the vendor DT
driver, the UEFI MTL PCD and the SCMI shmem all use **`0x06590000`**, and the AML uses that
address too — but only for the *other* two devices: `MBX6` (`_CRS` `0x06590000` len `0x10000`,
`:1322`) and `SHM0` (`_CRS` `0x06590000` len `0x80`, `:2048`). The AML's **fan** method targets
`PMMX` (`_HID "CIXHA000"`) with `OperationRegion (MBXO, SystemMemory, 0x065D0000, 0xA0)`
(`:2168`) — a **different base**, identical register layout. Both generations carry both
addresses (`0x065D0000` is present as a LE dword in the Q3 table too,
`evidence/acpi-tables-20261224.tgz`, DSDT at file offset `0x9118`), and the PM firmware image
references both (`0x6590000` ×2, `0x65A0000` ×2, `0x65D0000` ×3 in
`ref/cix_proprietary__cix_firmware/release/pm_fw/Release/csupm_sky1`), which reads as several
channel instances rather than one of them being wrong. **Nothing in the corpus says which
channel the `0x802` handler is bound to.** Under `acpi=off` the AML path never runs, so the
question is whether any AP-side code has ever moved this fan on our boot mode at all — and the
honest answer is that nobody has measured it (see §Verify item 0).

**Not verified — the mode numbers may be off in the dangerous direction.** Every AP-visible
source says `0 = mute, 1 = normal, 2 = performance`: the AML calls `PMMX.SFMD(Zero)` from
`SPFM`, `(One)` from `SPFA`, `(0x02)` from `SPFP` (`dsdt.dsl:2023-2035`), and the vendor ACPI
driver's enum agrees. The PM firmware's own `fan_mode_t` is
**`NORMAL=0, PERFORMANCE=1, QUIET=2`** (`pm_export_config.h:91-95`, in all three copies in the
corpus including the MGP1WSB = MS-R1 one). Its `0x802` handler is not in any source we hold
(the PM corpus is binaries + `pm_config` only; `dev_fan.c`/`tsk_scmi.c` appear in the image's
own file map but the source is absent), so if that handler passed the byte through unchanged,
our `1` would select PERFORMANCE and our **`2` would select QUIET** — asking for silence
exactly when the governor wants maximum cooling. Three AP-side sources agreeing on the wire
labels makes pass-through unlikely, not impossible. This is settled by §Verify item 0, not by
further reading.

**Tach exists — on the PM side only.** The PM image contains a status format string
`"FAN[%1d]: policy[%1d] temp[%.1f], rpm[%5d], duty[%2d], pwm_freq[%d] pwm_id[%d-%d]"`, a
console CLI (`fan <mask> set_rpm|set_pwm|set_temp_normal/perf/quiet|get_stat|reinit`), and the
names `cpu_fan0_rpm`/`cpu_fan1_rpm`/`cpu_fan2_rpm`. But **no tach controller node exists in any
of the 26 stock DTBs** — the only fan-named nodes are `pwm-fan` (dead, §DT below),
`cix,cix-ec-fan` (behind the non-ACKing EC) and the `pinctrl_fch_fan0/1/2` *pinmux groups*
(`sky1,pins` only, no controller). So RPM telemetry is real but unreachable from the AP, which
is why mode selection has to be verified by ear and by temperature trend, not by a counter.

**Provenance of our DT node.** `cix-pm-fan@6590000` appears in **none** of the 26 stock
firmware DTBs; the node in `dtb/sky1-msr1.dts:5101` and its successors is byte-for-byte the
vendor `sky1.dtsi:3734-3738` node — which ships **`status = "disabled"`** there, with no board
`.dts` overriding it (`sky1-evb.dts`, `sky1-orangepi-6-plus.dtsi`, `sky1-orion-o6.dts`,
`sky1-cloudbook.dts` checked). So the enablement is **ours**, not Minisforum's, and "the vendor
driver probes at boot" is a property of the trees we stage, not evidence about stock firmware.

**Deliberate divergences from the AML handshake**, each a choice rather than an oversight:

| item | AML `SFMD` | this driver | why |
|---|---|---|---|
| wait for free | ~400 ms (400 × `Sleep(1)`) | 2000 ms | the AP side sees no reason to give up sooner; a timeout logs with the phase |
| `FLAGS` at `+0x10` | untouched (only the standard-SCMI AML path writes `FLAG`/`SIGN`) | writes 0 | matches the vendor *DT* driver, which is the path our boot mode uses |
| on timeout | returns, leaves `CFRE` alone | writes `CHAN_STAT = FREE` | we refuse to leave a shared mailbox wedged. Accepted risk: if the PM was mid-transfer, we stomp it. Revisit only if a `not free…` timeout is ever observed while SCMI is active |
| response buffer | copied into `RESP` | not read | the vendor DT driver does not either; there is no defined fan-mode response we could act on |
| mutual exclusion | ACPI mutex `MBXM` | our own `mutex` | an ACPI mutex is only visible to AML. Moot on our boot (`acpi=off`), and a real hazard if anyone ever boots `acpi=force` with this driver loaded |

## State model — and why `mute` is not a governor state

PM modes are `0 = mute / 1 = normal / 2 = performance` as seen from the AP (see the frame
section for the AML evidence, and its second half for why the PM's own numbering may differ —
that is an open, board-testable risk, not a settled fact). The cooling device exposes
**`max_state = 1`**: state `0 → normal`, state `1 → performance`. `mute` is deliberately
unreachable: [`docs/platform/cooling.md`](../../docs/platform/cooling.md) measures the mute
curve holding ~0 rpm until **90 °C**, which is *above* the 85 °C passive trip. Handing that to
a governor would be a thermal hazard, not a quiet-profile feature.

`get_cur_state` returns the last mode **this driver wrote**. There is no PM mode readback in
the ABI at all — that is a hardware/interface limit, documented so nobody later mistakes
`cur_state` for a sensor. Two consequences are handled in code rather than left to luck:

- **probe asserts `normal` instead of assuming it.** A cached assumption fails silently and
  permanently here, because `set_mode()` short-circuits when the cache already matches: if the
  PM came up in another mode — its own default on other configs, or whatever the previous
  kernel left, since a kexec restarts the AP without resetting the PM — the first governor
  write of `normal` would be skipped and nothing would ever correct it. Asserting once costs
  one transaction, is idempotent, and makes the cache a measurement.
- **a cache that could not be established is `MSRFAN_MODE_UNKNOWN` (0xff)**, never the nearest
  plausible value. It matches no mode, so the next governor write cannot be skipped on its
  account; `get_cur_state` reports `0` for it. This applies when the probe assert or the resume
  re-assert fails. Resume re-asserts **unconditionally** for the same reason — a conditional
  resume would skip the write exactly when cache and PM might disagree.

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

0. **Does a mode write move the fan at all, and in which direction?** **This gate comes first:
   everything below assumes it, and nothing here can prove it** (no tach is reachable from the
   AP). Attended, ~1 minute, using the vendor node while it still exists — no `devmem`, because
   this mailbox is shared with `ap_to_pm_scmi`:

   ```sh
   # one fixed load so temperature has a slope to react to
   stress-ng --cpu 12 &  sleep 30
   # Resolve zones BY TYPE. Numbers are probe order, not identity: on the 2026-12-26 boot
   # thermal_zone0 is `vpu-thermal` and cpu-b0-thermal is thermal_zone11, so the version of this
   # recipe that read thermal_zone0 printed a VPU number while claiming to track CPU load.
   z=$(grep -l 'cpu-b0-thermal' /sys/class/thermal/thermal_zone*/type | head -1 | sed 's|/type||')
   systemctl stop msr1-fanctl     # else the loop re-asserts and you measure the loop, not the fan
   for m in normal performance normal; do
       echo "$m" > /sys/cix_scmi_fan/mode
       echo "mode=$m readback=$(cat /sys/cix_scmi_fan/mode) $(date +%T) $(tr -d '\n' < $z/temp)"
       sleep 45            # listen: which step is audibly louder?
   done
   pkill -x stress-ng; echo normal > /sys/cix_scmi_fan/mode; systemctl start msr1-fanctl
   ```

   Four outcomes, each with a different consequence: **(a)** `2` louder, `1` quieter → the wire
   mapping in this driver is right and `0x6590000` is the live window; keep everything.
   **(b)** `2` quieter, or no change in loudness order → the PM's own `fan_mode_t` numbering is
   in play (`NORMAL=0/PERFORMANCE=1/QUIET=2`); **flip the two wire constants in
   `msr1_fan.c` (`MSRFAN_MODE_PERFORMANCE`) before this driver is trusted**, because the current
   mapping would then request quiet when the box is hot. **(c)** no acoustic or thermal response
   on either value → the window is wrong; the AML's fan region (`0x065D0000`, see the frame
   section) becomes the candidate and this driver must not be relied on until one of them is
   proven. **(d)** the write fails or times out → channel contention, see item 5.

   **Two of the four outcomes are already settled thermally, so read them with that in mind.** A
   three-phase run on 2026-12-26 ([`docs/platform/cooling.md`](../../docs/platform/cooling.md) §6,
   capture [`bench/fan-mode-thermal-20261226.txt`](../../bench/fan-mode-thermal-20261226.txt)) wrote
   each mode through this same vendor node under an identical 8-core load with `msr1-fanctl` stopped:
   `performance` (value 2) slid the board 46 → 38 °C, while `normal` (value 1) sat at 48–49 °C and
   `mute` tracked `normal`. Therefore **(c) is refuted**: there is a large thermal response and it is
   ordered, so `0x6590000` is the live window for these frames. The dangerous reading of **(b)** is
   refuted too: a mode that requested *quiet* while the box was hot would run hotter, not 8–10 °C
   cooler, so the numbering is not inverted in the direction that mattered and
   `MSRFAN_MODE_PERFORMANCE` needs no flip on numbering grounds. What temperature cannot do is rank
   loudness — whether 2 is audibly louder than 1 is still unmeasured, so the attended listen stays
   the gate, and nothing here retires `msr1-fanctl` or `msr1-guard`’s fan write (§Load).

   Record which happened in [`docs/platform/cooling.md`](../../docs/platform/cooling.md); until
   then treat the fan as **unowned** and do not retire `msr1-fanctl` or `msr1-guard`'s fan write
   (§Load). Corroborate without touching the window: the vendor driver carries an IPC trace
   (`module_param(debug, bool, 0644)`, `cix_sysctl_drv.c:22`), so `echo 1 >
   /sys/module/cix_sysctl_drv/parameters/debug` before a mode write and `dmesg | tail` after it
   show the frame the driver put on the wire and whether the channel reported FREE. `/dev/mem`
   reads of a mailbox are not corroboration: see the board-safety rule in
   [`docs/platform/npu-zhouyi.md`](../../docs/platform/npu-zhouyi.md) §1 — an offset in an
   unpowered partition never completes and the board self-reboots through an SError.

1. `dmesg | grep msr1-fan` → one registration line, no channel timeouts. Probe also emits
   exactly one `mode … -> 1` line (the NORMAL assertion); `mode 255 ->` in a later line means a
   forced write failed and the cache is `UNKNOWN`.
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

- **Two things this driver cannot prove about itself**: that `0x06590000` is the window the
  PM's fan service reads, and that its mode numbering matches the AP-side naming. Both are
  unresolvable from everything in this corpus (source for the PM's `0x802` handler does not
  exist here) and both are settled by §Verify 0, which has never been run. If either is wrong,
  the driver reports success while the fan does not move — the only visible symptom would be
  temperature behaviour.
- No mode readback, no PWM/duty, no tach **reachable from the AP** — the PM firmware owns the
  RPM curve per mode and reads tach itself (see the frame section for the strings proving it
  exists on that side). Anything wanting true RPM needs a different, unavailable interface.
- `set_cur_state` can block up to 2 s waiting for the mailbox. Legal (all callers are
  sleepable process context) but means the governor's work item can stall that long.
- The theft check (read-back before doorbell) is detection, not exclusion. This driver must
  be the **only** writer of `0x6590000`.
