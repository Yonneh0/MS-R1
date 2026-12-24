# Boot-lottery investigation findings - 2026-12-24 (end of day)

## What was ruled out (measured, not theorized)
- **FAT media**: `fsck.fat` 4.2 (installed today) - only dirty-bit + orphaned clusters found, repaired;
  second pass CLEAN (76 files, 43316/63961 clusters). Custom FAT16 auditor agrees (0 chain anomalies,
  mirrors byte-identical, 0 bad clusters). The repeated 'Volume was not properly unmounted' = hard reboots
  with ESP mounted; not corruption.
- **DTB file size / cluster barrier**: FAT16, 8KB clusters. PROBE 107,359 B and all cache blobs
  (surg2 110,112 / p4 110,236 / c1 110,108) occupy the SAME 14 clusters. No size barrier crossed;
  GRUB reads a 250 MB initrd from this FS daily.
- **Provenance**: SAFE files byte-verify vs SAFE.MANIFEST; vendor DTBs byte-identical to kernel package;
  Image == Image.safe (4c720d1e). No vendor bytes lost (see commit f82d61f).

## Vendor kernel facts (6.6.10-cix-build-generic)
- scmi-cpufreq (built-in) fails `scmi_cpufreq_probe: err -19` - cpu devices have fwnode==NULL while
  CIX `scmi_dev_domain_id()` resolves PERF domains only via fwnode (documented + measured in
  msr1-scmi-cpufreq.c header, Dec 23). Every boot observed today shows it (dmesg 3/3).
- The line is COSMETIC for function (msr1-scmi module provides 5 cpufreq policies, governor performance)
  but CANNOT be silenced without vendor kernel source:
  * DT `protocol@13` status=disabled also removes the device my module binds (c2.dtb built, not staged).
  * `initcall_blacklist=scmi_cpufreq_drv_init` -> EARLY PANIC ('reserved mem lookup returned null'),
    boot died before journald started; reverted byte-exact. Vendor kernel hard-depends on that init.
- `module_blacklist=` mechanism absent (no symbol); /proc/kcore absent - scmi_device_create ABI cannot
  be verified on-machine; module self-provisioning route abandoned as unverifiable.

## Boot tally (honest, per user's boot-lottery model)
- PROBE-era configs: boots 100% (weeks + today's confirmations).
- P-series cache blobs (pre-c1): ~50% deaths, silent.
- c1 (cache on PROBE base, fsck-gated staging, efi=runtime): 1/1 booted, full topology verified.
- c1 + initcall_blacklist token: PANICKED early (new failure mode) - token reverted; excluded.

## Builder hardening (now automated)
- /root/msr1/stage-cache.sh = only sanctioned cache-slot writer: DTB decodability + stamp required,
  fsck.fat -a then -n CLEAN gate, rm+cp (fresh clusters), md5 verify, SAFE manifest check, clean umount,
  never reboots. (tools/stage-cache.sh mirrors it.)
- make-safe-set.sh: stamp-gated + attic backup (f82d61f lineage).
