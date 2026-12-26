# NVIDIA GPU bring-up on a non-x86 host (MS-R1 + Tesla V100S)

Facts and measurements for anyone attempting an NVIDIA discrete GPU on an aarch64 Linux host.
Every claim is `[MEASURED]` (run on this board), `[SOURCE]` (read in the driver or tooling), or
`[TRACED]` (from the stock V100 MMIO trace shipped in the driver repository). Artifact pointers are
given instead of pasted output. **The run logs this document cites are versioned in
[`evidence/v100/`](../../evidence/v100/)** (provenance, line counts, sha256s, the two-host caveat and
the MAC-masking table in that directory's README); cite them as `evidence/v100/<file>.txt:<line>`.
Two claims still rest only on untracked scratch under `temp/` and are marked `[UNVERIFIED]` in place —
real measurement, but not reproducible from a clone, so treat those two as open. One capture,
`fprobe-barriers.txt`, was **lost with the scratch directory** and is not coming back; where a value
depended on it alone, that is stated where you will read it. The rule for any future case is to
promote the artifact into `evidence/`, not to re-run the analysis.

Related: [driver-adapt.md](driver-adapt.md) (board artifact index) ·
[upstream-issue-stuck-refcount.md](upstream-issue-stuck-refcount.md) ·
[upstream-issue-arm64-memcpy-gate.md](upstream-issue-arm64-memcpy-gate.md) ·
[pcie-topology.md](pcie-topology.md) · [volta-capability.md](volta-capability.md) · [`sources.md`](../../sources.md) — nvdriver freshness baseline; read before building (upstream baseline `e4159100`, 59 commits unreconciled as of 2026-12-21; working tree 35 commits past it — board builds from E4 `b89b460b`, see `ops/nvdriver-msr1/README.md`)

## 1. Configuration under test

| Item | Value | Class |
|---|---|---|
| Host | CIX CP8180 "sky1", aarch64, Debian 12, `6.6.10-cix-build-generic`, ACPI + IORT, `arm-smmu-v3` | `[MEASURED]` |
| GPU | `10de:1df0` Tesla PG500-216, PCI rev a1, **32 GB** framebuffer — the operator handled the card. `lspci` prints no size and the 32 GiB `BAR1` below is an aperture, not memory, so no PCIe read settles capacity; the software confirmation is `nvidia-smi -q -d MEMORY`, unavailable while RM refuses. A device id does not encode memory size, so no lookup settles it either | `[MEASURED]` ID · capacity from operator inspection |
| Silicon stepping | A1.0 — `PMC_BOOT_0 = 0x140000a1`, `PMC_BOOT_42 = 0x140a1000` | `[MEASURED]` |
| Driver | `nvidia_rs` (Rust out-of-tree), fork branch `msr1-acr-optional` (base commit not recorded in anything we hold) | `[SOURCE]` |
| Link | Gen3 ×4 — **expected, not a symptom.** `LnkSta` negotiates 8 GT/s ×4 `[MEASURED]`. The board's x8 OCuLink feeds a **2-port splitter**; both halves were measured carrying a working 4-lane link (AER clear), so ×4 is the splitter half-width — not a dock/cable/latch/slot unknown (the halves are told apart only by the operator's physical labels, since `LnkSta` gives width only). The card's `LnkCap` is ×16 Gen3: that is the card, not the slot. Planning budget ~3.9 GB/s raw / ~3.4 effective is the **theoretical** Gen3×4 ceiling — no throughput has ever been measured on this card (`FACTS.md` §8). Do not re-raise a ×4 `LnkSta` as a fault. |
| BAR1 | 32 GiB at `0x18_0000_0000`, firmware-assigned at cold boot | `[MEASURED]` |
| Expansion ROM | No ROM BAR exposed → VBIOS not ROM-readable on this platform | `[MEASURED]` |
| Working reference | Same driver version, same GV100 family but the **`10de:1db5` SXM2** variant (this card is `1df0` PCIe), **x86_64** Ubuntu, `0000:b3:00.0`, stepping A1.0, identical `PMC_BOOT_0/42` | `[MEASURED]` |

The last row is the load-bearing fact of this document: the card, the driver version and the
driver's own code path are known-good **on x86_64, on the SXM2 variant of the same silicon**. Divergence must be sought on the host side or
in platform-provided state, not in silicon or in the driver's logic in general.

**Upstream state:** the driver repository contains **zero** aarch64 or ARM-host issue reports. Every
published success is x86_64. `[MEASURED]` (repository search, 2026-12-20)

## 2. Failure locus

Bring-up completes through stage 7 and fails inside stage 8 (OBJACR / ACR: running the HS ACR image
on the SEC2 falcon). `[MEASURED]`

| Note | Value | Meaning |
|---|---|---|
| `41430030` | `0x65` | `NV_ERR_TIMEOUT` on the ACR load |
| `414300f0` | `0x1000`–`0x10b3` | Elapsed ≈ 4.1–4.3 s (fork instrumentation; the probe run adds ~0.2 s of `REG_DC` sampling) |
| `41430023` | `0x00000000` | SEC2 `CPUCTL`; the working board re-reads `0x10` ~17 ms after its start write, but `0x0` is also the register's normal value while the falcon runs — this `0` means "never re-halted", not "start write swallowed" (§4 item 1) |
| `41430033/34` | `0x7` / `0x1fec9ff1` | Failure-only notes; `34` is `PMC_ENABLE` **after** the post-failure SEC2 stop |
| `41430001` | `ffff0004` | Stage failed (terminal) |
| `504d0001` | `STAGE_NOT_RUN` | PMU bring-up refuses; PMU requires completed ACR |
| open | `errno 5` (EIO) | No `/dev/nvidia*` service; `nvidia-smi -L` lists no device |

**In plain terms: SEC2 leaves halt and executes, but never completes.** The `CPUCTL = 0x0` above is
the *immediate* post-start read-back, not a sample taken during the wait: `1A30` pre-write `0x10`
(halted) -> `1A32` `STARTCPU` (`0x2`) written -> `1A33` read-back `0x0`, with `1A39 = 1` the running
flag (source-confirmed at `acr_load.rs:1145-1167`). The falcon is therefore confirmed *running at
the instant of start* and *never completing* (the ~4.3 s timeout); persistence of the running state
across the whole wait is inferred, not sampled.

Identical note-for-note across: module defaults, a non-default config pair, cold boot, restored
cooling, ~65 min idle, IOMMU identity domain, PCIe relaxed ordering, MMIO barriers, and a 60 s
poll window. `[MEASURED]`

**Reproduced post-rootfs-re-flash (`[MEASURED]` 2026-12-25, board capture `/root/attempt-20261225T103127Z/`):**
fresh on-board build — tree E4 `b89b460b` + one 12-line header-compat commit `e8e0eeb5`
(`sriov_reveal.c` `pci_dev_is_disconnected` shim, same predicate as the tree's existing `pci_adapter.c`
shim); firmware regenerated byte-identical (`gv100.fw 681b0cee…`, chain in `FACTS.md`); `nvidia_rs.ko`
md5 `96e89204…`; rustc 1.100.0 exact pin; gate failure only the known arm64 memcpy false positive
(`upstream-issue-arm64-memcpy-gate.md`). `insmod runtime_engines=1 v100_hbm_ndiv=82 v100_p0_gpc_ndiv=184`
clean ("Rust PCI/DMA preparation complete; runtime engines armed for first open"); first open → **EIO
after 4.3 s**, every table value above re-measured exactly (`41430030=0x65`, `41430023=0x0`,
`41430033/34=0x7/0x1fec9ff1`, `41430001=ffff0004`, PMU refusal `504d0001=ffff0003`), and the
instrumentation line `nvrs-mmio: halted at poll 3720036 value 00000010` confirms the end-of-wait
`CPUCTL=0x10` halt reading (the dual-sample reading of the `0x0` row above). Recovery: PCI unbind →
refcnt 0 → `rmmod` clean — **no reboot this time**; the stuck-refcnt reboot precedent was not
reproduced. Stock `modprobe nvidia` restored the documented baseline (`RmInitAdapter … :1589`,
`nvidia-smi -L`: none). Stock-module note: `rmmod nvidia` splats `BUG nvidia_pte_cache: Objects
remaining … at nvidia_exit_module` (stock-RM teardown leak, benign, captured).

**Clamp experiment — clean negative (`[MEASURED]` 2026-12-25, `/root/attempt-20261225T104122Z/`):**
tree `0aad1483` (= E4 + `e8e0eeb5` + cherry-picked `39dbc0f9` FRAMEBUFFER_RANGE clamp; `.ko` md5
`75fa3a9c…`), loaded with **`vram_limit_mb=30720`** (30 GiB: the aliased host-RAM window is the top
~243 MiB of 32 GiB, `0x8_0000_0000 − 0x7_f0cd_0000 = 0xF33_0000`, so every clamped carve must land
>2 GiB clear of it). First open → **EIO after 4.3 s with every note byte-identical to both prior
records** (`0x65 / 0x0 / 0x7 / 0x1fec9ff1 / ffff0004 / ffff0003`, halted value `0x10`). Honest
boundary: this build emits no placement log (that instrumentation lives only in the diag v2–v22b
series), so the negative proved only the *parameter path* changed nothing observable. That boundary
is now closed by note arithmetic from the captures themselves (below): **the word moved, the HS-image
address moved with it, the failure was byte-identical → FB-placement aliasing is NOT the stage-8
cause.** The `docs/audit/2026-12-20-load-path-audit.md` cited by `39dbc0f9`'s message is **not
present anywhere in the branch** — receipt gap upstream.

**Placement, settled by the driver's own notes (`[MEASURED]` 2026-12-25, same two captures):** E4
emits the full first-open placement set (notes `42320010` slot-0 FB word, `42320021/22` reserved
base/size pages, `42320029` internal-heap base pages, `41430024` HS-image address pages). Both runs
read raw word `0x20a` (32 GiB, bit-30 clear). No-clamp run: heap base `0x7fe…`, HS image
**`0x007fdf79` pages = 0x7FDF79000 — inside the 0x7F0CD0000+ alias window**. Clamped run: reserved
base `0x77FFA0000` (size 0x60000000), heap base `0x779DE0000`, HS image **`0x0077df79` pages =
0x77DF79000 — 2.4 GiB clear of the window, below the 30 GiB ceiling as designed** (clamp math per
`39dbc0f9`: 0x20a→usable 30 GiB; observed layout matches to the page). Failure notes byte-identical
between the two. The SEC2 boot source demonstrably sits outside the aliased region and the ACR load
still times out at 4.3 s: the placement hypothesis (39dbc0f9's "platform fix candidate") is
**disproven on hardware**.

**BAR1 aperture behavior + a board-crash incident (`[MEASURED]` 2026-12-25, operator-witnessed):**
userspace spot-reads of `resource1` (stock-bound, idle) show offsets <16 GiB reading all-zero, while
≥16 GiB return repeating 32-byte burst artifacts (one sampled window byte-patterns as aarch64 code;
4 KiB content at 0x400000000 sha-matches 0x7C0000000 — offset-dependent aliasing or completer
artifacts, not live FB content). A full-aperture content scan hunting the loaded ACR image **hard-hung
the board mid-scan at the 16 GiB boundary** (~5 min into reads, GPU in post-ACR-failure runtime
state): no kernel panic text, pstore/ramoops empty — a bus-level hang; the board reset itself ~10 s
later (watchdog; reboot 11:06:43Z observed at the desk) and recovered to the stock baseline cleanly.
**Operational rule: no streaming userspace reads of the FB aperture — ever; register-dword reads of
BAR0 are fine (the nvrs-mmio poll path ran 3.7 M+ reads).** Post-reboot BAR0 spot-reads under the
*stock* binding are themselves unstable (`0xbad00200` completions at PTIMER 0x940, self-inconsistent
samples at 0x100CD0) — ambiguous while stock holds the GPU, noted not leaned-on; under `nvidia_rs`
the same BAR0 read path is proven stable. Operator ear-witness: distinct coil whine during driver
tests — rails loaded, engines/power states doing something (consistent with an HBM/scrub state worth
probing from the driver side, not from userspace).

**Read-back suite run on the board tree — verdict H1 (`[MEASURED]` 2026-12-25,
`/root/attempt-20261225T113240Z/readback-notes.txt`):** the HEAD read-back suite (acr_load.rs hunks
only — variant A; BAR1-write hunks deliberately withheld, see crash-safety note below) was
backported verbatim onto `0aad1483` (`ae866ef9`, applies `git apply --include=…acr_load.rs` clean;
`.ko` md5 `193f290f…` — gate's memcpy/memmove/memset hit is the known arm64 false positive, kernel
imports verified via `nm -u`) and one capture run. Result **reproduces the 2026-12-20
`evidence/acr-image-readback-20261220.txt` byte-for-byte where the path is deterministic**:
`1AF0=0x4700` (18 176 B image), `1AF1=0x173015` (source sum — confirms the re-staged fw pack is the
same build as Dec-20), read-back `1AF2=0x167ef8` ≠ src, `1AF3=0x3F4A` (16 202/18 176 mismatch),
`1AF4=0`, `1AF5=0xffffffff` (no copy errors), `1AF6=0`; stability `1B00/1B01` identical to pass 1
(stable, not racing); src words `1B02–05 = 004000d0 0004fe00 107ea4bd 02f80000` vs read-back
`1B06–09 = 00000000 f2a01020 f2c00080 d5380501` (aarch64 code, PACIASP) — identical words to
Dec-20; and the discriminator: controlled 16-byte pattern round-trip **fails at both head and tail**
(`1B13=0`, `1B17=0`; magic word 0 returned `1B10/1B14=7f74695e`, word 1 returns `f2a01020`
regardless of what was written). **H1: the BAR2-window path does not round-trip — writes stick at
the first dword of the mapped window, everything past it is dropped; reads return a stable
host-aliased page.** SEC2 fetches the magic at word 0 then executes host-kernel bytes at word+4 —
consistent with every `41430030=0x65` seen to date. Placement-independent (`1AF8=0x7FDF79000`
unclamped, matching history). Historical v8 already proved BAR1 rewrite lands the image in VRAM yet
SEC2 still halts (`FACTS.md` §8) — because the GMMU page tables / instance block / descriptor
structures ride the same broken window path. **Next lever: route all ACR memory traffic (image +
page tables + instance block) through the working BAR1 identity path at a low clamp
(`vram_limit_mb=4096` → image ~`0xFF779000`, the v8-proven-safe zone), or root-cause the BAR2
window itself.** Capture mechanics: this boot `rmmod nvidia` was held by a desktop fd — the
reliable handoff is sysfs `echo BDF > drivers/nvidia/unbind` → `…/nvidia_rs/bind` (worked first
try); clean revert after: `nvidia_rs/unbind` → **explicit `echo BDF > drivers/nvidia/bind`** (after a
manual `nvidia_rs/bind` the kernel does NOT auto-rebind — the device sits driver-less otherwise) →
`rmmod nvidia_rs` → stock baseline restored, fourth clean revert.

**Variant B (resync/forensics BAR1-write hunks) — deliberately NOT run:** their writes target the
image FB address, and both candidate addresses (`0x7FDF79000` unclamped, `0x77DF79000` at the 30 GiB
clamp) sit in the ≥16 GiB alias zone that returns host-RAM content (`FACTS.md` §8, and the userspace
hard-hang above). BAR1 writes are empirically cleared **only below ~16 GiB** (v8 at `0xFF779000`);
any future resync run must clamp low first.

**BAR2 fault localized by the param-only cross-check (`[MEASURED]` 2026-12-25,
`/root/attempt-20261225T114539Z/`):** `insmod … bringup=4 bringup_bar1=1 vram_limit_mb=4096` — the
existing KernelBus cross-check (no build needed). Its proof pages landed low as designed (`42310011`
data page `0xFF770000`; BAR1 PCI size `42310002=0x8000` MiB ✓). `42310005` shows the BAR1 block
0x1704 binding programs (`0x800fffa0`, status `42310006=0`). Then the verdict: **BAR1→BAR2 =
`42310008=0x00000000`** (word written via the working BAR1 path into low VRAM; BAR2 read sees
nothing) and **BAR2→BAR1 = `42310009=0xbad0ac51`** (error-completion bytes through the good path
after a BAR2 write); option result `4231000f=4` (PROOF failed). Post-run BAR0 dwords (rs-bound):
`0x1714 = 0x400fffa1` — the BAR2 window register IS programmed; `0x1704 = 0x000fffa0` (unbound per
its teardown); BOOT_0 healthy. **⇒ the BAR2 aperture data path is dead in BOTH directions even with
its block register programmed and its address in the proven-good <4 GiB VRAM zone. The fault is
below register level (GPU-internal BAR2/memory-client path) — a window-base fix is off the table;
variant C (route all ACR FB traffic through BAR1) is confirmed as the lever.** Caveat for replay:
this run set `bringup=4`, so stage 8 never ran (no fresh `4143*` notes — the 0.0 s EIO is the
level-limited bringup, not a new stage-8 signature); a stage-8 co-run needs `bringup=8` +
`bringup_bar1=1` if wanted. Fourth revert was clean (explicit `nvidia/bind` again).

**Variant C ran — stage 8 ACR load PASSES; the wall moves to PMU bring-up (`[MEASURED]` 2026-12-25,
`/root/attempt-20261225T120140Z/`, committed as `evidence/variantC-readback-20261225.txt` +
`evidence/variantC-pmu-notes-20261225.txt`):** the auditor's full redirect (`acr_bar1_route=1`:
all five `bar2_*` primitives for image + instance block + 5 Falcon page levels → BAR1 windows at
`slot.address+offset`, per-structure map/unmap, hard safety gate at 16 GiB with note `4234_0001`)
applied onto `ae866ef9` as `3ad66149` (+258/−27, 3 files, zero conflicts as designed), compiled
clean (rustc pass, 2 benign warnings — first-ever compile of the patch), gated `.ko`
`84a16bab…`. Run: `acr_bar1_route=1 vram_limit_mb=4096 runtime_engines=1 v100_hbm_ndiv=82
v100_p0_gpc_ndiv=184`, sysfs rebind, open → **EIO after 17.3 s — but the failure moved**:
**`41430030 = 0x00000000` — ACR load status OK for the first time in the campaign** (was 0x65 in
every run), halt-poll collapsed from ~3.8 M to **6**, and the read-back suite (routed through the
same BAR1 path) is fully self-consistent: `1AF0=0x4700`, `1AF2=1AF1=0x172e86`, **`1AF3=0`,
`1AF6=1`**, `1B06–09 == 1B02–05` word-identical, pattern round-trip **`1B13=1B17=1`** head+tail,
`1AF8=0x0_00FF779000` (low clamp held; `4234_0001` never fired). Note `1AF1` differs from the
BAR2-era `0x173015` because the uploaded HS source embeds placement-dependent content (different
at a different FB address) — expected, not a pack change. Post-ACR, the open now dies at **PMU
bring-up**: the PMU note family `504d_00xx–03xx` (80 distinct) fills the tail — `504d020a =
0x400ff77e` (pointer-shaped, low), `504d020b/c/12 = 0x10`, `504d030f = 0x1fecdff1`, ending
`nvrs-mmio: halted at poll 6 value 00000010` at PMU registers. Overall stage note `41430001 =
ffff0004` persists (stage-status accounting, not the ACR load itself). **Interpretation: FB
delivery via BAR1 works end-to-end (image+instance+page tables all land and verify); SEC2's wall
was delivery; the next wall is the PMU stage, whose buffers likely still ride the dead BAR2
path or a PMU-specific path — audit next.** Fifth revert clean (stock `nvidia` bound, `nvidia_rs`
unloaded).

**PMU wall fully explained — firmware alive, data plane dead (`[MEASURED]+[SOURCE]` 2026-12-25,
attempt `20261225T120140Z`/`20261225T120817Z`, both attempts note-for-note identical):** the
`504d02xx` block is the post-start READBACK table (`READBACK[]` = `0x10a100,0x10a008,0x10a018,
0x10a01c,0x10a040,0x10a094,0x10a4c8,0x10a4cc,…,0x100,0x200`), so the dump decodes register-by-
register. The two decisive entries: `504d0202` (PMU `FALCON_IRQMASK`) = `0x0000387d` and `504d0203`
(`FALCON_IRQDEST`) = `0x00010072` — **byte-equal to upstream's healthy `after_load_10a018/10a01c`
expectations in fork `tools/run_hardware_first_open.py`**, and NOT what the driver wrote at load
(`0xf3`/`0xff81ff52`): the PMU firmware reprogrammed its own IRQ registers ⇒ **the PMU ucode is
fetched and executing** (variant C's BAR1 delivery of the WPR blob landed; light-secure boot from
boot-vector 0x5e00 works). But the data plane never starts: `504d0206` (MSGQ head `0x10a4c8`) = 0 —
a healthy PMU bumps it when posting INIT; `504d0207` (tail) = 0; `504d0204` (MAILBOX0) = 0; `021c`
(PMC `0x100`) bit24 (PMU) clear. Timing confirms: boot notes (`504d0020` LOAD_STATUS=0, `0021`
LOAD_STATE=2 = boot() reached state 2, `0022` args 540 MHz) all at 3302.43, then exactly
**4.000005 s** of silence to `504d0024 = 0x0000ffff` (65535 service passes, **zero** PMC-bit
sightings) and `504d0025 = ffffffff` ("no INIT message came in time"); `504d0026` transport = 0.
STEP_INIT (`1<<2`) never set; STEPS=0x63={FILLS,PMU_LOAD,SEC2_UNLOAD,GRAPHICS}. The `0072/0074/
0075/0076` notes are all teardown aftermath (scrub-wait timeout at `SCRUB_CHECK_LINE`, reset seq
0x1b, unbind 0x65), not the wall. Upstream comparison: our `wait_init` and `pmu_ls_start.rs` are
**byte-identical** to upstream HEAD (which runs GV100 PMU at 100 % verified) ⇒ no missing upstream
INIT fix; the only dead path between completed boot and silent PMU is the PMU address space —
instance block + page levels + surface fill — which `pmu_bar2` writes through the same dead
`bar2_io` primitives variant C never covered. `write_region_image` is NOT such a path (it rides
`Bar2Services`, already routed by C).
**Variant D built (board tree `1ad32663` = `3ad66149` +268/−29, `stage8-variantD.patch`):** routes
all 15 pmu_bar2 boot-path FB writes (instance zero/init, surface zero + self-address words, every
page level/directory/entry fill and copy — including the 7 `bar2_write32` supertrait sites) through
the variant-C BAR1 window helpers via `PmuIo` (`bar1_fb` gate <16 GiB, note `0x4234_0002`), reusing
the existing `acr_bar1_route` param; plus the message-queue read path (`fbq_read`/`surface_read`/
`surface_write`/`surface_write_command` + the two power-record raw reads) so host-side MSGQ reads
see the surface through BAR1 too. Source blobs of both touched files verified byte-identical
between the editing tree and board tree before applying (`29ddaeed`).

**PMU wall PASSED by variant D on the second bifurcated port (`[MEASURED]` 2026-12-25 13:01Z,
attempt `20261225T130151Z`).** Cold reboot + V100 moved `0000:c1:00.0` → `0002:c1:00.0` (the first
port silently dropped GPU→host posted writes — MSI *and* DMA-in — which had masked every earlier
wall; on the new port interrupts arrive). Every variant-D prediction hit: `504d0024=0x00010016`
(INIT seen; 22 passes), `504d0025=0` (INIT status OK), MSGQ head=tail=**6** (6 messages posted,
all consumed), `CPUCTL=0x50`, IRQMASK `0x387d`/DEST `0x10072`, INSTANCE `0x400ff77e`. STEPS grew
`0x63 → 0x7f` = {FILLS,PMU_LOAD,INIT,SEC2,FECS,SEC2_UNLOAD,GRAPHICS}. **New wall: the PMU
self-halts ~13 ms after INIT.** Ordered notes: INIT OK 253.4240 → INIT_WORD block → SEC2(0037)/
FECS(0032)/GPCCS(0033) bootstrap requests, all status 0, region request OK → **halt dump 253.4372**
(`504d0063=0x200`, `0064=EXCI 0x11`, `0065=DBG 0`, `0066=PC 0x00017b3a`) → FECS/GRAPHICS proceed
(ACR side unaffected) → teardown at 257.555 → STEPS err −5 at `level_status` (PMU gone),
`504d0072=0x40000c` (unload provider NV_ERR_INVALID_STATE + fallback|reset), `504d0005=9`
(SERVICE_HALT). No EVENT messages (`504d0062=0`) — expected, both trees log-and-drop them and the
healthy trace's first events come later. Param cross-checks: `v100_pmu_volt=0 v100_pmu_power=0`
→ byte-identical halt (runtime VOLT/power tasks not involved); `runtime_engines=0` refuses open
outright (`-ENOMEDIUM`, unsupported) so the engines-off discriminator can only be built, not
param'd. PCIe FLR (`echo 1 > …/reset` with drivers unbound) fully restores the PMU between attempts
— no cold reboot needed; the harness `/root/run-e.sh` does FLR → insmod → bind → open → capture.

**Halt decoding.** EXCI 0x11 = RESET|HALT: the PMU executed a HALT — an error exit, not a fault
trap. PC 0x17b3a sits inside the documented PMU-image error-exit span 0x137b2..0x224ea
(SD-189: the first evaluation after PMGR LOAD, looking for the GPC clock domain in clock groups
that never get sent; "whether the error exit stops the PMU" — on this board it does). Our tree
sends **no** PMGR LOAD (`runtime_pmu_pmgr_init` dead code, same as upstream), no clock groups, no
PERF LOAD — our own code comments already document neighbouring halt PCs (leakage evaluator
0x19b1a → halt 0x19b80 when a THERM channel is absent; caller 0x258bf). Healthy trace consumes
243 LOW commands before SEC2 Load; this run posts 6. Audit vs upstream (68 missing commits,
`C:\Projects\llama\pmu-halt-upstream-audit.md`): INIT→bootstrap FBQ traffic is *identical* to
upstream's (region + 4 bootstraps), upstream's verified runs upload tables equally late, and the
repo ships no PMU-PC map — so the difference is somewhere in the 68 commits, not in one RPC.
**Variant E2** (`74f4633f`, +17 lines): fire `runtime_pmu_therm_load` + the power-group upload
immediately after INIT (before any bootstrap request, notes `504d00a0/00a1`) so the PMU's own
~9 ms internal evaluation finds its tables.
**`[MEASURED]` E2 ran; the experiment did not test what it was built to test.** The run produced
`504d00a0=0xd6`, `504d00a1=0` and a byte-identical halt (PC `0x00017b3a`). Note semantics
(child audit, `temp/staging/rb2-buildfix.md`): `00a1` is `.is_some()` of the upload return, so
`0` means the power-group upload **returned None** (either `pmu_vbios` was never captured —
gated on `v100_pmu_power||pmu_stopped` in `init_locked` — or `Vbios::new` failed to parse: both
paths look alike in these two notes, and the existing `nv_rs_pmu_power_log` stage code
disambiguates); `00a0=0xd6` is a non-zero RPC status from `runtime_pmu_therm_load`, i.e. THERM
also did not return NV_OK. [UNVERIFIED: backed only by untracked scratch under `temp/` (present on the workstation, absent from this repo) — promote the file to `evidence/` to make this checkable] Tables were therefore never demonstrably posted before the internal
timer — the identical-halt result is **uninformative** about the tables-before-timer hypothesis,
not a refutation of it.

**The rebase killed the missing-commits theory.** `[MEASURED]` 2026-12-25 13:58Z, attempt
`20261225T135820Z`: branch `rb2` = upstream `98c50c99` (all ~764 commits since the `e4159100`
fork) + only the 12 functional ports (barriers, falcon-timeout, ACR tolerance+verdict,
acr_skip_load, CIX drm-exclude, E4 comments, sriov shim, `vram_limit_mb` clamp, variant C,
variant D, SEC2 start-write diag + diag-note sink), built clean on-board (`nvidia_rs.ko`
21,203,064 B), run `acr_bar1_route=1 vram_limit_mb=4096 runtime_engines=1 v100_hbm_ndiv=82
v100_p0_gpc_ndiv=184`: `OPEN=5 (EIO) after 1.4 s` with the PMU note block **identical to the
private tree**: INIT OK (`504d0024=0x00010016`, `0025=0`), MSGQ 6/6, halt dump `504d0063=0x200`,
`0064=0x11` (executed HALT), **`0066=PC 0x00017b3a` — same PC**, STEPS `0x7f`, and the same
terminal teardown on both trees: `41430073=1` (region reads SET after cleanup) → `414300ff=
0xdead0007` = `REGIONS_STILL_SET` → EIO. The gate notes `42340001/42340002` are absent, i.e.
the clamp held and BAR1 routing never had to fall back. The halt is therefore **not caused by
our delta and not by missing upstream commits**; it is this environment (dock/devinit register
state / absent INA3221) meeting PMU-internal evaluation logic, and the open-failure chain is
halt → PMU never releases the ACR regions → `REGIONS_STILL_SET` alarm → EIO. Stock 575.57.08
also fails here (`RmInitAdapter 0x24:0x72:1589`), so the board/dock is hostile to this card by
other paths too. Levers left: E2 on hardware (tables before the internal timer — ko ready,
run pending boot), the ARGS-bit hunt in `gv100_pmu_tables.rs`, and decoding the halt span from
the in-use pack (sha `681b0cee…`).
The golden control (§7) converts this from inference to measurement: the **identical rb2 build**
opens the **same card** in 5.2 s on healthy x86, releasing the ACR regions (`41430073=0`) with no
PMU exception (`504d0030=0`). `acr_skip_load=1` independently refuses at the pre-PMU contract
(open = 95, `ENOMEDIUM`) before the PMU stage, so skipping is not a path either. `[MEASURED]`
Remaining levers, in priority order: the BAR2 self-map read-back round-trip (§3a — the only
early note that still diverges after the artifacts are removed, and the one that cannot be settled
from existing notes); the ARGS-bit hunt in `gv100_pmu_tables.rs`; and the halt-span decode from the
in-use pack (`temp/staging/gv100.fw`, sha `681b0cee…`; carve: `temp/staging/pmu-carve.md` — ucode
record tag `0x23` is encrypted at rest, so no static disassembly). [UNVERIFIED: backed only by untracked scratch under `temp/` (present on the workstation, absent from this repo) — promote the file to `evidence/` to make this checkable] The platform-level R1 tests that
were ranked first (ASPM, MPS/MRRS, Relaxed Ordering, cross-BAR barriers) have all since been run
and are closed in §3; the "earliest divergence in the ordered note stream" framing that motivated
them collapsed into `vram_limit_mb` artifacts (§7, §3a).

**PMU dependency is real.** `acr_timeout_tolerate` (verdict level) and the ACR-skip path both
return EIO, failing one stage later at PMU bring-up. There is no ACR-off module parameter.
`[MEASURED]` `[SOURCE]`

## 3. Closed explanations

Each was a plausible cause; each is excluded with the evidence named. This is the useful part of a
failed bring-up: the next person should not spend a day on any of them.

| Hypothesis | Verdict | Proof |
|---|---|---|
| Thermal throttling during bring-up | Closed | Fan restored; idle 52–53 °C measured over BAR0 `0x020460`; failure unchanged |
| Slow part / timeout too short | Closed | `acr_boot_timeout_us` raised to 60 s; identical timeout and notes |
| Firmware images are the wrong variant | Closed | Pack `nvidia-rs/580.178.04/gv100.fw` is 580.178.04's own embedded firmware, extracted verbatim by fork `tools/extract_gv100_firmware.py`; the driver requests **only** the pack path (`grep` for the `/lib/firmware/nvidia/gv100` tree: zero hits) `[SOURCE]` |
| Pack images differ from distro images → distro images are "the good ones" | Closed as irrelevant | Distro `acr/ucode_load.bin` payload vs pack record: 11,802 / 18,176 bytes differ (64.9%, 54 runs, whole-image). Not a framing or signature delta — they are different builds from different sources, and the driver never loads the distro tree `[MEASURED]` |
| Missing SEC2 companion images (descriptor / signature) | Closed | `sec2/desc.bin` (656 B) and `sec2/sig.bin` (192 B) both have pack counterparts; bundle is self-consistent and carries its own signature, distinct from the distro signature |
| IOMMU translation domain | Closed | Boot-time `iommu.passthrough=1` (not a runtime flip): default domain verified **identity**, failure byte-identical |
| MSI / interrupt remapping (ITS) | Closed | Completion is a pure MMIO poll of falcon `IRQSTAT` (0x08) and `REG_DC` (0xdc); no host-interrupt primitive exists anywhere in `src/nvidia/src/gpu/` `[SOURCE]` |
| MMIO access width / vectorised stores corrupt the image | Closed | Image path `store_words` and `bar2_copy_to → bar2_bytes → store_bytes` are strictly 32-bit, alignment-aware read-modify-write; the only 64-bit accessor writes a genuine 64-bit VA limit twice |
| DMA address width (61 GiB host, falcon addressing) | Closed | `dma_set_mask_and_coherent(DMA_BIT_MASK(32))` at `kernel-open/nvidia/pci_adapter.c:1377`; traced descriptor addresses ≈ 512 MiB, and `41430014 = 0x1ffffe04` equals the value the working trace expects |
| SEC2 engine unpowered → driver skips its reset pulse | Closed | The gate reads `PMC_ENABLE` (0x200) and skips if the SEC2 bit is clear. Instrumented read at load entry, upstream of the gate: `0x1fecdff1`, **bit 14 set**. Gate did not skip |
| SEC2 block dead / not decoding | Closed | Engine reset pulse read-back: bit 0 = 1 after assert, 0 after deassert; scrub wait completes OK. The block answers |
| Upstream clock-gating gap (issue #1803, `SLCG 0x87000`) | Not our cause | The table exists and is validated; but in the stock trace that write belongs to the **LS SEC2 start** (segment 71), which is reached only after the HS ACR has already completed. Our failure is the HS ACR (segments 61–62) `[TRACED]` `[SOURCE]` |
| Engine needs a full reset-and-reconfigure cycle, not one pulse | Closed | `slot_c8` patched to emit the traced three beats with the traced intervening config values (`0x87040`, `0x87084`, `0x87014`), confined to `0x87000–0x87fff`: byte-identical failure, same timeout, `CPUCTL` still 0. Verified compiled (`.ko` md5 `72785069…`) |
| Falcon is never told to start | Closed | `acr_load.rs:1124-1127` writes `CPUCTL_STARTCPU` (=2) to `CPUCTL` or `CPUCTL_ALIAS` per `CPUCTL_ALIAS_EN`, ahead of the timing-out wait `[SOURCE]` |
| Image reaches the engine by a different transport than the vendor's | Closed | Image path writes IMEMC/IMEMT/IMEMD at `0x87180/0x87188/0x87184` and descriptor DMEMC/DMEMD at `0x871c0/0x871c4` — the same falcon register interface the stock trace shows `[SOURCE]` `[TRACED]` |
| IMEM placement / destination arithmetic wrong on this board | Closed | Probe measured this chip's HWCFG `0x20420100` (`& 0x1ff` = 256, not the trace chip's 310): computed dest `0xfe00`, boot vector `0xfd00`, tags `0xfd`/`0xfe` — all equal to the stock values; the image reads back intact at `0xfe00`; `IMEM[0]` and `IMEM[0xfd00]` are empty (no wrap fragmentation) `[MEASURED]` |
| The loaded image differs from the vendor's (size or content) | Closed | 512 B payload (metadata word 3 = `0x200`; the 18,176 B record is a container, not the IMEM image); read-back words 0–7 byte-identical to the source words and to the stock stream; 128 IMEMD writes on both sides `[MEASURED]` `[TRACED]` |
| Firmware pack content (this board runs a container no known-good run ever used) | Closed as a cause | The historically-validated container was regenerated — fork `tools/extract_gv100_firmware.py` at `4526e6a8`, input verified against `source_sha256 5269a23f…`, output byte-equal to `ff0f4eaa…` (81 records, 408,304 B) — and run as the single variable against the same `.ko`. **Byte-identical failure**: `41430030=0x65`, `41430023=0`, `1a2a…1a2f=0` (`1a2b=008e003f`), same terminal `41430034/41430001`, and no record-lookup error on the 4-record-smaller container. A container with a passing history on another host fails identically here `[MEASURED]` |
| The start write never reaches the block, or the failure note samples a different offset than the write targets | Closed | The write point itself is instrumented (nvrs-diag `1A30..1A39`, `.ko` md5 `4979ab65…`): pre-write `CPUCTL` read `0x10` (halted; `CPUCTL_ALIAS_EN` clear, so the direct `0x87100` path), `0x2` written to `0x87100`, immediate read-back `0x0` — the same three-beat signature the stock trace shows at `b3-bar0.txt` lines 141315–141317 (`R 087100 0x10` / `W 087100 0x2` / `R 087100 0x0`), where `0x0` is the falcon's normal value **while running**. The note and the write target the same offset (`0x87100`; the alias window `0x87130` reads `0` and was never selected). The HALTED bit demonstrably transitions `0x10 → 0x0` across the write, and neighbouring writes in the same window read back intact (`0x87040` MAILBOX0 = `0xfe`, `0x87048` ITFEN = `5`). The start write lands `[MEASURED]` |
| PCIe ASPM (L0s / L1 / L1-substates) on the dock path | Closed **before spending a reboot** | `lspci -vvv`: `LnkCtl: ASPM Disabled`, `L1SubCtl1` all negative, `LnkCap: … ASPM not supported`. The proposed `pcie_aspm=off` test had nothing left to disable `[MEASURED]` |
| MPS / MRRS sizing (proposed `pci=pcie_bus_safe`) | Closed | `DevCtl: MaxPayload 128 bytes` is already the safest value; dropping MRRS 512 B → 128 B by `setpci` (read back `090f`) leaves the halt **byte-identical** `[MEASURED]` |
| PCIe Relaxed Ordering reorders the posted writes that carry the PMU image | Closed | cleared DevCtl bit 4 on the endpoint **and** on the CIX root port (`EP=090f`, `RP=390f`, verified by read-back, `MPS=128B MRRS=128B RO=0`): halt unchanged — PC `0x00017b3a`, `504d0063=0x200`, `0064=0x11`, 386 notes, same stage trace `2→4(0x80000056)→6(0x17b3a)→7` `[MEASURED]` |
| CPU cross-BAR ordering (rb2's own hardening knob) | Closed | `acr_mmio_barriers=1` — present in the tree (`kernel-open/nvidia/gpu_owner.c:201`) and **never run before this date** — gives identical 386 notes and identical halt `[MEASURED]` |
| PMU self-halt is self-inflicted by commanding clocks above the open-loop cap | Closed | run with neither `v100_hbm_ndiv` nor `v100_p0_gpc_ndiv`: byte-identical halt and gate codes `[MEASURED]` |
| The card is un-POSTed on aarch64 (UEFI cannot run the x86 OptionROM), so rb2 must run VBIOS devinit | **Closed** | What is solid: `0x100ce0` (CSTATUS / local-memory-range) = **`0x20a`** — the same trained 32 GiB value golden's `4449_0003 NOTE_FB_RANGE` reports — read from userspace with the vendor driver holding the card `[MEASURED]`. What is weaker than it was written to be: the `0x2240c = 0x2` reading in that same sentence is **userspace-only** in the evidence held here. rb2 does emit the admission inputs (`adapter_start.rs:1468-1472` → `504d_00d0` scratch0, `504d_00d1` `0x2240c`, `504d_00d2` verdict), and the in-driver reading is now measured on this board: `504d00d0 = 0x00000000` (scratch-0 bit 0 **clear**), `504d00d1 = 0x00000002`, `504d00d2 = 0x00000000` (refused) `[MEASURED]`. Two further facts change what the gate means: upstream's own note (`docs/gv100-cold-devinit-admission.md:14-19, 40-43, 83-87`) says stock's *skip* is gated **first** on scratch-0 (`BAR0 0x1580`) bit 0 being **set**, that the selector-2 call at `0x2240c` happens **later**, and that bit 1's meaning as "devinit already ran this power cycle" is **not proven** `[SOURCE]`; and our gate is *stricter than stock by design* — `devinit_bringup.rs:102-124` says so in its own comment and `:2094` unit-tests the exact combination `(scratch0 = Ok(0), post = Ok(2)) → refuse`. On the readings that sentence claimed, **stock would launch cold devinit and rb2 refuses it** `[SOURCE]`. And "devinit is not required for a successful open" is narrower than it read: golden's **first** open *did* run it (`golden-open-x86.txt` carries a five-line `4449` block: `44490001 = 1, 2`, `44490002 = 2`, `44490003 = 0x20a`); only its later runs (`golden-clamped`, `golden-fprime`, both successful) lack the block — consistent with a card that was already posted by that first run, which is the state R1 has never been in. So cold devinit is **closed as a cause**: with a default-off parameter (`v100_cold_post_force`, commit `2c07ffe4`) admitting the gate, the sequence ran on this board for the first time and emitted exactly golden's five-line `4449` block — `44490001 = 1, 2`, `44490002 = 2`, `44490003 = 0x20a`, `44490004 = 0` — and the halt was unchanged (`504d0063 = 0x200`, `64 = 0x11`, `66 = 0x17b3a`, `62 = 0`, `41430001 = ffff0004`, open `EIO` at 1.2 s). It also moved one of the three pre-start registers that differed from golden: `41430028` SCTL `0x3000 → 0x3002`, now matching; `41430027` CPUCTL stayed `0x10` (golden `0x20`) and `41430029` SCRATCH1 stayed `0x8c` (golden `0x18c`). The whole falcon halt register file is **byte-identical** with and without devinit, which is what makes a card-init-history explanation untenable `[MEASURED]` |
| The vendor driver leaves PMU/ACR residue that rb2 then trips over | Closed | with the vendor driver holding the card and rb2 never loaded: `PMU_CPUCTL (0x10a100) = 0x10` (halted, not running vendor firmware), `PMU_MAILBOX0 (0x10a040) = 0`, `PMC_ENABLE (0x200) = 0x1fecdff1` — identical to the `4d43_0004` note both hosts emit. A bus reset is available (`reset_method = bus`; the endpoint is `FLReset-`) but the residue that would justify it is not there `[MEASURED]` |
| The PMU ARGS are poisoned by erroring BAR0 reads (`gpu_90c` / `gpu_916` / `gpu_6d59`) | Closed before spending a build | those fields are **not** register reads: `byte(at) = image.get(at) != 0` over the **VBIOS image** (`pmu_bringup.rs:542`), so they are board-intrinsic and identical on both hosts. (BAR0 `0x90c` does read `0xBAD00200` from userspace, which is a different object and a red herring.) Also note the ARGS reach the PMU through the falcon DMEM port `DMEMC`/`DMEMD` (`pmu_ls_start.rs:420-436`, BAR0), not through the aperture `[MEASURED]` `[SOURCE]` |
| The golden control ran a different tree, so every golden↔R1 note comparison is confounded | **Reopened, then settled per-datum — the earlier "exactly one commit" wording was wrong** | The two trees **diverge in both directions**, they do not contain one another. Golden's guest was built from `rb2-golden.bundle` = `c7a30a06` ("golden-guest diag: F′ gate probe `504d00b0-00b5` + therm leg `00b6`; x86 llvm-args attempt; **CIX shim drops**"), which carries **one commit R1's tree did not have**; R1's tree (`8ed70d54` → `f88adfb9` → `0d8daca6`) carried **two golden did not have**: the F′–F⁗ probes (BAR1 region CRC readback, cold-POST gate inputs `504d00d0-2`, falcon halt register file via ICD `504d0080-96` + CPUCTL `0098`) and the `v100_pmu_power_groups` parameter. Net source difference at that point: `gpu_owner.c` +13, `gpu_owner.h` +1, `pci_adapter.c` +6, `sriov_reveal.c` +6, `adapter_start.rs` +15, `pmu_bringup.rs` +94, `utils.mk` +4, plus the regenerated fork `reports/kernel-module-codegen-validation.json` `[MEASURED]`. So "no PMU logic differs" is only true *by inspection of those deltas* (parameters, note emissions, and the `pci_dev_is_disconnected` shim guards that exist for the CIX kernel and were dropped for the x86 guest), not by tree containment `[SOURCE]`. The comparison is nonetheless **valid where it was used**: the F′ probe — the code that performs the upload we now blame — is present and running on **both** sides (golden emits `504d00b0-00b6`, R1 emits `504d00b0-00b3`+`00b6`), and §3a's ordering result rests on that shared path. What is *not* valid is treating the golden captures as a control for the current tree: after the upstream merge below they are 68 upstream commits older than what R1 builds, so they are historical data about an older tree, and a fresh golden run would need the card, which the operator controls `[MEASURED]` |
| The 64-bit MMIO window or the root-port bridge windows do not reach the GPU BARs | Closed | The CIX root port `0001:c0:00.0` programs a prefetchable window of base `0x18_00000000` / limit `0x23_ffffffff` (config `0x24 = 18`, `0x28 = 23`, non-prefetch `61000000-61ffffff` for BAR0), and `/proc/iomem` shows `1800000000-27ffffffff : pcie@0a010000` with the bus claimed beneath it. Both 64-bit BARs sit inside it — BAR1 `0x1800000000` (32 GiB), BAR2 `0x2000000000` (32 MiB) — and `…/devices/*/resource` agrees. Nothing is short of a window `[MEASURED]` |
| The PCIe SMMU translates or faults the GPU's DMA | Closed on the running configuration | The board boots `acpi=off`, so the platform is described by the device tree and the IORT that firmware patch `0014 enable PCIe SMMU` would emit is not in play. Only `smmu3.…0b1b0000` (**mmhub**) registers; the `smmu_pciehub` node at `0b010000` does not, and the GPU has **no** `iommu_group` link — the V100's DMA is untranslated. (The vendor DTSI's `iommu-map = <0xc000 &smmu_pciehub 0xc000 0x3fff>` describes a path this boot does not build.) Same verdict as the `iommu.passthrough=1` row above, from the opposite direction `[MEASURED]` |
| The device tree mis-states PCIe coherency | Closed | `dma-coherent` appears **nowhere** in the live device tree (`find … -name dma-coherent` → 0) and nowhere in the vendor `sky1.dtsi`, so the kernel takes the conservative non-coherent path and performs cache maintenance for streaming mappings. There is no DT property here that could have made window traffic invisible `[MEASURED]` |
| The board-object power-group upload is what arms the PMU's fatal evaluation (the operational reading of SD-189) | Closed | Tested with `v100_pmu_power_groups=0`, which gates **both** upload call sites (`pmu_bringup.rs:5467-5471` runtime, `:7379-7380` F′ probe) and was confirmed active at runtime (`/sys/module/nvidia_rs/parameters/v100_pmu_power_groups = N`). No upload ever started — the run's only `stage=` line is the halt log itself (`stage=6 a=0x17b3a b=0x8dec c=0x530`) — and the PMU still halted at the same place with the same zero events: `504d0063 = 0x200`, `64 = 0x11`, `65 = 0`, `66 = 0x17b3a`, `62 = 0`, `504d0024 = 0x10016` unchanged, `41430001 = ffff0004`, open `EIO` at 1.1 s. Two further facts argue against a policy-timer mechanism at all: the halt was observed **~200 µs** after the probe's `b2` gate (103.517469 → 103.517675), not the 9–20 ms the PMU's evaluation tick needs, and the only therm-leg status changed (`504d00b6`: `0xc0` unsuppressed → `0xd6` suppressed) while the halt did not. So the power-group upload is **not** the trigger; SD-189's missing-clock-groups mechanism may still describe where the PMU ends up, but it is not armed by anything we send in this window `[MEASURED]` |

| The absolute placement our `vram_limit_mb=4096` creates — PMU root page-table directory and instance block at the top of 4 GiB rather than the top of 32 GiB | Closed **without a reboot**, by a capture already held | Comparing R1 against golden's two unclamped runs makes this look causal: `504d0018` (PMU root directory in 4 KiB pages, `pmu_bringup.rs:1508`) is `0x007fdf7d` there and `0x000ff77d` here — the same relative layout (`root = instance − 1 page`, cf. `41430026`) sitting 28 GiB lower — and `504d0013` (`NOTE_BUFFER_BUS`) and `504d0014` (`NOTE_SECOND_BUS`) differ too. The third golden capture settles it: `evidence/v100/golden-clamped.txt` is golden loaded **with `vram_limit_mb=4096`**, and it emits `504d0018 = 000ff77d` — **identical to R1** — with `15`/`16`/`17` (PMU-space surface / buffer / second VAs: `0x4000`, `0x4208`, `0x420a`) identical as well, and its PMU boots: `41430001 = 0x00080000` (`STAGE_COMPLETED`), `504d0063` absent, no `0x17b3a` anywhere in the run, `504d0062 = 1` (an event posted), `504d0024 = 0x10015`, `504d0021 = 2`. `[MEASURED: evidence/v100/golden-clamped.txt, sha256 83461470…]` Only the two bus addresses remain different, and those are host-RAM DMA addresses of a KVM guest versus a physical board — not comparable, and §3b already shows the clamp moves `4232 0002/0003/0004` the same way on both hosts `[MEASURED]` |

| The PMU code image is corrupted in delivery to framebuffer (the `store_words` path the falcon images actually take) | Closed | `acr_load.rs:566` writes each falcon image with one `store_words` call; commit `2ed6e7c1` put the CRC readback on that branch and the run emitted five triples, every one with source CRC equal to readback CRC and verdict bit 0 clear — lengths 17,408 / 34,816 / 204,544 / 230,144 / **288,512** B, the last being the GV100 PMU ucode's size — while the halt stayed identical (`66 = 0x17b3a`, `62 = 0`). That run's probes covered only the first 8 KiB of each image; the whole-image verdict came later — the bound was raised to 512 KiB and all five images re-verified whole (§4) — so corruption beyond the prefix is excluded for the images themselves, while four of the five lengths remain unattributed to named clients `[MEASURED]` |
| The argument block we build for the falcon carries wrong addresses | Closed | Its address-bearing words were unnoted until commit `416610fe`; measured on R1: `+0x1c` surface VA `0x04000000`, `+0x20` `0x00000000`, `+0x24` params `0x20207a00` (`surface_bytes` low half `0x207a00`, matching the traced board), instance `0x00000000ff77e000`, alongside frequency `0x202fbf00` and flags `0`, both byte-identical to golden. Every one of these was predicted from code plus the existing captures before the run and each prediction hit; the instance is this board's own placement (`41430026 << 12`), and `traced_v100()`'s constants are test-only (`pmu_ls_start.rs:180`), so no x86 address leaked into the production path `[MEASURED]` |

### 3a. The failure signature: a fixed halt PC **73 KB inside** the PMU's own image, and no event posted `[MEASURED]`

For most of this investigation the note streams were treated as "identical except artifacts" and the
clock/`v100_pmu_power` **stage trace** was never compared, because its lines are `pr_info` from
`nv_rs_pmu_power_log` (`gpu_owner.c:636`), not `bringup note`s. Compared, they are not alike at all:

| stage | golden (both runs) | R1 (every run) |
|---|---|---|
| 2 | `a=0x83ff b=0x7` | `a=0x83ff b=0x7` — identical |
| 10 (`class`, `CPUCTL`) | `a=0x1c,0x1b,0x19,0x1a b=0x60` (PMU **running**, alias enabled) | **never emitted** |
| 4 (send group, status) | `a=1…0xc` — twelve steps, **`b=0x0`** | **once**, `a=1` **`b=0x80000056`** (`NOT_SUPPORTED`), `c=0x50` vs golden `0x60` |
| 5 | `a=0xa,0xb,0xc b=0x77xx c=0x9e0` | never |
| 6 | never | `a=0x17b3a` (halt PC) `b=0x9dd0 c=0x530` |
| 7 | `a=0xc b=0x7778` (sequence complete) | `a=0 b=0 c=0` |

The same thing shows in the PMU event notes: a healthy PMU **posts an event** — `504d0060 = 0f011403`
with `504d0062 = 1` on *both* golden runs — while R1 posts **nothing** (`504d0062 = 0`) and instead
takes the halt path (`504d0063 = 0x200`, `0064 = 0x11`, `0065 = 0`, `0066 = 0x17b3a`).

`halted()` (`pmu_bringup.rs:1755-1767`) reads `EXCI` (`0x10a0d0`), `MAILBOX0` (`0x10a094`) and the
program counter through the falcon ICD port (`0x10a200 = (index << 8) | 8`, data at `0x10a20c`). That
port answers the whole register file, and rb2's own `pmu_log_halt_icd` fixes the map:
`pc = icd(0x15)`, `sp = icd(0x14)`, `r14 = icd(0x0e)`. R1's halt context, with the driver's
`stage=6` line as an independent cross-check of `sp` and `r14`:

`EXCI = 0x11` · `PC = 0x17b3a` · `SP = 0x9dd0` · `r14 = 0x530` · status word `0x00ff6c81` ·
`CPUCTL = 0x50` (`bit4` HALTED + `bit6` `ALIAS_EN`, `nvdec_hs_run.rs:116-117`), where the healthy PMU
reads `0x60` with `bit4` clear.

**Where in the image that PC is, and what the engine was doing there.** The trace puts this board's
class of PMU at entry `0x5e00` = 24,064 (`b3-bar0.txt:147447`, BOOTVEC write) and the GV100 image at
288,512 B (`0x46700`), so `0x17b3a` = 97,082 sits **inside** the loaded image, 73,018 B past the
entry point. A bad first fetch faults at or near the entry; this one landed deep inside executed
code, which reads as a bad *data* operand rather than a bad code location `[INFERRED]`. The claim
that would settle the "did it run at all" question — a read-back taken immediately after the start
write showing `0x40`, HALTED **cleared** and STARTCPU self-cleared — is **UNVERIFIED**: that
read-back is implemented (`pmu_bringup.rs:6413-6416`) but no capture in this repo or under `temp/`
records its value, so until that run log is in evidence the position is only "the PC is 73 KB into
the image", which does not by itself prove the engine ran.

**The start handshake matches the control in shape; R1's values are still missing their trace.** The
path reads `CPUCTL`, writes the read value with the start bit set, then does the same to the alias
register. Stock reads `0x50` then `0x0` at those two points and writes `0x52` then `0x2`
(`b3-bar0.txt:147448`, `:147449`, `:147450`, `:147451` — all four lines exact). R1's counterparts are
notes `504d00a7` (pre-write `CPUCTL`), `504d00a8` (pre-write alias) and `504d00aa` (alias read-back);
those ids are implemented at `pmu_bringup.rs:6413-6416`, but **no artifact records the values**, so
"byte-for-byte what stock reads" is **UNVERIFIED** and is not a finding. Two conclusions do not
depend on the missing capture. Bit 6 (`ALIAS_EN`, `nvdec_hs_run.rs:117`; `CPUCTL_HALTED = 0x10` at
`:116`) is carried through the same write by the stock driver on the working board — so it is not our
divergence, and nothing in the tree sets or clears it deliberately. And golden's later `0x10`, read
~17 ms after a
**successful** start, is a post-run state the PMU reaches only by running; R1 halts before it, so the
two readings are not comparable and "R1 has a bit the healthy board lacks" was a misreading of two
different points in time.

`EXCI` bit definitions do not exist anywhere in the tree, so the fault class is deliberately not named
here. Two GPRs read `0xa5a5a5a5`, which is this codebase's sentinel convention rather than PMU data.
The `NOT_SUPPORTED` at `stage=4` is downstream of the halt: the halt lands between `stage=2` and
`stage=4` in the same millisecond, so every `v100_pmu_power` group answers `0x56`; passing
`v100_pmu_power=0` changes nothing observable.

`504d0024` (`NOTE_INIT_PASSES = passes | pending << 16`) also differs in a way earlier notes
flattened to "INIT OK": golden `0x0001_0014` / `0x0001_0015` (passes 20, 21) vs R1 `0x0001_0016`
(passes 22), all with `pending = 1`.

### 3a′. The ACR level fails **downstream** of that halt: only the PMU can tear WPR region 1 down `[MEASURED]`

Diffing the whole `4143xxxx` ACR family: R1 reads `41430073=1` with `414300ff=dead0007`, where golden
reads `41430073=0` and never emits `414300ff`.

| note | name | golden (both runs) | R1 |
|---|---|---|---|
| `41430001` | `NOTE_STAGE` | `0x0008_0000` = **`STAGE_COMPLETED`** | `0xffff_0004` = **`STAGE_FAILED`** |
| `41430073` | `NOTE_SET_AT_END` | 0 (no region set) | **1** |
| `41430076` | `NOTE_SET_AFTER_RESTORE` | 0 | **1** |
| `414300ff` | `NOTE_ALARM` | *absent* | **`dead0007` = `REGIONS_STILL_SET`, ×2** |
| `41430074` | `NOTE_LEAKED` | *absent* | **5** (unload image + DMA context kept "because the device could still reach it") |
| `41430072` | `NOTE_CLEANUP` | 7 | **3** — bit 2 "DMA context closed" missing |
| `41430042` | `NOTE_PMU_CPUCTL_AFTER` | `0x10` (halted) | **`0x50`** (halted **+ bit 6 `ALIAS_EN`**) — before we ever start the PMU |

The register that settles it is the OBJACR indexed register `0x100cd4` (`acr_wpr_region.rs:11`:
write the index into the low nibble, data reads back at `>> 4`). `NOTE_AFTER_LOAD` (`41430010+i`)
and `NOTE_AFTER_UNLOAD` (`41430050+i`) are its six words, so their payload after removing the
echoed index nibble is directly comparable:

| | after LOAD | after UNLOAD |
|---|---|---|
| golden | `080000c0 080000c1 00ff6802 00ff7403 1ffffe04 00000005` | `08000000 08000001 00fffe02 **00000003** 1ffffe04 00000005` |
| **R1** | `080000c0 080000c1 00ff6802 00ff7403 1ffffe04 00000005` | **identical to its own after-LOAD — nothing changed** |

Decoding with `read_region` (`acr_wpr_region.rs:48`): words 0/1 hold the per-region access nibbles
(`third`, `fourth`), words `2·region`/`2·region+1` the bounds, `<< 12`. So golden tears region 1
down — access nibbles `0xC → 0x0`, `end → 0`, which forces `start = 0` — and therefore satisfies
`is_wpr_unlocked` (`start == 0 && end <= 0x1_ffff`, `gp104_pmu_i2c.rs:685`). **R1 keeps
`third = fourth = 0xC` and region 1 = `[0xFF680000, 0xFF740000 + 0x1FFFF]`, which is exactly the
condition `region_set` (`_nv016925rm`, `acr_unload.rs:327`) reports as set.** The `byte_37b`
override in that function is inert here: `NOTE_ACR_BYTES` is `0x1c` on all three runs, so bit 0
(+37b) is clear on both hosts — nothing is masking the check.

Two structural facts make this the right place to hunt:

1. **Nothing in the tree writes those bits.** Every `0x100cd4` write in rb2 selects an index
   (`acr_wpr_region.rs:40`, `acr_load.rs:1465`, both verified by read-back); the bounds and access
   nibbles are written only by the ACR firmware itself (SEC2/PMU hand-back). So golden's teardown is
   firmware action that R1's firmware never performs — the same root failure as "the PMU posts no
   event", not a separate bug.
2. **`acr_byte_37b` and the `acr_*` module parameters cannot explain it**, and R1's
   `NOTE_UNLOAD_STATUS`/`NOTE_LOAD_STATUS` are both 0, so the unload *procedure* completed while the
   *secure state* it is supposed to leave behind did not change. `NOTE_PMU_CPUCTL_AFTER = 0x50` is
   HALTED (`0x10`) plus `ALIAS_EN` (`0x40`) — there is no bit 5 in that value, and the test
   `acr_load_tests.rs:1062` models a released PMU as CPUCTL **`0x20`** (not halted), a third value
   again, so that test does not establish what a released PMU "should" read. What holds is the
   comparison against golden, which reads `0x10` — halted but without `ALIAS_EN`: the falcon is
   already in a state golden never shows **before** rb2 starts it — the halt at `PC = 0x17b3a` is
   downstream. Whether `ALIAS_EN` is caused by anything we do is not established; §3a shows the stock
   driver preserving it across the same write, so it is at least not specific to our start path.

The teardown order settles causality: the ACR unload runs **after** the PMU stage on both hosts
(R1: halt at `L979`, unload at `L1047`; golden-clamped: PMU completes and posts its event at `L962`,
unload at `L963`). Golden's PMU runs *inside* the armed region — that is what ACR exists for — and the
clear is performed by the PMU-resident ACR unload image (`acr_unload.rs:1047`, reached through
`unlock`, gated by `region_set`). On R1 the falcon is dead ~1 ms before the unload runs, so the image
cannot clear anything. `STAGE_FAILED`, `REGIONS_STILL_SET`, `NOTE_LEAKED=5`, `NOTE_CLEANUP=3` and the
untouched region words are therefore **consequences** of the halt, not steps in a causal chain, and
the host's `NOTE_UNLOAD_STATUS=0` and the region check disagree by design (`_nv016925rm` reads the
region, not the falcon status). No host code writes region bounds or access nibbles at all: every
`0x100cd4` write in rb2 is an index select verified by read-back. Benign differences:
`NOTE_PCI_ENTRY/MASTER/END` differ only in I/O-space-enable (`0x403/0x407 → 0x402/0x406`) because
arm64 assigns no legacy I/O BAR; `NOTE_IMAGE_BUS` and `NOTE_FLUSH_*` differ only because the host DMA
allocator returns different addresses.

**Open work: platform validation of what this driver feeds the PMU.** Every input in this section is
derived from one traced x86 board, compared against the aarch64 GPU bring-up this same tree already
carries (`gv11b_platform.rs` + `gv11b_acr.rs`, LSF image via `compose_wpr_blob`) `[SOURCE]`. That
comparison has now been run once, and the WPR path is **not** the difference: `FB_MMU_WPR_INFO`
(`gv11b_acr.rs:26`) is the same `0x10_0cd4` as `acr_wpr_region::INDEXED_REGISTER`, both use the
write-index-until-echo protocol (`gv11b_acr.rs:210` against `acr_load.rs:1465`), and both validate
HWCFG-derived IMEM/DMEM sizes (`gv11b_acr.rs:877 check_hwcfg` against `acr_load.rs:552`). What remains
unvalidated is what this path *hands* the PMU rather than how it reaches the registers. `acr_bar1_route=1`,
required by every R1 run, is a route no other path uses: it substitutes for the BAR2/PRAMIN surface
access, whose setup diverges on this host (§3b: `42320003` reads `0,abcdabcd` here against
`0fffa302,0` there) `[MEASURED]`. And the 48-byte argument block written to DMEM end
(`pmu_ls_start.rs:209-234`: `cpu_frequency_hz`, `surface_address`, `surface_params`, `flags`,
`word_cb0`) is filled from traced-board constants — `second_surface: false`, `buffer`, `argument_cb0`,
`lpwr_gating`, `gcx`, `boot_vector`, `os_version` (`pmu_ls_start.rs:185-195` is the reference shape) —
rather than from this card. Those two, `acr_bar1_route` and the argument block, are the leads; probe no
further until each is checked against a path that reaches a running PMU.

### 3b. The BAR2 block: what diverges, and what the notes cannot tell us `[MEASURED]`

Full `4232 0001..0006` block, golden vs R1 (captures: `evidence/v100/golden-open-x86.txt`,
`evidence/v100/golden-clamped.txt`, `evidence/v100/r1-halt-gatecodes.txt`, and `fprobe-barriers.txt`). `fprobe-barriers.txt` was **lost with the scratch directory and is not recoverable** — the `0001`/`0005`/`0006` values it alone backed stay `[UNVERIFIED]`; `0002`/`0003`/`0004` are checkable in the promoted files `0003` is
`NOTE_BAR2_SELF_MAP`, emitted **twice** by `bar2_diag_verify` (`adapter_start.rs:1068-1081`) as
`bar2_read32(plan.page_levels_va())` and `+4`; `0004` is the same directory read through PRAMIN.

| note | golden unclamped | golden clamped 4096 | R1 |
|---|---|---|---|
| `0001` ×3 (stage) | `00010000 / 00020000 / 00030000` | identical | identical |
| `0002` (block) | `c0`**`7fff`**`a1` | `c0`**`0fff`**`a1` | `c00fffa1` |
| `0003` ×2 (self-map) | `7fffa302`, `00000000` | `0fffa302`, `00000000` | **`00000000`, `abcdabcd`** |
| `0004` ×2 (PRAMIN) | `7fffa302`, `00000000` | `0fffa302`, `00000000` | `0fffa302`, `00000000` |
| `0005` (verify) | `50000056` | `50000056` | `50000056` |
| `0006` (teardown) | `00000000` | `00000000` | `00000000` |

* `0002` — and the *magnitude* of `0003`/`0004` — are `vram_limit_mb` artifacts (`0x7fff → 0x0fff`),
  the same family as placement `42320021` (§7). Clamping golden makes the whole block match R1
  **except** `0003`.
* `0005` is `0x50000056`, i.e. `NV_ERR_NOT_SUPPORTED` with bit 30 set, **on both hosts**: the
  aperture self-test at `src/nvidia/src/mmu/bar2_setup.rs:834-863` does not execute on either.
  It is therefore uninformative in both directions — the inference "verify passes on both, so
  aperture reads are fine" is wrong, as is the opposite.
* `0xabcdabcd` is **not** PCIe poison. It is the driver's own `const PATTERN: u32 = 0xabcd_abcd`
  (`bar2_setup.rs:51`), written by that bring-up test (`:834-863`). An audit report had labelled it
  poison; corrected here.
* What survives all of that is narrow: on golden the BAR2 read of the levels VA returns the same
  `(low, high)` pair as the PRAMIN read of `plan.page_directory()`; on R1 it returns
  `(0, sentinel)` while PRAMIN returns the correct `0fffa302`. "The page-table self-mapping is not
  populated on this platform" and "the aperture read returns stale data" are **not separable from
  these notes**, because the note that would separate them is the `NOT_SUPPORTED` above. The
  deciding experiment is a direct round-trip — write known words with `bar2_write32`, read them
  back with `bar2_read32`, note a mismatch bitmask (`504d00c0..c4`).
* Not the EIO: `0006=0` teardown is identical on both hosts and the open-failure chain stays
  halt → `REGIONS_STILL_SET` → EIO.
* Execution trap, found the same way: **the dock slot's PCI domain is not stable across boots**
  (`0000:c1:00.0` on some boots, `0001:c1:00.0` on others; the CIX root port is always
  `0001:c0:00.0`). A script that hardcodes the BDF silently tests nothing — one `setpci` call
  selected no devices and its write was a no-op until `run-fprobe5.sh` switched to
  `lspci -Dd 10de:1df0` auto-discovery. `[MEASURED]`

## 4. What is still open

**Current position.** The PMU starts, leaves halt, and takes an exception at a fixed `PC = 0x17b3a`
with `EXCI = 0x11`, posting **zero** events (`504d0062 = 0`); golden posts `504d0060 = 0f011403` with
`504d0062 = 1`. Everything else in this document is downstream of that or a closed explanation. Three
things are now known about *where* it dies, and they are newer than most of this document:

1. **The halt happens *inside* the first board-object group upload, at the first group.** In
   `evidence/v100/r1-halt-gatecodes.txt` the halt dump (`504d0063 = 0x200`, `64 = 0x11`, `66 = 0x17b3a`) sits in
   file order between the F′ probe's `504d00b2` (tables validated) and `504d00b3` (upload returned),
   ~1.04 ms after the upload's `stage=2`, with the loop logging **status `0x80000056`** for the first
   `BOARDOBJ_GRP_CMD`. Golden runs the **identical** upload — same mask `0x83ff`, same count `0x7` —
   gets status `0x0` for every group, sets `b3 = 1`, and posts its event *afterwards*. So the upload
   content is not inherently fatal, and "the PMU was already dead before the upload" is **refuted**:
   it was alive at `stage=2` `[MEASURED]`. Causation is not established by that ordering `[INFERRED]`.
2. **Which upload it was matters, and it was not the runtime one.** The lethal call is the F′ probe's
   own `runtime_pmu_power_upload_groups` (`pmu_bringup.rs:7192`, called unconditionally from `:3181`
   under `#[cfg(not(nv_rs_edu_guest))]`), **not** the Level-9 runtime call at `:5427`, which never ran
   on R1 because the PMU died first. The probe is gated by nothing at runtime — it reads
   `v100_pmu_power` only to *report* `b0` `[SOURCE]`.
3. **`504d0024` is a poll counter, not a table-shape signal** — `passes | pending<<16` from the INIT
   interrupt-poll loop (`pmu_bringup.rs:6252-6256`): R1 `0x10016` = 22 passes / 1 pending, golden
   `0x10015` = 21 / 1. One extra poll iteration. Any "different VBIOS table content, different SKU"
   reading of it is **refuted** `[SOURCE]`.

The lead these pointed at is upstream's own **SD-189** (`docs/STOCK_DIVERGENCES.md:2670-2694`) — a
mechanism the two experiments below then measured against: stock
 sends clock groups (unit `0x0d`) plus PERF LOAD and PMGR LOAD, after which the PMU's ~9–20 ms timer
evaluates power policies; "why not LOAD alone: its first evaluation looks for the GPC clock domain in
the clock groups, **which nvdriver does not send, and ends in the PMU's error exit (`0x137b2` to
`0x224ea`)**" — and our halt PC `0x17b3a` lies inside that span, ~13 ms after INIT. The same entry
lists as *not known*: "whether the error exit stops the PMU. If it does, nvdriver does not start it
again." On this board it does `[SOURCE][MEASURED]`. The encoder for the missing input already exists
(`pmu_clk_groups.rs`, `UNIT_CLK`, GPC domain, built from the captured VBIOS) and `runtime_pmu_pmgr_init`
has **no caller**; what is missing is the send path `[SOURCE]`.
Where that leaves it: suppressing the one group upload we do send changes the halt in no particular,
and the halt is detected ~200 µs after `INIT` rather than the 9–20 ms an evaluation tick would need,
so nothing in the present window arms that error exit. The encoder and the missing `runtime_pmu_pmgr_init`
caller stay as they are — unwired, and no longer the candidate `[MEASURED]`.

**Experiment run, and it excluded the upload.** Module parameter `v100_pmu_power_groups` (default on;
commit `0d8daca6`) suppresses the power-group upload at *both* call sites while leaving the fan path
untouched. With it cleared, the halt is unchanged — see the closed row in §3 — so the remaining
hypotheses are about the PMU's own start environment, not about what we feed it after `INIT`. Two
observations from the same pair of runs narrow it further: the halt is detected ~200 µs after `INIT`
returns, which is far inside the ~9–20 ms tick the PMU's policy evaluation would need, and the
therm-leg status (`504d00b6`) is the only thing that moved (`0xc0` → `0xd6`) between suppressed and
unsuppressed `[MEASURED]`.

**The falcon halt register file, first read on this board.** Because the built tree now includes
`f88adfb9` (it never had been — R1 previously built `8ed70d54`), the F'''' probe ran and emitted the
ICD register file at `504d0080`–`504d0096` plus CPUCTL at `504d0098`; verbatim, from
`evidence/v100/r1-up68-default.txt` (MAC addresses masked 1:1 in place — see [`evidence/v100/README.md`](../../evidence/v100/README.md); line numbers unaffected): `80 00001854`, `81 00000528`, `82 0001d41d`, `83 001d1140`,
`84 00009ec4`, `85 a5a5a5a5`, `86 00000528`, `87 00009e44`, `88 a5a5a5a5`, `89 00000000`,
`8a 00001854`, `8b 00000528`, `8c 00000000`, `8d 00000001`, `8e 00000530`, `8f 00000001`,
`90 00001b57`, `91 00001b95`, `92 00000000`, `93 00001bad`, `94 00009dd0`, `95 00017b3a`,
`96 00ff6c81`, `98 00000050` `[MEASURED]`. `[MEASURED: evidence/v100/r1-up68-default.txt, MACs masked 1:1, sha256 a2829afd…]` `94`/`95` are `SP`/`PC` and agree with `504d0066`, so the
ICD indexing convention matches `halted()` (`pmu_bringup.rs:1459-1468`, index `0x15` → `0x1508` for
PC); two indexes read the driver-visible pattern `0xa5a5a5a5`. The cold-POST admission inputs also
landed for the first time — `504d00d0 = 00000000` (scratch-0 bit 0 **clear**), `504d00d1 = 00000002`,
`504d00d2 = 00000000` — confirming, now in-driver rather than from userspace, the values §3's
cold-devinit row had to leave as unverified `[MEASURED]`.

**Tree currency.** The tree R1 builds is no longer a fixed point: `rb2` was **68 commits behind**
upstream (`e7edb319`, 2026-12-25 19:32 +0100) and has been merged to it (`3d26d1d1`), which brings
work in exactly this path — `fa9d3518` *gv100/pmu: send the P-state tables with stock's levels and
flags* (#2925), `25a32395` *keep the GV100 input limits after a failed power read* (#2830),
`a51dc53f` *lower the GV100 rail when a lower clock is asked for* (#2892), `c1bdb525` *do not start a
transfer on an I2C port the CPU may not write* (#2936) `[MEASURED][SOURCE]`. See
[`sources.md`](../../sources.md) for the full range. Note for anyone repeating this check: three
different refs are called `master` in this workspace and two of them are stale — a "0 behind" answer
is only as good as the newest ref in the comparison.

**Two older leads, unchanged in substance:** the BAR2/PRAMIN surface path being an echo chamber on
this host (hence `acr_bar1_route=1`; at identical addresses §3b `42320003` golden reads
`[0fffa302, 0]`, R1 reads `[0, abcdabcd]` with `0xabcdabcd` the driver's own `PATTERN`,
`bar2_setup.rs:51`), and the 48-byte PMU argument block filled from traced x86 constants
(`pmu_ls_start.rs:209-234`) rather than from this card.

**Probe installed and run: the substitution is faithful for what it covered.** The structural
difference between this board and the golden control is *how the PMU image reaches framebuffer
memory*: the control ran on x86 with a working BAR2/PRAMIN window, R1 runs aarch64 where that window is an echo
chamber (§FACTS) and the image is therefore routed through BAR1 by `acr_bar1_route=1`. A
non-faithful substitution would make the falcon fetch a corrupt image and take an exception at or near
its first fetch, with nothing posted. That is not the observed halt — §3a puts the PC 73 KB into the
image — and the CRC read-back below re-verified every image whole, so a corrupt substitution is
**excluded**, not merely unproven. The existing CRC probe
(`504d00c0-00c2`) sits in `pmu_fbq::surface_write`, which this board never reaches (the queue goes
through `surface_write_command`, the image through the descriptor path), so it has never fired: the
integrity question was unmeasured. Commit `41225086` adds the readback to the descriptor path
(`acr_load_bar2.rs` `copy_to`, BAR1 branch) emitting `4234_0002` source CRC32, `4234_0003` readback
CRC32 (`0xdead_beef` if the read itself fails) and `4234_0004` `mismatch | len << 1`; it only reads
and cannot change what lands. **Pre-registered read-out** (fixed before the run): a `4234_0004` with
bit 0 set (or a `0xdead_beef` readback) on any region-sized upload makes the substitution the leading
cause and the write path the thing to fix; verdict bit 0 clear everywhere excludes it for what is
sampled. **Result:** the run emitted exactly two probe triples — `42340002 58ce2849` /
`42340003 58ce2849` / `42340004 00008e00` (len `0x8e00>>1` = 18,176 B) and `42340002 f1f66c31` /
`42340003 f1f66c31` / `42340004 001c0000` (len `0x1c0000>>1` = 917,504 B). Source CRC equals readback
CRC on both, no read failures, and the halt was unchanged (`66 = 0x17b3a`, `62 = 0`) — so the pre-
registered branch says the BAR1 substitution is **not** the cause, for the two regions it saw
`[MEASURED]`. That first run's coverage was genuinely incomplete, and the follow-up closed it: the
falcon code images do **not** go through `copy_to` at all — `acr_load.rs:566` pushes each one with a
single `store_words` call (`image_bytes & !3`) — so commit `2ed6e7c1` added the same read-only check
to the BAR1 branch of `store_words` (`4234_0005` source CRC, `_0006` readback or `0xdead_beef`,
`_0007` `mismatch | len << 1`). It emitted **five** triples and all five matched
`[MEASURED]`:

| `42340005` = `42340006` | `42340007` | length (`>>1`) |
|---|---|---|
| `15596226` | `00008800` | 17,408 B |
| `65f6b056` | `00011000` | 34,816 B |
| `aa845899` | `00063e00` | 204,544 B |
| `b06ec1d1` | `00070600` | 230,144 B |
| `bdb62dc3` | `0008ce00` | **288,512 B** — the byte size of the GV100 PMU ucode (record #66 of `gv100.fw`) |

with the `copy_to` pair unchanged alongside them and `NOTE_BAR1_GATE` (`4234_0001`) never firing. Of
the two limits that run carried, one is now closed: its probes CRC'd only the **first 8 KiB** of what
they covered, and the bound was raised to 512 KiB further down this section with all five images
re-verified whole, so the beyond-prefix gap no longer stands. What remains is attribution: while one
length equals the PMU ucode's size, the mapping of the other four lengths to specific clients is
still not traced from the code, so it is `[INFERRED]`.

**What we hand the falcon is now read out, and it matches the control.** The argument block was
previously noted only by frequency and flags; commit `416610fe` notes its address-bearing words
(codes `504d002c`–`504d002f`, `504d0031`; `0025`/`0026` were already `NOTE_INIT_STATUS`/`NOTE_TRANSPORT`
and are not reusable). Values on R1: `+0x1c` surface VA `0x04000000`, `+0x20` high `0x00000000`,
`+0x24` params `0x20207a00` (low half = `surface_bytes` `0x207a00`, matching the traced board), instance
address `0x00000000ff77e000`, with frequency `0x202fbf00` and flags `0` byte-identical to golden. Each
of those numbers was predicted from the code and the existing captures **before** the run and each was
hit; the instance is the placement address (`41430026 = 0x000ff77e` << 12), i.e. the board's own
layout, not a value copied from the x86 trace — `traced_v100()` is test-only (`pmu_ls_start.rs:180`).
Separately, `504d0024` came back `0x10015` on this run — **the same as golden** — where earlier R1 runs
read `0x10016`; it is a poll counter, and this confirms it carries no board information `[MEASURED]`.

**The last two falcon inputs are read out, and both are right; the image verdict now covers every byte.** At the halt point the driver notes `INSTANCE` (PMU+`0x480`, the register `pmu_ls_start.rs:57` binds) and the surface's own self-pointer (`pmu_bar2.rs` stores it at `+0x10600`). R1: `504d0099 = 0x400ff77e` — the instance placement `0x000ff77e` with a valid bit set, so the bind took; `504d009b` gives the surface base `0xff398000` and `504d009c/009d` read back `ff398000 / 00000000` through BAR1, i.e. that field holds the surface's own address, which is what it should `[MEASURED]`. Two neighbours answered `badf5040` (PMU+`0x484`) and `bad00200` (PMC `0xd18`): those are not register contents but the **PRI-error decode** the tree already documents for offsets that do not answer (`adapter_start.rs:576`, `devinit_bringup.rs:876`; the same family appears as `0xbadf1100` for a non-existent GM107 register at `rmapi_engine.rs:6386`), so they mean "no register here on GV100" and nothing more. With the CRC bound raised from 8 KiB to 512 KiB, that run re-verified all five falcon images **whole** — `04ddffea`, `2080b75b`, `47b08fbe`, `7c5cad4e`, `ae2a491a`, each readback-equal — plus both region uploads (`74b81c3b`, `c2b0f9f2`), so the "beyond 8 KiB is unverified" limit is retired: **every byte bring-up writes to framebuffer memory is now confirmed by read-back except the page-table entries**, which are eight-byte writes that neither length-gated probe could see. That last path is read back at `write_slot` (`4234_0008` checks, `4234_0009` mismatches, `4234_000a` first bad offset). The one remaining unverified transport is **not** framebuffer at all: the argument block reaches the engine through the BAR0 `DMEMC`/`DMEMD` port, whose control register `pmu_ls_start.rs` read after each protected word **and discarded** — unlike `pmu_dmem.rs:42-47`, which does check `PORT_ERROR` — so a refused protected write was indistinguishable from success until the read-back was added `[MEASURED]`.

**The `write_slot` probe came back with nothing to say, and that relocated the page-table question.** A run reported `42340008 = 00000000` (run id `3bb24bad` — **UNVERIFIED**: that id appears in no artifact in this repo or under `temp/`, so read this as "a run reported zero short writes checked" until the log is filed), i.e. **zero** short writes checked, therefore none of the PMU's directory or page-table entries travelled through `acr_load_bar2::write_slot`, and that module's descriptors are not what the PMU's own walk consumes. Tracing the writers shows why: the PMU's table memory is written in `pmu_bar2.rs`, which calls the level's own `PmuIo` primitives — `bar1_fill` for the zeroing (`:389-390`, `:416-417`, `:443-444`, and `:513-514` for the 32-byte **root directory**), plus `bar1_write32`/`bar1_write64` for the instance block's `VA_LIMIT_WORD`, `PDB_HIGH`, `PDB_LOW` and subcontext-valid words (`:540-551`), and `bar2_copy_to` for one entry at `:361`. The three BAR1 primitives funnel through one function (`pmu_bringup.rs:970` `bar1_window_write32`), so
read-back-every-write now lives there — and `bar2_copy_to` does **not**, it takes the BAR2 path, so the
one entry it writes is outside that coverage:, reported as `504d00a5` checks / `504d00a6` mismatches (`pmu_bringup.rs:1859-1860` — the probe exists; no trace in the repo shows either note firing). Two facts about that probe are stated up front rather than discovered afterwards: a read-back after each write proves the write **landed** and cannot prove the page was not stale beforehand, and before this change nothing read back the root-directory fill — a claim about the code, read off the primitives above, not off a run.

Ruled out as causes, all `[MEASURED]`, do not re-test: link/thermal/timeout tuning, vendor PMU
residue, ASPM/MPS/MRRS/Relaxed Ordering, MMIO barriers, clock overrides, PCI geometry and windows
(the root-port prefetchable window covers both 64-bit BARs), PCIe SMMU translation, DT coherency,
AER, and the ACR `4143xxxx` failure family (downstream — the ACR unload runs after the PMU stage and
only the PMU can tear region 1 down). **Devinit is no longer on this list** — see §3.

The rest of this section is the historical open list and is not current.

**The falcon is told to start, leaves halt, and never runs.** The engine is powered, the reset is
acknowledged, the scrub completes, and the start write demonstrably lands (§3). The probe run
(nvrs-diag `1A40..1AA9`, `.ko` md5 `3db45981…`) adds two facts: the IMEM placement is *identical*
to the stock trace — dest `0xfe00`, boot vector `0xfd00`, tags `0xfd`/`0xfe`, 512 B payload whose
first eight words read back byte-identical to both the source and the stock stream — and `REG_DC`
is *frozen*, not drifting: `0x00a6003f` across ten samples ~20 ms apart over ~200 ms after the
start write (pre-start `0x008ed03d`; state field 5→0, low 12 bits `0x03d→0x03f` then fixed).
`IRQSTAT` reads 0 throughout and `CPUCTL`'s immediate post-start read-back is `0x0` (not resampled
across the wait), where the working board re-reads `0x10` ~17 ms after its start write. Placement,
wrap, and image-content theories
are closed (§3); the divergence is what the boot loader does with the descriptor it is handed.
`[MEASURED]`

Stock sequence for the same stage, from the trace, in order (`[TRACED]`,
fork `reports/original-mmiotrace-b3-first/b3-bar0.txt`, segments 61–62):

1. `0x873c0` engine reset pulsed **three times**, each `R 0 / W 1 / R 1 / W 0`, the same register
   and bit, interleaved with config beats (`0x87040`, `0x87084`, `0x87014`).
2. Configuration writes (`0x87004`, `0x87048`, `0x87604`, `0x87054`, `0x87090`, `0x870a4`,
   `0x87058`, `0x871c0`).
3. A ~21-write command sequence through `0x871c4`.
4. `0x87180`, `0x87188` setup.
5. The image stream itself: **128 writes through `0x87184`** — a 512 B image (92 nonzero words,
   36 trailing zeros). `[TRACED]`
6. `0x87040 = 0xfe`, `0x87104 = 0xfd00`, then **`0x87100 = 0x2`** (`CPUCTL` start).
7. Segment 62: 5,923 reads of `0x87100` until the CPU halts — 5,922 returning `0x0`
   (running, lines 141317–147238) + 1 returning `0x10` (halted, line 147239). The whole-trace
   `0x87100` total is 5,926 accesses (5,925 reads + 1 write); the excess over segment 62 is a
   pre-start halted read (line 141315) and a later post-boot `0x50` read (line 165075).

Open items, in priority order:

1. **DMEM descriptor layout — the leading suspect, now measured against ground truth.** The 84 B
   descriptor pushed to DMEM before the image (`0x871c0`/`0x871c4`) was built to a layout +4 bytes
   from `ctxDma` on relative to the public `RM_FLCN_BL_DMEM_DESC` (`rmflcnbl.h`), inferred from the
   implausibility of the vendor's values under the public layout — never verified against a trace.
   **That inference was wrong.** A word-for-word comparison against the original driver's working
   SEC2 boot (`nvdriver` repo
   `reports/original-mmiotrace-b3-first/b3-bar0.txt:141159-141312`, 2026-12-20) shows the vendor
   stream uses the **canonical** field map — the one `build_pmu_bl_desc` (`_nv000286rm`) in
   `vbios_devinit.rs` already implements: `1` at `0x20`, code_dma u64 at `0x24`, `0x2c`..`0x38`
   offsets/sizes, data_dma u64 at `0x40`, data size at `0x48`. Our values were all correct (the
   12-word payload tail matches the vendor stream exactly, and our 128 IMEM words are
   byte-identical to the vendor's), but E3's shift placed every field **one word late**, and the
   vendor carries a host u64 at `0x08` that we push as zero. The earlier "+4 experiment … clean
   negative / descriptor ruled out" conclusion (2026-12-20 23:26, `.ko` `8f6d0657…`) is
   **withdrawn**: it verified the descriptor against the REA-derived struct, not against what the
   original driver actually pushes, and could not see the phase error. The read-back-vs-push
   discriminator still stands as a fact (the transport probe, diagnostic `.ko` `264c393b…`, reads
   DMEM back matching the pushed buffer word-for-word — no push misalignment), but it says nothing
   about which layout the loader parses. **E4 (commit `b89b460b`, `.ko` `03ab7e5b…`, run 2026-12-20
   21:29 UTC) moved the fields to the canonical offsets and still timed out** (3,789,069 polls,
   `41430001 = ffff0004`, `EIO`) — the pushed descriptor then matched the vendor stream word-for-word
   on every initialised field. The one remaining difference, the u64 at words 2..3, is **not a real
   field**: `acr_load.rs:648` records that the original builds the descriptor on its stack and never
   stores bytes 4..15, so the vendor's `0x482c0008 / 0xffff8c8f` there is stack garbage and our zero
   is equivalent. **The DMEM descriptor is therefore conclusively ruled out as the stage-8 cause** —
   by direct comparison against the working stream, not by the earlier struct-based argument. The
   cause lies in what the descriptor points at (the ACR image at GPU addresses `code_dma = 0x1000`,
   `data_dma = 0x3f00`, reached through the falcon address-space / instance-block mapping) or in the
   start environment. Full measurement and the remaining candidates:
   [ref/acr-mmiotrace-20261220.md](../../ref/acr-mmiotrace-20261220.md).
2. Does our driver issue the command sequence and the image stream in the traced order? Partially
   answered; the ordered diff is still open. The write-order log of the `0x87000–0x87fff` window
   (diagnostic `.ko` `e8efce54…`, 2026-12-20 17:36 UTC) confirms the poll behaviour (**3,805,708**
   `CPUCTL` reads vs the stock trace's **5,923**) and that `IRQSTAT` stays `0` throughout. Two
   instrumented runs on 2026-12-20 (20:52 and 21:05 UTC, `.ko` `a237b6e3…` and `18f0662c…`) settled
   *which accessor* carries the falcon traffic: BAR0 (`nv_rs_pci_access`) carries the SEC2 register
   events — **318** of them inside the block, including the `0x87100` poll reads — while BAR2
   (`nv_rs_pci_bar2_access`) is the frame-buffer aperture, whose `0x87000` hits are VRAM stores,
   not registers. Aperture traffic is deterministic across runs and reboots (437,093 writes /
   229,412 reads), so the failure is not signal noise. The 318 register events are captured in
   order but have not been printed yet (a print-trigger bug, fixed in `f7ac1907…`, not yet run —
   the module cannot be unloaded between runs without a reboot). Details:
   [ref/acr-mmiotrace-20261220.md](../../ref/acr-mmiotrace-20261220.md).
   The beats themselves are answered — see §3.
3. Pre-driver ACR / WPR state — **CLOSED, unobservable via BAR0 (2026-12-20).** The question was
   whether SEC2's write-protected region is established before the kernel driver loads, and by what.
   Sampling `0x100cd4` (indexed WPR region, `acr_wpr_region::INDEXED_REGISTER`, read by the production
   path via `acr_load::check_regions`) on a genuine cold boot before any driver attempt **reboots the
   host**. The attempt died ~20 s in. Journal anchors: the fault boot is boot −2,
   **16:25:08 → 16:25:20 UTC** (a 12-second life); `uptime -s` was read in the next boot (boot −1,
   first entry **16:26:01 UTC**), printing `00:25:58` board-local (UTC+8) on **2026-12-21** =
   **2026-12-20 16:25:58 UTC**. The ~16:27 UTC RTC switch came after that boot had started, so the
   reading was taken while the clock was still board-local; no output file was written, `/sys/fs/pstore` is
   empty, and `journalctl -b -1` shows only ordinary PCIe probe traffic — no fault record survived.
   The `0x100cd4` window is only safe once power and clocks are up: the vendor trace's burst sits at
   line 37715, *inside* driver init. On an unpowered card the BAR0 access faults the host — the §5
   "powered-down engine window → full reboot" trap. So "WPR state before any driver touches the card"
   is **not observable through BAR0 on this platform**; the precondition that makes the read safe is
   the same one that makes it not-pre-driver. If the fact is still wanted, the achievable equivalent
   is a read at the earliest point of driver probe (power/clocks up, before ACR) — a weaker
   precondition that answers "who established WPR" but must not be quoted as the cold state. The tool
   is retained (header marked HAZARD) only as the record of this negative result; do not run it
   pre-driver.
4. **Firmware pack identity — tested and closed** (§3); two facts survive it and belong in the
   upstream report. Current `main` builds a *different* container (`681b0cee…`, 85 records, from
   the NVLink-era `ea605a10`) than the one their own level-8 pass used (`ff0f4eaa…`, 81 records,
   from `4526e6a8`), and records are appended, so insertion shifts offsets — anyone rebuilding the
   pack from HEAD inherits that silently. All three artifacts are held on the board:
   `/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw` (`681b0cee…`, in use), `/tmp/gv100_regen.fw`
   (`ff0f4eaa…`), and `/root/gv100_pack_681b0cee.fw` as the restore source. Open sub-fact (low
   priority): the runtime image differs from the static pack decode from word 3 on, although the
   signature patch location (tag-0x3b record = `0x3e20`) does not explain it — an additional
   load-time transform is unattributed. The runtime image matches the vendor stream words 0–7
   exactly, so this does not affect item 1.

## 5. Platform traps worth knowing before you start

| Trap | Consequence | Class |
|---|---|---|
| Any register offset that is not 4-byte aligned | Kernel oops reading device memory on arm64 (`readl` alignment fault). The faulting VA decodes as `bar0 + block_base + offset`, which identifies the offending entry | `[MEASURED]` |
| Reading a powered-down engine's register window | Bus hang: NMI backtrace, no clean oops, full reboot. Production code guards such reads behind a `PMC_ENABLE` power check; harnesses that do not will crash the host | `[MEASURED]` `[SOURCE]` |
| A read of a BAR0 offset that does not exist returns a **PRI-error decode**, not zeros or `0xffffffff` | `PMU+0x484` → `0xbadf5040`, `PMC 0xd18` → `0xbad00200` on this card. Both values are already named in the tree as that decode (`adapter_start.rs:576` for `0x9430` on GP107M, `devinit_bringup.rs:876`, and `rmapi_engine.rs:6386` for `0xbadf1100` on a GM107 offset that is absent), so a `bad…` value in a capture means *no register answered there* — it is not evidence of a bus fault, a power-state problem, or a poisoned write, and it must not be reported as one. Reading the neighbouring `PMU+0x480` in the same run returned a coherent `0x400ff77e`, which is what distinguishes "offset absent" from "block unreachable" `[MEASURED]` |
| Reading GPU BARs from userspace (`devmem`) to answer a driver question | `CONFIG_STRICT_DEVMEM=y` with `IO_STRICT_DEVMEM` unset, so `/dev/mem` reads *appear* safe and return clean values for many offsets (`0x2240c`, `0x1580`, `0x100ce0`, `0x200`, `0x10a100`, `0x10a040`) — then an offset in an unpowered partition (`0x916`, `0x6d59`, `0x905`) never completes and the host self-reboots through an SError. There is no safe userspace offset set on this card. **Read the register inside the driver**, where it runs under the driver's own power state, ordering and timeout, and note it | `[MEASURED]` |
| No read-back verification on the SEC2 reset path | A pulse that lands on a non-responsive block is indistinguishable from a successful reset. The copy-engine path (`gv100_ce_scrub.rs`) does verify read-back with a 20 µs settle; SEC2's path does not | `[SOURCE]` |
| A failed stage-8 open leaks a module reference | `rmmod` fails with refcount 1 and no holders. Recovery is `echo <BDF> > /sys/bus/pci/drivers/nvidia_rs/unbind` — the BDF, not the minor | `[MEASURED]` |
| The upstream run harness assumes a proprietary driver is bound | fork `tools/run_hardware_first_open.py` fails its first step on a board with no stock `nvidia.ko`. The bring-up itself is reachable directly: `insmod nvidia_rs.ko pci_target=<BDF> hardware_inventory=1 bringup=<N> runtime_engines=0`, then open `/dev/nvidia-rs-<BDF>` `O_RDWR` — that open is what runs the staged bring-up | `[MEASURED]` |
| PCIe function-level reset may be unavailable | This device reports `reset_method = bus` only; the "cold-ish" reset is a secondary bus reset, and a warm reboot does not guarantee card state is cleared | `[MEASURED]` |
| Boot variables are not safe for one-shot experiments here | `BootOrder: 0000 UiApp, 0003 UEFI Shell, 0001 NVMe` with a shell entry ahead of NVMe makes `BootNext` a park-at-shell risk. Kernel command-line changes must go through a temporary `GRUB.CFG` entry with the known-good entry untouched | `[MEASURED]` |
| `dmidecode` fields are unverified boilerplate on this platform | Type 16 claims single-bit ECC on ECC-less LPDDR5. No single SMBIOS field is proof — cross-check it: the 6400 MT/s rate was reconciled 2026-12-21 against `ddrc*_dficlk` 800 MHz (`FACTS.md` §4, which retracts the earlier "cannot be reconciled in-OS" claim) | `[MEASURED]` |
| x86-shaped assumptions in a ported driver | Two found here: no ordering barriers anywhere in the Rust MMIO path (x86 TSO hides this), and unaligned access assumptions. Audit both when porting | `[SOURCE]` |
| x86 kernel module loader rejects `R_X86_64_GOTPCREL` (reloc type 9) | The `x86_64-unknown-none` Rust build lowers bounded struct copies to `memcpy`/`memset` *through the GOT*; `insmod` then dies with `module: nvidia_rs: Unknown rela relocation: 9` — vermagic and signing taint are unrelated and misleading. arm64 hides this (`code-model=small` never emits GOT relocs). Fix: add the arm64 branch's aggregate-copy `-Cllvm-args` bounds to the x86 branch (uncommitted in `utils.mk`), or patch the objects: rewrite the 4 GOTPCREL `r_info` type bytes (9→11, PC32) in `rust-core.o` + `nv-rust.o_binary` and relink `kernel-open` only (scripts `gotrfix7.py`/`gotrfix10.py`, guest `/home/u1/`). Note `nv-rust.o_binary` uses *extended* section numbering (`e_shnum==0` at offset 0x3c — real count lives in section 0's `sh_size`) and per-function `.rela.text.<fn>` sections; symbol indices differ after LTO, so a hardcoded pattern from `rust-core.o` will not match | `[MEASURED]` |
| Secure Boot / lockdown blocks unsigned test modules | `insmod` fails `Key was rejected by service` with `CONFIG_MODULE_SIG_FORCE` **unset** — it is lockdown `[integrity]`, not Kconfig. A headless host that cannot show BIOS video cannot toggle it; run the test inside a **guest VM with lockdown `[none]`** via VFIO passthrough instead — that path needs no physical access at all | `[MEASURED]` |

**Do not read the PMU window in the failure path.** At the SEC2 ACR timeout the PMU never reaches a run
state — its bring-up note is `STAGE_NOT_RUN` (`504d0001`, §2), i.e. the PMU falcon is not powered or
clocked for this boot. Any read of a PMU register (PMU base `0x10a000`, including its `IRQSTAT`/`CPUCTL`)
is therefore an access to a plausibly unpowered block. On this host that is not a benign no-op: reading a
powered-down engine's window bus-hangs the machine (NMI backtrace, full reboot — the trap above,
`[MEASURED]`). The PMU subsystem also carries burned hardware on record upstream, so it is the one engine
that must not be poked speculatively. Any PMU-window read in a diagnostic must be gated behind a confirmed
`PMC_ENABLE` PMU bit and a halted/running PMU, exactly as production does; an un-gated read risks the
host, not just the driver.

## 6. Reproduction and artifacts

| Artifact | Location |
|---|---|
| Driver fork, branch `msr1-acr-optional` | board `/root/nvdriver/checkout` |
| Instrumented builds — start-write probe (`.ko` md5 `4979ab65…`), placement/read-back probe (`.ko` md5 `3db45981…`); earlier PMC-gate / `slot_c8` / `bind_wait` builds under board `/root/nvdriver/` | build logs and `.ko` files |
| Stage-8 DMEM descriptor word-by-word diff + probe-run data | this repo `ref/v100-dmem-descriptor-diff.md` |
| Stock V100 MMIO trace and segment map | fork `reports/original-mmiotrace-b3-first/b3-bar0.txt`, `reports/original-trace-b3-segment-map.json` |
| Known-good same-driver trace (x86_64, A1.0) | fork `reports/hardware-first-open-b3-20261120T074603Z.json` |
| Firmware pack provenance report | fork `reports/gv100-firmware-pack.json` |
| Kernel build tree with matching `.config` | board `/root/nvdriver/kbuild` (the shipped headers package contains an x86-64 `scripts/kconfig/conf`, which cannot build an aarch64 module) |

**What the code citations in this file resolve against.** MS-R1 tracks **no** driver source: the
`path:line` references through §3-§4 point at working copies that are gitignored here
(`ops/nvdriver-msr1/`), whose authoritative
copy is the board's `/root/nvdriver/checkout`. So they are only as reproducible as that checkout, and
line numbers drift the moment the fork moves: one such drift was found during this edit (`bar1_window_write32`
cited at `pmu_bringup.rs:956`, actually `:970`). Read every citation as "that function, around that line,
on branch `msr1-acr-optional`", and prefer the function name when the two disagree. Claims that rest on a
run rather than on code need the run's artifact in the table above or under `reports/`; three in §3a/§4
were downgraded to `UNVERIFIED` for exactly that reason (the post-start `CPUCTL` read-back, the
`504d00a7/a8/aa` values, run `3bb24bad`).

Build note `[MEASURED]`: against the distro kernel-headers package the build fails with an
exec-format error from `scripts/kconfig/conf`; use a build tree whose `.config` matches the running
kernel's and whose host tools are aarch64.

Upstream issues worth reading before repeating this work: **#1803** (GV100 clock-gating provider
gap — real, but downstream of an HS-ACR failure), **#1357** (ACR `REGIONS_STILL_SET` after a stock
handoff, plus a BAR placement refusal), **#558** (ACR unload reports success but WPR1 never clears;
first open always fails), **#627** (GV100 bring-up failure traced to a timeout in cold-POST VBIOS
Devinit on the PMU falcon).

## 7. Golden control: the same driver, the same card, opens in 5.2 s elsewhere

On 2026-12-25 the card that has never opened on R1 was driven by the *same* rb2 tree on a
healthy x86_64 host and **opened**: `OPEN_OK in 5.209 s`, second open `5.057 s`, repeatable,
full 193-note diagnostic stream. `[MEASURED]`

Environment ( Secure Boot on the physical host cannot be toggled — no BIOS video path; the run
therefore happens one layer down):

| Layer | Configuration |
|---|---|
| Host | Minisforum UM780 XTX, x86_64, Ubuntu, kernel 7.3.0-23; card at `0000:05:00.0`, IOMMU group alone, bound `vfio-pci`; vendor 580 driver unloaded, inference service stopped |
| Guest | QEMU 11 q35 + KVM, OVMF, Ubuntu 24.04 cloud image, kernel 6.8.0-155, **lockdown `[none]`** → unsigned `insmod` accepted; card visible at guest `0000:00:03.0`; ssh port-forward 2222 |
| Tree | rb2 (`8ed70d54`) + two build-only local commits (drop the CIX `pci_dev_is_disconnected` shims, which mainline headers declare inline) + the x86 `-Cllvm-args` fix / object patch above; firmware pack `gv100.fw` sha `681b0cee…` at `/usr/lib/firmware/nvidia-rs/580.178.04/` |
| Load | `insmod nvidia_rs.ko runtime_engines=1` → auto-binds, `/dev/nvidia-rs-0000:00:03.0` appears (open as root) |

Terminal-note contrast against the R1 attempt (same tree, same card):

| Note | Golden (x86 guest) | R1 (CIX board) | Meaning |
|---|---|---|---|
| `41430073` | `00000000` | `dead0007` | ACR regions released vs `REGIONS_STILL_SET` — the R1 terminal wall is simply never reached here |
| `504d0030` | `00000000` | `11` + PC `0x00017b3a` | no PMU exception vs the PMU self-halt |
| open result | `EOK` in ~5.2 s (twice) | `EIO` after halt→region-timeout | — |

Post-open BAR0 snapshot (root, 1 MiB mmap): `PMC_ID 0x140000a1`, `PMU_EXCI 0x00900200`,
`PMU_EXCI_SAVE_PC 0x00000000`, `PMU_PA_ERR 0x00000077`; unimplemented offsets answer
`0xbad00200`/`0x0` as expected. `[MEASURED]`

What this settles, and what it does not:

* **Settled:** the halt is environmental. Driver code, firmware pack, ACR descriptor, and the
  6-command pre-SEC2 stream of rb2 are sufficient on non-CIX hardware. Stock 580 on the same
  physical x86 host also works, so the card itself is healthy. Earlier "vendor posts 241 FBQ
  commands pre-SEC2, we post 6" finding is downgraded: those commands are *not* a precondition
  for a successful bring-up (they may still matter for what the PMU does afterwards).
* **Open:** what exactly the CIX board does differently inside the PMU path. The F′ gate-probe
  (notes `504d00b0..00b6`, run on a module with `runtime_engines=1 v100_pmu_power=1`) now gives
  the golden reference: **`00b0=1 00b1=1 00b2=1 00b3=1 00b6=0`** — param gate open, VBIOS
  captured, tables parse, board-object groups post pre-SEC2, and THERM load returns NV_OK (`0`),
  all while the open still succeeds (`41430073=0`). Posting those groups on healthy hardware
  perturbs nothing, which independently kills the "vendor posts more commands pre-SEC2" theory.
  The R1 E2 run instead reported the upload path returning `None` (`00a1=0`) and THERM `0xd6` —
  so the sharpest real divergence is the THERM RPC and/or VBIOS capture, not command volume.
  **Correction to an earlier read:** the "first note-value difference" (placement
  `42320021` reserved-base golden `0x007fffa0` vs R1 `0x000fffa0`) is a `vram_limit_mb` artifact,
  not an environmental fingerprint — re-running golden *with* `vram_limit_mb=4096` reproduced
  `0x000fffa0` exactly. Apples-to-apples comparisons must pin that parameter.
* **Not settled by this:** the golden host runs the bring-up-only driver — no CUDA/OpenCL stack
  is implemented there, so the objective (OpenCL + clpeak on R1) still requires fixing the R1
  platform halt. R1 remains the target; the guest is the control. The aarch64 F′-probe build is
  staged at `r1:/root/src/nvdriver-rb` with `run-fprobe.sh`; the first post-swap open will emit
  the `00b*` gate codes on R1 to name the failing gate (00b1 → VBIOS/PROM read; 00b2 → table
  parse; 00b6≠0 → THERM RPC rejected before the halt).

## 8. Bench-side consequences

Documented in [cuda-build-bench.md](cuda-build-bench.md); summarised because they follow from the
above. A GPU that cannot complete ACR cannot serve a session, so no NVML, no CUDA, and no
register-substitute for the missing power: throughput work waits on bring-up, not the other way
round. Measurements are gated on a correctness pass (byte-exact copy round-trip, exact integer
matmul, ECC and retirement deltas, link-state stability) before any number is recorded.
