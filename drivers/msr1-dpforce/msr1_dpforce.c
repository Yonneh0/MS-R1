// SPDX-License-Identifier: GPL-2.0
/*
 * msr1_dpforce - give the display DP TX a PHY mode, from the consumer side.
 *
 * STATUS: DIAGNOSTIC ONLY - not part of the MS-R1 boot configuration, and the
 * service is disabled.  See the MEASURED paragraph below before believing this
 * was ever what made video work.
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
 *     (RT5453 at i2c-7 0x30/0x31) and they drive 9030000 / 90a0000.  9110000
 *     serves the full-size HDMI socket, which has no typec port, so nothing
 *     drives it and attrs.mode stays whatever default_conf left.
 *
 * MEASURED, A/B on one build (this service enabled vs "systemctl disable --now"
 * + rmmod + reboot): the gate is real but NOT fatal.  With the module absent,
 * 141b4000.dp logs 8x "mode is not PHY_MODE_DP" then "Wait too long for phy
 * ready!", and the connector still reaches status=connected, enabled=enabled,
 * 256-byte EDID, 35 modes, with DRM debugfs showing DP-3 -> crtc-0.  The USB-C
 * monitor on DP-2 never logs a mode error and needs nothing here at all.  So
 * this module fixes no video; loaded, its only effect is to silence those lines
 * and to take that socket's USB3 away while the write stands.
 *
 * The residual "Wait too long for phy ready!" on the HDMI port is a tree defect,
 * not something to paper over here: the clean change is dropping "mode-switch"
 * from the board's usb-phy@9110000 node so probe applies default_conf itself
 * (:1595).  Nothing drives that mux, so nothing is lost.  Verify with
 *   dmesg | grep -ac "Wait too long"        (expect 0)
 * and that /sys/class/drm/card3-DP-3/status and .../modes are unchanged.
 *
 * phy_set_mode() cannot be used as the clean path: cix_dp_phy_ops (:1335) has
 * no .set_mode, so it returns -EOPNOTSUPP.  rmmod leaves the field written.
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

/* One entry per DPTX consumer that matched "target" and holds a dp_phy.
 * The sockets are (from the live tree, dp@ nodes and their phys phandles):
 *   DP0  eDP   card2 140f0000  dp@14140000 / 14144000.dp  phys=<none>
 *   DP1        card0 14010000  dp@14060000 / 14064000.dp  phys=0x9f
 *   DP2        card1 14080000  dp@140d0000 / 140d4000.dp  phys=0xa2
 *   DP3 =HDMI card3 14160000  dp@141b0000 / 141b4000.dp  phys=0xa8
 *   DP4        card4 141d0000  dp@14220000 / 14224000.dp  phys=0xab
 * So target="140" selects DP1+DP2, target="141b" selects the HDMI socket.
 * Forcing DP mode on a combo PHY that a RT5453 typec port drives as USB takes
 * that port's USB3 away for as long as the write stands (DP alt-mode is
 * either/or); the typec mux .set callback can write it back at any time.
 */
#define MSR1_MAX 8
struct msr1_hit {
	struct phy *phy;
	struct device *dev;
};
static struct msr1_hit hits[MSR1_MAX];
static int nhits;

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

	if (nhits == MSR1_MAX) {
		phy_put(dev, phy);
		pr_info("msr1_dpforce: %s: hit table full\n", dev_name(dev));
		return 0;
	}
	hits[nhits].phy = phy;
	hits[nhits].dev = get_device(dev);
	nhits++;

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

	return 0;
}

static int __init msr1_dpforce_init(void)
{
	bus_for_each_dev(&platform_bus_type, NULL, NULL, cb);
	if (!nhits)
		pr_info("msr1_dpforce: no 'trilin-dptx-cix' device matching '%s' holds dp_phy\n",
			target);
	return 0;
}

static void __exit msr1_dpforce_exit(void)
{
	int i;

	for (i = 0; i < nhits; i++) {
		pr_info("msr1_dpforce: releasing %s phy, mode left at %d\n",
			dev_name(hits[i].dev), phy_get_mode(hits[i].phy));
		/* this fork declares phy_put(struct device *dev, struct phy *phy) */
		phy_put(hits[i].dev, hits[i].phy);
		put_device(hits[i].dev);
	}
	nhits = 0;
}

module_init(msr1_dpforce_init);
module_exit(msr1_dpforce_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Set PHY_MODE_DP on the CIX display combo-PHY (no typec mux consumer)");
