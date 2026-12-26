// SPDX-License-Identifier: GPL-2.0
// Ask the AIPU kernel driver what hardware it found, through its own ABI.
//
// WHY: the driver's probe line `configure cluster #0 done: en_core_cnt N` is the only published
// evidence about core count, and `NPU core num is 3` is a compile-time constant (sky1.c prints
// CIX_NPU_PD_NUM). QUERY_CAP / QUERY_PARTITION_CAP return the same values the driver cached from
// its register reads - core_cnt ("total core count in this cluster"), en_core_cnt, tec_cnt, plus
// DTCM/GM sizes and ASIDs - so this is how the capability read is checked **without touching
// MMIO from userspace** (see docs/platform/npu-zhouyi.md sec.1: reading an offset in an unpowered
// partition wedges the bus and the board self-reboots through an SError).
//
// BUILD: needs the UAPI header from the KMD source tree the running module was built from:
//   cp /usr/src/aipu-5.11.0/armchina-npu/include/armchina_aipu.h .
//   gcc -O2 -o msr1-npucap probe.c
// The ioctl request numbers are _IOR('A',0/1,struct), i.e. they encode the struct size: building
// against a header that differs from the loaded module's own yields ENOTTY, which is a
// header/module mismatch, not a missing feature. Compare `md5sum` of the header against the tree
// the module came from before believing a failure.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <errno.h>
#include "armchina_aipu.h"

static void dump_partition(const struct aipu_partition_cap *p)
{
	__u32 i;

	printf("  partition id=%u arch=%u isa_version=%u config=%u reg_base=0x%llx cluster_cnt=%u\n",
	       p->id, p->arch, p->version, p->config,
	       (unsigned long long)p->info.reg_base, p->cluster_cnt);
	for (i = 0; i < p->cluster_cnt && i < 8; i++)
		printf("    cluster%u core_cnt=%u en_core_cnt=%u tec_cnt=%u\n", i,
		       p->clusters[i].core_cnt, p->clusters[i].en_core_cnt,
		       p->clusters[i].tec_cnt);
}

int main(void)
{
	struct aipu_cap cap;
	struct aipu_partition_cap *parts;
	int fd, ret;
	__u32 n, i;

	fd = open("/dev/aipu", O_RDWR);
	if (fd < 0) {
		printf("open /dev/aipu: %s\n", strerror(errno));
		return 1;
	}

	memset(&cap, 0, sizeof(cap));
	if (ioctl(fd, AIPU_IOCTL_QUERY_CAP, &cap) < 0) {
		printf("QUERY_CAP: %s (errno %d)\n", strerror(errno), errno);
		close(fd);
		return 2;
	}

	printf("QUERY_CAP ok  sizeof(aipu_cap)=%zu\n", sizeof(cap));
	printf("  partitions=%u asid_cnt=%u is_homogeneous=%u\n",
	       cap.partition_cnt, cap.asid_cnt, cap.is_homogeneous);
	printf("  dtcm_base=0x%llx dtcm_size=%u gm0=%u gm1=%u\n",
	       (unsigned long long)cap.dtcm_base, cap.dtcm_size, cap.gm0_size, cap.gm1_size);
	dump_partition(&cap.partition_cap);

	/* aipu_cap embeds exactly one partition; the per-partition array comes from the second
	 * ioctl, which copies partition_cnt * sizeof(struct aipu_partition_cap). */
	n = cap.partition_cnt;
	if (n > 1) {
		parts = calloc(n, sizeof(*parts));
		if (!parts) {
			printf("calloc failed\n");
			close(fd);
			return 3;
		}
		memset(parts, 0, n * sizeof(*parts));
		ret = ioctl(fd, AIPU_IOCTL_QUERY_PARTITION_CAP, parts);
		if (ret < 0)
			printf("QUERY_PARTITION_CAP: %s (errno %d)\n", strerror(errno), errno);
		else
			for (i = 0; i < n; i++)
				dump_partition(&parts[i]);
		free(parts);
	}

	close(fd);
	return 0;
}
