# tzgt_shim — build (ON THE BOARD; vermagic must match the running kernel)

    make            # = make -C /lib/modules/$(uname -r)/build M=$PWD modules

Build tree `/lib/modules/6.6.10-cix-build-generic/build` is present (verified
2026-12-20). Board gcc is 12.x; the vendor kernel was built with 12.3 — a minor
toolchain delta does not affect vermagic. If the build tree ever moves, check
`Module.symvers` there still exports `thermal_zone_device_register_with_trips`,
`thermal_zone_device_unregister`, `thermal_zone_get_zone_by_name`, and
`thermal_zone_get_temp` (all `EXPORT_SYMBOL_GPL`; verified 2026-12-20).
Note: the headers package as shipped could not run `make` out of the box — its
`scripts/kconfig/conf` is an x86-64 binary and `include/generated/autoconf.h`
is absent (Kconfig stripped too). The 2026-12-20 run rebuilt kconfig natively
from the shipped sources and generated autoconf.h from the shipped `.config`
(md5-identical to `/boot/config-6.6.10-cix-build-generic`); details in
`evidence/mali/task4-run-record-20261220.txt`.

# Load sequence (in a lead-posted board window — nothing loads outside one)

1. Confirm neutral state: `lsmod | grep -i mali` empty; `ls /dev/mali0` absent.
2. Start a crash-resilient console capture before loading (pstore/ramoops is
   registered on this box but has twice failed to survive a panic — do not rely
   on it alone): `dmesg --follow-new` piped through a per-line-`sync` writer,
   e.g. the `conscap.sh` used on 2026-12-20. After any reboot, use `uptime -s`
   + `journalctl -b -1`.
3. `insmod tzgt_shim.ko`
   Expect: `tzgt_shim: zone 'tzgt' up via \_SB_.TZGT: _TMP reads <N> mdegC; ...`
   If init fails, NOTHING is registered — do not proceed to step 4; the shim
   refuses to leave a zone that cannot read (that would recreate the crash path).
4. `insmod "$(find /lib/modules/$(uname -r) -name mali_kbase.ko | head -1)"`
   (the in-tree copy — `/lib/modules/6.6.10-cix-build-generic/extra/mali_kbase.ko` on the running
   kernel; `/root/mali-mod/` does not exist on the board, so resolve the path, never hard-code it)
   Default parameters — `enable_sky1_power_model` ships `0x01` (on). No crutch.
5. Success criteria (all must hold):
   - dmesg has NO `Error -19 getting thermal zone 'tzgt'`
   - dmesg has NO `recalculation of power model ... -517`
   - dmesg has NO `IPA initialization failed`
   - dmesg HAS `Probed as mali0`
   - `/dev/mali0` exists
   - (optional) `clinfo` enumerates the GPU without the vendor-lib segfault path
6. Thermal sanity: the original `thermal_zone4` (acpitz, \_SB_.TZGT) still
   reads; the shim's zone appears at a new `thermal_zoneN` with `type=tzgt`
   (`grep -l tzgt /sys/class/thermal/thermal_zone*/type`).

# Unload — order matters

    rmmod mali_kbase     # first: mali holds a pointer to the shim's zone
    rmmod tzgt_shim      # then the zone

Reversing it is a use-after-free hazard. Do not wire either module into
autoload: no `modules-load.d` entry, keep the shim out of `/lib/modules`
(the vendor `check_gpu_driver.sh` insmods by `find` — same doctrine as
`mali_kbase` itself; see docs/platform/mali-kbase.md §4).

# Verified run (2026-12-20, lead-posted window)

Shim + `mali_kbase` with **default parameters** (power model on, no crutch):
`zone 'tzgt' up via \_SB_.TZGT: _TMP reads 40050 mdegC` → `Probed as mali0` →
`/dev/mali0`; no −19/−517/IPA-fail/devfreq lines; documented-order unload
clean; board returned to neutral state. Full record:
`evidence/mali/task4-run-record-20261220.txt`.

Two findings from the run, correctly attributed:

- **API-semantics lesson (ours):** `thermal_zone_get_zone_by_name` returns
  `ERR_PTR(-ENODEV)` when the name is absent (never NULL) and `ERR_PTR(-EEXIST)`
  on multiple matches — standard semantics, `IS_ERR()` is the documented test;
  the shim's first revision used a truthy check and misfired. Mali's
  `Error -19 getting thermal zone 'tzgt'` is this PTR_ERR surfacing.
- **Vendor defect (filed as defect 4 in docs/platform/upstream-cix-mali.md):**
  `thermal_tripless_zone_device_register` oopses on this tree (write through a
  read-only caller pointer inside `thermal_zone_device_register_with_trips+0x43c`,
  ESR 0x9600004f; trace in
  `evidence/mali/task4-run2-console-oops-20261220.txt`) — register via
  `thermal_zone_device_register_with_trips` directly with an explicit, writable
  trips array.

# Units, and the traps in them (audited 2026-12-21)

Temperature on this board exists in at least four units and one non-unit. Nothing
in the names tells you which is which — only the magnitude does — so every
quantity this module touches is written down:

| Quantity | Unit | Defined by | Note |
|---|---|---|---|
| AML `_TMP` | deci-Kelvin (0.1 K) | ACPI spec | live returns 3102/3103/3132 = integer deci-K |
| AML `_PSV` / `_CRT` | deci-Kelvin | DSDT 2299 region | `0x0DFE` = 3582 → 85.05 °C; `0x0E80` = 3712 → 98.05 °C |
| AML `SWIT` | deci-Kelvin | same region | `0x0D68` = 3432 → 70.05 °C — a **third** threshold; this shim does not replicate it |
| AML `SSTP` | **not a temperature** | same region | `0x3A98` = 15000; as deci-K that is 1473 °C. Reads as a count/steps. The four names look like one family |
| AML `_TZP` | tenths of a second | ACPI spec | `0x0A` → 1000 ms |
| `get_temp()` return, `struct thermal_trip.temperature`, sysfs `temp`, `emul_temp`, trip files | **millidegrees Celsius** | kernel thermal core | kernel tree's `include/linux/thermal.h` (on the board under `/usr/src/linux-headers-$(uname -r)`, not in this repo) — its `@hysteresis` comment misspells "milliCelsius" as "miliCelsius"; the unit is still m°C |
| PM QoS frequency request | **kHz** | `kernel/power/qos.c` | this is why the ladder divides by 1000 |
| devfreq sysfs, `struct dev_pm_opp`, `freqs=` | **Hz** | devfreq core | every number a person sees near this GPU prints in **MHz**, which is the trap below |

Three concrete findings, all fixed in `tzgt_shim.c` on 2026-12-21:

1. **Trip values were mine, not the firmware's.** They were `85000` / `98000`
   m°C while the comment above them cited 85.05 / 98.05 — i.e. each trip sat
   50 m°C **below** TZGT's own threshold. Nothing was arithmetically wrong, which
   is exactly why it survived review: with `hysteresis = 0`, a sensor sitting at
   exactly 85.05 °C is passive here and not passive in firmware. Now `85050` /
   `98050`, exact from `_PSV` / `_CRT`, so there is one definition of the threshold.
2. **Unsigned intermediate in the deci-K → m°C conversion.** `_TMP` is
   `unsigned long long`, so `deci_k * 100 - 273150` is unsigned arithmetic and
   wraps for any reading below −27.315 °C — and `TZGT_DECIK_MIN` deliberately
   admits down to −73.15 °C. On a two's-complement target the truncated `(int)`
   lands on the right answer **by accident**. Now done in signed arithmetic
   deliberately. No floating point anywhere: deci-K is exact in integer
   milli-degrees, so a float round-trip could only add error.
3. **`freqs=` accepted a value in the wrong unit.** The ladder is Hz, but
   `freqs=72,216,350` (MHz, the natural thing to type after reading a GPU spec)
   parses clean *and* satisfies the ascending check, then computes a cap of
   `72 / 1000 = 0 kHz` — a GPU pinned to nothing, reported by everything above it
   as a working driver. The parser now rejects anything outside 1 MHz…4 GHz with a
   message naming the Hz/MHz mistake, and requires a multiple of 1000 so the
   `/1000` for the kHz request is **exact** rather than flooring below its own OPP.

Two unit facts to keep in mind when reading measurements, not bugs:

- **The two TZGT zones legitimately disagree.** The in-tree ACPI path rounds the
  same sensor to whole degrees; this shim returns it exactly. Measured side by
  side, same instant: `tzgt=38050` vs `thermal_zone4=38000`. Do not compare the
  raw values of the two zones in a test — compare each against its own trips.
- **`emul_temp` is write-only**: `-w-------` (mode 0200), so `cat` returns
  `Permission denied` and you cannot read back what you injected. Verify the
  override is cleared by watching `temp` track the sensor again (it moves under
  load), not by reading `emul_temp`. An `emul_temp` left set silently masquerades
  as a real reading on a zone whose only source is the mailbox.

# Actuation status (2026-12-21): plumbing proven, throttle NOT yet in effect

- **Proven:** the governor reaches this module's cooling device. `set_cur_state`
  runs and the module's own `cannot throttle (-19): GPU device or ladder
  unavailable` line is the witness. Before v2.x nothing ever called it, which is
  what made the 85/98 °C trips decorative.
- **Actuation path works (2026-12-21, boot 0):** writes to `cooling_device12/cur_state` are
  accepted, read back, and logged by the shim — `actuation ready on CIXH5000:00: 6 states,
  72000000 Hz (deepest) .. 1000000000 Hz (no limit)`, then `state 0 -> 1 (GPU capped at
  216000000 Hz)`. Trip attributes are read-only in sysfs, so forcing a trip is not a route; the
  cooling device is. Transcript + repro commands: `evidence/mali/tzgt-actuation-20261221.txt`.
  Only four of those six advertised states have distinct clock effects (1000/800/600/350 MHz): kbase's own
  perf table gives `opp[0..2]` (72/216/350) the same `real_freq = 350000000` and separates them by
  `core_mask`, so cooling states 3/4/5 all land on 350 MHz while still reading as different `cur_state`
  values (`evidence/mali/gpu-perf-table-real-freq-20261221.txt`). Enforcement under load and its cost:
  `evidence/mali/loadcap-under-load-20261221.txt`.
- **DEFECT (ours), and it is what GAP 2 now blocks on: the ladder is inverted.** Measured
  mapping is `state 0 = 72 MHz, 1 = 216, 3 = 600, 4 = 800`, i.e. deeper cooling state = *higher*
  ceiling, and the idle "no cooling" state 0 maps to the GPU's floor. The framework contract is
  `cur_state 0 = no cooling, max_state = deepest`, so as shipped the governor would raise the cap
  when it tries to cool. Fix: index the ladder inverted (`s → freq[len-1-s]`), and hold the PM QoS
  request only while `cur_state > 0` (death-2 reason: `docs/platform/mali-kbase.md` §8c).
- **Not yet measured:** that the cap reaches silicon. `/sys/class/devfreq/CIXH5000:00` exposes
  `cur_freq`/`max_freq` (not `*_frequency`); it read 72 MHz throughout because `clpeak -g` put no
  work on the GPU in that invocation. Needs a verified-load run (device named in clpeak output +
  nonzero `trans_stat` delta) with a state held.
- **Three revisions of this module are in play — know which one you are reading**
  (`cat /sys/module/tzgt_shim/srcversion` vs `modinfo -F srcversion <ko>`):
  | which | srcversion | md5 | notes |
  |---|---|---|---|
  | loaded | `564943AB966671B5E3BC95E` | — | logs `trips 98000/85000` ⇒ built before the units fix |
  | prior on-disk | `5534A09FDA873419B5DAEB2` | `e305c611…` | Dec 21 19:44, never loaded |
  | **fixed build** | `2C5838B68CC37DF8680FA1D` | `f1f47ade…` | Dec 21 20:52, ladder fix; not loaded |
- **The board source *did* match this repo** (apart from my fix): `diff <(tr -d '\r' <
  tzgt_shim.c.pre-ladder-fix.bak) <(tr -d '\r' < tzgt_shim.c)` = 11 lines, all of them the ladder
  change. An earlier draft of this bullet claimed the trees differed because `grep cap_khz` found
  nothing — that was a `head -6` truncating the grep, and the claim was wrong. Removed.
- **Build warning to keep watching:** `the compiler differs from the one used to build the kernel`
  (module: Debian gcc 12.2.0-14+deb12u1; kernel: aarch64-none-linux-gnu-gcc 12.3.1 Arm 12.3.Rel1).
  `vermagic` still matches (`6.6.10-cix-build-generic SMP preempt mod_unload modversions aarch64`),
  so it loads in principle; a module touching PM QoS wants the vendor toolchain if ever in doubt.
- **This module once held `act_lock` across a call that runs the thermal governor, and deadlocked itself; v2.6 does not.** With `defer_actuation=N` and **`mali_kbase` not loaded at all** (21:45 UTC): `tzgt_arm_polling()` held `act_lock` across `thermal_zone_device_enable()` -> `__thermal_zone_device_update()` -> `step_wise_throttle` -> `thermal_cdev_update` -> this module's `set_cur_state`, which takes `act_lock`. Same task, non-recursive mutex - the arm worker owned `act_lock` forever and every later governor call blocked behind it (`evidence/mali/ctlB-hang-20261221.txt`). The 21:00/21:13 hangs I attributed to a kbase probe deadlock were this, with `insmod mali_kbase` as the victim waiting behind it. Two traps that produced the wrong reading are recorded in that evidence file: my stacks were `head -4` truncated, and on this build a `mutex_lock` site appears as the caller's own frame. v2.6 also stops advertising a cooling device that cannot act: it registers from a retry work item once `CIXH5000:00` and its OPP ladder resolve. Ruled out by measurement or by source, not by guesswork: userspace polling (`msr1-gpu-thermal-monitor` verified `inactive` in both hangs), the OF-node wait (6.6 `thermal_of_cooling_device_register()` is a passthrough), a `device_lock` self-deadlock (`drivers/base/power/qos.c` never takes `device_lock`), the CIX kernel patch kit (mailbox/ACPI-property/SCMI/clk only - no thermal, devfreq, OPP or QoS file), and every mainline thermal-core lock inversion (`thermal_list_lock`/`tz->lock`/`cdev->lock` order is consistent; `device_register` completes before any cooling op).
- Bring-up discipline for those experiments: `systemctl disable` both `msr1-*` units (`mask` fails —
  they are real files, not symlinks), reboot, `insmod` shim, verify the `tzgt` zone, `insmod` kbase
  with `msr1-gpu-thermal-monitor` **stopped**, verify `/dev/mali0`. Never `rmmod`.
  `insmod tzgt_shim.ko freqs=72000000,216000000,350000000,600000000,800000000,1000000000`
  → `insmod "$(find /lib/modules/$(uname -r) -name mali_kbase.ko | head -1)"` →
  `echo 86050 > /sys/class/thermal/thermal_zoneN/emul_temp` (m°C; 86.05 °C, i.e.
  just over the 85.05 °C passive trip) → require `cooling_deviceN/cur_state` to
  rise **and** `/sys/class/devfreq/CIXH5000:00/max_freq` to fall below
  1000000000 → then `echo 0 > .../emul_temp` and require both to return.
  Locate both by `cat type` (`tzgt`, `tzgt-gpu`); the numbers are dynamic.

# Why this exists (one paragraph)

The Q3 DSDT binds the GPU to thermal zone name `"tzgt"`; Linux registers every
AML thermal zone with type `acpitz`, so `mali_kbase`'s
`thermal_zone_get_zone_by_name("tzgt")` returns -ENODEV → power-model recalc
-517 → IPA init fails → with the (default-on) sky1 power model, a NULL deref in
`kbase_get_real_power_locked` panics the board. The sensor, trips, and ACPI
plumbing are all fine (`thermal_zone4` = `\_SB_.TZGT`, live, 85/98 °C trips);
only the NAME is unresolvable. This shim registers a zone named exactly `tzgt`
backed by the same `_TMP`, so the vendor driver works unmodified. Full analysis:
docs/platform/mali-kbase.md §2.3; vendor asks: docs/platform/upstream-cix-mali.md
defect (a).
