// SPDX-License-Identifier: GPL-2.0
/*
 * msr1-scmi-perfctl - expose the CIX Sky1 SCMI PERFORMANCE domains as writable sysfs
 * attributes, so the firmware's own ladder can be driven and measured from userspace.
 *
 * Why this exists
 * ---------------
 * The MS-R1 (CIX P1) reaches CPU/GPU/NPU/DDR-fabric clocks only through SCMI performance
 * domains: the device tree has no MMIO clock controller for them (every CPU clock is
 * `clocks = <&scmi_dvfs N>`, phandle of firmware/scmi/protocol@13), so the clock tree in
 * /sys/kernel/debug/clk is an SCMI mirror and writes to it are ignored.
 *
 * The shipped scmi-cpufreq driver cannot register on this kernel at all (`dev->fwnode` is
 * NULL for every cpu device on 6.6.10, so the vendor `scmi_dev_domain_id()` returns
 * -EINVAL and cpufreq dies with -ENODEV), which leaves no userspace path to a frequency
 * knob: no /sys/.../cpufreq/, and anything that expects cpufreq (cpupower, s-tui,
 * lscpu's MHz column) sees nothing.
 *
 * This driver does the minimum honest thing: bind to the PERF protocol under its own
 * device name, mirror every domain under /sys/kernel/msr1_perf/, and let the caller issue
 * the same PERF_LEVEL_SET the vendor intends. It translates nothing and asserts nothing:
 * `level` is the raw SCMI performance level, `freq_hz` is what the firmware reports for
 * the domain, and the ground truth is measured outside the kernel by a board-side
 * probe (`bench/msr1-perfctl.sh`, installed on the board as
 * `/usr/local/bin/msr1-perfctl.sh`). What that probe does, since this comment once described
 * neither its path nor its mechanism: its `clock` verb pins one core with `taskset` and divides
 * `cycles` by `task-clock` measured with `perf` over a one-second `md5sum /dev/zero` window - no
 * helper binary is involved, and no `bench/cpuclock` exists or existed. It is invoked by hand and
 * from `msr1-guard.sh`'s revert path (`PERFCTL=/usr/local/bin/msr1-perfctl.sh`); there is no
 * `msr1-perfctl.service`.
 *
 * Safety: PERF_LEVEL_SET is accepted by the PM firmware on every domain (attributes
 * set_perf=1). A level the firmware cannot realise is refused by it, not by this driver.
 * Writes take effect immediately and persist until the next write or reboot.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/err.h>
#include <linux/kobject.h>
#include <linux/module.h>
#include <linux/scmi_protocol.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/sysfs.h>

#include <linux/scmi_protocol.h>

static const struct scmi_perf_proto_ops *perf_ops;
static struct scmi_protocol_handle *ph;

static struct kobject *perfctl_kobj;

struct perfctl_domain {
	struct kobject kobj;
	u32 id;
	char name[SCMI_MAX_STR_SIZE];
};

#define to_perfctl_domain(k) container_of(k, struct perfctl_domain, kobj)

static struct perfctl_domain *domains;
static int ndomains;

static ssize_t name_show(struct kobject *kobj, struct kobj_attribute *attr, char *buf)
{
	return sysfs_emit(buf, "%s\n", to_perfctl_domain(kobj)->name);
}

static ssize_t id_show(struct kobject *kobj, struct kobj_attribute *attr, char *buf)
{
	return sysfs_emit(buf, "%u\n", to_perfctl_domain(kobj)->id);
}

/*
 * Raw SCMI performance level as the firmware reports it. Units are per-domain: on the
 * MS-R1 the big domains report ~3.1505 levels/MHz and the LITTLE domain ~1.24 levels/MHz,
 * so do not assume "level == MHz" - cross-check against freq_hz, or measure.
 */
static ssize_t level_show(struct kobject *kobj, struct kobj_attribute *attr, char *buf)
{
	struct perfctl_domain *d = to_perfctl_domain(kobj);
	u32 level = 0;
	int ret;

	ret = perf_ops->level_get(ph, d->id, &level, true);
	if (ret)
		return ret;

	return sysfs_emit(buf, "%u\n", level);
}

static ssize_t level_store(struct kobject *kobj, struct kobj_attribute *attr,
			   const char *buf, size_t count)
{
	struct perfctl_domain *d = to_perfctl_domain(kobj);
	unsigned long level;
	int ret;

	if (kstrtoul(buf, 0, &level))
		return -EINVAL;

	ret = perf_ops->level_set(ph, d->id, (u32)level, true);
	if (ret) {
		pr_info("dom %u (%s): level_set(%lu) refused by firmware: %d\n",
			d->id, d->name, level, ret);
		return ret;
	}

	pr_info("dom %u (%s): level_set(%lu) accepted\n", d->id, d->name, level);
	return count;
}

/*
 * The firmware's own answer for the domain rate. Informational: it is the SCMI-reported
 * value, not a measurement. bench/cpuclock.c measures the core clock independently.
 */
static ssize_t freq_hz_show(struct kobject *kobj, struct kobj_attribute *attr, char *buf)
{
	struct perfctl_domain *d = to_perfctl_domain(kobj);
	unsigned long rate = 0;
	int ret;

	ret = perf_ops->freq_get(ph, d->id, &rate, true);
	if (ret)
		return ret;

	return sysfs_emit(buf, "%lu\n", rate);
}

/*
 * Direct frequency request (PERF_LEVEL_SET with the firmware's own rate translation).
 * Kept separate from `level` so a rate probe never overwrites a known-good raw level.
 */
static ssize_t freq_hz_store(struct kobject *kobj, struct kobj_attribute *attr,
			     const char *buf, size_t count)
{
	struct perfctl_domain *d = to_perfctl_domain(kobj);
	unsigned long rate;
	int ret;

	if (kstrtoul(buf, 0, &rate))
		return -EINVAL;

	ret = perf_ops->freq_set(ph, d->id, rate, true);
	if (ret) {
		pr_info("dom %u (%s): freq_set(%lu Hz) refused by firmware: %d\n",
			d->id, d->name, rate, ret);
		return ret;
	}

	pr_info("dom %u (%s): freq_set(%lu Hz) accepted\n", d->id, d->name, rate);
	return count;
}

static struct kobj_attribute name_attr = __ATTR_RO(name);
static struct kobj_attribute id_attr = __ATTR_RO(id);
static struct kobj_attribute level_attr = __ATTR_RW(level);
static struct kobj_attribute freq_attr = __ATTR(freq_hz, 0644, freq_hz_show, freq_hz_store);

static struct attribute *dom_attrs[] = {
	&name_attr.attr,
	&id_attr.attr,
	&level_attr.attr,
	&freq_attr.attr,
	NULL,
};
ATTRIBUTE_GROUPS(dom);

static void perfctl_release(struct kobject *kobj)
{
}

static const struct kobj_type dom_ktype = {
	.sysfs_ops	= &kobj_sysfs_ops,
	.default_groups	= dom_groups,
	.release	= perfctl_release,
};

static int perfctl_create(void)
{
	int i, ret;

	ndomains = perf_ops->num_domains_get(ph);
	if (ndomains <= 0)
		return ndomains ? : -ENODEV;

	domains = kcalloc(ndomains, sizeof(*domains), GFP_KERNEL);
	if (!domains)
		return -ENOMEM;

	perfctl_kobj = kobject_create_and_add("msr1_perf", kernel_kobj);
	if (!perfctl_kobj)
		return -ENOMEM;

	for (i = 0; i < ndomains; i++) {
		const struct scmi_perf_domain_info *info = perf_ops->info_get(ph, i);
		struct kobject *k = &domains[i].kobj;

		domains[i].id = i;
		strscpy(domains[i].name, info && info->name[0] ? info->name : "unknown",
			sizeof(domains[i].name));

		k->parent = perfctl_kobj;
		k->ktype = &dom_ktype;

		ret = kobject_init_and_add(k, &dom_ktype, perfctl_kobj, "dom%02d", i);
		if (ret) {
			pr_err("dom%d: kobject_init_and_add failed %d\n", i, ret);
			/* unwind what exists; kobject_put on the rest of the array is safe
			 * only for those already added, so stop and let remove() free them */
			ndomains = i;
			return ret;
		}

		pr_info("dom %2d %-14s set_perf=%d level=%s freq=%s\n", i,
			domains[i].name, info ? info->set_perf : 0,
			"rw", "rw");
	}

	pr_info("exposed %d domains under /sys/kernel/msr1_perf/\n", ndomains);
	return 0;
}

static void perfctl_destroy(void)
{
	int i;

	for (i = 0; i < ndomains; i++)
		kobject_put(&domains[i].kobj);
	kobject_put(perfctl_kobj);
	perfctl_kobj = NULL;
	ndomains = 0;
	kfree(domains);
	domains = NULL;
}

static int perfctl_probe(struct scmi_device *sdev)
{
	const struct scmi_handle *handle = sdev->handle;
	int ret;

	if (!handle)
		return -ENODEV;

	perf_ops = handle->devm_protocol_get(sdev, SCMI_PROTOCOL_PERF, &ph);
	if (IS_ERR(perf_ops)) {
		pr_err("devm_protocol_get(PERF) failed %ld\n", PTR_ERR(perf_ops));
		return PTR_ERR(perf_ops);
	}

	ret = perfctl_create();
	if (ret)
		return ret;

	return 0;
}

static void perfctl_remove(struct scmi_device *sdev)
{
	perfctl_destroy();
}

/*
 * (protocol, name) must be unique across scmi drivers: scmi_protocol_device_request()
 * (drivers/firmware/arm_scmi/bus.c) answers -EINVAL for a pair another driver already
 * requested, so this cannot reuse "cpufreq" or "msr1-probe".
 */
static const struct scmi_device_id perfctl_id_table[] = {
	{ SCMI_PROTOCOL_PERF, "msr1-perfctl" },
	{ },
};
MODULE_DEVICE_TABLE(scmi, perfctl_id_table);

static struct scmi_driver perfctl_driver = {
	.name		= "msr1-scmi-perfctl",
	.probe		= perfctl_probe,
	.remove		= perfctl_remove,
	.id_table	= perfctl_id_table,
};
module_scmi_driver(perfctl_driver);

MODULE_AUTHOR("lead <lead@ms-r1>");
MODULE_DESCRIPTION("SCMI performance-domain control surface for the CIX P1 (Sky1) / Minisforum MS-R1");
MODULE_LICENSE("GPL");
