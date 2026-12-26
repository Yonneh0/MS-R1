// SPDX-License-Identifier: GPL-2.0
/*
 * msr1-fan - kernel thermal cooling device for the MS-R1 (CIX CP8180 "Sky1") fan.
 *
 * WHAT THIS REPLACES
 *   1. tools/msr1-fanctl/msr1-fanctl.sh + .service - a shell loop that polled CPU thermal
 *      zones every POLL seconds, wrote /sys/cix_scmi_fan/mode, read the value back and
 *      re-asserted it, with a 90 s DWELL to stop oscillation. All four of those jobs
 *      (poll, decide, assert, damp) belong to the thermal framework, not to userspace:
 *      the trips and their hysteresis live in DT, the governor (step_wise, the compiled
 *      default) does the ramp, and there is no loop to lose a tick to, to restart
 *      out of order, or to leak. This module is what docs/platform/cooling.md has always
 *      asked for ("no OS poller").
 *   2. the vendor cix_sysctl_drv (compatible "cix,pm-fan-mode") - it does the same MMIO
 *      frame but exposes a bare sysfs mode switch with NO cooling-device registration,
 *      so the thermal framework could not see the fan at all. If both drivers bind the
 *      node, two writers share one IPC channel and one MMIO window: blacklist the vendor
 *      module (see README) - do not load this one alongside it.
 *
 * HARDWARE PATH (not SCMI)
 *   The fan is a raw CIX PM mailbox IPC transaction, not an SCMI protocol: the SCMI core
 *   enumerates 0x10/0x11/0x13/0x14/0x15/0x81 on this board and none of them is the fan
 *   (measured; temp/audit/fan-driver-research.md sec.5). The frame and the channel
 *   arbitration are ported from the vendor driver's cix_pm_fan_set_mode()
 *   (drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c in cixtech/cix_opensource__linux
 *   cix_p1_k6.6_master 9c2c8c53a), including the read-back-before-doorbell theft check
 *   and the release-on-failure path that keeps the shared channel from wedging:
 *
 *     +0x00 MSG_INFO  = 0xc7f        +0x18 MSG_HDR  = 0x802
 *     +0x04 CHAN_STAT = FREE BIT(0), ERROR BIT(1)
 *                                   +0x1c PAYLOAD  = mode
 *     +0x10 FLAGS     = 0            +0x20 FAN_ID   = 0
 *     +0x14 LENGTH    = 8            +0x80 DOORBELL = write BIT(0)
 *
 * LIMITATIONS THAT ARE THE HARDWARE'S, NOT THE DRIVER'S
 *   - There is NO mode readback from the PM: "get_cur_state" returns the last mode this
 *     driver wrote. The vendor ABI is a write-cache for the same reason. Documented here
 *     so nobody reads cur_state later and calls it hardware state. Because of that, probe
 *     ASSERTS the idle mode instead of guessing it - see msr1_fan_probe().
 *   - There is NO duty/PWM/tach interface reachable from the AP. PM firmware owns the RPM
 *     curve per mode and reads tach itself (its image contains "FAN[..] ... rpm[..]" and a
 *     "fan <mask> get_stat" console command), but no tach controller node exists in any of
 *     the 26 stock DTBs, so from the AP what the host chooses is the mode only. Hence
 *     max_state = 1 (see state model below).
 *   - set_cur_state may poll the channel for up to TIMEOUT_MS. Legal because every
 *     caller of set_cur_state (governor work, zone update, binding at probe) is
 *     process-context and sleepable; the vendor driver has the same constraint.
 *
 * STATE MODEL
 *   The AP-visible sources agree on the wire numbering: 0 = mute, 1 = normal, 2 =
 *   performance. The shipped AML passes Zero/One/0x02 from SPFM/SPFA/SPFP
 *   (ref/acpi/dsdt.dsl:2023-2035, into SFMD at :2663) and the vendor ACPI driver's enum
 *   agrees. This driver exposes only 0 -> normal and 1 -> performance. MUTE is
 *   deliberately unreachable from the governor: docs/platform/cooling.md measures the mute
 *   curve holding ~0 rpm until 90 C, which is ABOVE this board's 85 C passive trip -
 *   handing it to a thermal governor would be a hazard, not a feature.
 *   CAUTION (unresolved offline, board-testable): PM firmware's own fan_mode_t is
 *   NORMAL=0, PERFORMANCE=1, QUIET=2 (pm_export_config.h:91-95), a different numbering from
 *   the wire. Its 0x802 handler is not in any source we hold, so if that handler passed the
 *   byte through unchanged, writing 2 would request QUIET - i.e. the mapping would be wrong
 *   in the dangerous direction. README.md gives the 30-second discriminator; do not treat
 *   these numbers as settled until it has been run on the board.
 *
 * STATUS: written against the vendor source and the 6.6 thermal API; NOT COMPILED and
 * NOT RUN (the build host was unavailable when it was written). See README.md for the
 * verification gate before this is trusted with a fan.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/delay.h>
#include <linux/device.h>
#include <linux/err.h>
#include <linux/io.h>
#include <linux/ktime.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/thermal.h>

/* PM mailbox register window (offsets from the node's first reg entry). */
#define MSRFAN_MSG_INFO		0x00
#define MSRFAN_CHAN_STAT	0x04
#define MSRFAN_CHAN_FREE		BIT(0)
#define MSRFAN_CHAN_ERROR		BIT(1)
#define MSRFAN_FLAGS		0x10
#define MSRFAN_LENGTH		0x14
#define MSRFAN_MSG_HDR		0x18
#define MSRFAN_PAYLOAD		0x1c
#define MSRFAN_FAN_ID		0x20
#define MSRFAN_DOORBELL		0x80

#define MSRFAN_ATTR_FAN_MODE	0xc7f
#define MSRFAN_HDR_FAN_MODE	0x802
#define MSRFAN_FRAME_LEN		8
#define MSRFAN_FAN_ID0		0

/* PM fan modes. MUTE is never written by this driver - see the header comment. */
#define MSRFAN_MODE_MUTE		0
#define MSRFAN_MODE_NORMAL		1
#define MSRFAN_MODE_PERFORMANCE	2

/*
 * mode_cache value meaning "we genuinely do not know what the PM is doing". It matches no
 * real mode, so msr1_fan_set_mode() cannot short-circuit on it: a state we could not
 * establish is always re-asserted on the next governor write rather than skipped. Used when
 * a forced write fails at probe or at resume - the only two moments the cache can be a lie.
 */
#define MSRFAN_MODE_UNKNOWN		0xff

#define MSRFAN_TIMEOUT_MS		2000
#define MSRFAN_POLL_US_MIN		100
#define MSRFAN_POLL_US_MAX		200

struct msr1_fan {
	void __iomem	*base;
	struct device	*dev;
	/*
	 * Protects the whole transaction (channel ownership) AND mode_cache, so that
	 * concurrent set_cur_state() calls from different zones cannot interleave frames
	 * on the shared PM mailbox.
	 */
	struct mutex	lock;
	u8		mode_cache;	/* written WRITE_ONCE under lock; read lockless with READ_ONCE */
	unsigned int	timeouts;
};

static const char *msr1_fan_chan_name(u32 stat)
{
	if (stat & MSRFAN_CHAN_FREE)
		return "free";
	if (stat & MSRFAN_CHAN_ERROR)
		return "error";
	return "busy";
}

/*
 * Wait for the channel to report FREE. Returns 0 on free, -ETIMEDOUT otherwise.
 * @where only labels the log line so a timeout says which half of the transaction
 * stalled (pre-claim vs post-doorbell) - those mean different things: the first is
 * another client holding the mailbox, the second is the PM not answering.
 */
static int msr1_fan_wait_free(struct msr1_fan *fan, const char *where)
{
	u64 deadline = ktime_add_ms(ktime_get(), MSRFAN_TIMEOUT_MS);
	u32 stat = 0;

	while (!ktime_before(deadline, ktime_get())) {
		stat = readl(fan->base + MSRFAN_CHAN_STAT);
		if (stat & MSRFAN_CHAN_FREE)
			return 0;
		usleep_range(MSRFAN_POLL_US_MIN, MSRFAN_POLL_US_MAX);
	}

	fan->timeouts++;
	dev_err_ratelimited(fan->dev,
	    "channel not free %s after %d ms (CHAN_STAT=0x%08x %s)\n",
	    where, MSRFAN_TIMEOUT_MS, stat, msr1_fan_chan_name(stat));
	return -ETIMEDOUT;
}

/* Give the channel back so the shared mailbox is never left wedged. */
static void msr1_fan_release(struct msr1_fan *fan)
{
	writel(MSRFAN_CHAN_FREE, fan->base + MSRFAN_CHAN_STAT);
}

/*
 * One fan-mode transaction. Caller holds fan->lock.
 * Mirrors the vendor sequence: claim -> fill -> verify by read-back -> barrier ->
 * doorbell -> wait for completion. Any bail releases the channel.
 */
static int msr1_fan_xfer(struct msr1_fan *fan, u8 mode)
{
	u32 stat, hdr, pay, id;
	int ret;

	ret = msr1_fan_wait_free(fan, "before claim");
	if (ret)
		return ret;

	/* Claim, then fill the frame. */
	writel(0,			 fan->base + MSRFAN_CHAN_STAT);
	writel(0,			 fan->base + MSRFAN_FLAGS);
	writel(MSRFAN_FRAME_LEN,	 fan->base + MSRFAN_LENGTH);
	writel(MSRFAN_ATTR_FAN_MODE,	 fan->base + MSRFAN_MSG_INFO);
	writel(MSRFAN_HDR_FAN_MODE,	 fan->base + MSRFAN_MSG_HDR);
	writel(mode,			 fan->base + MSRFAN_PAYLOAD);
	writel(MSRFAN_FAN_ID0,		 fan->base + MSRFAN_FAN_ID);

	/*
	 * Read-back BEFORE ringing: if FREE is back already, someone (normally
	 * ap_to_pm_scmi) took the channel over mid-write. Detection is inherently
	 * racy - the vendor does the same thing - which is why this driver must be the
	 * ONLY writer of this window. Fail safe, never push a corrupted frame.
	 */
	stat = readl(fan->base + MSRFAN_CHAN_STAT);
	hdr  = readl(fan->base + MSRFAN_MSG_HDR);
	pay  = readl(fan->base + MSRFAN_PAYLOAD);
	id   = readl(fan->base + MSRFAN_FAN_ID);

	if (stat & MSRFAN_CHAN_FREE) {
		dev_err_ratelimited(fan->dev,
		    "channel stolen before doorbell (mode=%u)\n", mode);
		msr1_fan_release(fan);
		return -EBUSY;
	}
	if (hdr != MSRFAN_HDR_FAN_MODE || pay != mode || id != MSRFAN_FAN_ID0) {
		dev_err_ratelimited(fan->dev,
		    "frame corrupted before doorbell (hdr=0x%04x pay=%u id=%u)\n",
		    hdr, pay, id);
		msr1_fan_release(fan);
		return -EIO;
	}

	wmb();				/* payload visible before the doorbell */
	writel(BIT(0), fan->base + MSRFAN_DOORBELL);

	ret = msr1_fan_wait_free(fan, "after doorbell");
	if (ret) {
		msr1_fan_release(fan);
		return ret;
	}

	stat = readl(fan->base + MSRFAN_CHAN_STAT);
	if (stat & MSRFAN_CHAN_ERROR) {
		dev_err_ratelimited(fan->dev, "PM rejected the frame (CHAN_STAT=0x%08x)\n",
				    stat);
		msr1_fan_release(fan);
		return -EIO;
	}

	return 0;
}

static int msr1_fan_set_mode(struct msr1_fan *fan, u8 mode)
{
	int ret;

	mutex_lock(&fan->lock);
	if (fan->mode_cache == mode) {
		mutex_unlock(&fan->lock);
		return 0;
	}

	ret = msr1_fan_xfer(fan, mode);
	if (!ret) {
		dev_info(fan->dev, "mode %u -> %u (timeouts=%u)\n",
			 fan->mode_cache, mode, fan->timeouts);
		WRITE_ONCE(fan->mode_cache, mode);
	}
	mutex_unlock(&fan->lock);

	return ret;
}

/* ---------------------------------------------------------------- cooling device */

static int msr1_fan_get_max_state(struct thermal_cooling_device *cdev, unsigned long *state)
{
	*state = 1;			/* 0 = normal, 1 = performance. MUTE excluded. */
	return 0;
}

static int msr1_fan_get_cur_state(struct thermal_cooling_device *cdev, unsigned long *state)
{
	struct msr1_fan *fan = cdev->devdata;

	/*
	 * NOT a hardware read: the PM ABI has no get-mode command, so this is the last
	 * mode this driver wrote. See the header comment; this is the honest limit of
	 * the interface, not a TODO.
	 *
	 * READ_ONCE because this path takes no lock - the thermal core may call it from
	 * any context, while every writer holds fan->lock. An unknown state (a forced
	 * write that failed at probe or resume) reports 0 = normal, the least-committal
	 * answer there is: the governor must then raise cooling explicitly, and
	 * set_mode() cannot skip that write because the cache behind it is UNKNOWN.
	 */
	*state = (READ_ONCE(fan->mode_cache) == MSRFAN_MODE_PERFORMANCE) ? 1 : 0;
	return 0;
}

static int msr1_fan_set_cur_state(struct thermal_cooling_device *cdev, unsigned long state)
{
	struct msr1_fan *fan = cdev->devdata;

	if (state > 1)
		return -EINVAL;

	return msr1_fan_set_mode(fan, state ? MSRFAN_MODE_PERFORMANCE
					   : MSRFAN_MODE_NORMAL);
}

static const struct thermal_cooling_device_ops msr1_fan_cooling_ops = {
	.get_max_state	= msr1_fan_get_max_state,
	.get_cur_state	= msr1_fan_get_cur_state,
	.set_cur_state	= msr1_fan_set_cur_state,
};

/* ------------------------------------------------------------------ probe / PM */

/* __maybe_unused rather than an #ifdef CONFIG_PM_SLEEP guard: DEFINE_SIMPLE_DEV_PM_OPS
 * references this unconditionally, so a guard would break !PM_SLEEP builds instead of
 * fixing the "defined but not used" warning it was meant to avoid. */
static int __maybe_unused msr1_fan_resume(struct device *dev)
{
	struct msr1_fan *fan = dev_get_drvdata(dev);
	u8 want;
	int ret;

	/*
	 * No mode readback exists, so after a sleep state we cannot learn what the PM
	 * thinks the fan mode is - re-assert unconditionally. That is both cheaper and
	 * more honest than comparing against a cache the PM never agreed to: if the PM
	 * reset its own mode during suspend while the cache already said NORMAL, a
	 * conditional version would skip the write and leave the box in a mode we know
	 * nothing about. Whether this board even enters S3/S4 is an open question
	 * (always-on mini-PC), so the unconditional form costs at most one transaction.
	 * A failure here is not fatal to resume: log it, mark the cache unknown so the
	 * next governor write cannot be short-circuited by it, and do not fail the
	 * transition.
	 */
	mutex_lock(&fan->lock);
	want = fan->mode_cache;
	if (want == MSRFAN_MODE_UNKNOWN || want == MSRFAN_MODE_MUTE)
		want = MSRFAN_MODE_NORMAL;

	ret = msr1_fan_xfer(fan, want);
	if (ret) {
		WRITE_ONCE(fan->mode_cache, MSRFAN_MODE_UNKNOWN);
		dev_warn_ratelimited(dev, "resume re-assert of mode %u failed (%pe)\n",
				     want, ERR_PTR(ret));
	} else {
		WRITE_ONCE(fan->mode_cache, want);
	}
	mutex_unlock(&fan->lock);

	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(msr1_fan_pm_ops, NULL, msr1_fan_resume);

/* The 6.6 API takes a non-const `char *type`, and the thermal core may retain the pointer
 * rather than copy it - so it must not be a stack array that dies with probe(). */
static char msr1_fan_cdev_type[] = "msr1-fan";

static int msr1_fan_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct resource *res;
	struct thermal_cooling_device *cdev;
	struct msr1_fan *fan;
	int ret;

	fan = devm_kzalloc(dev, sizeof(*fan), GFP_KERNEL);
	if (!fan)
		return -ENOMEM;

	/*
	 * devm_ioremap, NOT devm_ioremap_resource: this window overlaps the SCMI
	 * shared-memory reservation, so a second claim_region() would fail. The vendor
	 * driver does the same for the same reason. It is still a sole *writer* - the
	 * vendor module must stay blacklisted.
	 */
	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!res)
		return -ENODEV;

	fan->base = devm_ioremap(dev, res->start, resource_size(res));
	if (!fan->base) {
		dev_err(dev, "cannot map PM fan window %pa\n", &res->start);
		return -ENOMEM;
	}
	if (resource_size(res) <= MSRFAN_DOORBELL) {
		dev_err(dev, "window too small (%pa) for doorbell at 0x%x\n",
			&res->start, MSRFAN_DOORBELL);
		return -ENODEV;
	}

	mutex_init(&fan->lock);
	fan->dev = dev;

	/*
	 * Establish the state rather than assume it. There is no mode readback, so the
	 * alternative - cache NORMAL because that is the firmware default and the retired
	 * shell script's idle state - is a guess that fails silently and permanently:
	 * msr1_fan_set_mode() short-circuits when the cache already matches, so if the PM
	 * came up in some other mode (its own default on other configs, or whatever a
	 * previous kernel left behind, since a kexec restarts the AP without resetting the
	 * PM) the first governor write of NORMAL would be skipped and nothing would ever
	 * correct it. Asserting once costs one mailbox transaction, is idempotent if the
	 * PM is already in NORMAL, and turns the cache into a measurement.
	 *
	 * Before the cooling device is registered, so the thermal core never reads
	 * cur_state from a cache it should not trust. If the transaction fails, the cache
	 * becomes MSRFAN_MODE_UNKNOWN (which logs as 255) - it matches no real mode, so
	 * the next governor write cannot be skipped on its account.
	 */
	mutex_lock(&fan->lock);
	ret = msr1_fan_xfer(fan, MSRFAN_MODE_NORMAL);
	WRITE_ONCE(fan->mode_cache,
		   ret ? MSRFAN_MODE_UNKNOWN : MSRFAN_MODE_NORMAL);
	mutex_unlock(&fan->lock);
	if (ret)
		dev_warn(dev,
			 "cannot assert NORMAL at probe (%pe); mode is unknown, the next governor write will re-assert it\n",
			 ERR_PTR(ret));

	platform_set_drvdata(pdev, fan);

	/*
	 * DT-node-bound registration is mandatory, not stylistic: 6.6 thermal_of binds a
	 * cooling-map entry by comparing cooling_spec.np == cdev->np (vendor tree
	 * thermal_of.c:310 and :343), so a cooling device registered without a node can
	 * never be bound by a DT map. That is a fact about this registration path, not a
	 * diagnosis of the board's other maps: the cpu-m1/cpu-b1/cpu-m0/cpu-b0 maps name
	 * cpu4/cpu6/cpu8/cpu10 and gpu1-thermal names gpu@15010000, and those providers do
	 * carry a node (cpufreq_cooling.c:590 calls thermal_of_cooling_device_register).
	 * They are unbound for other reasons - cpufreq never registers on this kernel (the
	 * SCMI domain-id defect) and mali is blacklisted. No existing map names a fan, so
	 * the fan map must be added, not reused.
	 */
	cdev = devm_thermal_of_cooling_device_register(dev, dev->of_node, msr1_fan_cdev_type,
						       fan, &msr1_fan_cooling_ops);
	if (IS_ERR(cdev)) {
		dev_err(dev, "cooling device register failed: %pe\n", cdev);
		return PTR_ERR(cdev);
	}

	dev_info(dev, "MS-R1 fan cooling device: 2 states (0=normal 1=performance), mute not exposed\n");
	return 0;
}

static const struct of_device_id msr1_fan_of_match[] = {
	/* Our own compatible first; the vendor one stays as a fallback so the same
	 * module works on a tree that still carries the vendor node name. */
	{ .compatible = "msr1,sky1-fan" },
	{ .compatible = "cix,pm-fan-mode" },
	{ }
};
MODULE_DEVICE_TABLE(of, msr1_fan_of_match);

static struct platform_driver msr1_fan_driver = {
	.probe	= msr1_fan_probe,
	.driver	= {
		.name		= "msr1-fan",
		.of_match_table	= msr1_fan_of_match,
		.pm		= pm_sleep_ptr(&msr1_fan_pm_ops),
	},
};
module_platform_driver(msr1_fan_driver);

MODULE_DESCRIPTION("Kernel thermal cooling device for the MS-R1 (CIX Sky1) fan via CIX PM mailbox IPC");
MODULE_AUTHOR("MS-R1 project");
MODULE_LICENSE("GPL");
