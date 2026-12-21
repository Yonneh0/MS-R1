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
4. `insmod /root/mali-mod/mali_kbase.ko`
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
- **Blocked:** `dev_pm_opp_get_opp_count(CIXH5000:00)` returns `-ENODEV` even
  with `mali_kbase` loaded, because the GPU's OPP table attaches as
  `genpd:0:CIXH5000:00`. So the ladder must come from `freqs=`, from
  `/sys/class/devfreq/CIXH5000:00/available_frequencies` =
  `72000000 216000000 350000000 600000000 800000000 1000000000`.
- **Deliberately off:** the PM QoS request stays out of the loaded path until the
  2026-12-21 19:24 board death is understood. Record: docs/platform/mali-kbase.md
  §8c. A thermal fix that can brick the board during GPU load is worse than the
  gap it closes.
- **Test that closes it** (needs a reboot — the shim must load before mali):
  `insmod tzgt_shim.ko freqs=72000000,216000000,350000000,600000000,800000000,1000000000`
  → `insmod /root/mali-mod/mali_kbase.ko` →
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
