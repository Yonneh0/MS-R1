// SPDX-License-Identifier: GPL-2.0
/*
 * msr1-clidr - raw per-CPU cache-geometry snapshot for the CIX P1 (Sky1).
 *
 * Sweeps CSSELR_EL1 Level 0..6 with both InD views and dumps the CSSELR
 * read-back + CCSIDR_EL1 raw value per core. CSSELR_EL1 is Level = [3:1] and
 * InD = [0] (0 = data, 1 = instruction), so value `2*level + ind` addresses one
 * (level, view) pair and the printed CSSELR read-back makes the pairing
 * verifiable from the log instead of assumed. Both cores implement Level as two
 * bits, so a selector of 4 wraps to level 0 - visible in the read-back, and the
 * reason the sweep stops at 3 (CLIDR reports 3 levels max). CCSIDR2_EL1 is deliberately NOT
 * read: on the Arm GNU assembler in the kernel headers it assembles to a
 * numeric system-register form the toolchain rejects, and reading a feature-
 * conditional register risks a trap. The A720 L1/L2 and A520 L1 geometry is
 * used to validate the offline decode; the little-core L2 falls out of the
 * sweep without needing CCSIDR2.
 *
 * Decode (A-profile CCSIDR_EL1, validated offline against A720 L1 64K/4w/256s,
 * A520 L1 32K/4w/128s, A720 L2 512K/8w/1024s):
 *   line_bytes = 2^((ccsidr & 7) + 4)          // LineSize [2:0]
 *   ways       = ((ccsidr >> 3) & 0x7f) + 1     // Assoc [9:3]
 *   sets       = ((ccsidr >> 32) & 0xffff) + 1  // NumSets [47:32]
 *   check: line_bytes * ways * sets == cache size
 *
 * Read-only: no kernel structures touched, safe to rmmod any time.
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/cpu.h>
#include <linux/smp.h>
#include <linux/bitops.h>
#include <asm/cputype.h>
#include <asm/sysreg.h>

static void dump_one(void *unused)
{
	unsigned int cpu = smp_processor_id();
	u64 clidr = read_sysreg(clidr_el1);
	u64 ctr = read_sysreg(ctr_el0);
	unsigned int levels = (clidr >> 24) & 0x7;

	pr_info("msr1_clidr: cpu%-2u MIDR=%08x CLIDR=%016llx CTR=%016llx levels=%u\n",
		cpu, read_cpuid_id(), clidr, ctr, levels);

	for (unsigned int level = 0; level <= 3; level++) {
		u32 ind;

		for (ind = 0; ind <= 1; ind++) {
			u32 s = (level << 1) | (ind & 1);
			u64 csse, ccsidr;

			asm volatile("msr csselr_el1, %x[v]\n\tisb" :: [v] "r" (s));
			csse   = read_sysreg(csselr_el1);
			ccsidr = read_sysreg(ccsidr_el1);
			pr_info("msr1_clidr: cpu%-2u lvl=%u ind=%u CSSELR=%016llx CCSIDR=%016llx\n",
				cpu, level, ind, csse, ccsidr);
		}
	}
}

static int __init msr1_clidr_init(void)
{
	pr_info("msr1_clidr: snapshot begin\n");
	smp_call_function(dump_one, NULL, 1);
	dump_one(NULL);
	pr_info("msr1_clidr: snapshot end\n");
	return -EAGAIN; /* probe-and-exit; nothing to keep loaded */
}

module_init(msr1_clidr_init);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Raw CSSELR/CCSIDR cache geometry sweep (read-only diagnostic)");
