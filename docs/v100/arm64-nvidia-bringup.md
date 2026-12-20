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
| Link | Gen3 ×4 (card is a Gen3 device; dock/slot Gen3-capable, OCuLink splitter) | `[MEASURED]` |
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
| `41430023` | `0x00000000` | SEC2 `CPUCTL`; working trace expects `0x10` |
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

## 4. What is still open

**The falcon is alive and never starts.** With the engine powered, reset acknowledged and scrub
complete, the progress indicator the driver waits on never moves: `REG_DC` field (bits 12–14) reads
0 at first poll iteration and at timeout, `IRQSTAT` reads 0 throughout, `CPUCTL` reads 0 where the
working trace expects `0x10`. `[MEASURED]`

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

1. Does our driver issue the start write, the three reset beats, and the command sequence at all —
   and in that order? (Answered by a write-order log of the `0x87000–0x87fff` window diffed against
   the list above, not by inspection of values alone.)
2. **Transport.** In the trace the image reaches the engine as a stream of writes through
   `0x87184`. If a port writes the image into framebuffer memory instead, "we wrote the image and it
   never ran" is not the same operation as the vendor's, and no register-value comparison would
   reveal it.
3. **Firmware pack identity — currently the leading candidate.** The pack installed here
   (`/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw`, `681b0cee…`, 472,613 B, 85 records) is **not
   the pack any known-good run used.** All twenty `hardware-first-open-b3-*` reference reports —
   including `level8-pass-analysis.json`, where this stage passed — record
   `firmware_container_sha256 = ff0f4eaa…`, which the pack history ties to commit `4526e6a8`
   ("Baseline: validated 30/30 tree with passing Level 7 hardware regression", 81 records).
   Ours comes from `ea605a10` (NVLink 2.0 bring-up, 85 records); `4b6a77d9` is the intermediate
   `bf94f3c2`, 83 records. Records are **appended by their own tooling** (NVDEC HS/LS, PMU LS,
   SEC2 LS, WPR image builder, ACR unload boot-loader header), so the container is partly built and
   insertion shifts record offsets. Consequence: the pack we run has never been demonstrated to work
   on any platform, and the pack that works has never been run here. Test: regenerate the
   `4526e6a8` container, accept only byte-equality with `ff0f4eaa…`, swap it as the single
   variable. `[MEASURED]`
4. Pre-driver ACR / WPR state. Whether SEC2's write-protected region is expected to be established
   before the kernel driver loads, and by what. This platform exposes no Expansion ROM BAR, so the
   POST-time VBIOS execution a normal x86 machine performs may not happen here at all — and on
   Volta only the PMU can perform a full GPU reset, which is exactly the engine ACR gates.
   `0x100cd4` (indexed WPR region, read by the production path via `acr_load::check_regions`) is the
   register to sample on a genuine cold boot before any driver attempt.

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
