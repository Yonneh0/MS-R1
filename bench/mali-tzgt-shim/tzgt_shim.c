// SPDX-License-Identifier: GPL-2.0
/*
 * tzgt_shim — close the thermal-zone NAME gap between the Q3 DSDT and mali_kbase.
 *
 * The Q3 firmware publishes the GPU's thermal binding as _DSD { "thermal-zone",
 * "tzgt" } and defines ThermalZone (TZGT) with a live sensor (PMMX.SENG 0x0D),
 * 85 °C passive / 98 °C critical trips, and _PSL { GPU }. Linux registers the
 * zone fine — thermal_zone4, device/path \_SB_.TZGT — but every AML thermal
 * zone carries type "acpitz" (hardcoded by the in-tree ACPI thermal driver,
 * CONFIG_ACPI_THERMAL=y), and mali_kbase resolves its zone with
 * thermal_zone_get_zone_by_name("tzgt"), which compares the zone *type*. The
 * name never matches: -ENODEV → power-model recalc -517 → IPA init fails →
 * (with the sky1 power model on, the shipped default) NULL deref in
 * kbase_get_real_power_locked → panic → dst forced reboot.
 *
 * This module registers one additional thermal zone whose type is exactly
 * "tzgt" and whose get_temp evaluates _TMP on \_SB_.TZGT, so the vendor's
 * existing lookup succeeds unmodified. No trips, no governor, no hwmon entry,
 * no polling: mali pulls the temperature on demand, exactly as it would with
 * a correctly-named vendor zone.
 *
 * Safety property: init REFUSES to keep the zone registered unless a full
 * end-to-end read succeeds (lookup + _TMP evaluation + sanity bounds). A zone
 * that exists but reads -EIO would send mali's power-model recalculation down
 * the same failed-init path that crashes the board, so a failed self-test
 * unregisters and fails the load instead.
 *
 * Unload order matters: rmmod mali_kbase BEFORE rmmod tzgt_shim — mali holds
 * a pointer to this zone; unregistering underneath it is a use-after-free.
 *
 * Evidence, procedure, and the vendor report: docs/platform/mali-kbase.md
 * (canonical) and docs/platform/upstream-cix-mali.md. Task-4.
 * Build/run recipe: bench/mali-tzgt-shim/README.md.
 */

#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/thermal.h>
#include <linux/acpi.h>

#define pr_fmt(fmt) "tzgt_shim: " fmt

/* The Q3 namespace carries the zone as \_SB_.TZGT (sysfs device/path confirms;
 * the DSDT's own references print as \_SB_.DPRG.DPWR). Try that spelling
 * first, then the bare _SB one, then root — whichever resolves wins. */
static const char *const tzgt_paths[] = {
	"\\_SB_.TZGT",
	"\\_SB.TZGT",
	"\\TZGT",
};

static acpi_handle tzgt_handle;
static bool tzgt_handle_ok;
static const char *tzgt_resolved_path;

/* No governor, no hwmon aux device: the zone exists for name resolution and
 * on-demand temperature only. Keeps hwmon numbering and the governor space
 * untouched. */
static struct thermal_zone_params tzgt_tzp = {
	.no_hwmon = true,
};

static struct thermal_zone_device *tzgt_zone;

/* _TMP returns deci-Kelvin on this platform (the DSDT converts via C2DK);
 * the thermal core speaks millidegrees Celsius. The AML returns Ones when
 * PMMX.SENG reports STAT != 0, which lands outside these bounds and is
 * rejected rather than passed on as a temperature. */
#define TZGT_DECIK_MIN 2000	/* -73.15 °C */
#define TZGT_DECIK_MAX 6000	/* 326.85 °C */

static int tzgt_get_temp(struct thermal_zone_device *tz, int *temp)
{
	unsigned long long deci_k;
	acpi_status st;

	if (!tzgt_handle_ok)
		return -ENODEV;

	st = acpi_evaluate_integer(tzgt_handle, "_TMP", NULL, &deci_k);
	if (ACPI_FAILURE(st))
		return -EIO;

	if (deci_k < TZGT_DECIK_MIN || deci_k > TZGT_DECIK_MAX)
		return -EIO;

	*temp = (int)(deci_k * 100 - 273150);
	return 0;
}

static const struct thermal_zone_device_ops tzgt_ops = {
	.get_temp = tzgt_get_temp,
};

static void tzgt_shim_teardown(void)
{
	if (tzgt_zone) {
		thermal_zone_device_unregister(tzgt_zone);
		tzgt_zone = NULL;
	}
	tzgt_handle_ok = false;
}

static int __init tzgt_shim_init(void)
{
	unsigned int i;
	int probe;
	acpi_status st = AE_ERROR;
	int ret;

	for (i = 0; i < ARRAY_SIZE(tzgt_paths); i++) {
		st = acpi_get_handle(NULL, tzgt_paths[i], &tzgt_handle);
		if (!ACPI_FAILURE(st)) {
			tzgt_resolved_path = tzgt_paths[i];
			break;
		}
	}
	if (ACPI_FAILURE(st)) {
		pr_err("no ACPI object at");
		for (i = 0; i < ARRAY_SIZE(tzgt_paths); i++)
			pr_cont(" %s", tzgt_paths[i]);
		pr_cont("\n");
		return -ENODEV;
	}
	tzgt_handle_ok = true;

	if (thermal_zone_get_zone_by_name("tzgt")) {
		pr_err("a zone named 'tzgt' already exists - refusing to double-register\n");
		tzgt_handle_ok = false;
		return -EEXIST;
	}

	tzgt_zone = thermal_tripless_zone_device_register("tzgt", NULL, &tzgt_ops,
							  &tzgt_tzp);
	if (IS_ERR(tzgt_zone)) {
		pr_err("thermal_tripless_zone_device_register failed: %pe\n", tzgt_zone);
		tzgt_handle_ok = false;
		return PTR_ERR(tzgt_zone);
	}

	/* Self-test 1: the vendor's own lookup must now resolve. */
	if (!thermal_zone_get_zone_by_name("tzgt")) {
		pr_err("registered but 'tzgt' lookup still fails - unregistering\n");
		tzgt_shim_teardown();
		return -EINVAL;
	}

	/* Self-test 2: the full path (AML _TMP → deci-K → m°C) must read once.
	 * A zone that cannot read would fail mali's power-model recalculation
	 * the same way the missing name does - do not leave that armed. */
	ret = thermal_zone_get_temp(tzgt_zone, &probe);
	if (ret) {
		pr_err("first _TMP read failed (%d) - unregistering rather than leaving a zone that would fail mali's power-model recalc\n",
		       ret);
		tzgt_shim_teardown();
		return ret;
	}

	pr_info("zone 'tzgt' up via %s: _TMP reads %d mdegC; thermal_zone_get_zone_by_name(\"tzgt\") resolves\n",
		tzgt_resolved_path, probe);
	return 0;
}

static void __exit tzgt_shim_exit(void)
{
	tzgt_shim_teardown();
}

module_init(tzgt_shim_init);
module_exit(tzgt_shim_exit);

MODULE_LICENSE("GPL"); /* required: every symbol used is EXPORT_SYMBOL_GPL */
MODULE_AUTHOR("MS-R1 campaign");
MODULE_DESCRIPTION("ACPI-backed thermal zone named 'tzgt' (\\_SB_.TZGT _TMP) so mali_kbase's by-name lookup resolves");
MODULE_VERSION("1.0");