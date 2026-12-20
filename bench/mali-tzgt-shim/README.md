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
