# Memory subsystem — MS-R1 (CIX CD8180: 4 channels, 128-bit LPDDR5-6400, ECC on)

> Geometry, how Linux actually learns about the RAM, and the two device-tree defects that follow from
> it. The DRAM *rate* story (5500 ↔ 6400 overclock, the memconfig blob, the flash ledger) lives in
> [`FACTS.md`](../../FACTS.md) §4 and is not repeated here; this file is about **what the memory looks
> like to the kernel**.

## 1. Geometry (measured)

```sh
dmidecode -t 16 | egrep 'Use|Error Correction|Number Of Devices'
dmidecode -t 17 | egrep 'Size:|Total Width|Data Width|Configured Memory Speed'
```

| Field | Value (×4 devices) |
|---|---|
| `dmidecode -t 16` → Use | System Memory |
| `dmidecode -t 16` → Error Correction Type | **Single-bit ECC** |
| `dmidecode -t 16` → Number Of Devices | 4 |
| `dmidecode -t 17` → Size | 16 GB each |
| `dmidecode -t 17` → Total Width / Data Width | 32 bits / 32 bits |
| `dmidecode -t 17` → Configured Memory Speed | 6400 MT/s |

**4 × 32-bit = a 128-bit memory bus**, LPDDR5, ECC enabled by firmware. That matches the public spec —
[SBCwiki MS-R1](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/boards/minisforum-ms-r1/) and the
[SoC page](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/) both say "LPDDR5-6400, 128-bit, up to
64 GB (4/8/16/32/64 GB configurations)", and the board table adds "ECC supported, reduces usable memory by
one eighth when enabled". The wiki's board row lists LPDDR5-**5500**; that is the stock profile — this unit
runs 6400 (FACTS §4, verified there from `clk_summary` independently of SMBIOS).

Do **not** read `Total Width == Data Width == 32` as "no ECC": SMBIOS is counting the data width of each
device here, and the ECC bits are not folded into that number. The field that states ECC is
`Error Correction Type`, and it says Single-bit. The clock tree corroborates the channel count
independently of SMBIOS: `ddrc0_apb … ddrc3_apb` and `ddr_phy0 … ddr_phy3` all exist in
`/sys/kernel/debug/clk/clk_summary`, and FACTS §4 quotes `ddrc0..3_dficlk` — four of them.

**This width is the only basis for a bandwidth figure.** 128-bit at 6400 MT/s is **102.4 GB/s**
theoretical (88 GB/s at 5500). Measured STREAM here is ~42.7 GB/s at 5500 and ~44.2 GB/s at 6400 —
+3.6 % throughput for a +16 % rate change, which is itself the evidence that DRAM rate is not what caps
that measurement (`firmware/MEM-6400.md` attributes it to the `ci700_gclk0` fabric clock). So ~44 GB/s
is roughly **43 % of the bus's theoretical peak**, in one measured configuration, and FACTS §4 states it
is not a machine-wide ceiling. A number that lands on a ~50 GB/s "peak" has assumed a 64-bit bus and is
wrong by a factor of two.

`MemTotal` = 65,328,628 kB, and there is **no `mem=` on the kernel cmdline**.

## 2. How the kernel gets its RAM (so: why a wrong DT memory node is invisible)

```sh
grep "System RAM" /proc/iomem
```

Seven ranges, not one bank:

```
85000000-85efffff    86000000-bcdfffff    bde00000-cddfffff    d1000000-fffdffff
ffff0000-ffffdfff    100000000-7f0ccffff  8000000000-887fffffff
```

The last one is a **32 GiB bank at the 512 GiB offset** (`0x80_0000_0000`) — this is not a flat
"RAM starts at 2 GiB" platform.

**The map is the UEFI memory map, not the device tree.** The live tree exports exactly one memory
node, `memory@80000000`, with `reg` `<0x00 0x80000000 0x01 0x00>` - §3's vendor 4 GiB node, verbatim -
and nothing rewrites it (`od -An -tx1 -v /proc/device-tree/memory*/reg`, and `ls -d
/proc/device-tree/memory*` = one entry). Yet the kernel maps all seven ranges, because the kernel
discards the device tree's answer deliberately on a UEFI boot:

| step | code | effect |
|---|---|---|
| DT memory node -> `memblock` | `arch/arm64/kernel/setup.c:184,197` -> `drivers/of/fdt.c:1293,1305,1139` | the 4 GiB node IS added, first |
| `efi_init()` | `setup.c:340` -> `drivers/firmware/efi/efi-init.c:210` | runs before `unflatten_device_tree()` (`setup.c:359`) |
| the wipe | `efi-init.c:167` `memblock_remove(0, PHYS_ADDR_MAX)` | its own comment (`:163-166`): any memblock so far "originates from memory nodes in the DT, and UEFI uses its own memory map instead"
| the re-add | `efi-init.c:169,195` `for_each_efi_memory_desc` -> `early_init_dt_add_memory_arch()` | every EFI RAM region = the seven ranges; `:197-199` marks non-usable types `nomap` |
| non-UEFI fallback | `efi-init.c:216-218` `if (!efi_system_table) return;` | with no `linux,uefi-*` in `/chosen` the wipe never runs, so the DT node IS the source |

That is the whole dependency §3 needs: the vendor node is inert on the boot path measured here and
load-bearing on the other one. Two DT routes do survive the wipe and land on top of the EFI map -
`/reserved-memory` and `/memreserve/` - via `early_init_fdt_scan_reserved_mem()`
(`drivers/of/fdt.c:631`, called from `arch/arm64/mm/init.c:444`, which `setup.c:349` reaches after
`efi_init`). The kernel-dump carve-out is not a DT reservation at all: `kernel_dump_mem_reserve()`
(`drivers/soc/cix/cix_dst/memory_dump/kernel_dump.c:308`) takes `0x7f0cd0000-0x7ffffffff` at runtime,
which is why that range reads as reserved with no DT node naming it.

## 3. Defect, open — the DT `memory` node claims 4 GiB

`dtb/msr1-c8.dts:541-546` (identical in `dtb/sky1-msr1.dts:670-673`, `dtb/msr1-c5.dts:555`,
`dtb/msr1-c7.dts:521`, `dtb/factory/sky1-evb.dts:346` — it comes from the vendor blob):

```
memory@80000000 {
        #address-cells = <0x02>;
        #size-cells = <0x02>;
        device_type = "memory";
        reg = <0x00 0x80000000 0x01 0x00>;        /* 4 GiB */
};
```

It is the **only** `device_type = "memory"` node in the live tree — `grep` for `memory@` also finds
`/reserved-memory/memory@90000000`, which is a disabled `shared-dma-pool` and not RAM; don't confuse them.

*Current effect: none.* The box runs with 62.3 GiB, which is proof the running kernel did not size itself
from this node (§2).
*Latent effect: severe.* Anything that honours the DTB — `kexec --devicetree`, a non-EFI loader, a direct/
fastboot image, or a 6.18 bring-up that reads the tree earlier — would cripple the machine to 4 GiB, and
the upper bank at `0x80_0000_0000` would not even be in the address map it builds.

Fix belongs in **c8 (TEST slot)** — PROD `SKY1-MSR1-PROD.DTB` is frozen
([`boot-chain.md`](boot-chain.md)). The honest values are the measured §2 ranges written verbatim
(`reg = <0x00 0x85000000 0x00 0x0f000000>, …`), not a rounded single span: the holes are real
(firmware, `dpu_gop@84800000`, `mali_protected@bce00000`, `vpu_private@bde00000` … see
`dtb/msr1-c8.dts:548-660`) and reserved-memory nodes exist to carve them out — a span that swallows them is
a different bug. Written into `dtb/msr1-c8.dts` (7 spans, 65,146 MiB) and asserted by
`dtb/check_tree.py`: a memory node must reach above 4 GiB, must cover >= 60 GiB, and every `reg` cell must
fit one 32-bit cell. That last assertion is load-bearing: reading a multi-range `reg` tolerantly reports
`<0x00 0x100000000 0x06 0xf0cd0000>` as a correct base while `dtc` refuses the same line outright
(`Value out of range for 32-bit array element`), so without it a tree that cannot compile passes every
value check in the source gate. The tree compiles (110,309 B, `dtc` on the board) and passes the gate as
`make` runs it: `make check-c8 BASE_BLOB=/usr/src/msr1/ref/SKY1-MSR1.dtb` — that blob being the vendor
`SKY1-MSR1.DTB` (md5 `411bc0731e1ab3938a907ddba10df7cf`) these hand trees were decompiled from — which
round-trips the blob through `dtc` into `build/vendor-roundtrip.dtc.log` and then runs
`gate.py --dtb build/c8.dtb --variant cache --cache-model hw --id-file build/c8.id --base-log …`.
Verdict: `PASS reg-format 10 reg_format warnings, base blob 10 (must not grow)` and
`PASS warning-classes ours=29 kinds factory=29 kinds`, so `build/c8.gate` exists and `make stage-c8` is
allowed. The 10 `dp@…/ports/port@N: property has invalid length` warnings are inherited from the vendor
blob, which is exactly why the hand-tree rule caps them at the baseline instead of demanding zero
(`dtb/gate.py:47-50,85-87`). Note that `gate.py`'s policy switches are `--variant` and `--cache-model`,
not the file name: `--variant cache` selects "this tree claims a cache topology" (`gate.py:270`) and
`--cache-model hw` selects the CLIDR truth (`cpu-cache.md` §5); passing `--variant msr1-c8` instead asks
for a cache-free tree and fails `cache-absent` on c8's cache nodes, which would be a measurement of the
wrong question. Staged to TEST (`SKY1-MSR1-TEST.DTB` md5 `b0d3b2ebdade953369f482c649f1870d`) and
**booted once — it is not deployable as written**: the board died before `printk: console
[ramoops-1] enabled` (~0.02 s), which turns out to explain nothing: pstore never records on this
board at any timing ([`dmesg-triage.md`](dmesg-triage.md) A3). It left no on-board record and looped
until the operator broke the loop by hand ([`recovery-runbook.md`](recovery-runbook.md) Rung 1).
`gate.py` passing a compile is not a deployability result.

Two things that follow from that, both structural rather than cosmetic. **(1) `c8` is three changes at
once** — hardware cache topology, the binding fixes, and the memory spans — so a failure it produces
cannot be attributed. The next artifact is one delta at a time: `msr1-c9.dts` = the *booted* `c5`
plus the memory node alone. Booting it needs a person at entry 5 — kexec cannot carry a device tree
(`recovery-runbook.md` Rung 1, `kernel-upgrade.md` §10.4) — so `c8`'s cache/binding changes stay gated
behind it rather than being bundled again. **(2) The span list itself
is derived from the wrong source.** §2's ranges are the *post-reservation* `System RAM` map, so they
omit `0x80000000-0x84ffffff` entirely — real RAM that the vendor node covers and that
`/reserved-memory` exists to carve piece by piece (the PROD tree carves `0x82500000+0xb00000` there,
among others). A DT-only consumer handed my spans loses that RAM outright instead of getting RAM with
carve-outs, which is the same class of defect §3 exists to fix, in the opposite direction. The correct
cells are the real RAM extents with the holes left to `reserved-memory`, not `System RAM` fragments.
`msr1-c9.dts` (stamp `msr1-c9-memfix`) is that single-delta artifact, and it passes both board gates.
`make check-c9 BASE_BLOB=/usr/src/msr1/ref/SKY1-MSR1.dtb` → **20 PASS / 0 FAIL**,
`GATE: PASS cache id=msr1-c9-memfix`, rc=0, under `--cache-model pptt`: c9's cache topology *is* c5's,
so rating it against `hw` would grade a claim the tree never makes. `check_tree.py --tree
dtb/msr1-c9.dts` asserts the cells directly and returns `ok` on every memory claim — one
`device_type="memory"` node with ranges `(0x80000000, 0x770cd0000)` + `(0x8000000000, 0x880000000)`,
65,292 MiB as 2 ranges, the upper bank present, and
`ok memory spans end where the platform actually reserves them (low 0x80000000-0x7f0cd0000, high
0x8000000000-0x8880000000)`. Those are END addresses on purpose: the trap in a 3-cell `reg` is writing
the end into the SIZE cell (`…, 0x07 0xf0cd0000`), which compiles cleanly and hands the kernel RAM it
does not physically have. The 4 remaining `check_tree.py` failures are the CLIDR-vs-PPTT cache claims
(`8 L2 + 1 L3`, `524288 B / 1024 sets`, no size-0 node, `A520 → L3 directly`) and are the point of the
tree, not defects in it — under `pptt` the gate rates them correct. Neither tool says anything about
bootability: **c9 has never been booted**, and that requires a person (entry 5, or the pasted
one-shot) with a tap on `ttyAMA2`.
`gate.py` does **not** assert the memory spans for other slots — `c5` and `c7` still carry the 4 GiB
node, and a frozen artifact cannot be fixed by a gate.
**Re-read `/proc/iomem` after any firmware or kernel change before touching these cells** — the low
ranges move with the UEFI layout, the 32 GiB upper bank does not.

**The two spans, and why the low one stops where it does.** `msr1-c9.dts` (and `msr1-c8.dts`, which
carries the identical node so the repo holds one answer) carries
`reg = <0x00 0x80000000 0x07 0x70cd0000>, <0x80 0x00000000 0x08 0x80000000>`. The arithmetic is the
part to check, because it is where a plausible-looking cell goes wrong: the low span runs from
`0x80000000` to end-exclusive `0x7_f0cd_0000`, so its size is `0x7f0cd0000 - 0x80000000 = 0x7_70cd_0000`
— writing the *end address* into the size cell (`<… 0x07 0xf0cd0000>`) silently makes the span
4 GiB too long and reaches `0x8_70cd_0000`, inside nothing at all. The high bank is
`0x80_0000_0000 + 0x8_8000_0000` = 34 GiB, which is exactly the observed `8000000000-887fffffff`.
The low top is not a DRAM hole — the CIX DFD driver reserves `0x7f0cd0000-0x7fffffff` for the kernel
dump **at runtime** (`<dst::kernel_dump_mem_reserve:309>` prints
`mem [0x00000007f0cd0000-0x00000007fffffff]` at `0.000000`), which is why `System RAM` stops at
`7f0ccffff` while the tree declares only `reserved-memory/mntndump@83de0000`: no node names that
carve-out, so a DT-only consumer cannot know about it. Extending the span to `0x7fffffff` would
therefore hand such a consumer RAM the platform is using as its dump buffer — the span stops at the
observed top. `check_tree.py` asserts the end address, not just "above 4 GiB and ≥ 60 GiB", for that
reason: the cell-width assertion alone (`Value out of range for 32-bit array element`) does not catch
a size cell written as an end address. Read the map back with `grep 'System RAM' /proc/iomem`; on a
kexec'd boot, where no EFI stub is in the path, the last two ranges are `100000000-7f0ccffff` and
`8000000000-887fffffff`.

## 4. Defect, open — the DDR controller nodes

`dtb/msr1-c8.dts:5517-5547`: four controllers, matching the four hardware channels —

| node | first `reg` | `channel_id` | `interrupts` |
|---|---|---|---|
| `ddr_ctrl@0C010000` | `0x0c010000` + `0x83c00000` len `0x1000` | 0 | `<0x00 0xcf 0x04>` |
| `ddr_ctrl@0C030000` | `0x0c030000` + `0x83c00000` len `0x1000` | 1 | `<0x00 0xd2 0x04>` |
| `ddr_ctrl@0C050000` | `0x0c050000` + `0x83c00000` len `0x1000` | 2 | `<0x00 0xd5 0x04>` |
| `ddr_ctrl@0C070000` | `0x0c070000` + `0x83c00000` len `0x1000` | 3 | `<0x00 0xd8 0x04>` |

**All four carry the *same* second window `0x83c00000`** — duplicated from the vendor blob. In a
4-channel part that window cannot be the same address four times; the correct per-channel values are not
in any artifact this repo holds, so they stay untouched rather than being guessed.

They do bind, and that is easy to mis-measure. The platform device names are
`c010000.ddr_ctrl … c070000.ddr_ctrl` (the kernel lowercases the unit-address and drops the leading zero),
so `ls /sys/bus/platform/devices/ddr_ctrl@0C010000/driver` reports "No such file" for the **name**, not for
the binding — checked the wrong way first. Correctly:

```sh
ls -d /sys/bus/platform/devices/*.ddr_ctrl                       # 4 devices
ls -l /sys/bus/platform/drivers/"ddr exception"/ | grep -c ddr_ctrl   # 4 bound
```

The driver is `drivers/soc/cix/cix_dst/dst_ddr_exception.c` (`.name = "ddr exception"` :946,
`of_match` on `"cadence,ddr_ctrl"` :939-940). It **reads no `reg` at all** — `grep -cE
'platform_get_resource|devm_ioremap|of_address_to_resource'` → **0** — it takes `channel_id` (:898) and
requests the shared IRQ (:917). So the duplicated window is inert today and latent for anything that does
use `reg` (an EDAC driver, a DDR PMU). There is no DDR perf source:
`ls /sys/bus/event_source/devices | grep -i ddr` is empty (the `hisi_ddrc_pmu` driver is present and
unbound). `cix_ddr_lp { compatible = "cix,ddr-lp" }` (`dtb/msr1-c8.dts:5161`) is the low-power node,
driver `drivers/soc/cix/cix-ddr-lp.c`.

## 5. ECC is on, and Linux cannot see it (open)

- No EDAC controller at all: `/sys/devices/system/edac/mc/` contains no `mc*`.
- `/boot/config-$(uname -r)`: `CONFIG_EDAC=y`, `CONFIG_EDAC_GHES=y`, `# CONFIG_EDAC_SYNOPSYS is not set` —
  and no CIX/Synopsys DDR EDAC driver anywhere in the tree.
- `EDAC_GHES` is the **firmware-first** path: it reports errors handed up from ACPI GHES/HEST. Our cmdline
  runs `acpi=off` (`tools/boot/GRUB.CFG:40`), so on the production boot path it has no source, ever.

Consequence: single-bit corrections and uncorrected errors are reported **nowhere we can read** on this boot
path, on a machine whose firmware says ECC is active. Ranked options, none of them free:
(a) boot with ACPI (entry 4 of the menu) so `EDAC_GHES` has records to consume — not the production path;
(b) write a real DDR EDAC driver against the `cadence,ddr_ctrl` nodes, which needs the per-channel register
windows §4 says we do not have;
(c) the vendor DFD path (`cix_dst`) — on 6.18 that is disabled for 26 missing symbols
([`kernel-upgrade.md`](kernel-upgrade.md) §10.3), so it is not a durable answer either.

Claims retired from this repo, in place, wherever they appeared: "SMBIOS reports Single-bit ECC on
ECC-less LPDDR5" and "ECC off/no-op on LPDDR5". The board has ECC; our *observability* of it is what is
missing.

## 6. Why the ~44 GB/s ceiling cannot be pinned to a stage here (instrument inventory)

§1 attributes ~44 GB/s to the `ci700_gclk0` fabric clock because the measured throughput barely moves
between 5500 and 6400 MT/s. That is a *rate-independence* argument. The stronger claim — "the traffic
saturates at stage X" — needs uncore counters, and this is the inventory of what the image offers and
what each is actually worth, measured against workloads with a known byte count
(`bench/triad.py SECONDS [MIB]`, which prints `bytes_moved` precisely so a counter total can be divided
by it).

Clock domains, from `grep -E 'ci700|dsu|npuclk' /sys/kernel/debug/clk/clk_summary | awk '{print $1" rate="$5}'`:
`ci700_pll` and `ci700_gclk0` **1.5 GHz**, `dsu_pll` and `npuclk` **1.2 GHz**, all fixed
([`../FACTS.md`](../FACTS.md) §4 on `ci700_gclk0` being non-tunable).

**`arm_cmn_0` — present, inert.** The Arm mesh PMU binds at
`/sys/devices/platform/soc@0/10010000.cmn_pmu`, exposes **210 events** (`mxp` 84, `hnf` 38, `rnid` 22,
`hni` 19, `sbsx` 18, `dn` 14, `mtsx` 12, `dtc`, watchpoints) and the driver enumerates 48 mesh nodes at
boot. It measures nothing: every event reads **0** over active intervals, *including the free-running
`dtc_cycles`*, which cannot be zero for any interval that is counted at all, and its interrupt line
(`/proc/interrupts` 113) never advances. `perf stat -a -e arm_cmn_0/dtc_cycles/ -- sleep 6` → `0` is the
two-second test. So `sbsx_rd_req`, `hnf_mc_reqs`, `mxp_*_dat_txflit_valid` — exactly the counter set
that would say whether read-return paths, the home nodes, or the mesh ports are the stage that
saturates — are unavailable, not merely unread.

**`arm_dsu_0` — counts, and is not a byte meter.** Unlike the mesh PMU the cluster PMU does advance
(3.25 G `bus_access` during a 4 s load) and is *repeatable* across identical runs, but its units do not
survive calibration. Three loads with exactly known traffic:

| load (1 thread unless noted) | measured | `bus_access` | implied B/access | implied `bus_cycles` rate |
|---|---|---|---|---|
| read only (`sum` of 512 MiB) | 17.53 GB/s | 826,212,402 | 127.4 | 649 MHz |
| write only (`fill` of 512 MiB) | 39.88 GB/s | 3,135,219,910 | 76.4 | 653 MHz |
| triad, 4 procs, 128 MiB each | 33.95 GB/s | 5,722,082,070 | 23.9 | 9.68 GHz |

No flit/beat width fits all three (127 vs 76 vs 24 B), and `bus_cycles` spans 649 MHz to 9.68 GHz for
similar loads, so it is activity-gated rather than a clock (idle: 16.3 M accesses and 971 M cycles in
6 s). Writing a utilisation percentage on top of these numbers would be arithmetic, not measurement.

**What that leaves, and it is not nothing.** The pattern spread of one honest instrument is real
knowledge about how to compare anything to 44: with `bench/triad.py` the same machine delivers
**17.5 GB/s** single-threaded read-only, **39.9 GB/s** single-threaded write-only, and
**33.5–34.0 GB/s** for a mixed read-multiply-write at 4 processes (8 processes: 33.3 — the pattern
saturates at ~34 long before the core count does). The scoreboard's DRAM row is the *STREAM-class best*,
so a read-dominated, latency-bound workload (a decoder's weight stream) must be compared against the
17–25 end of this spread, not against 44.

Untried instrument, recorded rather than assumed useless: **`arm_spe_0`** (Statistical Profiling
Extension) is present in `/sys/bus/event_source/devices/`. SPE samples per-access latency and miss
source, which is a different question from "how many bytes crossed stage X" and is the remaining route
to a stage-level story on this kernel.

Two tooling notes that cost time here and are easy to repeat: `/proc/device-tree` is a **symlink**, so
`find /proc/device-tree -name '*10010000*'` finds nothing unless `-L` is given (it briefly looked like
the mesh having no DT node at all); and in `awk -F=`, a line like `bytes_moved=239981297664` needs
`$2`, while `awk '/bytes_moved/{s+=$1}'` silently sums strings to **0** — which is how a healthy
33 GB/s workload first appeared as `total_bytes_moved=0`.
