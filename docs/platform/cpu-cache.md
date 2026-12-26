# CPU cache topology — MS-R1 (CIX CP8180 / Sky1, 8×A720 + 4×A520)

> **Status (2026-12-25): partially resolved, one open contradiction.** What is settled is *which
> caches exist and how they are shared* (hardware `CLIDR` + PPTT + `cacheinfo`). What is **not**
> settled is the **big-core L2 size**: two artifacts in this repo disagree (512 KiB vs 1 MiB). Both
> are cited below; nothing here silently picks a side. Resolve it on R1 with the commands in §4
> before any capacity/bandwidth claim uses the number.

## 1. What the hardware says (settled)

Measured from the cores themselves (`CLIDR_EL1`, read via `drivers/msr1-clidr`), cross-checked
against firmware PPTT and the kernel's `cacheinfo`:

| Class | L1 | Private L2 | Next level |
|---|---|---|---|
| **Cortex-A720** (8×, MIDR part `0xd81`) | 64 KiB I + 64 KiB D, line 64 | **present, one per core** | shared L3 |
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

Expect: `ways_of_associativity` 8 with `size 512K`, **or** 16 with `1M` — one of the two is
measurable directly, and that closes §2. Then correct the loser: `dtb/sky1-msr1.dts:547-557` if 512
KiB, or the `msr1-c7.dts` header + `cache-size` cells if 1 MiB, and re-note which SKU statement in
`sky1.dtsi` applies.

There is no debugfs surface for this probe and no `clidr` line in dmesg other than what
`msr1_clidr` itself prints — the older `cat /sys/kernel/debug/msr1-clidr/*` form of this command
never existed.

## 6. Which logical CPU *is* which core — the trees disagree, and the boot log settles it

Everything above says "the 8 A720s have a private L2, the A520 quad has none". It does not say which
logical CPUs those are, and the committed trees give two different answers:

| Tree | 32 KiB-L1 (little) nodes | `next-level-cache` of those nodes |
|---|---|---|
| `dtb/sky1-msr1.dts` (master) | `cpu1,cpu2,cpu3,cpu4` | **absent** (so they reach nothing) |
| `dtb/msr1-c5.dts` (PROD) | `cpu0,cpu1,cpu2,cpu3` | their size-0 "little L2" slots |
| `dtb/msr1-c7.dts` (TEST), `dtb/msr1-c8.dts` | `cpu0,cpu1,cpu2,cpu3` | the L3 directly |

The kernel answers the question without any ambiguity, in `evidence/boot-20261222/diag-full.txt`:

```
[0.002116] CPU features: SANITY CHECK: … Boot CPU: 0x1001111010312122, CPU1: 0x1001111011312122
[0.002478] … CPU2: 0x1001111011312122
[0.002818] … CPU3: 0x1001111011312122
[0.003164] … CPU4: 0x1001111011312122
CPU part : 0xd80   (×4)      CPU part : 0xd81   (×8)
```

`0xd80` = Cortex-A520, `0xd81` = Cortex-A720, so the board has exactly 4 little and 8 big cores, and
the field that diverges (`ID_AA64MMFR1_EL1[27:24]` SpecSEI, §dmesg-triage A2) is what distinguishes
them. The cores that differ from the boot CPU are **CPU1–CPU4 — four of them, the whole A520
quad**. Therefore CPU1-4 are the A520s and CPU0 + CPU5-11 are the A720s, and the boot CPU (which is
logical 0 by construction) is a big core. This does not depend on how Linux assigns logical numbers:
the cpu nodes are listed in ascending `reg`/affinity order (`cpu@0, cpu@100 … cpu@b00`), so DT order
and affinity order coincide either way.

**Consequence — a real defect in the tree we boot, in both slots.** Against that mapping, `c5`, `c7`
and `c8` are shifted by one core:

- `cpu0` is a physical **A720**. All three declare it 32 KiB-L1 little: `c7`/`c8` give it no private
  L2 at all (its real L2 is invisible to cacheinfo and to any capacity reasoning), `c5` gives it a
  size-0 slot.
- `cpu4` is a physical **A520**. `c7`/`c8` declare it 64 KiB big and chain it to a **private L2
  (`l2_cache_4`) that this core does not have**, which is the same fabrication the repo rejects in
  `c5` — just on a different core. `c5` gives it an L3 chain, which is at least harmless.
- `capacity-dmips-mhz` rides along on the wrong cores, so the architecture scoreboard rates a little
  core as big and vice versa.

`c5`'s assignment is inherited from the firmware-derived tree, and `/sys/.../cache` on a DT boot is
*derived from that same tree*, so reading it back cannot detect this — the check has to come from
`CLIDR`/MIDR (hardware), which is what the excerpt above is.

**Decisive read-back, no assumptions (run when R1 is up):**

```sh
# 1. which core type is each logical CPU (pairs processor <-> CPU part, no ordering assumption)
awk '/^processor/{p=$3} /^CPU part/{print "cpu" p, $3}' /proc/cpuinfo
# 2. what the booted tree made the kernel believe, for the two disputed cores and one control
for c in 0 4 5; do echo "== cpu$c"; for i in /sys/devices/system/cpu/cpu$c/cache/index*; do
  printf '  %s lvl=%s size=%s shared=%s\n' "$(basename $i)" "$(cat $i/level)" \
    "$(cat $i/size)" "$(cat $i/shared_cpu_list)"; done; done
```

Expect `cpu0 0xd81` and `cpu4 0xd80`. If that holds, fix the node assignments in `c8` **before**
staging it — and treat any `/sys` cache numbers recorded against `c5`/`c7` as describing the tree,
not the silicon.

## 5. Live reads (unchanged, what to quote in future claims)

`cat /sys/devices/system/cpu/cpu*/cache/index*/{level,size,type,shared_cpu_list}` — and always say
**which DTB id is booted** (`tr -d '\0' < /proc/device-tree/msr1-dtb-id`), because `c5` and `c7`
report different L2 counts by construction.
