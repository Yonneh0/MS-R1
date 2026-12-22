// SPDX-License-Identifier: GPL-2.0
/*
 * msr1_dpforce - give the display DP TX a PHY mode, from the consumer side.
 *
 * Why this exists (all line numbers are 6.6.10-cix-build-generic sources on
 * the board at /root/src/linux-cix-6.6, mirrored for the PHY driver at
 * reference/vendor-kernel/drivers_phy_cix_phy-cix-usbdp.c):
 *
 *   - drivers/gpu/drm/cix/dptx/trilin_dptx.c:2864 polls
 *     phy_get_mode(phy->base) == PHY_MODE_DP inside trilin_dp_hpd_event_work_func
 *     and gives up with "Wait too long for phy ready!".  phy->base comes from
 *     devm_phy_optional_get(dev, "dp_phy") (:2485), and include/linux/phy/phy.h
 *     defines phy_get_mode() as "return phy->attrs.mode".
 *   - The only writer of that field for this PHY is usbdp_set_dpphy_mode()
 *     (phy-cix-usbdp.c:830-840), which writes PHY_MODE_DP when udphy->next_mode
 *     is UDPHY_MODE_DP or UDPHY_MODE_DP_USB.
 *   - Probe applies it only when the DT node does NOT declare "mode-switch"
 *     (:1595-1596).  soc@0/usb-phy@9110000 DOES declare mode-switch, so the
 *     write is deferred to usbdp_typec_mux_set() (:857-896), the typec-mux
 *     ".set" callback registered at :912.
 *   - No typec port is bound to that mux: /sys/class/typec has port0/port1
 *     (RT5453 at i2c-7 0x30/0x31) and they drive 9030000 / 90a0000.  9110000 -
 *     the one behind the live display - is never driven, so next_mode stays at
 *     the boot value from default_conf and attrs.mode is never PHY_MODE_DP.
 *
 * phy_set_mode() cannot be used as the clean path: cix_dp_phy_ops has no
 * .set_mode, so it returns -EOPNOTSUPP.  This module therefore performs the
 * same single field write the mux callback would do, on the live consumer's
 * phy, so the failure can be confirmed or rejected without touching the device
 * tree and without a reboot.  rmmod leaves the field written (documented).
 */
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/device.h>
#include <linux/platform_device.h>
#include <linux/phy/phy.h>
#include <linux/string.h>

static char *target = "141b";
module_param(target, charp, 0644);
MODULE_PARM_DESC(target, "substring of the DPTX consumer device name to drive");

static int power;
module_param(power, int, 0644);
MODULE_PARM_DESC(power, "also call phy_power_on() after the mode write");

static struct phy *got_phy;
static struct device *got_dev;

static int cb(struct device *dev, void *data)
{
	struct phy *phy;
	int before, ret;

	if (!dev->driver || strcmp(dev->driver->name, "trilin-dptx-cix"))
		return 0;
	if (!strstr(dev_name(dev), target))
		return 0;

	phy = phy_get(dev, "dp_phy");
	if (IS_ERR(phy)) {
		pr_info("msr1_dpforce: %s phy_get(dp_phy) -> %ld\n",
			dev_name(dev), PTR_ERR(phy));
		return 0;
	}

	got_phy = phy;
	got_dev = get_device(dev);

	before = phy_get_mode(phy);
	pr_info("msr1_dpforce: %s phy=%px mode before=%d want PHY_MODE_DP=%d\n",
		dev_name(dev), phy, before, PHY_MODE_DP);

	/* the write phy-cix-usbdp.c:834 would have made */
	phy->attrs.mode = PHY_MODE_DP;

	pr_info("msr1_dpforce: %s mode after=%d\n",
		dev_name(dev), phy_get_mode(phy));

	if (power) {
		ret = phy_power_on(phy);
		pr_info("msr1_dpforce: %s phy_power_on -> %d\n", dev_name(dev), ret);
	}

	return 1;
}

static int __init msr1_dpforce_init(void)
{
	bus_for_each_dev(&platform_bus_type, NULL, NULL, cb);
	if (!got_phy)
		pr_info("msr1_dpforce: no 'trilin-dptx-cix' device matching '%s' holds dp_phy\n",
			target);
	return 0;
}

static void __exit msr1_dpforce_exit(void)
{
	if (got_phy) {
		pr_info("msr1_dpforce: releasing phy, mode left at %d\n",
			phy_get_mode(got_phy));
		/* this fork declares phy_put(struct device *dev, struct phy *phy) */
		phy_put(got_dev, got_phy);
	}
	if (got_dev)
		put_device(got_dev);
}

module_init(msr1_dpforce_init);
module_exit(msr1_dpforce_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Set PHY_MODE_DP on the CIX display combo-PHY (no typec mux consumer)");
