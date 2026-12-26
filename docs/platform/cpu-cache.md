# CPU cache topology — MS-R1 (CIX CD8180/CP8180 "Sky1": 4×A720 big + 4×A720 medium + 4×A520)

> **Settled by a hardware read.** Every geometry below comes from `CCSIDR_EL1`/`CLIDR_EL1` sampled on
> the cores themselves (`drivers/msr1-clidr`, run 2026-12-26 on `6.6.10-cix-build-generic`), and each
> size passes the arithmetic self-check `line × ways × sets == size`. No figure here is inferred from
> a throughput knee, and none comes from sysfs — on a device-tree boot sysfs cache `size` is a
> readback of the tree (§4), which is why it cannot be used to establish these numbers.

The CPU is described by [SBCwiki](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/) as three
SKUs, not two: `4× Cortex-A720 @ 2.6 GHz (big)` + `4× Cortex-A720 @ 2.4 GHz (medium)` + `4× Cortex-A520
@ 1.8 GHz (LITTLE)`. On this board the two A720 SKUs are fused into **four** SCMI perf domains with
ceilings 2.6/2.5/2.3/2.2 GHz (`docs/platform/power-posture.md` §2, `cpufreq/policy*`), so the "8 A720s"
of the tables below are one cache class spread over four fused domains — cache geometry is identical
between the big and medium SKUs, only the frequency ceiling differs. The sweep confirms it directly:
every A720 online core returned the same `CLIDR` and the same CCSIDR words.

## 1. What the silicon measures

| Class | L1 | Private L2 | Next level |
|---|---|---|---|
| **Cortex-A720** (8× = 4 big + 4 medium, MIDR `0x410fd811`) | **64 KiB I + 64 KiB D**, 4-way, 256 sets, line 64 | **524288 B**, 8-way, 1024 sets, line 64 | shared L3 |
| **Cortex-A520** (4×, MIDR `0x410fd801`) | **32 KiB I + 32 KiB D**, 4-way, 128 sets, line 64 | **absent** — `CLIDR` reports **2** levels and the level-2 entry *is* the 12 MiB cache | straight to shared L3 |
| **L3** | — | — | one shared L3, 12 MiB, **12-way, 16384 sets**, line 64 |

Raw words (one big core, one little core; all cores of a class identical):

```
cpu0  MIDR=410fd811 CLIDR=00000054c3000123 levels=3
  lvl=0 ind=0/1  CCSIDR=000000ff0000001a   -> 64 x 4 x 256   = 65536    L1D / L1I
  lvl=1 ind=0/1  CCSIDR=000003ff0000003a   -> 64 x 8 x 1024  = 524288   L2 (private)
  lvl=2 ind=0/1  CCSIDR=00003fff0000005a   -> 64 x 12 x 16384 = 12582912 L3
cpu1  MIDR=410fd801 CLIDR=0000001482000023 levels=2
  lvl=0 ind=0/1  CCSIDR=0000007f0000001a   -> 64 x 4 x 128   = 32768    L1D / L1I
  lvl=1 ind=0    CCSIDR=00003fff0000005a   -> the 12 MiB cache; ind=1 -> 0
  lvl=2          CCSIDR=0000000000000000   -> nothing above
```

`CLIDR` Ctype fields say the same thing in the architecture's own words: for both classes Ctype1 = 3
(separate I and D at level 1), Ctype2 = 2 and Ctype3 = 2 (**data-only** caches above L1 — which is why
an L2/L3 instruction view reads 0 on the A520 and simply repeats the data word where the A720 has one).

Two consequences worth more than the sizes:

1. **The little cores have no L2 at all.** The vendor production tree carries size-0 "little L2"
   nodes; they were fabricated to mirror a hardcoded 0-size Hayes subtable in the PPTT and **do not
   exist in hardware**. `dtb/msr1-c7.dts` / `dtb/msr1-c8.dts` are the corrected, additive-only trees:
   8 private L2 nodes (big cores only) + one L3, A520 `next-level-cache` pointing at the L3.
2. **Per-core L2 nodes are what make `shared_cpu_list` truthful.** Without one node per core the
   kernel invents an all-12 mask at L2, which is wrong and would poison any per-core
   bandwidth/occupancy reasoning.

## 2. Quotable values

| Fact | Value | Where it is enforced |
|---|---|---|
| A720 L1 | 64 KiB I, 64 KiB D, 4-way, 256 sets | `dtb/check_tree.py` (`CLIDR` constant), every tracked tree |
| A720 private L2 | **512 KiB**, 8-way, 1024 sets | `dtb/gate.py` `l2-nodes` (524288/1024), `check_tree.py` |
| A520 L1 | 32 KiB I, 32 KiB D, 4-way, 128 sets | `check_tree.py` (the little nodes are identified by `i-cache-size`) |
| A520 L2 | none | `check_tree.py` requires `next-level-cache` = the L3 for the 32 KiB nodes |
| L3 | 12 MiB, 12-way, 16384 sets, shared by 0-11 | `gate.py`, `check_tree.py` |
| Line size | 64 B everywhere (`CTR=0x000000049444c004`, CW=4 words) | all of the above assume it; sweep prints it |

The one artifact in the repo that disagreed — `dtb/sky1-msr1.dts` declaring 1 MiB / 16-way — is
corrected to the measured 524288. Nothing in the tree now carries a size that the hardware does not.

**Do not derive any peak bandwidth from cache or bus geometry.** The memory is **4 channels × 32-bit =
128-bit LPDDR5-6400** (`docs/platform/memory-ddr.md` §1); the measured STREAM figure (~40-46 GB/s) is a
fabric-clock result, not a bus-width limit, and `firmware/MEM-6400.md` already retired the "≈86 % of
peak" framing. Any model that reaches a ~50 GB/s "theoretical peak" has assumed a 64-bit bus and is
wrong by 2×.

## 3. Which blob carries what

| Blob | Status | Cache content |
|---|---|---|
| `msr1-c5-pptt12` (`dtb/msr1-c5.dts`) | **PRODUCTION**, booted, boot-verified, frozen | faithful to the firmware **PPTT** — which includes the fabricated size-0 little-L2 nodes. "Reproduces the PPTT" ≠ "reproduces the hardware" |
| `msr1-c7-hwcache` (`dtb/msr1-c7.dts`) | **TEST**, gate PASS, booted + verified | hardware-true topology (no little L2; 8 private L2; L3 shared) |
| `msr1-c8.dts` | **TEST** slot, not staged | same cache topology as c7 + the measured memory spans |
| `sky1-msr1.dts` (main working source) | working tree | cache cells now match the silicon; still fails the gate on the §5 node shift and the vendor 4 GiB memory node |

The gate records which topology an artifact was checked against: `dtb/gate.py --cache-model hw|pptt`
(`hw` is the default and the silicon claim). `make` drives it — `HAND_GATE` passes `pptt` for c5 and
`hw` for c7 — so an artifact's record says which truth it asserts instead of leaving that to prose, and
a c5-shaped tree can no longer be "gated PASS" as if it described hardware.

## 4. The instrument (`drivers/msr1-clidr`)

```sh
# on R1: build against the running kernel, run, read
make -C /lib/modules/$(uname -r)/build M=/usr/src/msr1-clidr modules
insmod msr1_clidr.ko            # exits EAGAIN by design: init runs the sweep, then self-unloads
dmesg | grep msr1_clidr         # the whole snapshot; ~170 lines
```

Decode (A-profile `CCSIDR_EL1`, `msr1_clidr.c:14-19`):

```
line_bytes = 2^((ccsidr & 7) + 4)          // LineSize [2:0]
ways       = ((ccsidr >> 3) & 0x7f) + 1     // Assoc   [9:3]
sets       = ((ccsidr >> 32) & 0xffff) + 1  // NumSets [47:32]
check: line_bytes * ways * sets == size
```

`CSSELR_EL1` is `Level = [3:1]`, `InD = [0]`, so the probe writes `2*level + ind`; **both cores
implement Level as two bits**, so a selector of 4 wraps to level 0 — visible in the printed `CSSELR`
read-back, and the reason the sweep stops at 3. `CCSIDR2_EL1` is not read: the kernel-header assembler
rejects its numeric system-register form and a feature-conditional read risks a trap; nothing in §1
needs it (the A520's missing L2 falls out of `CLIDR` + the level-1 data word).

Three facts that make this the only instrument worth quoting here:

- **`sysfs` cannot arbitrate geometry.** `drivers/base/cacheinfo.c:129`
  (`of_property_read_u32(np, propname, &this_leaf->size)`) is the **only** writer of `->size` in this
  kernel, and `CCSIDR_EL1` has no cacheinfo user outside KVM. So
  `/sys/devices/system/cpu/cpu*/cache/index*/size` is a device-tree readback: it proves *which node
  bound to which core* (§5) and says nothing about the silicon.
- **The decode is self-checking.** Every level above satisfies
  `line × ways × sets == size`, and the same formula reproduces L1 geometries that were never in
  question (A720 64K/4w/256s, A520 32K/4w/128s), so a mis-set bit-field would break the check rather
  than silently shift a size.
- There is no debugfs surface for it and no `clidr` line in dmesg other than what `msr1_clidr` itself
  prints — the older `cat /sys/kernel/debug/msr1-clidr/*` form of this command never existed.

## 5. Which cpu node binds to which core — two numbering spaces, and which trees get them right

Everything above says "the 8 A720s have a private L2, the A520 quad has none". It does not say which
logical CPUs those are. Two numbering spaces are in play, and they are **not** the same order on this
platform: a tree is written in DT node/`reg` order (`cpu0@0`, `cpu1@100` … `cpu11@b00`), while the
running kernel assigns logical ids in an order that is not `reg` order. The kernel publishes the
mapping it actually used — `/sys/devices/system/cpu/cpuN/of_node` is the same `of_node` handle that
`cacheinfo` and `arch_topology` resolve against, so this is the kernel's own answer, not an inference:

```sh
for c in $(seq 0 11); do printf "cpu%-2s -> %s\n" "$c" \
  "$(basename $(readlink -f /sys/devices/system/cpu/cpu$c/of_node))"; done
```

| logical | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| node | `cpu10@a00` | `cpu0@0` | `cpu1@100` | `cpu2@200` | `cpu3@300` | `cpu4@400` | `cpu5@500` | `cpu6@600` | `cpu7@700` | `cpu8@800` | `cpu9@900` | `cpu11@b00` |

So logical **1-4 → nodes reg 0x0-0x300** and logical **0 → node 0xa00**; logical 0, 11, 5-10 → nodes
0x400-0xb00. Four independent channels agree with that permutation — `topology/core_id` (logical 0 →
`core_id 10`, logical 4 → `core_id 3`), the `midr_el1` sweep below, the cache sweep of §1 (logical 1-4
are the `0x410fd801` cores and they are the four whose level 2 is the 12 MiB cache), and
`evidence/boot-20261222/diag-full.txt` from the other side.

`midr_el1` per logical CPU — read that, **not `/proc/cpuinfo`**, which emits no `CPU part` lines at all
on this kernel, so that form of the check prints nothing and reads like data:

```sh
for c in $(seq 0 11); do echo cpu$c $(cat /sys/devices/system/cpu/cpu$c/regs/identification/midr_el1); done
```

→ `cpu0 0x410fd811`, `cpu1-4 0x410fd801`, `cpu5-11 0x410fd811` (`0xd80` = A520, `0xd81` = A720). Each
node's own cells land on the core whose hardware matches them: nodes 0-3 (32 KiB I/D,
`capacity-dmips-mhz = <0x193>`) read back as `0x410fd801` on logical 1-4. The SANITY CHECK lines in
`evidence/boot-20261222/diag-full.txt` name CPU1-CPU4 as the four cores differing from the boot CPU
(`0x1001111010312122` vs `0x1001111011312122`), the divergent field being `ID_AA64MMFR1_EL1[27:24]`
SpecSEI (`docs/platform/dmesg-triage.md` A2).

**Consequence: the trees we deploy are correct, and `dtb/sky1-msr1.dts` is the shifted one.** Measured
per node across every tracked tree — kind by `i-cache-size`, `capacity-dmips-mhz`, and the `clocks`
SCMI domain cell:

| Tree | little on nodes | big on nodes | node `cpu0@0` |
|---|---|---|---|
| `dtb/msr1-c5.dts` (PROD), `dtb/msr1-c7.dts`, `dtb/msr1-c8.dts` | 0-3 (`0x193`, dom `0x02`) | 4-11 (`0x400`, doms `05 05 06 06 03 03 04 04`) | little |
| `dtb/factory/sky1-evb.dts` | 0-3 (`0x193`, dom `0x02`) | 4-11 (`0x400`, same doms) | little |
| `dtb/sky1-msr1.dts` (master) | **1-4** | 0, 5-11 | **big, dom `0x04`** |

Through the map, nodes 0-3 bind to the four real A520s, so `c5`/`c7`/`c8` and the factory EVB blob put
the little profile — 32 KiB L1, `capacity-dmips-mhz <0x193>`, no private L2, domain `0x02` — on the
cores that have exactly that hardware and exactly that frequency ceiling (`cpufreq/policy1`
`cpus=1,2,3,4 max=1800000`). Master applies the measured **logical** fact (little = logical 1-4) to
**node** indices instead: the little profile then binds to logical 2,3,4,5 — three real A520s *plus one
real A720*, which also loses its domain and gets the LITTLE one. That is the defect, and it is why
`dtb/check_tree.py` and `tools/dtb-cpu-map-check.py` pass `c7`/`c8` and fail master. Both tools carry
the map as a named constant (`LOGICAL_TO_NODE`, `NODE_TO_LOGICAL`) and convert before comparing, so
neither one asks a node for a logical id's properties — which is how it was got at first.

**Read-back of the binding, on the `msr1-c5-pptt12` boot** (`tr -d '\0' <
/proc/device-tree/msr1-dtb-id`). Since `cacheinfo.c:129` is the only writer of `->size` (§4), the
`index*` read shows which node landed on which core:

```sh
for c in 0 1 4 5; do echo "== cpu$c"; for i in /sys/devices/system/cpu/cpu$c/cache/index*; do
  printf '  %s lvl=%s size=%s shared=%s\n' "$(basename $i)" "$(cat $i/level)" \
    "$(cat $i/size)" "$(cat $i/shared_cpu_list)"; done; done
```

logical 0 → 64 KiB L1d + 512 KiB L2 (8-way, 1024 sets — the big-L2 cells, e.g. `l2-cache-4`
`cache-size 0x80000`, `cache-sets 0x400`); logical 5-11 likewise; **logical 1-4 → 32 KiB L1 and an L2
leaf with no `size`, no `ways`, no `sets`**. That sizeless leaf is `c5`'s fabricated little slot
(`l2-cache-0`: `cache-size = 0`, `cache-sets = 0`, `cache-level = 2`) surfacing on the cores it is
meant for — `cacheinfo.c:771` hides the `size` attribute when `size` is 0, so a PPTT size-0 node shows
as a *sizeless L2*, not as an absent one. `c7`/`c8` delete those nodes, so on them the little cores
read L1 + L3 only. `cpu_capacity` = `cpu0 1024 / cpu1-4 279 / cpu5-11 866-1024`: the DT capacities
scaled by each domain's ceiling (`403 × 1800/2600 = 279`, `1024 × 2200/2600 ≈ 866`), which is why the
`403` in `dtb/delta-allow.txt` must never be quoted as a runtime reading.

Read DT properties with `od -An -tx1 -N4`: `xxd` is **not installed** on this board, and
`xxd -p <prop> 2>/dev/null` prints nothing for a missing *tool* exactly as it does for a missing
*property*.

One loose end worth knowing when reading the gate: `dtb/factory/sky1-evb.dts` carries our layout, while
`dtb/delta-allow.txt` diffs against `/mnt/esp/SKY1-EVB-PROBE.DTB` — those two EVB artifacts are not the
same blob, so the allow-list is against the PROBE capture specifically.

## 6. Live reads (what to quote in future claims)

Geometry claims cite `drivers/msr1-clidr` (§4). `cat
/sys/devices/system/cpu/cpu*/cache/index*/{level,size,type,shared_cpu_list}` is a **binding** check,
not a hardware check, and always says **which DTB id is booted** (`tr -d '\0' <
/proc/device-tree/msr1-dtb-id`), because `c5` and `c7` report different L2 counts by construction.
