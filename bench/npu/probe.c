// SPDX-License-Identifier: GPL-2.0
// AIPU KMD ABI probe. Opens /dev/aipu and issues AIPU_IOCTL_QUERY_CAP using the kernel driver's
// own UAPI header, printing the hardware the KMD reports. Written against the **6.0.1** UAPI.
// Result is itself the finding: QUERY_CAP answers on KMD 6.0.1 (en_core_cnt=3) and returns ENOTTY
// on the shipping 5.11.0 — proving the ioctl ABI changed between them, so the KMD cannot be bumped
// without the matching UMD. No vendor userspace/demos involved.
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <errno.h>
#include "armchina_aipu.h"

int main(void)
{
	struct aipu_cap cap;
	int fd = open("/dev/aipu", O_RDWR);
	if (fd < 0) { printf("open /dev/aipu: %s\n", strerror(errno)); return 1; }

	if (ioctl(fd, AIPU_IOCTL_QUERY_CAP, &cap) < 0) {
		printf("QUERY_CAP: %s\n", strerror(errno));
		close(fd);
		return 2;
	}

	printf("NPU KMD answers QUERY_CAP\n");
	printf("  partitions      : %u\n", cap.partition_cnt);
	printf("  asid_cnt        : %u\n", cap.asid_cnt);
	printf("  dtcm_size       : %u\n", cap.dtcm_size);
	printf("  gm0 / gm1       : %u / %u\n", cap.gm0_size, cap.gm1_size);
	printf("  part0 arch/ver  : %u / %u\n", cap.partition_cap.arch, cap.partition_cap.version);
	printf("  part0 clusters  : %u\n", cap.partition_cap.cluster_cnt);
	for (__u32 i = 0; i < cap.partition_cap.cluster_cnt && i < 8; i++)
		printf("    cluster%u core_cnt=%u en_core_cnt=%u tec_cnt=%u\n",
		       i, cap.partition_cap.clusters[i].core_cnt,
		       cap.partition_cap.clusters[i].en_core_cnt,
		       cap.partition_cap.clusters[i].tec_cnt);
	close(fd);
	return 0;
}
