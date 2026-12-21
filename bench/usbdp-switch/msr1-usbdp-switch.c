/* SPDX-License-Identifier: GPL-2.0
 *
 * msr1-usbdp-switch - supply the USB role switch that MS-R1 2026Q3 ACPI does not
 * bind to the RT5453H Type-C PD controller.
 *
 * Why this exists (measured on r1, firmware bios_date 11/17/2026):
 *   SSDT1, \_SB.I2C7.PD00 (_HID "CIXH200D") _DSD "usbc_con0" -> UC00
 *     UC00: data-role "host", power-role "source", try-power-role "source"
 *     UC00 port@0 / endpoint@0 -> remote-endpoint = \_SB.SUB0.CUB0 port@0 endpoint@0
 *   "usb-role-switch" is declared only on CUB0 (the cdnsp/xHCI host controller).
 *   Nothing links the connector to the DP PHY (CIXH2033) or to any switch provider.
 *   Consequence at boot, for both ports:
 *     rts5453h i2c-CIXH200D:0N: USB role switch handle is error.
 *     rts5453h i2c-CIXH200D:0N: No switch control for port
 *
 * This module registers a usb_role_switch whose owning device is the PD I2C client
 * itself, so that the driver's own-role-switch lookup resolves. The role callback
 * only records what the PD driver asks for; it deliberately does not touch the
 * DP PHY mux, so the first question this answers is simply "does the probe path
 * then succeed", with no other variable changed.
 *
 * Load order matters: insert this BEFORE rebinding rts5453h.
 *   insmod msr1-usbdp-switch.ko
 *   echo i2c-CIXH200D:00 > /sys/bus/i2c/drivers/rts5453h/unbind
 *   echo i2c-CIXH200D:00 > /sys/bus/i2c/drivers/rts5453h/bind
 * Revert: rmmod msr1-usbdp-switch (then rebind again if the driver is loaded).
 */

#define pr_fmt(fmt) "msr1-usbdp-switch: " fmt

#include <linux/module.h>
#include <linux/device.h>
#include <linux/bus.h>
#include <linux/i2c.h>
#include <linux/usb/role.h>

struct port_ctx {
	struct device *dev;
	struct usb_role_switch *sw;
	char name[32];
	enum usb_role last;
};

static struct port_ctx ports[2];

static const char *role_str(enum usb_role r)
{
	switch (r) {
	case USB_ROLE_NONE:
		return "none";
	case USB_ROLE_HOST:
		return "host";
	case USB_ROLE_DEVICE:
		return "device";
	default:
		return "?";
	}
}

static int port_set_role(struct usb_role_switch *sw, enum usb_role role)
{
	struct port_ctx *ctx = usb_role_switch_get_drvdata(sw);

	if (!ctx)
		return 0;

	ctx->last = role;
	pr_info("%s: set role %s\n", ctx->name, role_str(role));
	return 0;
}

static enum usb_role port_get_role(struct usb_role_switch *sw)
{
	struct port_ctx *ctx = usb_role_switch_get_drvdata(sw);

	return ctx ? ctx->last : USB_ROLE_NONE;
}

static int __init msr1_usbdp_switch_init(void)
{
	static const char *const clients[2] = { "i2c-CIXH200D:00", "i2c-CIXH200D:01" };
	int i, registered = 0;

	for (i = 0; i < 2; i++) {
		struct usb_role_switch_desc desc = { 0 };
		struct port_ctx *ctx = &ports[i];
		struct device *dev;

		dev = bus_find_device_by_name(&i2c_bus_type, NULL, clients[i]);
		if (!dev) {
			pr_info("%s: not present, skipping\n", clients[i]);
			continue;
		}

		ctx->dev = dev;
		scnprintf(ctx->name, sizeof(ctx->name), "%s", clients[i]);
		ctx->last = USB_ROLE_NONE;

		desc.set = port_set_role;
		desc.get = port_get_role;
		desc.driver_data = ctx;
		desc.name = ctx->name;
		/* The PD driver is the only consumer and does its own notification. */
		desc.no_notif = true;

		ctx->sw = usb_role_switch_register(dev, &desc);
		if (IS_ERR(ctx->sw)) {
			pr_err("%s: register failed %ld\n", clients[i], PTR_ERR(ctx->sw));
			put_device(dev);
			ctx->dev = NULL;
			continue;
		}

		pr_info("%s: role switch registered on fwnode %pfwP\n",
			clients[i], dev->fwnode);
		registered++;
	}

	if (!registered) {
		pr_err("no port registered; PD client devices absent?\n");
		return -ENODEV;
	}

	pr_info("%d switch(es) registered; rebind rts5453h to retry probe\n", registered);
	return 0;
}

static void __exit msr1_usbdp_switch_exit(void)
{
	int i;

	for (i = 0; i < 2; i++) {
		struct port_ctx *ctx = &ports[i];

		if (!ctx->dev)
			continue;
		if (!IS_ERR_OR_NULL(ctx->sw))
			usb_role_switch_unregister(ctx->sw);
		put_device(ctx->dev);
		ctx->dev = NULL;
		ctx->sw = NULL;
	}
	pr_info("unregistered\n");
}

module_init(msr1_usbdp_switch_init);
module_exit(msr1_usbdp_switch_exit);

MODULE_DESCRIPTION("MS-R1: supply the role switch that 2026Q3 ACPI leaves unbound for the RT5453H PD controller");
MODULE_LICENSE("GPL");
