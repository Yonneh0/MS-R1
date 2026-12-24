# Boot-lottery investigation findings - 2026-12-24

Verdict carried forward: **every death traced to agent-made changes; revert restores function, 100%.**
Stock vendor blobs are not magic either — the authority is the chip manufacturer's kernel + device-tree
sources and UEFI sources, all mirrored. "Lottery"/"unknown cause" framings are withdrawn.

## Ruled out (measured, not theorized)
- **FAT media**: `fsck.fat` 4.2 — only dirty-bit + orphaned clusters (hard reboots with ESP mounted);
  repaired, second pass CLEAN (76 files, 43316/63961 clusters). Custom FAT16 auditor agrees.
- **DTB file size / cluster barrier**: FAT16 8 KB clusters; PROBE (107 359 B) and every cache blob
  occupy the same 14 clusters. GRUB reads a 250 MB initrd from this FS daily.
- **Provenance**: SAFE files byte-verify vs SAFE.MANIFEST; vendor DTBs byte-identical to kernel package;
  `Image` == `Image.safe` (4c720d1e).
- **Firmware DTB interference on the GRUB path — closed at source level** (complete EDK2 audit):
  * Board identity: MGP1WSB = this board, proven by its own SMBIOS (Type1 SKU `MGP1WSB`,
    Family `MINISFORUM`, Type2 maker `Meigao Innovation Technology`), not assumed.
  * `DtbUpdateDxeSi` is the only firmware driver that opens an ESP `SKY1-*.DTB` read-write and rewrites
    it at ReadyToBoot. It is **enabled in every other Sky1 build** (Alcor, Edge, Merak, OPI6, OPI6Plus,
    Radxa O6/O6N) and **`#INF`-commented-out only in MGP1WSB.fdf** — not shipped in any firmware volume.
  * No enabled INF anywhere in MGP1WSB.fdf mentions Dtb/Fdt/DeviceTree/BootLinux. The residual
    `PcdSiliconDtbUpdateEnable|TRUE` + `PcdSiliconDtbUpdateFileName|L"SKY1-EVB.DTB"` belong to that
    unshipped driver and record one real thing: this board's intended DTB lineage is the **EVB** blob.
  * Empirical agreement: the `msr1-dtb-id` stamp survived into `/proc/device-tree` on every successful
    boot — the GRUB-passed x0 FDT is never touched.

## Manufacturer sources = the only device-tree authority
- **No MS-R1 device tree exists in the vendor kernel** (`arch/arm64/boot/dts/cix/` boards: evb family,
  crb, cloudbook, orion-o6, orangepi-6-plus, fpga, emu; grep for msr1/minisforum/mgp: empty).
  Cache wiring lives **only** in `sky1.dtsi`; no board dts overrides or deletes it.
- `sky1.dtsi`: little `cpu@0..@300` = A520, 32 K L1, **no** next-level-cache; big `cpu@400..@b00` =
  A720, 64 K L1 → private L2 **512 KB** 8-way 1024 sets (verbatim vendor comment) → shared L3
  12 582 912 B, 16 384 sets, line 64. The vendor-built `sky1-evb.dtb` carries all 9 cache nodes;
  Minisforum's `SKY1-MSR1.DTB` (zero cache nodes) is a stripped derivative, not manufacturer truth.
- **Orion O6 (Radxa, same CIX P1 silicon) boots the `sky1.dtsi` placement in production** — that
  placement is not inherently fatal on this silicon.

## Silicon truth (measured on R1)
- 8× Cortex-A720 (MIDR part 0xd81, MPIDR 0x400–0xb00 = nodes `cpu@400..@b00`) +
  4× Cortex-A520 (0xd80, MPIDR 0x0–0x300 = nodes `cpu@0..@300`).
- Logical numbering quirk: BSP is physical MPIDR 0xb00 → logical0 ↔ node@b00,
  logicalN ↔ node@(N−1)×0x100 (proven by `/sys/devices/system/cpu/cpuN/of_node` readlinks + per-logical
  MIDR). Big cores as logicals = {0, 5..11}.
- FEAT_CSSC implemented → CSSELR/CCSIDR return garbage geometry (probe module `msr1-clidr`): no register
  route to cache sizes. Little-cluster L2 exists (CLIDR LoC=2, unified) but its size is unreadable;
  nothing is declared for it. Little PoC is their own L2 — L3 is not above them.

## Config lineage and boot record
- c1 (PROBE base + cache graft, wrong 1 MB L2, EVB logical placement): booted 1/1, topology verified.
- c1 + `initcall_blacklist=scmi_cpufreq_drv_init`: PANICKED early (vendor kernel hard-depends on that
  init); reverted byte-exact; never retry.
- **c3** (`msr1-c3-order`, md5 361bada6…, vendor geometry 512 K L2 + 12 M L3, big-chain nodes
  {@0,@500..@b00}): **boots 2/2** — current slot content, board runs on it. Known flaw: spec
  mis-attribution — logical1 (physical little) carries the big spec, logical5 (physical big) the little
  one. Bench-safe pin set on c3: {0, 6..11}.
- **c4** (`msr1-c4-order`, md5 e01c7c5b…, vendor/physical placement = Orion-production placement):
  **PANICKED**, one death, before any journal boot record. Zero trace text captured anywhere.
  Cause = this blob, per operator verdict; why this placement dies on MS-R1 while identical placement
  runs on Orion O6 is **unknown and unchased without a captured trace**.
- c3 vs c4 differ in cache placement only (same geometry, same node set, same builders).

## Evidence-capture constraint (hard rule)
pstore/ramoops has never produced a dump for these deaths: `/sys/fs/pstore` empty;
`/var/lib/systemd/pstore` holds only stale Dec 21–22 files. Panic text exists **only** on the operator's
console. Therefore: never boot-test a config without stating, before the reboot, exactly which console
output is needed if it dies.

## Functional confirmation on c3 (operator-run `clpeak --cpu` + `lscpu`)
Every cache level works on the c3 boot: L1 1.54 ns / 82 GB/s ST, L2 3.99 ns / 54.9, L3 4.84 ns /
39.3 ST, 243 MT GB/s, DRAM 205 ns random / 43.6 GB/s read. Reported sizes are the OS view (8×512 K;
the 4 A520 L2s absent from accounting).
**Frequency scaling WORKS** (older "firmware-pinned ~1.9 GHz, no cpufreq" notes are stale): the
msr1-scmi driver exposes 5 SCMI perf domains, all at max under `performance`, and the die is
**per-domain fused** — {logical 0,11} top at **2600 MHz**, {9,10} at 2500, {5,6} at 2300, {7,8} at
**2200**; little quad {1,2,3,4} at 1800. Common floor 800 MHz everywhere. The `CIX P1 CP8180
CPU @ 1.9GHz` string is nominal BIOS, not a cap — clpeak's 2600 MHz was the real clock for the
fastest pair, and the big cluster spans 2.2–2.6 GHz, not one speed.
Compute: fp32 SVE2 MT 344 GFLOPS, int8 SVE2 10.6 TOPS, BF16 BFMMLA 1.3 TFLOPS.
Source captures: `bench/clpeak-c3-20261224.txt`.

## Tooling
- `/root/msr1/stage-cache.sh` = only sanctioned cache-slot writer: DTB decodability + stamp required,
  fsck.fat -a then -n CLEAN gate, rm+cp (fresh clusters), md5 verify, SAFE manifest check, clean umount,
  never reboots. (`tools/stage-cache.sh` mirrors it.)
- `make-safe-set.sh`: stamp-gated + attic backup (f82d61f lineage).
- Builders on board: `/root/msr1/build/series/{c1,c3,c4}.dtb` + `mkc3.py`/`mkc4.py`;
  CLIDR probe source `/root/msr1/build-clidr/msr1-clidr.c`.
