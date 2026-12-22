// SPDX-License-Identifier: GPL-2.0
/*
 * msr1-scmi-probe - read-only diagnostics for CPU performance domains on the
 * CIX P1 (Sky1) in the Minisforum MS-R1.
 *
 * Why this exists
 * ---------------
 * The shipped kernel boots with no cpufreq at all:
 *
 *   scmi-perf-domain scmi_dev.7: Initialized 12 performance domains
 *   cpu cpu0..cpu11: failed to get sharing cpumask
 *   cpufreq: cpufreq_register_driver: No CPU initialized for driver scmi
 *   scmi-cpufreq scmi_dev.9: scmi_cpufreq_probe: registering cpufreq failed, err: -19
 *
 * Every CPU dies inside scmi_cpufreq_init() -> scmi_get_sharing_cpus() ->
 * perf_ops->device_domain_id(), i.e. before the OPP ladder is even consulted.
 * This module answers, from the running system, the four questions that decide
 * what has to be fixed:
 *
 *   1. what does each cpu device actually carry (of_node? fwnode?), and does the
 *      fwnode-property lookup the vendor driver uses resolve, versus the plain
 *      OF phandle lookup of the very same property?
 *   2. how many performance levels does the PM firmware publish per domain, and
 *      what are the current level / frequency / limits?
 *   3. what ladder does the SCMI PERF protocol hand to a CPU device when asked
 *      to add its OPPs (the table cpufreq would have used)?
 *   4. does the CIX SIP call the vendor's CONFIG_DVFS_BOARD_CHECK gate uses
 *      answer anything on this board?
 *
 * It writes nothing: no level_set, no limits_set, no clock writes. It binds to
 * the SCMI PERF "cpufreq" device (which scmi-cpufreq failed and left unbound)
 * purely to obtain a protocol handle, and it removes any OPPs it adds.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/device.h>
#include <linux/property.h>
#include <linux/cpu.h>
#include <linux/pm_opp.h>
#include <linux/of.h>
#include <linux/arm-smccc.h>
#include <linux/scmi_protocol.h>

/* drivers/cpufreq/scmi-cpufreq.c: the SMC CIX gates CPU DVFS behind (CONFIG_DVFS_BOARD_CHECK) */
#define CIX_SIP_CPUFREQ_SUPPORT		0xc200000d

static const struct scmi_perf_proto_ops *perf_ops;
static struct scmi_protocol_handle *ph;

static void probe_sip(void)
{
	struct arm_smccc_res res;

	arm_smccc_smc(CIX_SIP_CPUFREQ_SUPPORT, 0, 0, 0, 0, 0, 0, 0, &res);
	pr_info("SIP 0x%x -> a0=%lu a1=%lu a2=%lu a3=%lu\n", CIX_SIP_CPUFREQ_SUPPORT,
		res.a0, res.a1, res.a2, res.a3);
	if (res.a0 == SMCCC_RET_NOT_SUPPORTED)
		pr_info("SIP not implemented by this firmware\n");
}

static void probe_domains(void)
{
	int n, i;

	n = perf_ops->num_domains_get(ph);
	pr_info("perf domains=%d power_scale=%d\n", n, perf_ops->power_scale_get(ph));
	if (n <= 0)
		return;

	for (i = 0; i < n; i++) {
		const struct scmi_perf_domain_info *info = perf_ops->info_get(ph, i);
		u32 max_perf = U32_MAX, min_perf = U32_MAX, level = U32_MAX;
		unsigned long rate = 0;
		int r_lim, r_lvl, r_frq;

		r_lim = perf_ops->limits_get(ph, i, &max_perf, &min_perf);
		r_lvl = perf_ops->level_get(ph, i, &level, false);
		r_frq = perf_ops->freq_get(ph, i, &rate, false);

		pr_info("dom %2d name=%-14s set_perf=%d | limits r=%d max=%u min=%u | level r=%d val=%u | freq r=%d val=%lu Hz\n",
			i, info ? info->name : "?", info ? info->set_perf : 0,
			r_lim, max_perf, min_perf, r_lvl, level, r_frq, rate);
	}
}

static void dump_opp_table(struct device *dev)
{
	unsigned long freq = 1;
	int n;

	n = perf_ops->device_opps_add(ph, dev);
	pr_info("device_opps_add(dev=%s) = %d\n", dev_name(dev), n);

	n = dev_pm_opp_get_opp_count(dev);
	pr_info("%s: opp_count=%d\n", dev_name(dev), n);

	while (n > 0) {
		struct dev_pm_opp *opp;

		opp = dev_pm_opp_find_freq_ceil(dev, &freq);
		if (IS_ERR(opp))
			break;
		pr_info("  opp %lu Hz  %lu uV  %lu uW\n", freq,
			dev_pm_opp_get_voltage(opp), dev_pm_opp_get_power(opp));
		dev_pm_opp_put(opp);
		freq++;
	}

	dev_pm_opp_remove_all_dynamic(dev);
}

static void probe_cpus(void)
{
	int cpu;

	for_each_online_cpu(cpu) {
		struct device *dev = get_cpu_device(cpu);
		struct device_node *np;
		struct fwnode_reference_args fwnode_args;
		struct of_phandle_args of_args;
		int r_fwnode = -EIO, r_of = -EIO;
		int domain;

		if (!dev) {
			pr_info("cpu%d: no cpu device\n", cpu);
			continue;
		}

		np = of_node_get(dev->of_node);

		if (dev->fwnode)
			r_fwnode = fwnode_property_get_reference_args(dev->fwnode, "clocks",
								      "#clock-cells", 1, 0,
								      &fwnode_args);
		if (np)
			r_of = of_parse_phandle_with_args(np, "clocks", "#clock-cells", 0,
							  &of_args);

		domain = perf_ops->device_domain_id(dev);

		pr_info("cpu%-2d fwnode=%px r_fwnode=%d | of_node=%px r_of=%d | device_domain_id=%d | node=%s\n",
			cpu, (void *)dev->fwnode, r_fwnode, (void *)np, r_of, domain,
			np ? np->full_name : "-");
		if (!r_of)
			pr_info("      of clocks -> args[0]=%u\n", of_args.args[0]);
		of_node_put(np);
	}

	{
		struct device *dev0 = get_cpu_device(0);

		if (dev0)
			dump_opp_table(dev0);
	}
}

static int msr1_scmi_probe_probe(struct scmi_device *sdev)
{
	const struct scmi_handle *handle = sdev->handle;

	if (!handle)
		return -ENODEV;

	perf_ops = handle->devm_protocol_get(sdev, SCMI_PROTOCOL_PERF, &ph);
	if (IS_ERR(perf_ops)) {
		pr_err("devm_protocol_get(PERF) failed %ld\n", PTR_ERR(perf_ops));
		return PTR_ERR(perf_ops);
	}

	pr_info("=== bound to %s, probing ===\n", dev_name(&sdev->dev));
	probe_domains();
	probe_cpus();
	probe_sip();
	pr_info("=== done ===\n");

	/* keep the module loaded so the handle stays valid; nothing to tear down */
	return 0;
}

static const struct scmi_device_id id_table[] = {
	/*
	 * The name must be unique: scmi_protocol_device_request()
	 * (drivers/firmware/arm_scmi/bus.c:86) returns -EINVAL for any
	 * (protocol, name) pair another driver already requested, so borrowing
	 * scmi-cpufreq's "cpufreq" makes insmod fail with EINVAL. Requesting our
	 * own name makes the SCMI core create a fresh PERF device for us and bind
	 * this driver to it.
	 */
	{ SCMI_PROTOCOL_PERF, "msr1-probe" },
	{ },
};
MODULE_DEVICE_TABLE(scmi, id_table);

static struct scmi_driver msr1_scmi_probe_driver = {
	.name		= "msr1-scmi-probe",
	.probe		= msr1_scmi_probe_probe,
	.id_table	= id_table,
};
module_scmi_driver(msr1_scmi_probe_driver);

MODULE_AUTHOR("lead <lead@ms-r1>");
MODULE_DESCRIPTION("Read-only CIX Sky1 SCMI performance-domain diagnostics");
MODULE_LICENSE("GPL");
