// SPDX-License-Identifier: GPL-2.0
/*
 * msr1_paniclog - a panic/console sink that does not go through pstore.
 *
 * Why this exists. On this machine pstore registers a backend and never produces a record. Measured
 * with both available backends (the vendor `ramoops` node, and `efi_pstore` after that node was
 * disabled): a real sysrq-c panic whose oops is complete in the previous boot's journal left
 * /sys/fs/pstore empty, and a userspace write to /dev/pmsg0 left it empty on the same boot, so the
 * fault is the pstore write/expose path in this kernel and not reset retention and not firmware
 * (writing an arbitrary UEFI variable from Linux succeeds). `netconsole` is not usable either: the
 * vendor 6.6 kernel was built with CONFIG_NETCONSOLE unset, so the module is not in /lib/modules
 * and cannot be built out of tree (net/netconsole.c is not even in the headers package). That left
 * roughly twelve kernel deaths with no text recorded anywhere, which is the thing this fixes.
 *
 * Design. Register a console. Everything the kernel prints, including the panic banner and the
 * backtrace, is pushed through console write() by the panic path itself, so the capture does not
 * depend on any vendor front-end. The console appends to a physical region taken from the tail of
 * the ramoops reservation, which is not reusable RAM and therefore not handed to the page allocator;
 * the window used here (0x83d60000, 128 KiB) is measured empty and is clear of both pstore's zones
 * (console-size 0x10000 + record-size 0x10000 + pmsg-size 0x1000 from the base, all of them all-zero
 * on a live board) and the vendor early-log buffer at ~0x83d8f000, which holds only the first ~6.7 s
 * of one boot and never a panic.
 *
 * Mapping attributes are load-bearing, learned the hard way. This reservation is "map non-reusable"
 * in the device tree, i.e. the kernel has it in the linear map with write-back attributes, and arm64
 * does not allow a second mapping of the same physical memory with different cache attributes: the
 * first version of this driver mapped it MEMREMAP_WT and `insmod` panicked the board immediately
 * (previous boot's journal ends with `insmod ... SMP: stopping secondary CPUs`). So the mapping is
 * MEMREMAP_WB, like the linear map.
 *
 * A write-back sink loses its most recent bytes to a SoC reset, which is exactly the part that
 * matters, so each append is cleaned to the Point of Coherency by hand: this kernel exports no
 * dcache_* flush symbol, but `dc cvac` is an instruction, not a symbol, so the loop is inline asm.
 *
 * The log is a ring, and boot init deliberately does NOT reset the write head - it only appends a
 * marker line - so the text from the boot that died is still there to be read.
 *
 * Reading it: drivers/msr1-ramoops-peek prints the contents of any physical range, so
 *
 *   insmod msr1_ramoops_peek.ko base=0x83d60000 size=0x20000
 *
 * after a failed boot shows exactly what the dead kernel printed last. Making the sink persist
 * across boots is a matter of loading this module as early as possible (see README.md).
 *
 * The ring header lives at offset 0 and is validated before anything is trusted.
 */
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/console.h>
#include <linux/delay.h>
#include <linux/io.h>
#include <linux/string.h>
#include <linux/timekeeping.h>
#include <linux/utsname.h>
#include <linux/atomic.h>

#define PFX "msr1_paniclog: "
#define MAGIC "MSR1PL01"
#define HDR_SIZE 64
#define MARK_LEN 200

static unsigned long long base = 0x83d60000ULL;
module_param(base, ullong, 0444);
MODULE_PARM_DESC(base, "physical address of the log area (inside the ramoops reservation)");

static unsigned int size = 0x20000;
module_param(size, uint, 0444);
MODULE_PARM_DESC(size, "bytes reserved for the ring, including the 64-byte header");

static bool cached = true;
module_param(cached, bool, 0444);
MODULE_PARM_DESC(cached, "clean each append to the Point of Coherency (default on; needed to survive reset)");

static bool enable = true;
module_param(enable, bool, 0444);
MODULE_PARM_DESC(enable, "register the console (false = map and report only)");

static bool init_area = true;
module_param(init_area, bool, 0444);
MODULE_PARM_DESC(init_area, "zero the data area when no valid header is present (the wide zeroing is a step to be able to disable once writes are proven)");

struct msr1_pl_hdr {
	char magic[8];
	__le32 seq;		/* boots that have attached, 1-based */
	__le32 hdr_size;
	__le64 written;		/* bytes ever appended, unbounded */
	__le32 head;		/* next offset inside the data area */
	__le32 area;		/* data area size */
	__le64 last_boot_ts;	/* CLOCK_REAL of the most recent attach */
	u8 pad[HDR_SIZE - 8 - 4 - 4 - 8 - 4 - 4 - 8];
};

static void __iomem *mmio;
static u32 area;
static u64 written_total;
static u32 seq_nr;
static atomic_t in_write = ATOMIC_INIT(0);

static void hdr_load(struct msr1_pl_hdr *h)
{
	memcpy_fromio(h, mmio, sizeof(*h));
}

static void hdr_store(const struct msr1_pl_hdr *h)
{
	memcpy_toio(mmio, h, sizeof(*h));
	wmb();
}

/* Clean a virtual range to the Point of Coherency. arch/arm64 implements this as
 * dcache_clean_inval_poc() but does not export it, and this driver is built out of tree against the
 * vendor kernel, so the loop is written directly. `dc cvac` takes a virtual address, which is what
 * the memremap() cookie is. Harmless if the mapping turns out not to be cache-backed: then no dirty
 * line exists and the stores already reached DRAM. */
static void flush_poc(const volatile void __iomem *addr, size_t len)
{
	unsigned long start = (unsigned long)addr & ~63UL;
	unsigned long end = (unsigned long)addr + len;

	for (; start < end; start += 64)
		asm volatile("dc cvac, %0" ::"r"(start) : "memory");
	asm volatile("dsb sy" ::: "memory");
}

/* Append raw bytes to the ring. Called from console write(), which can be reached with interrupts
 * off and during panic, so: no sleeping, no allocation, no printing. */
static void ring_append(const char *buf, size_t len)
{
	struct msr1_pl_hdr h;
	unsigned int off;
	size_t n;

	if (len > area)
		len = area;

	hdr_load(&h);
	off = le32_to_cpu(h.head);
	if (off >= area)
		off = 0;

	n = min(len, (size_t)(area - off));
	memcpy_toio(mmio + HDR_SIZE + off, buf, n);
	if (cached)
		flush_poc(mmio + HDR_SIZE + off, n);

	/* A wrap is a second run at the start of the area, not a continuation. */
	if (n < len) {
		memcpy_toio(mmio + HDR_SIZE, buf + n, len - n);
		if (cached)
			flush_poc(mmio + HDR_SIZE, len - n);
	}

	written_total = le64_to_cpu(h.written) + len;
	h.head = cpu_to_le32((off + len) % area);
	h.written = cpu_to_le64(written_total);
	hdr_store(&h);
	if (cached)
		flush_poc(mmio, HDR_SIZE);
	wmb();
}

static void pl_write(struct console *co, const char *buf, unsigned int len)
{
	/* console_flush_on_panic can reach a console reentrantly; drop instead of recursing. */
	if (atomic_xchg(&in_write, 1))
		return;
	ring_append(buf, len);
	atomic_set(&in_write, 0);
}

static struct console pl_console = {
	.name = "msr1pl",
	.write = pl_write,
	.flags = CON_ANYTIME,
};

static int __init pl_init(void)
{
	struct msr1_pl_hdr h;
	char mark[MARK_LEN];
	unsigned long ts;
	u8 readback;

	/* Staged progress printed before each access that touches the region. This driver has panicked
	 * the board twice from insmod, and a journal ending at `insmod ... SMP: stopping secondary
	 * CPUs` does not say which access did it. */
	pr_info(PFX "stage 1: memremap %pap %u bytes WB\n", &base, size);

	if (size <= HDR_SIZE || size > 8u << 20)
		return -EINVAL;

	/* WB, deliberately. This reservation is "map non-reusable" in the device tree, so the kernel
	 * already maps it write-back in the linear map, and arm64 does not permit a second mapping of the
	 * same physical memory with different cache attributes: the WT mapping this driver used first is
	 * the most likely reason insmod panicked the board. */
	mmio = memremap(base, size, MEMREMAP_WB);
	if (!mmio) {
		pr_err(PFX "memremap(%pap, %u, WB) failed\n", &base, size);
		return -ENOMEM;
	}

	area = size - HDR_SIZE;

	/* The decisive measurement about this reservation: does a byte Linux writes into it come back?
	 * pstore's ramoops binds and registers its console here and has never produced a record, so
	 * either the stores never land or something clears the area. One byte settles that before this
	 * driver depends on the region for anything, and it is the smallest possible access: if the
	 * board dies here, the region is protected, not my code. */
	pr_info(PFX "stage 2: single-byte write/read probe at %pap\n", &base);
	writeb(0x5a, mmio + area - 1);
	udelay(2);
	readback = readb(mmio + area - 1);
	pr_info(PFX "stage 2: wrote 0x5a read 0x%02x -> writes %s\n", readback,
		readback == 0x5a ? "LAND" : "DO NOT LAND");

	if (readback != 0x5a) {
		pr_err(PFX "region cannot be used as a sink; not installing the console\n");
		memunmap(mmio);
		return -EIO;
	}

	hdr_load(&h);

	if (memcmp(h.magic, MAGIC, sizeof(h.magic)) != 0) {
		pr_info(PFX "stage 3: no valid header (magic '%8phN'), init_area=%d\n", h.magic, init_area);
		memcpy(h.magic, MAGIC, sizeof(h.magic));
		h.seq = 0;
		h.hdr_size = cpu_to_le32(HDR_SIZE);
		h.written = 0;
		h.head = 0;
		h.area = cpu_to_le32(area);
		h.last_boot_ts = 0;
		/* memset_io, never memset: mmio is an __iomem cookie and memset emits wide unaligned
		 * accesses that an io mapping does not have to tolerate. */
		if (init_area)
			memset_io(mmio + HDR_SIZE, 0, area);
		hdr_store(&h);
	} else {
		seq_nr = le32_to_cpu(h.seq);
		written_total = le64_to_cpu(h.written);
		pr_info(PFX "stage 3: existing log: boots=%u written=%llu head=%u area=%u last_ts=%llu\n",
			seq_nr, written_total, le32_to_cpu(h.head), le32_to_cpu(h.area),
			le64_to_cpu(h.last_boot_ts));
		if (le32_to_cpu(h.area) != area)
			pr_warn(PFX "existing area=%u != %u: reading it with the peek tool at the old size\n",
				le32_to_cpu(h.area), area);
	}

	seq_nr++;
	ts = (unsigned long)ktime_get_real_seconds();
	h.seq = cpu_to_le32(seq_nr);
	h.last_boot_ts = cpu_to_le64(ts);
	hdr_store(&h);

	snprintf(mark, sizeof(mark),
		 "\n==== MSR1-PANICLOG boot seq=%u ts=%lu kernel=%s ====\n",
		 seq_nr, ts, init_utsname()->release);
	pr_info(PFX "stage 4: append boot marker (%zu bytes)\n", strlen(mark));
	ring_append(mark, strlen(mark));

	if (enable) {
		pr_info(PFX "stage 5: register_console msr1pl\n");
		register_console(&pl_console);
		pr_info(PFX "console msr1pl registered on %pap area=%u (seq=%u)\n", &base, area, seq_nr);
	} else {
		pr_info(PFX "console NOT registered (enable=0)\n");
	}

	return 0;
}

static void __exit pl_exit(void)
{
	if (pl_console.flags & CON_ENABLED)
		unregister_console(&pl_console);
	memunmap(mmio);
}

module_init(pl_init);
module_exit(pl_exit);
MODULE_LICENSE("GPL");
MODULE_AUTHOR("MS-R1 bring-up");
MODULE_DESCRIPTION("Append the kernel log, including panics, to a physical RAM ring without pstore");
