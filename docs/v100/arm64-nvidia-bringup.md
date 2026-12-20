# NVIDIA GPU bring-up on a non-x86 host (MS-R1 + Tesla V100S)

Facts and measurements for anyone attempting an NVIDIA discrete GPU on an aarch64 Linux host.
Every claim is `[MEASURED]` (run on this board), `[SOURCE]` (read in the driver or tooling), or
`[TRACED]` (from the stock V100 MMIO trace shipped in the driver repository). Artifact pointers are
given instead of pasted output.

Related: [driver-adapt.md](driver-adapt.md) (lane record) ·
[upstream-issue-stuck-refcount.md](upstream-issue-stuck-refcount.md) ·
[upstream-issue-arm64-memcpy-gate.md](upstream-issue-arm64-memcpy-gate.md) ·
[pcie-topology.md](pcie-topology.md) · [volta-capability.md](volta-capability.md)

## 1. Configuration under test

| Item | Value | Class |
|---|---|---|
| Host | CIX CP8180 "sky1", aarch64, Debian 12, `6.6.10-cix-build-generic`, ACPI + IORT, `arm-smmu-v3` | `[MEASURED]` |
| GPU | `10de:1df0` Tesla PG500-216 (V100S PCIe 32 GB), PCI rev a1 | `[MEASURED]` |
| Silicon stepping | A1.0 — `PMC_BOOT_0 = 0x140000a1`, `PMC_BOOT_42 = 0x140a1000` | `[MEASURED]` |
| Driver | `nvidia_rs` (Rust out-of-tree), fork branch `msr1-acr-optional` off `e4159100` | `[SOURCE]` |
| Link | Gen3 ×4 (card is a Gen3 device; dock/slot Gen3-capable, Minisforum OCuLink dock) | `[MEASURED]` |
| BAR1 | 32 GiB at `0x18_0000_0000`, firmware-assigned at cold boot | `[MEASURED]` |
| Expansion ROM | No ROM BAR exposed → VBIOS not ROM-readable on this platform | `[MEASURED]` |
| Working reference | Same driver version, same card family, **x86_64** Ubuntu, `0000:b3:00.0`, stepping A1.0, identical `PMC_BOOT_0/42` | `[MEASURED]` |

The last row is the load-bearing fact of this document: the card, the driver version and the
driver's own code path are known-good **on x86_64**. Divergence must be sought on the host side or
in platform-provided state, not in silicon or in the driver's logic in general.

**Upstream state:** the driver repository contains **zero** aarch64 or ARM-host issue reports. Every
published success is x86_64. `[MEASURED]` (repository search, 2026-12-20)

## 2. Failure locus

Bring-up completes through stage 7 and fails inside stage 8 (OBJACR / ACR: running the HS ACR image
on the SEC2 falcon). `[MEASURED]`

| Note | Value | Meaning |
|---|---|---|
| `41430030` | `0x65` | `NV_ERR_TIMEOUT` on the ACR load |
| `414300f0` | `0x1000`–`0x1008` | Elapsed ≈ 4.1 s (fork instrumentation) |
| `41430023` | `0x00000000` | SEC2 `CPUCTL`; the working board re-reads `0x10` ~17 ms after its start write, but `0x0` is also the register's normal value while the falcon runs — this `0` means "never re-halted", not "start write swallowed" (§4 item 1) |
| `41430033/34` | `0x7` / `0x1fec9ff1` | Failure-only notes; `34` is `PMC_ENABLE` **after** the post-failure SEC2 stop |
| `41430001` | `ffff0004` | Stage failed (terminal) |
| `504d0001` | `STAGE_NOT_RUN` | PMU bring-up refuses; PMU requires completed ACR |
| open | `errno 5` (EIO) | No `/dev/nvidia*` service; `nvidia-smi -L` lists no device |

Identical note-for-note across: module defaults, a non-default config pair, cold boot, restored
cooling, ~65 min idle, IOMMU identity domain, PCIe relaxed ordering, MMIO barriers, and a 60 s
poll window. `[MEASURED]`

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
| Firmware images are the wrong variant | Closed | Pack `nvidia-rs/580.178.04/gv100.fw` is 580.178.04's own embedded firmware, extracted verbatim by `tools/extract_gv100_firmware.py`; the driver requests **only** the pack path (`grep` for the `/lib/firmware/nvidia/gv100` tree: zero hits) `[SOURCE]` |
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
| Firmware pack content (this board runs a container no known-good run ever used) | Closed as a cause | The historically-validated container was regenerated — `tools/extract_gv100_firmware.py` at `4526e6a8`, input verified against `source_sha256 5269a23f…`, output byte-equal to `ff0f4eaa…` (81 records, 408,304 B) — and run as the single variable against the same `.ko`. **Byte-identical failure**: `41430030=0x65`, `41430023=0`, `1a2a…1a2f=0` (`1a2b=008e003f`), same terminal `41430034/41430001`, and no record-lookup error on the 4-record-smaller container. A container with a passing history on another host fails identically here `[MEASURED]` |
| The start write never reaches the block, or the failure note samples a different offset than the write targets | Closed | The write point itself is instrumented (nvrs-diag `1A30..1A39`, `.ko` md5 `4979ab65…`): pre-write `CPUCTL` read `0x10` (halted; `CPUCTL_ALIAS_EN` clear, so the direct `0x87100` path), `0x2` written to `0x87100`, immediate read-back `0x0` — the same three-beat signature the stock trace shows at `b3-bar0.txt` lines 141315–141317 (`R 087100 0x10` / `W 087100 0x2` / `R 087100 0x0`), where `0x0` is the falcon's normal value **while running**. The note and the write target the same offset (`0x87100`; the alias window `0x87130` reads `0` and was never selected). The HALTED bit demonstrably transitions `0x10 → 0x0` across the write, and neighbouring writes in the same window read back intact (`0x87040` MAILBOX0 = `0xfe`, `0x87048` ITFEN = `5`). The start write lands `[MEASURED]` |

## 4. What is still open

**The falcon is told to start, leaves halt, and never runs.** The engine is powered, the reset is
acknowledged, the scrub completes, and the start write demonstrably lands (§3, last row). But the
progress indicator the driver waits on never moves: `IRQSTAT` reads 0 throughout, the `REG_DC` state
field reads 0 at timeout (at the first poll iteration it read 0 in earlier runs and 5 in the
2026-12-20 run — a live status, not a fixed value), and `CPUCTL` reads `0x0` for the whole 4 s wait
where the working board re-reads `0x10` ~17 ms after its start write. `[MEASURED]`

Stock sequence for the same stage, from the trace, in order (`[TRACED]`,
`reports/original-mmiotrace-b3-first/b3-bar0.txt`, segments 61–62):

1. `0x873c0` engine reset pulsed **three times**, each `R 0 / W 1 / R 1 / W 0`, the same register
   and bit, interleaved with config beats (`0x87040`, `0x87084`, `0x87014`).
2. Configuration writes (`0x87004`, `0x87048`, `0x87604`, `0x87054`, `0x87090`, `0x870a4`,
   `0x87058`, `0x871c0`).
3. A ~21-write command sequence through `0x871c4`.
4. `0x87180`, `0x87188` setup.
5. The image stream itself: **164 writes through `0x87184`**.
6. `0x87040 = 0xfe`, `0x87104 = 0xfd00`, then **`0x87100 = 0x2`** (`CPUCTL` start).
7. Segment 62: 5,923 reads of `0x87100` until the CPU halts.

Open items, in priority order:

1. **RESOLVED (2026-12-20): the start write lands — the falcon leaves halt and never runs.**
   Instrumented at the write point itself (nvrs-diag `1A30..1A39`): pre-write `CPUCTL` = `0x10`
   (halted; `CPUCTL_ALIAS_EN` clear, so the direct `0x87100` path, not the `0x87130` alias),
   `0x2` written to `0x87100`, immediate read-backs of both offsets = `0x0`. That read-back is
   **not** a swallowed write: the stock trace shows the identical `R 0x10 / W 0x2 / R 0x0`
   triplet (`reports/original-mmiotrace-b3-first/b3-bar0.txt` lines 141315–141317), and `0x0` is
   the falcon's normal value *while running* — the working board polls `0x87100` for ~17 ms, then
   re-reads `0x10` when the ACR image completes (the trace then writes `0x87004 = 0` and moves
   on). The note's offset and the write's offset are the same (`0x87100`), and the HALTED bit
   transitions `0x10 → 0x0` across the write, so all three branches of the original question
   collapse: the write reaches the block. `SLCG (0x87000)` reads `0x0`, but the stock trace never
   touches `0x87000` at all (0 hits in 185,956 lines) — block default, not a divergence; #1803
   stays downstream. What remains open is the divergence itself: on this board the started falcon
   never re-halts (`CPUCTL` stays `0x0` for 4 s+, `REG_DC` never advances, `IRQSTAT` stays 0)
   where the working board completes in ~17 ms. Not yet separated by a run: SEC2 clock after the
   start latch, an internal held reset, a secure/non-secure state gate, or a CPU that starts and
   spins on the fetch path (a spinning CPU is indistinguishable from a non-fetching one by
   `CPUCTL` alone; a fetch-path failure with a good image would look identical, while the
   pack-*content* hypothesis stays closed per §3). Full log: [driver-adapt.md](driver-adapt.md)
   §3.33. `[MEASURED]` `[TRACED]`

   With item 1 resolved, the remaining items are the live list: item 3 (transport — how the image
   reaches the CPU's fetch path) is the leading structural suspect for "started but never runs",
   item 2 (write-order diff) verifies the sequence around it, item 4 (pre-driver state) needs a
   cold boot.
2. Does our driver issue the command sequence and the image stream in the traced order? (Answered by
   a write-order log of the `0x87000–0x87fff` window diffed against the list above, not by inspection
   of values alone. The beats themselves are answered — see §3.)
3. **Transport.** In the trace the image reaches the engine as a stream of writes through
   `0x87184`. If a port writes the image into framebuffer memory instead, "we wrote the image and it
   never ran" is not the same operation as the vendor's, and no register-value comparison would
   reveal it.
4. Pre-driver ACR / WPR state. Whether SEC2's write-protected region is expected to be established
   before the kernel driver loads, and by what. This platform exposes no Expansion ROM BAR, so the
   POST-time VBIOS execution a normal x86 machine performs may not happen here at all — and on
   Volta only the PMU can perform a full GPU reset, which is exactly the engine ACR gates.
   `0x100cd4` (indexed WPR region, read by the production path via `acr_load::check_regions`) is the
   register to sample on a genuine cold boot before any driver attempt.
5. **Firmware pack identity — tested and closed** (§3); recorded here because two facts survive it
   and belong in the upstream report rather than in our diagnosis. Current `main` builds a *different*
   container (`681b0cee…`, 85 records, from the NVLink-era `ea605a10`) than the one their own level-8
   pass used (`ff0f4eaa…`, 81 records, from `4526e6a8`), and the container is partly assembled by
   their tooling — records are appended, so insertion shifts offsets. Anyone rebuilding the pack from
   HEAD inherits that silently. All three artifacts are held on the board:
   `/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw` (`681b0cee…`, in use), `/tmp/gv100_regen.fw`
   (`ff0f4eaa…`), and `/root/gv100_pack_681b0cee.fw` as the restore source.

## 5. Platform traps worth knowing before you start

| Trap | Consequence | Class |
|---|---|---|
| Any register offset that is not 4-byte aligned | Kernel oops reading device memory on arm64 (`readl` alignment fault). The faulting VA decodes as `bar0 + block_base + offset`, which identifies the offending entry | `[MEASURED]` |
| Reading a powered-down engine's register window | Bus hang: NMI backtrace, no clean oops, full reboot. Production code guards such reads behind a `PMC_ENABLE` power check; harnesses that do not will crash the host | `[MEASURED]` `[SOURCE]` |
| No read-back verification on the SEC2 reset path | A pulse that lands on a non-responsive block is indistinguishable from a successful reset. The copy-engine path (`gv100_ce_scrub.rs`) does verify read-back with a 20 µs settle; SEC2's path does not | `[SOURCE]` |
| A failed stage-8 open leaks a module reference | `rmmod` fails with refcount 1 and no holders. Recovery is `echo <BDF> > /sys/bus/pci/drivers/nvidia_rs/unbind` — the BDF, not the minor | `[MEASURED]` |
| The upstream run harness assumes a proprietary driver is bound | `tools/run_hardware_first_open.py` fails its first step on a board with no stock `nvidia.ko`. The bring-up itself is reachable directly: `insmod nvidia_rs.ko pci_target=<BDF> hardware_inventory=1 bringup=<N> runtime_engines=0`, then open `/dev/nvidia-rs-<BDF>` `O_RDWR` — that open is what runs the staged bring-up | `[MEASURED]` |
| PCIe function-level reset may be unavailable | This device reports `reset_method = bus` only; the "cold-ish" reset is a secondary bus reset, and a warm reboot does not guarantee card state is cleared | `[MEASURED]` |
| Boot variables are not safe for one-shot experiments here | `BootOrder: 0000 UiApp, 0003 UEFI Shell, 0001 NVMe` with a shell entry ahead of NVMe makes `BootNext` a park-at-shell risk. Kernel command-line changes must go through a temporary `GRUB.CFG` entry with the known-good entry untouched | `[MEASURED]` |
| `dmidecode` fields are unverified boilerplate on this platform | Type 16 claims single-bit ECC on ECC-less LPDDR5; the DRAM rate it reports cannot be reconciled in-OS. Treat no SMBIOS field as evidence | `[MEASURED]` |
| x86-shaped assumptions in a ported driver | Two found here: no ordering barriers anywhere in the Rust MMIO path (x86 TSO hides this), and unaligned access assumptions. Audit both when porting | `[SOURCE]` |

## 6. Reproduction and artifacts

| Artifact | Location |
|---|---|
| Driver fork, branch `msr1-acr-optional` | board `/root/nvdriver/checkout` |
| Instrumented modules (PMC gate, `slot_c8` read-back, `bind_wait` poll) | build logs and `.ko` under board `/root/nvdriver/` |
| Stock V100 MMIO trace and segment map | fork `reports/original-mmiotrace-b3-first/b3-bar0.txt`, `reports/original-trace-b3-segment-map.json` |
| Known-good same-driver trace (x86_64, A1.0) | fork `reports/hardware-first-open-b3-20261120T074603Z.json` |
| Firmware pack provenance report | fork `reports/gv100-firmware-pack.json` |
| Kernel build tree with matching `.config` | board `/root/nvdriver/kbuild` (the shipped headers package contains an x86-64 `scripts/kconfig/conf`, which cannot build an aarch64 module) |

Build note `[MEASURED]`: against the distro kernel-headers package the build fails with an
exec-format error from `scripts/kconfig/conf`; use a build tree whose `.config` matches the running
kernel's and whose host tools are aarch64.

Upstream issues worth reading before repeating this work: **#1803** (GV100 clock-gating provider
gap — real, but downstream of an HS-ACR failure), **#1357** (ACR `REGIONS_STILL_SET` after a stock
handoff, plus a BAR placement refusal), **#558** (ACR unload reports success but WPR1 never clears;
first open always fails), **#627** (GV100 bring-up failure traced to a timeout in cold-POST VBIOS
Devinit on the PMU falcon).

## 7. Bench-side consequences

Documented in [cuda-build-bench.md](cuda-build-bench.md); summarised because they follow from the
above. A GPU that cannot complete ACR cannot serve a session, so no NVML, no CUDA, and no
register-substitute for the missing power: throughput work waits on bring-up, not the other way
round. Measurements are gated on a correctness pass (byte-exact copy round-trip, exact integer
matmul, ECC and retirement deltas, link-state stability) before any number is recorded.
