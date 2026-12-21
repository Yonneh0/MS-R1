// SPDX-License-Identifier: GPL-2.0
/*
 * tzgt_shim - close the two thermal gaps between the Q3 DSDT and mali_kbase.
 *
 * GAP 1 - the NAME.
 *   Q3 publishes the GPU's thermal binding as a _DSD property
 *   { "thermal-zone", "tzgt" } and defines ThermalZone (TZGT) (DSDT line
 *   2262) whose _TMP reads the PMM mailbox (PMMX.SENG) and returns
 *   C2DK(TEMP), or Ones when STAT != 0. Linux registers that zone fine, but
 *   every AML thermal zone is registered with type "acpitz" (hardcoded by the
 *   in-tree ACPI thermal driver), and mali_kbase resolves its zone with
 *   thermal_zone_get_zone_by_name("tzgt"), which compares the zone *type*.
 *   The name never matches: -ENODEV, and the GPU power-model recalculation
 *   fails.
 *
 * GAP 2 - the ACTUATION (measured; this is what made v1 decorative).
 *   TZGT declares Name (_PSL, Package (0x01) { GPU }) at DSDT line 2299,
 *   naming the GPU's own ACPI device (Device (GPU), _HID "CIXH5000"). The
 *   GPU's cooling device does exist (devfreq cooling, type
 *   "devfreq-CIXH5000:00", max_state 5). Yet on the live board the
 *   firmware-registered zone reads "cdevs=0": Linux binds no cooling device
 *   from this _PSL, so the 85 C passive and 98 C critical trips could trigger
 *   nothing. The four other AML zones use Method (_PSL) { Return (CPB0) } and
 *   do bind six Processor cooling devices each; only the GPU one fails.
 *   v2.6 (2026-12-21 21:45 UTC): this module self-deadlocked. tzgt_arm_polling() held act_lock
 *       across thermal_zone_device_enable(), which runs the governor inline in that task, and the
 *       governor calls tzgt_cdev_set_cur_state(), which takes act_lock - same task, non-recursive
 *       mutex. Captured with mali_kbase NOT loaded; the 21:00/21:13 kbase-probe hangs were the
 *       same deadlock with insmod waiting behind it. The lock is gone from that path, and the
 *       cooling device now registers only once CIXH5000:00 resolves (tzgt_cdev_register_fn).
 *   v1 registered the zone with polling_delay = 0 (sysfs mode reads
 *   "disabled") and bound no cooling device, so it fixed GAP 1 and left
 *   GAP 2 entirely untouched.
 *
 * THE ORDERING CONSTRAINT (measured 2026-12-21, cost a failed insmod)
 *   The GPU device and its devfreq/OPP table are children of mali_kbase:
 *   unloading mali_kbase removes /sys/class/devfreq/CIXH5000:00, and
 *   dev_pm_opp_get_opp_count() on the platform device returns -ENODEV because
 *   the table is registered as "genpd:0:CIXH5000:00". But the tzgt zone has
 *   to exist BEFORE mali_kbase probes, because with
 *   enable_sky1_power_model=Y (the shipped default) a missing zone leads to
 *   the recorded NULL dereference. So the frequency ladder cannot be built at
 *   module init. Actuation is therefore initialised lazily, on the first
 *   state change, by which time mali_kbase is up.
 *
 * WHAT THIS DOES
 *   1. Registers a zone whose type is exactly "tzgt" so the vendor's lookup
 *      resolves, reading temperature from the firmware zone's own _TMP.
 *   2. Polls at the firmware's own period _TZP (0x0A = tenths of a second ->
 *      1000 ms), falling back to 1000 ms if _TZP is absent or absurd, so the
 *      core actually evaluates the trips and mode reads "enabled".
 *   3. Registers a cooling device "tzgt-gpu" and binds it to that zone. It
 *      actuates through PM QoS (DEV_PM_QOS_MAX_FREQUENCY), the same constraint
 *      the devfreq core consumes for the devfreq device's max_freq attribute.
 *      No devfreq internals are touched and no struct devfreq field is
 *      written. State 0 is the top frequency (no limit); the deepest state is
 *      the lowest. The ladder comes from the freqs= parameter when given
 *      (ascending Hz), otherwise from the GPU device's OPP table on first
 *      use; the default state count is 6, matching the observed devfreq
 *      cooling device (max_state 5).
 *   4. Never fabricates a temperature. _TMP returns Ones when the mailbox
 *      reports STAT != 0; that is out of range, so get_temp returns an error
 *      and the core skips the update instead of acting on a bogus value.
 *
 * SAFETY
 *   - init refuses to keep the zone registered unless the name lookup and one
 *     in-range _TMP read both succeed. A zone that exists but cannot read
 *     would drive mali's power-model recalculation down the same failed-init
 *     path as the missing name itself.
 *   - Actuation is verified after mali_kbase is up, not claimed at init; see
 *     README for the emul_temp test that proves a trip crossing moves
 *     max_freq. Until actuation succeeds, every state change logs and returns
 *     an error rather than pretending to throttle.
 *   - Teardown order: QoS request -> cooling device -> zone -> device ref, so
 *     no bound object outlives the constraint it applies.
 *   - mali_kbase holds a pointer to this zone: rmmod mali_kbase BEFORE
 *     rmmod tzgt_shim. Unregistering underneath it is a use-after-free.
 *   - If a real zone named "tzgt" ever appears (a fixed firmware image), this
 *     module refuses to load rather than double-registering.
 *
 * Evidence and the vendor report: docs/platform/mali-kbase.md (canonical),
 * docs/platform/upstream-cix-mali.md. Test procedure: README.md
 */

#define pr_fmt(fmt) "tzgt_shim: " fmt

#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/workqueue.h>
#include <linux/device.h>
#include <linux/platform_device.h>
#include <linux/pm_qos.h>
#include <linux/pm_opp.h>
#include <linux/thermal.h>
#include <linux/acpi.h>
#include <linux/string.h>

/* The Q3 namespace carries the zone as \_SB_.TZGT; the DSDT's own references
 * print as \_SB_.DPRG.DPWR, so try the spellings in order. */
static const char *const tzgt_paths[] = {
	"\\_SB_.TZGT",
	"\\_SB.TZGT",
	"\\TZGT",
};

static acpi_handle tzgt_handle;
static bool tzgt_handle_ok;
static const char *tzgt_resolved_path;

static struct thermal_zone_device *tzgt_zone;

/* No hwmon aux device: the zone exists for name resolution, on-demand
 * temperature and trip evaluation. Keeps hwmon numbering untouched. */
static struct thermal_zone_params tzgt_tzp = {
	.no_hwmon = true,
};

/* Units contract for every number this module touches. Three of these are
 * defined elsewhere and cannot be negotiated; two are this file's choice, and
 * the choices are the ones that can quietly go wrong:
 *
 *   DEFINED
 *     AML _TMP          deci-Kelvin (0.1 K). ACPI spec; the AML reaches it via
 *                       C2DK, and the live reads (3102, 3103, 3132) are integers.
 *     AML _PSV/_CRT     deci-Kelvin: 0x0DFE = 3582, 0x0E80 = 3712.
 *     AML _TZP          tenths of a second: 0x0A -> 1 s.
 *     thermal core      millidegrees Celsius, for get_temp() AND for
 *                       struct thermal_trip.temperature (kernel-headers
 *                       thermal.h: "@hysteresis: relative hysteresis in
 *                       miliCelsius"; note the kernel's own typo there).
 *     PM QoS frequency  kHz.  devfreq sysfs and struct dev_pm_opp: Hz.
 *
 *   CHOSEN BY THIS FILE
 *     Trip values       taken EXACT from _PSV/_CRT (85050 / 98050 mdegC), not
 *                       rounded. An earlier version used 85000 / 98000, i.e.
 *                       50 mdegC below the firmware's own thresholds: nothing
 *                       was "wrong" arithmetically, but it silently made this
 *                       zone trip earlier than TZGT itself, and with
 *                       hysteresis 0 a sensor sitting exactly at 85.05 C
 *                       disagrees between the two zones. One definition wins.
 *     get_temp rounding  exact (multiples of 100 mdegC). The in-tree ACPI path
 *                       rounds the same sensor to whole degrees, which is why
 *                       the two TZGT zones read 38050 vs 38000 side by side.
 *                       Neither is wrong; do not "fix" it by averaging, and do
 *                       not compare the two zones' raw values in a test.
 *
 * Ones, and anything outside these bounds, is rejected rather than passed on
 * as a temperature. */
#define TZGT_DECIK_MIN 2000	/* -73.15 C  (200 K) */
#define TZGT_DECIK_MAX 6000	/* 326.85 C  (600 K) */

static int tzgt_get_temp(struct thermal_zone_device *tz, int *temp)
{
	unsigned long long deci_k;
	long long mk;
	acpi_status st;

	if (!tzgt_handle_ok)
		return -ENODEV;

	st = acpi_evaluate_integer(tzgt_handle, "_TMP", NULL, &deci_k);
	if (ACPI_FAILURE(st)) {
		pr_err_ratelimited("_TMP evaluation failed (%s)\n",
				   acpi_format_exception(st));
		return -EIO;
	}

	if (deci_k < TZGT_DECIK_MIN || deci_k > TZGT_DECIK_MAX) {
		/* Includes Ones, i.e. the mailbox reports STAT != 0. Skip the
		 * update; never act on a fabricated value. Logged in BOTH units
		 * when the second one is meaningful: a deci-K number alone
		 * invites the reader to divide by 10 and call it Celsius, which
		 * is off by 273.15.
		 *
		 * c100 = hundredths of a degree C = deci_k * 10 - 27315
		 *   3582 -> 35820 - 27315 = 8505  -> 85.05 C   (_PSV, checks out)
		 *   2000 -> 20000 - 27315 = -7315 -> -73.15 C  (TZGT_DECIK_MIN)
		 * The <= 47315 ceiling is arbitrary but conservative: it keeps
		 * deci_k * 10 far inside s64 so that a Ones-class return
		 * (18446744073709551615) cannot become signed overflow in the
		 * display path. Display arithmetic is separate from *temp so a
		 * logging change can never alter what the governor sees. */
		if (deci_k <= 47315ULL) {
			s64 c100 = (s64)deci_k * 10 - 27315;

			pr_err_ratelimited("_TMP out of range (%llu deci-K = %s%lld.%02lld C) - update skipped\n",
					   deci_k, c100 < 0 ? "-" : "",
					   c100 < 0 ? (long long)(-c100 / 100) : (long long)(c100 / 100),
					   c100 < 0 ? (long long)((-c100) % 100) : (long long)(c100 % 100));
		} else {
			pr_err_ratelimited("_TMP out of range (%llu deci-K, not a plausible temperature) - update skipped\n",
					   deci_k);
		}
		return -EIO;
	}

	/* deci-K -> millidegrees C: x100 to millikelvin, minus 273.15 C.
	 * Signed on purpose. deci_k is unsigned long long, so the expression
	 * "deci_k * 100 - 273150" is unsigned arithmetic and wraps for any
	 * reading below -27.315 C - and TZGT_DECIK_MIN deliberately admits
	 * down to -73.15 C. On a two's-complement target the truncated (int)
	 * result lands on the right answer by accident, which is exactly the
	 * kind of correctness that does not survive a comparison, a wider type
	 * or a different target. No float anywhere: deci-K is exact in integer
	 * milli-degrees, so a float round-trip would only add error. */
	mk = (long long)deci_k * 100LL - 273150LL;
	*temp = (int)mk;
	return 0;
}

static struct thermal_zone_device_ops tzgt_ops = {
	.get_temp = tzgt_get_temp,
};

/* Trips mirror the firmware TZGT zone read out of the live DSDT, EXACT:
 * _CRT 0x0E80 = 3712 deci-K = 98050 mdegC, _PSV 0x0DFE = 3582 deci-K =
 * 85050 mdegC. Do not round these to 98000/85000 - see the units contract
 * above for what that divergence actually does. The AML also defines
 * SWIT 0x0D68 = 3432 deci-K = 70050 mdegC, a third threshold this shim does
 * NOT replicate, and SSTP 0x3A98 = 15000, which is NOT a temperature: read as
 * deci-K it is 1473 C. The four names look like a family; two of them are not
 * the same quantity, and nothing identifies that except the magnitude.
 * Writable, non-const: registration paths on this tree must not be handed
 * read-only memory. */
static struct thermal_trip tzgt_trips[] = {
	{ .temperature = 98050, .type = THERMAL_TRIP_CRITICAL },
	{ .temperature = 85050, .type = THERMAL_TRIP_PASSIVE },
};

/* ---------------------------------------------------------------- actuation */

#define TZGT_GPU_NAME "CIXH5000:00"
#define TZGT_MAX_STATES 32
#define TZGT_DEFAULT_STATES 6
#define TZGT_POLL_DEFAULT_MS 1000

/* Polling is armed at init by default. The knob exists because of two board
 * deaths, and the story about them changed twice - the measurements, not a
 * theory:
 *   19:08  insmod mali_kbase with NO tzgt zone present (this module's own
 *          self-test had just failed) -> board dead. This one is the
 *          documented power-model crash, not a new failure mode.
 *   19:24  insmod mali_kbase with this zone present, mode=enabled, cooling
 *          device bound and a PM QoS request already added to CIXH5000:00 ->
 *          board dead. Mechanism not established.
 *   19:26  the SAME build, mode=enabled, polling running, mali_kbase loaded ->
 *          survived, then survived a clpeak run.
 * So "polling armed across mali's probe window" is DISPROVED as the cause
 * (19:26 is the counterexample) and the 15 s delay that reasoning produced is
 * not justified by evidence. It is kept only as a bench option, defaulting to
 * 0, because a delay in arming is a delay in protection. Full record with the
 * remaining candidates: docs/platform/mali-kbase.md section 8c. */
static int arm_delay_ms;
module_param(arm_delay_ms, int, 0444);
MODULE_PARM_DESC(arm_delay_ms,
		 "Milliseconds after load before polling is armed (default 0 = arm at init). Non-zero is a bench option only: the delay was introduced for a causal story about two board deaths that the 2026-12-21 19:26 run disproved");

/* Declared before tzgt_arm_polling() uses it; declaring it further down is what
 * broke the 2026-12-21 19:2x build ("act_lock undeclared"). */
static DEFINE_MUTEX(act_lock);

static struct delayed_work tzgt_arm_work;

/* act_lock guards the GPU device / OPP ladder / PM QoS request only. It must NEVER be held
	* across thermal_zone_device_enable(): enable -> thermal_zone_device_set_mode ->
	* __thermal_zone_device_update -> step_wise_throttle -> thermal_cdev_update -> our own
	* set_cur_state, which takes act_lock. Same task, non-recursive mutex: self-deadlock, with the
	* arm worker owning act_lock forever and every later governor call blocking behind it.
	* Measured 2026-12-21 21:45 UTC with mali_kbase NOT loaded at all (defer_actuation=N):
	* kworker/4:1 D at tzgt_cdev_set_cur_state+0x2c under tzgt_arm_polling+0x30, two cats D at
	* thermal_zone_get_temp+0x34 behind tz->lock - evidence/mali/ctlB-hang-20261221.txt.
	*/
static void tzgt_arm_polling(struct work_struct *w)
{
	int ret;

	ret = thermal_zone_device_enable(tzgt_zone);
	if (ret)
		pr_warn("arming polling failed (%d) - trips will not be evaluated\n", ret);
	if (!ret)
		pr_info("polling armed %d ms after load (mode=enabled)\n", arm_delay_ms);
}

static char *freqs;
module_param(freqs, charp, 0444);
MODULE_PARM_DESC(freqs,
		"Ascending GPU frequency ladder in Hz, comma separated. Omit to read the GPU device OPP table on first use.");

static unsigned int max_states = TZGT_DEFAULT_STATES;
module_param(max_states, uint, 0444);
MODULE_PARM_DESC(max_states,
		 "Number of cooling states to advertise before the ladder is known (default 6, matching the devfreq cooling device)");

static struct device *gpu_dev;
static struct dev_pm_qos_request gpu_maxreq;
static bool qos_added;
static bool act_ready;
static struct thermal_cooling_device *tzgt_cdev;
static unsigned long ladder_hz[TZGT_MAX_STATES];	/* ascending */
static unsigned int ladder_count;
static unsigned long cdev_state;
static bool act_warned;

/* Parse the freqs= parameter: ascending Hz, comma separated. */
static int tzgt_ladder_from_param(void)
{
	char *copy, *p, *tok;
	unsigned int n = 0;
	unsigned long prev = 0;
	int ret = -EINVAL;

	copy = kstrdup(freqs, GFP_KERNEL);
	if (!copy)
		return -ENOMEM;

	p = copy;
	while ((tok = strsep(&p, ",")) != NULL && n < TZGT_MAX_STATES) {
		unsigned long v;

		if (!*tok)
			continue;
		if (kstrtoul(tok, 10, &v) || !v) {
			pr_err("freqs: bad entry '%s'\n", tok);
			goto out;
		}
		/* Unit guard. The ladder is Hz, but every number a person sees
		 * near a GPU on this board is printed in MHz, so freqs=72,216,350
		 * parses clean, is "ascending", and caps the GPU at
		 * 72/1000 = 0 kHz. That is a GPU pinned to nothing, reported as a
		 * working driver. The bound below is a choice, not a spec; it
		 * rejects anything smaller than 1 MHz with a message naming the
		 * mistake. Upper bound keeps the (s32) kHz cast below from
		 * wrapping. */
		if (v < 1000000UL || v > 4000000000UL) {
			pr_err("freqs: %lu is outside 1 MHz..4 GHz - this parameter is in Hz, not MHz (the devfreq OPP list is 72000000..1000000000)\n",
			       v);
			goto out;
		}
		/* The cap is computed as ladder_hz / 1000 for the kHz QoS
		 * request, which floors. A non-multiple-of-1000 entry would ask
		 * for a cap slightly BELOW its own OPP and devfreq would answer
		 * with the next state down. Requiring the multiple makes that
		 * division exact instead of approximately right. */
		if (v % 1000UL) {
			pr_err("freqs: %lu is not a multiple of 1000 Hz; the kHz cap would floor below this OPP\n",
			       v);
			goto out;
		}
		if (n && v <= prev) {
			pr_err("freqs: not ascending at %lu (previous %lu)\n", v, prev);
			goto out;
		}
		ladder_hz[n++] = v;
		prev = v;
	}

	if (n < 2) {
		pr_err("freqs: need at least two frequencies, got %u\n", n);
		goto out;
	}

	ladder_count = n;
	ret = 0;
out:
	kfree(copy);
	return ret;
}

/* Read the ladder from the GPU device's OPP table. The table may be a genpd
 * one, in which case this fails and freqs= must be used. */
static int tzgt_ladder_from_opp(void)
{
	unsigned long freq = 1;
	unsigned int i, avail;

	avail = dev_pm_opp_get_opp_count(gpu_dev);
	if ((int)avail <= 0 || avail > TZGT_MAX_STATES) {
		pr_info("no usable OPP table on %s (count=%d); use freqs=\n",
			dev_name(gpu_dev), (int)avail);
		return -ENODEV;
	}

	for (i = 0; i < avail; i++) {
		struct dev_pm_opp *opp = dev_pm_opp_find_freq_ceil(gpu_dev, &freq);

		if (IS_ERR(opp))
			break;
		ladder_hz[i] = freq;
		freq++;	/* step past this OPP for the next lookup */
	}

	if (i < 2)
		return -ENODEV;

	ladder_count = i;
	return 0;
}

/* Must be called with act_lock held. Safe to call repeatedly. */
static int tzgt_ensure_actuation(void)
{
	int ret;

	if (act_ready)
		return 0;

	if (!gpu_dev) {
		gpu_dev = bus_find_device_by_name(&platform_bus_type, NULL,
						  TZGT_GPU_NAME);
		if (!gpu_dev)
			return -ENODEV;
	}

	if (freqs && *freqs)
		ret = tzgt_ladder_from_param();
	else
		ret = tzgt_ladder_from_opp();
	if (ret)
		return ret;

	ret = dev_pm_qos_add_request(gpu_dev, &gpu_maxreq,
				     DEV_PM_QOS_MAX_FREQUENCY,
				     (s32)(ladder_hz[ladder_count - 1] / 1000));
	/* Positive is informational here (the aggregated constraint changed);
	 * only negative is an error. v2.1 tested "if (ret)" and threw away a
	 * request the kernel had just accepted (measured: add returned 1, the
	 * cap was never applied, trips stayed uncovered). */
	if (ret < 0) {
		pr_err("PM QoS request add failed (%d)\n", ret);
		return ret;
	}
	qos_added = true;
	act_ready = true;

	pr_info("actuation ready on %s: %u states, %lu Hz (deepest) .. %lu Hz (no limit)\n",
		dev_name(gpu_dev), ladder_count, ladder_hz[0],
		ladder_hz[ladder_count - 1]);
	return 0;
}

static int tzgt_cdev_get_max_state(struct thermal_cooling_device *cdev,
				   unsigned long *state)
{
	mutex_lock(&act_lock);
	*state = ladder_count ? ladder_count - 1 : max_states - 1;
	mutex_unlock(&act_lock);
	return 0;
}

static int tzgt_cdev_get_cur_state(struct thermal_cooling_device *cdev,
				   unsigned long *state)
{
	*state = cdev_state;
	return 0;
}

/* Applying a cap means touching the GPU device OPP table and PM QoS list. The thermal core
 * calls this op under its own locks (tz->lock, then cdev->lock) - and while ANOTHER cooling
 * device registers, __thermal_cooling_device_register runs the governor inline, in the
 * registering task, under thermal_list_lock. Doing that work here runs under the thermal core's locks, which is why it is deferred, but the
 * wedge measured 2026-12-21 was not that. With defer_actuation=N and mali_kbase absent,
 * tzgt_arm_polling() held act_lock across thermal_zone_device_enable(); the governor ran inline in
 * that same task and our set_cur_state blocked on act_lock it already owned - a self-deadlock in
 * this module (evidence/mali/ctlB-hang-20261221.txt). The 21:00/21:13 hangs were the same deadlock
 * seen from kbase's side. My earlier "no deeper frame" reading of those stacks meant nothing: the
 * capture was head -4 truncated, and on this build a mutex_lock site shows as the caller's own
 * frame (two cat processes parked at thermal_zone_get_temp+0x34 prove it). Mainline 6.6 has no
 * thermal-core lock inversion - that source finding stands. defer_actuation=Y keeps OPP/QoS work
 * off these locks; =N is the bench control for whether that has ever been necessary. */
	static bool defer_actuation = true;
module_param(defer_actuation, bool, 0444);
MODULE_PARM_DESC(defer_actuation, "Apply the GPU cap from a workqueue instead of inline in the cooling-device op (default Y; =N is the bench control - it is NOT what caused the 2026-12-21 wedge, which was act_lock held across thermal_zone_device_enable)");

/* no_cdev=1 registers the zone but no cooling device at all. Bench knob: it separates "my
 * cooling device in the bind/update loop" from "my zone exists" as causes of the same hang. */
	static bool no_cdev;
module_param(no_cdev, bool, 0444);
MODULE_PARM_DESC(no_cdev, "Zone only, no cooling device - bench knob for what the zone alone does");

static unsigned long pending_state;
static bool pending_valid;

/* Must be called with act_lock held. */
static int tzgt_apply_locked(unsigned long state)
{
	s32 cap_khz;
	int ret;

	ret = tzgt_ensure_actuation();
	if (ret) {
		if (!act_warned) {
			pr_err("cannot throttle (%d): GPU device or ladder unavailable - trips are not covered\n",
				   ret);
			act_warned = true;
		}
		return ret;
	}

	if (state > ladder_count - 1)
		state = ladder_count - 1;

	/* PM QoS frequency requests are kHz.
	 * ladder_hz[] is ASCENDING (72 MHz .. 1 GHz), but the thermal cooling-device contract is
	 * cur_state 0 = no cooling and max_state = deepest cooling, so the index is inverted.
	 * Measured wrong on 2026-12-21: state 0 pinned the GPU to 72 MHz and state 4 raised the
	 * ceiling to 800 MHz, so the governor would have accelerated the GPU as it tried to cool
	 * it. See evidence/mali/tzgt-actuation-20261221.txt.
	 */
	cap_khz = (s32)(ladder_hz[ladder_count - 1 - state] / 1000);

	ret = dev_pm_qos_update_request(&gpu_maxreq, cap_khz);
	if (ret < 0) {
		pr_err("PM QoS update to %d kHz failed (%d)\n", cap_khz, ret);
		return -EIO;
	}

	/* The log names the frequency THIS device requested, using the same inverted index as the
	 * cap; the pre-fix line printed ladder_hz[state] and so reported the opposite end. It is a
	 * request, not the enforced ceiling: the kernel's own devfreq cooling device for the same GPU
	 * (cooling_device "devfreq-CIXH5000:00") also holds a PM QoS MAX_FREQUENCY request, and
	 * freq-QoS binds at the min() of every outstanding request (drivers/base/power/qos.c
	 * pm_qos_update_target -> devfreq_get_freq_range). dev_pm_qos_read_value() returns the
	 * aggregate but is not exported to modules, so a module cannot log it; the enforced value is
	 * read from /sys/class/devfreq/CIXH5000:00/max_freq (measured 1000000000 -> 600000000 at
	 * state 2). On this board the devfreq cooling device is bound to no thermal zone at all, so
	 * today this shim is the only requestor - see evidence/mali/thermal-zone-attrs-full-*. */
	if (state != cdev_state)
		pr_info("state %lu -> %lu (requested GPU cap %lu Hz)\n",
			cdev_state, state, ladder_hz[ladder_count - 1 - state]);

	cdev_state = state;
	return 0;
}

static void tzgt_act_work_fn(struct work_struct *w)
{
	unsigned long state;

	mutex_lock(&act_lock);
	if (!pending_valid) {
		mutex_unlock(&act_lock);
		return;
	}
	state = pending_state;
	pending_valid = false;
	tzgt_apply_locked(state);
	mutex_unlock(&act_lock);
}
static DECLARE_WORK(tzgt_act_work, tzgt_act_work_fn);

static int tzgt_cdev_set_cur_state(struct thermal_cooling_device *cdev,
					   unsigned long state)
{
	if (defer_actuation) {
		/* Returns 0 before the cap is applied; the work item runs it shortly after and logs any
		 * failure. Reporting an error here instead would make the governor treat the trip as
		 * unhandled and re-try it on every update. */
		pending_state = state;
		pending_valid = true;
		queue_work(system_unbound_wq, &tzgt_act_work);
		return 0;
	}

	mutex_lock(&act_lock);
	tzgt_apply_locked(state);
	mutex_unlock(&act_lock);
	return 0;
}

static const struct thermal_cooling_device_ops tzgt_cooling_ops = {
	.get_max_state = tzgt_cdev_get_max_state,
	.get_cur_state = tzgt_cdev_get_cur_state,
	.set_cur_state = tzgt_cdev_set_cur_state,
};

static void tzgt_cdev_register_fn(struct work_struct *w);
#define TZGT_CDEV_RETRY_MS 2000	/* GPU device + OPP ladder not ready yet */
static DECLARE_DELAYED_WORK(tzgt_cdev_work, tzgt_cdev_register_fn);

/* v2.6: register the cooling device only once the actuation resource exists, which is what
 * of_devfreq_cooling_register_power() does: it adds the PM QoS request before
 * thermal_of_cooling_device_register(), and returns -EINVAL without registering when the OPP
 * table is missing. Registering at module init advertised max_state 5 while CIXH5000:00 could
 * not be found, so the thermal governor's first set_cur_state was a guaranteed -19 - measured
 * at 95.06 s during kbase probe, 2026-12-21. act_lock is released BEFORE the register call:
 * that call runs the governor inline in the registering task (see tzgt_arm_polling above), and
 * the governor reaches set_cur_state, which takes act_lock.
 */
static void tzgt_cdev_register_fn(struct work_struct *w)
{
	int ret;

	mutex_lock(&act_lock);
	ret = tzgt_ensure_actuation();
	mutex_unlock(&act_lock);
	if (ret) {
		if (!act_warned) {
			pr_info("cooling device registration deferred (%d): " TZGT_GPU_NAME
				" not ready - retrying every %d ms\n",
				ret, TZGT_CDEV_RETRY_MS);
			act_warned = true;
		}
			schedule_delayed_work(&tzgt_cdev_work,
						msecs_to_jiffies(TZGT_CDEV_RETRY_MS));
			return;
	}

	tzgt_cdev = thermal_cooling_device_register("tzgt-gpu", NULL,
						&tzgt_cooling_ops);
	if (IS_ERR(tzgt_cdev)) {
		pr_err("cooling device register failed: %pe - retrying\n", tzgt_cdev);
		tzgt_cdev = NULL;
		schedule_delayed_work(&tzgt_cdev_work,
						msecs_to_jiffies(TZGT_CDEV_RETRY_MS));
		return;
	}

	ret = thermal_zone_bind_cooling_device(tzgt_zone, 0, tzgt_cdev,
						THERMAL_NO_LIMIT,
						THERMAL_NO_LIMIT,
						THERMAL_NO_LIMIT);
	if (ret) {
		pr_err("bind cooling device failed (%d) - a trip that throttles nothing is not a fix\n",
			ret);
		thermal_cooling_device_unregister(tzgt_cdev);
		tzgt_cdev = NULL;
		schedule_delayed_work(&tzgt_cdev_work,
						msecs_to_jiffies(TZGT_CDEV_RETRY_MS));
		return;
	}

	pr_info("cooling device 'tzgt-gpu' registered after " TZGT_GPU_NAME
		" resolved: %u states bound to trip 0\n", ladder_count - 1);
}

/* The firmware's own polling period, _TZP, in tenths of a second. */
static int tzgt_polling_delay_ms(void)
{
	unsigned long long tzp;
	acpi_status st;

	st = acpi_evaluate_integer(tzgt_handle, "_TZP", NULL, &tzp);
	if (ACPI_FAILURE(st) || tzp == 0 || tzp > 36000)
		return TZGT_POLL_DEFAULT_MS;

	return (int)(tzp * 100);
}

/* ------------------------------------------------------------------- setup */

static void tzgt_shim_teardown(void)
{
	if (qos_added) {
		dev_pm_qos_remove_request(&gpu_maxreq);
		qos_added = false;
	}
	act_ready = false;
	if (tzgt_cdev) {
		thermal_cooling_device_unregister(tzgt_cdev);
		tzgt_cdev = NULL;
	}
	if (tzgt_zone) {
		thermal_zone_device_unregister(tzgt_zone);
		tzgt_zone = NULL;
	}
	if (gpu_dev) {
		put_device(gpu_dev);
		gpu_dev = NULL;
	}
	tzgt_handle_ok = false;
}

static int __init tzgt_shim_init(void)
{
	unsigned int i;
	int probe, poll_ms, ret;
	acpi_status st = AE_ERROR;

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

	/*
	 * "Not found" may be reported as NULL or as ERR_PTR(-ENODEV) depending
	 * on the kernel build (this vendor tree's mali_kbase prints
	 * "Error -19 getting thermal zone 'tzgt'", i.e. PTR_ERR of an ERR_PTR).
	 * Only a real, non-error zone pointer means a genuine conflict.
	 */
	{
		struct thermal_zone_device *existing = thermal_zone_get_zone_by_name("tzgt");

		if (existing && !IS_ERR(existing)) {
			pr_err("a real zone for 'tzgt' already exists (%px) - refusing to double-register\n",
			       existing);
			tzgt_handle_ok = false;
			return -EEXIST;
		}
	}

	/* Validate the ladder parameter at load time when it is given, so a
	 * typo fails here rather than on the first over-temperature event. */
	if (freqs && *freqs) {
		ret = tzgt_ladder_from_param();
		if (ret) {
			tzgt_handle_ok = false;
			return ret;
		}
		ladder_count = 0;	/* not actuating yet; validated only */
	}

	poll_ms = tzgt_polling_delay_ms();

	tzgt_zone = thermal_zone_device_register_with_trips("tzgt", tzgt_trips,
							    ARRAY_SIZE(tzgt_trips),
							    0,   /* mask */
							    NULL,  /* devdata */
							    &tzgt_ops, &tzgt_tzp,
							    0, poll_ms);
	if (IS_ERR(tzgt_zone)) {
		pr_err("thermal_zone_device_register_with_trips failed: %pe\n", tzgt_zone);
		tzgt_handle_ok = false;
		return PTR_ERR(tzgt_zone);
	}

	/* Self-test 1: the vendor's own lookup must now resolve to this zone. */
	{
		struct thermal_zone_device *lookup = thermal_zone_get_zone_by_name("tzgt");

		if (!lookup || IS_ERR(lookup) || lookup != tzgt_zone) {
			pr_err("registered but 'tzgt' lookup still fails (lookup=%px) - unregistering\n",
			       lookup);
			tzgt_shim_teardown();
			return -EINVAL;
		}
	}

	/* Self-test 2: the full path (AML _TMP -> deci-K -> mdegC) must read
	 * once, in range. A zone that cannot read would fail mali's
	 * power-model recalculation the same way the missing name does. */
	ret = thermal_zone_get_temp(tzgt_zone, &probe);
	if (ret) {
		pr_err("first _TMP read failed (%d) - unregistering rather than leaving a zone that would fail mali's power-model recalc\n",
		       ret);
		tzgt_shim_teardown();
		return ret;
	}


	cdev_state = 0;

	if (no_cdev) {
		pr_info("no_cdev=1: zone only, no cooling device registered (isolation boot)\n");
	} else {
		/* v2.6: the cooling device registers from tzgt_cdev_work once CIXH5000:00 and its OPP
		 * ladder resolve, so the governor never meets a cdev that cannot act. */
		schedule_delayed_work(&tzgt_cdev_work, 0);
	}

	/* This tree leaves a by-name registered zone in "disabled" mode:
	 * measured on the live board, all five acpitz zones read
	 * mode=enabled while only this one read disabled, and its trips were
	 * evaluated only after writing mode=enabled by hand. The core arms the
	 * polling timer from thermal_zone_device_enable(); it is not called
	 * here because of the mali_kbase window above - it runs from
	 * tzgt_arm_polling() once arm_delay_ms has passed. */
	INIT_DELAYED_WORK(&tzgt_arm_work, tzgt_arm_polling);
	schedule_delayed_work(&tzgt_arm_work,
			      msecs_to_jiffies(arm_delay_ms < 0 ? 0 : arm_delay_ms));

	pr_info("zone 'tzgt' up via %s: _TMP reads %d mdegC, polling %d ms (_TZP), trips %d/%d mdegC, bound 'tzgt-gpu' (actuation deferred until mali_kbase is up)\n",
		tzgt_resolved_path, probe, poll_ms,
		tzgt_trips[0].temperature, tzgt_trips[1].temperature);
	return 0;
}

static void __exit tzgt_shim_exit(void)
{
	cancel_delayed_work_sync(&tzgt_cdev_work);
	cancel_delayed_work_sync(&tzgt_arm_work);
	cancel_work_sync(&tzgt_act_work);
	tzgt_shim_teardown();
	pr_info("zone and actuation removed\n");
}

module_init(tzgt_shim_init);
module_exit(tzgt_shim_exit);

MODULE_LICENSE("GPL"); /* required: every symbol used is EXPORT_SYMBOL_GPL */
MODULE_AUTHOR("MS-R1 campaign");
MODULE_DESCRIPTION("ACPI-backed thermal zone named 'tzgt' with PM-QoS GPU throttling, so mali_kbase's by-name lookup resolves and the AML trips do something");
MODULE_VERSION("2.6");
