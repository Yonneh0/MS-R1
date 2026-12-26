# CPU cache topology — MS-R1 (CIX CD8180/CP8180 "Sky1": 4×A720 big + 4×A720 medium + 4×A520)

> **Status (2026-12-25): partially resolved, one open contradiction.** What is settled is *which
> caches exist and how they are shared* (hardware `CLIDR` + PPTT + `cacheinfo`). What is **not**
> settled is the **big-core L2 size**: two artifacts in this repo disagree (512 KiB vs 1 MiB). Both
> are cited below; nothing here silently picks a side. Resolve it on R1 with the commands in §4
> before any capacity/bandwidth claim uses the number.

The CPU is described by [SBCwiki](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/) as three
SKUs, not two: `4× Cortex-A720 @ 2.6 GHz (big)` + `4× Cortex-A720 @ 2.4 GHz (medium)` + `4× Cortex-A520
@ 1.8 GHz (LITTLE)`. On this board the two A720 SKUs are fused into **four** SCMI perf domains with
ceilings 2.6/2.5/2.3/2.2 MHz×1000 (§`power-posture.md` §2, `cpufreq/policy*`), so the "8 A720s" of the
cache tables below are one cache class spread over four fused domains — cache geometry is identical
between the big and medium SKUs; only the frequency ceiling differs.

## 1. What the hardware says (settled)

Measured from the cores themselves (`CLIDR_EL1`, read via `drivers/msr1-clidr`), cross-checked
against firmware PPTT and the kernel's `cacheinfo`:

| Class | L1 | Private L2 | Next level |
|---|---|---|---|
| **Cortex-A720** (8× = 4 big + 4 medium, MIDR part `0xd81`) | 64 KiB I + 64 KiB D, line 64 | **present, one per core** | shared L3 |
| **Cortex-A520** (4×, MIDR part `0xd80`) | 32 KiB I + 32 KiB D, line 64 | **absent** — `CLIDR` reports only **2** cache levels | straight to shared L3 |
| **L3** | — | — | one shared L3, `shared_cpu_list = [0-11]`, 12 MiB (12-way × 16384 sets × 64 B) |

Two consequences that are worth more than the sizes:

1. **The little cores have no L2 at all.** The vendor production tree carries size-0 "little L2"
   nodes; they were fabricated to mirror a hardcoded 0-size Hayes subtable in the PPTT and **do not
   exist in hardware**. `msr1-c7-hwcache` (`dtb/msr1-c7.dts`) is the corrected, additive-only tree:
   8 private L2 nodes (big cores only) + one L3, A520 `next-level-cache` pointing at the L3.
2. **Per-core L2 nodes are what make `shared_cpu_list` truthful.** Without one node per core the
   kernel invents an all-12 mask at L2, which is wrong and would poison any per-core
   bandwidth/occupancy reasoning (`dtb/sky1-msr1.dts:547-551` says the same thing).

## 2. The open contradiction — big-core L2 size

| Claim | Source | Basis |
|---|---|---|
| **512 KiB**, 8-way × 1024 sets × 64 B | `dtb/msr1-c7.dts:5-6` header (`l2_cache_4..11` = `0x80000`) | `CLIDR`/cache-register decode on the board; agrees with vendor `sky1.dtsi` ("512KB/8-way") |
| **1 MiB**, 16-way × 1024 sets × 64 B | `dtb/sky1-msr1.dts:547-557` (`cache-size = <1048576>`) | ladder + `clpeak` inference; that comment explicitly calls the `sky1.dtsi` 512 KB line "a different CP SKU" |

The 512 KiB side is self-validating: `drivers/msr1-clidr` sweeps `CSSELR_EL1` 0..7 × both `InD`
views and dumps raw `CCSIDR_EL1` per core, and `msr1_clidr.c:13-18` states the decode plus the
arithmetic check `line_bytes * ways * sets == cache size` validated against A720 L1 (64K/4w/256s),
A520 L1 (32K/4w/128s) **and** A720 L2 (512K/8w/1024s). The 1 MiB side rests on a throughput knee,
which is weaker evidence for a *size* — a knee can read one level larger than the cache that caused
it. So the CLIDR figure is methodologically stronger, **but that is reasoning, not proof**, and the
L3 knee evidence quoted in `sky1-msr1.dts` ("hits at 8-16 MB, DRAM only at 32 MB") was itself
measured against a tree carrying the 1 MiB claim. The "different CP SKU" note in that comment is a
hypothesis, not a measurement. Settle it with §4.

**Impact if wrong:** L2 size only feeds capacity reasoning (working-set sizing, occupancy,
`clpeak` interpretation). It changes no boot, no DVFS, no pinning result. The *sharing* facts in §1
are what those conclusions actually rest on, and those are settled.

## 3. Which blob carries what

| Blob | Status | Cache content |
|---|---|---|
| `msr1-c5-pptt12` (`dtb/msr1-c5.dts`) | **PRODUCTION**, booted, boot-verified | faithful to the firmware **PPTT** — which includes the fabricated size-0 little-L2 nodes. "Reproduces the PPTT" ≠ "reproduces the hardware" |
| `msr1-c7-hwcache` (`dtb/msr1-c7.dts`) | **TEST**, gate PASS, booted + verified 2026-12-25 | hardware-true topology (no little L2; 8 private L2; L3 shared) |
| `sky1-msr1.dts` (main working source) | working tree | carries the **1 MiB** L2 claim of §2 — reconcile before the next bump (c8) |

The gate now records which of the two topologies an artifact was checked against:
`dtb/gate.py --cache-model hw|pptt` (added 2026-12-25, `hw` is the default and the silicon claim).
`make` drives it — `HAND_GATE` passes `pptt` for c5 and `hw` for c7 — so an artifact's record says
which truth it asserts instead of leaving that to prose, and a c5-shaped tree can no longer be
"gated PASS" as if it described hardware.

**Consequence, measured with fixtures 2026-12-25:** `make cache` and `make full` **fail** on
`l2-nodes` today, because they gate the master's cache nodes and the master says 1 MiB while the
gate demands the CLIDR-measured `524288/1024s`. That failure is recorded in the `Makefile` header
and is deliberately *not* fixed by relaxing the gate — the number is what §4 exists to settle. It
blocks nothing that is actually booted (c5/c7 are hand trees and do not go through `derive.py`).

## 4. Settle it (run on R1, read-only)

```sh
# c7 (TEST slot) is the tree to read, because it is the one whose nodes came from CLIDR:
for c in 0 1 5; do echo "== cpu$c"; for i in /sys/devices/system/cpu/cpu$c/cache/index*; do
  printf '  %s lvl=%s type=%s size=%s ways=%s sets=%s shared=%s\n' "$(basename $i)" \
    "$(cat $i/level)" "$(cat $i/type)" "$(cat $i/size)" "$(cat $i/ways_of_associativity)" \
    "$(cat $i/number_of_sets)" "$(cat $i/shared_cpu_list)"; done; done
# and the raw hardware side, independent of the DT:
insmod drivers/msr1-clidr/msr1_clidr.ko          # prints and self-unloads; insmod exiting with
dmesg | sed -n '/msr1_clidr: snapshot begin/,/msr1_clidr: snapshot end/p'   # EAGAIN IS the success
```

**Read the second command, not the first.** On a DT boot, sysfs `size` is a readback of the device
tree, not of the silicon: `drivers/base/cacheinfo.c:129`
(`of_property_read_u32(np, propname, &this_leaf->size)`) is the **only** writer of `->size` in this
kernel (`/usr/src/linux-cix-6.6`), and `CCSIDR_EL1` has no cacheinfo user outside KVM
(`grep -l CCSIDR arch/arm64 drivers/base` → kvm files only). So the `index*` read above verifies
*which DT node bound to which core* (§6) and can never arbitrate §2; `msr1_clidr.ko` is the only
hardware-independent instrument here. It reports 512 KiB / 8-way / 1024 sets with the CCSIDR
arithmetic checked against three caches whose geometry is not in question, which is the strongest
evidence in this repo for one side of §2. Correct the loser once the probe has been re-run on the
current kernel: `dtb/sky1-msr1.dts:547-557` if 512 KiB, or the `msr1-c7.dts` header + `cache-size`
cells if 1 MiB.

There is no debugfs surface for this probe and no `clidr` line in dmesg other than what
`msr1_clidr` itself prints — the older `cat /sys/kernel/debug/msr1-clidr/*` form of this command
never existed.

## 6. Which cpu node binds to which core — two numbering spaces, and which trees get them right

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
0x400-0xb00. Three independent channels agree with that permutation:

- `topology/core_id`: logical 0 → `core_id 10`, logical 4 → `core_id 3`.
- `midr_el1` per logical CPU — read that, **not `/proc/cpuinfo`**, which emits no `CPU part` lines at
  all on this kernel, so that form of the check prints nothing and reads like data:
  `for c in $(seq 0 11); do echo cpu$c $(cat /sys/devices/system/cpu/cpu$c/regs/identification/midr_el1); done`
  → `cpu0 0x410fd811`, `cpu1-4 0x410fd801`, `cpu5-11 0x410fd811` (`0xd80`=A520, `0xd81`=A720). Each
  node's own cells land on the core whose hardware matches them: nodes 0-3 (32 KiB I/D,
  `capacity-dmips-mhz = <0x193>`) read back as `0x410fd801` on logical 1-4.
- `evidence/boot-20261222/diag-full.txt` from the other side: its `CPU features: SANITY CHECK` lines
  name CPU1-CPU4 as the four cores differing from the boot CPU (`0x1001111010312122` vs
  `0x1001111011312122`), the divergent field being `ID_AA64MMFR1_EL1[27:24]` SpecSEI (§dmesg-triage A2).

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
cores that have exactly that hardware and exactly that frequency ceiling (`cpufreq/policy1
cpus=1,2,3,4 max=1800000`). Master applies the measured **logical** fact (little = logical 1-4) to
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

## 7. Live reads (what to quote in future claims)

`cat /sys/devices/system/cpu/cpu*/cache/index*/{level,size,type,shared_cpu_list}` — and always say
**which DTB id is booted** (`tr -d '\0' < /proc/device-tree/msr1-dtb-id`), because `c5` and `c7`
report different L2 counts by construction.
