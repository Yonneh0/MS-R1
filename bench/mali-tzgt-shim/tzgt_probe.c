// SPDX-License-Identifier: GPL-2.0
/*
 * tzgt_probe - diagnostic: what does thermal_zone_get_zone_by_name() return?
 *
 * Prints, per candidate name: the raw pointer, IS_ERR/PTR_ERR (so ERR_PTR
 * semantics are visible), or the real-zone pointer. Returns an error from
 * init so the module auto-unloads immediately after printing. Read-only:
 * registers nothing, modifies nothing.
 */
#include <linux/module.h>
#include <linux/thermal.h>

static const char *const names[] = {
	"tzgt", "TZGT", "acpitz", "thermal_zone4", "nope123", "",
};

static int __init tzgt_probe_init(void)
{
	unsigned int i;

	pr_info("tzgt_probe: lookup semantics test, %zu candidates\n",
		ARRAY_SIZE(names));
	for (i = 0; i < ARRAY_SIZE(names); i++) {
		struct thermal_zone_device *tzd;

		tzd = thermal_zone_get_zone_by_name(names[i]);
		if (IS_ERR(tzd))
			pr_info("tzgt_probe: \"%s\" -> ERR_PTR %px (PTR_ERR=%ld)\n",
				names[i], tzd, PTR_ERR(tzd));
		else if (tzd)
			pr_info("tzgt_probe: \"%s\" -> REAL ZONE %px\n", names[i], tzd);
		else
			pr_info("tzgt_probe: \"%s\" -> NULL\n", names[i]);
	}
	pr_info("tzgt_probe: done, unloading\n");
	return -EINVAL; /* force auto-unload */
}

module_init(tzgt_probe_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("diagnostic: thermal_zone_get_zone_by_name return semantics");