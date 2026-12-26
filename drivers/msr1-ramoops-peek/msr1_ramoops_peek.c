// SPDX-License-Identifier: GPL-2.0
/*
 * msr1-ramoops-peek - read the ramoops RAM region directly, bypassing pstore.
 *
 * Why this exists. pstore on this machine registers a backend and then never exposes a record:
 * a real sysrq-c panic (full oops visible in the previous boot's journal) produced no
 * /sys/fs/pstore entry, and a userspace write to /dev/pstore's pmsg produced nothing on the same
 * boot either - under both the vendor `ramoops` backend and `efi_pstore` after the ramoops node
 * was disabled. Creating a UEFI variable from Linux succeeds, so the firmware is not the blocker.
 * That leaves two possibilities, and they need opposite fixes:
 *
 *   the kernel never wrote the zone   -> pstore front-end / zone sizing problem, fix in kernel
 *   the kernel wrote it, pstore does not show it -> an exposure problem, and the panic text is
 *                                       sitting in RAM right now, readable here
 *
 * /dev/mem is not usable (reads of the region return nothing under STRICT_DEVMEM), so this module
 * maps the region with memremap() and prints what is actually there: the first bytes of the zone
 * header in hex, then every run of printable text long enough to be a log line, with its offset.
 * If a previous boot died, its text is what comes back.
 *
 *   insmod msr1_ramoops_peek.ko base=0x83d00000 size=0xa0000
 *   dmesg | sed -n '/clidr/p'   # no: see the module's own prefix below
 *   journalctl -k -b 0 | sed -n '/ramoops-peek/,$p'
 *
 * Read-only. It never writes to the region, so it cannot disturb the next boot's read.
 */
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/io.h>
#include <linux/ctype.h>
#include <linux/string.h>

#define PFX "ramoops-peek: "

static unsigned long long base = 0x83d00000ULL;
module_param(base, ullong, 0444);
MODULE_PARM_DESC(base, "physical address of the ramoops region");

static unsigned int size = 0xa0000;
module_param(size, uint, 0444);
MODULE_PARM_DESC(size, "bytes to inspect (ramoops DT says 0xa0000)");

static unsigned int maxruns = 60;
module_param(maxruns, uint, 0444);
MODULE_PARM_DESC(maxruns, "maximum printable runs to emit");

static unsigned int minlen = 24;
module_param(minlen, uint, 0444);
MODULE_PARM_DESC(minlen, "minimum length of a run to count as a log line");

static int __init peek_init(void)
{
	void *map;
	unsigned int i = 0, runs = 0, hits_panic = 0, hits_call = 0;
	unsigned long long non_zero = 0;
	char line[256];
	int llen;

	if (size == 0 || size > 4u << 20)
		return -EINVAL;

	map = memremap(base, size, MEMREMAP_WB);
	if (!map) {
		pr_err(PFX "memremap(%pap, %u) failed\n", &base, size);
		return -ENOMEM;
	}

	pr_info(PFX "region %pap %u bytes (read-only)\n", &base, size);

	/* Zone header, if the layout is fs/pstore's persistent_ram_buffer. The signature is the
	 * marker 0xacee in the top 16 bits of the first u64; print raw words and let the reader
	 * apply whichever struct version matches this kernel rather than trusting mine. */
	print_hex_dump_bytes(PFX "head: ", DUMP_PREFIX_OFFSET, map, 64);

	while (i < size && runs < maxruns) {
		u8 c = ((u8 *)map)[i];

		if (c != 0)
			non_zero++;

		if (!isprint(c) && c != '\n' && c != '\t' && c != '\r') {
			i++;
			continue;
		}

		llen = 0;
		while (i < size && llen < (int)sizeof(line) - 2) {
			c = ((u8 *)map)[i];
			if (!isprint(c) && c != '\n' && c != '\t' && c != '\r')
				break;
			line[llen++] = (c == '\n') ? '|' : (char)c;
			i++;
		}
		line[llen] = '\0';

		if ((unsigned int)llen >= minlen) {
			runs++;
			if (strstr(line, "Kernel panic"))
				hits_panic++;
			if (strstr(line, "Call trace"))
				hits_call++;
			pr_info(PFX "@0x%05x %s\n", i - llen, line);
		}
	}

	pr_info(PFX "summary: %llu non-zero bytes of %u, %u printable runs, panic strings=%u, call-trace strings=%u\n",
		non_zero, size, runs, hits_panic, hits_call);
	if (non_zero == 0)
		pr_info(PFX "region is all zero: nothing was ever written, or the reset cleared it\n");

	memunmap(map);
	/* Always fail to load cleanly: the point is the dmesg report, and leaving it loaded would
	 * hold a mapping over memory the next kernel may re-own. */
	return -EAGAIN;
}

static void __exit peek_exit(void)
{
}

module_init(peek_init);
module_exit(peek_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Read the ramoops RAM region directly to see if panic text survived");
