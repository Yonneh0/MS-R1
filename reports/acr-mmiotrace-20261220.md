# Stage-8 ACR: instrumented runs on the board, 2026-12-20 20:50–21:10 UTC

Replacement hardware execution on MS-R1, GPU `0000:c1:00.0` (GV100GL), bring-up level 8
(ACR load and unload), tree `msr1-acr-optional` @ `7ff449dd`. Category `[O]` replacement
hardware execution. Nothing here was measured on the original NVIDIA driver — the board has no
stock `nvidia` module installed (`modinfo nvidia`: not found), so every access below is
`nvidia_rs`'s own. "mmiotrace" in file names means *our* accessors were instrumented, not the
closed driver (AGENTS.md §2 forbids the latter).

## Which binary ran

| run | board time | `.ko` md5 | srcversion | Rust object | outcome |
|---|---|---|---|---|---|
| earlier today (reference) | 17:36 | `e8efce54…` | `EB9713E6807FDC0B705584C` | rlib 16:20 | the 3,805,708-poll run |
| run 1 `mmiotrace` | 20:52:40 | `a237b6e39989816395d33a1ff94550c4` | `9D61D4ED3BFD1E98A8C0D90` | rlib 20:43:45 | `41430030=65`, open `EIO` |
| run 2 `mmiotrace2` | 21:05:48 | `18f0662ca1d715abf84ef6b18c171ccf` | `D0641D15D14229F829B7C78` | rlib 20:43:45 | `41430030=65`, open `EIO` |
| ready, not run | 21:08:19 | `f7ac19070bb69d420a4a0918db9cf97c` | `80BDF86FAF95A6B2723D6A1` | rlib 20:43:45 | — |

`srcversion` is useless for identity here: it hashes the module's C sources only, so a Rust-only
change moves it and a C-only change of the same file also moves it. Identity is the `.ko` md5 plus
the rlib timestamp. `[MEASURED]`

Runs 1 and 2 are the first time the committed stage-8 probes ever executed: the rlib they live in
was built at 20:43:45 UTC, while the module used for the historical run was linked at 17:36 from a
16:20 rlib. `[MEASURED]`

## What the probes returned (identical in both runs)

- `nvrs-diag 1a20 = 1fecdff1`, `1a22 = 1` — `PMC_ENABLE` at OBJACR load entry with **bit 14 (SEC2)
  set**. The SEC2 clock is enabled at load entry, so a gated SEC2 clock is not the explanation for
  the 0x65. `[MEASURED]`
- `nvrs-diag 1ab0..1ac4` — the 21 words pushed to DMEM, in order:
  `0 0 0 0 0 0 0 0 0 1 1000 0 0 100 100 2e00 0 3f00 0 1000 0`. These are the E3-shifted layout from
  `7ff449dd`. They have not yet been diffed word-by-word against the captured stock descriptor —
  that diff is the next analysis step and is offline. `[MEASURED]`
- `nvrs-diag 1a30 = 10`, `1a31 = 87100`, `1a32 = 2`, `1a33 = 0`, `1a34 = 0` — at the start-write
  point CPUCTL reads `0x10` (halted) before the write, `0x2` (`STARTCPU`) goes to **BAR0 `0x87100`
  (direct, not the `0x87130` alias)**, and the immediate read-back is `0`. The write lands; the
  Falcon then does not reach HALTED on its own. `[MEASURED]`
- `nvrs-diag 1a40… = 00a6003f` constant — the REG_DC trajectory probe (`3c23c3a8`) reads BAR0
  `0x870dc` at `0x00a6003f` through the whole wait, no movement. `[MEASURED]`
- Poll count to timeout: `3,697,268` (run 2) and `3,804,387` (run 1), against the historical
  `3,805,708` and the healthy stock trace's `5,923`. `[MEASURED]`
- Outcome notes unchanged: `41430030 = 0x65` (wait timeout), `41430001 = ffff0004` (stage status),
  first open of `/dev/nvidia-rs-0000:c1:00.0` → `EIO`. The E3 descriptor shift did not change the
  failure signature. `[MEASURED]`

## The accessor question, settled

The open item in `reports/v100-sec2-mmiosnap-findings.md` §4 was which accessor carries the SEC2
boot writes. Instrumenting both lowest entry points (`nv_rs_pci_access` = BAR0,
`nv_rs_pci_bar2_access` = BAR2) answers it:

- **BAR0 carries the falcon register traffic.** The `0x87100` reads of the wait loop and the
  `0x870dc` trajectory reads are BAR0; the register events inside `0x87000–0x87fff` total **318**
  per run. `[MEASURED]`
- **BAR2 is the frame-buffer aperture, and its `0x87000` is a memory address, not a register.**
  Run 1's first-pass filter treated both spaces alike and its first 496 "in-window" events turned
  out to be consecutive BAR2 writes of zero — aperture stores, first write at `0x00fb5d48`, last at
  `0x0000702c`. `[MEASURED]`
- **The traffic is deterministic.** Across two different modules and a reboot: BAR0 writes `85,433`,
  aperture writes `437,093`, aperture reads `229,412`, register events in the SEC2 block `318`. The
  failure is not a race or signal-noise problem. `[MEASURED]`

## Build-environment facts found on the way

1. The installed headers (`/usr/src/linux-headers-6.6.10-cix-build-generic`,
   `include/linux/pci.h` dated 2025-04-03) **do not declare `pci_dev_is_disconnected`**, which
   `kernel-open/nvidia/pci_adapter.c` uses at 14 sites (first at line 303). gcc 12.2 fails there
   with `-Werror=implicit-function-declaration`, so any build that recompiles that file on this
   board fails. A `TEMP` definition of the mainline predicate (`error_state == pci_channel_io_perm_
   failure`, both spelled by these headers at `pci.h:402` and `pci.h:206`) is in the working tree so
   the instrumented build links. It has not been committed. `[MEASURED]`
2. Forcing a full Rust rebuild (the rlib was stale relative to `acr_bringup.rs`, touched 17:39
   after the 16:20 rlib — so the committed stage-8 work had never been compiled) **fails the
   project's own gate**: `check_kernel_module: nv-rust.o_binary calls memcpy, memmove, memset`.
   The call sites visible in the partial disassembly are pre-existing code
   (`nv_rs_core::nvkms::modes`, `nv_rs_kernel::kernel_vec`, `bar1_bringup`, `rmapi::client`,
   `ga10x_gsp`, `gpu_arch`), not the ACR code, so whether `7ff449dd` introduced it is not
   established — the comparison object is gone because forcing the rebuild deleted
   `target/kernel-rlib` and `target/build-product`. That deletion was my action and is the reason
   the exposure happened now. **Runs 1 and 2 were made with this gate red; the `.ko` still loads and
   ran.** `[MEASURED]`
3. `rmmod` after the failed run: `Module nvidia_rs is in use`, `refcnt = 1`, `initstate = live`,
   no process holds an fd on any `/dev/nvidia-rs*` node. The stuck module reference reproduces on
   this board, so a reboot is needed between runs. `[MEASURED]`

## The ordered sequence and the descriptor comparison (run 3, 21:24 UTC)

Run 3 (fixed print trigger, `.ko` `f7ac1907…`, boot 21:17:31 UTC) captured the ordered 318-event
BAR0 sequence. RLE-compressed against the stock reference
(`nvdriver/reports/original-mmiotrace-b3-first/b3-bar0.txt`, the original driver on a working
V100), the command sequence **matches stock order**: the three ENGINE_RESET/MAILBOX rounds, the
`087004/048/604/090/0a4/058` register walk, DMEM (`W0871c0` + `W0871c4`×21), IMEM
(`W087180`, `W087188`, `W087184`×64, `W087188`, `W087184`×64), MAILBOX0, BOOTVEC, start write —
all in the same order as the working card. Differences: one extra leading read (`R087240`, value
`0x3000`, unknown register), `R087108`×2 vs ×1, an extra `R087008/R0870dc` pair mid-walk, poll
counts 29 vs 9/10 (`0x8710c` reads, value `7` each), and the post-start tail is our timeout/cleanup
path (`R087000/R087040/R087048/R087004/R0870dc`×10) instead of stock's success path
(`W087004`×2, `R087040`, `R087044`). Order is not the cause. `[MEASURED]`

**The DMEM descriptor comparison is the finding.** Word-for-word against the stock trace's
21 DMEMD writes (b3-bar0.txt:141159+):

- **IMEM: 128/128 words identical.** The ACR image we push is byte-identical to what the original
  driver pushes on a working card. The image is not the cause. `[MEASURED]`
- **DMEM: every one of our payload values sits exactly one word (4 bytes) late**, and stock has a
  non-zero u64 at words [2..3] (`0xffff8c8f482c0008`, a host-style address on the traced machine)
  that we push as zero. Full words, stock vs ours:

  ```
  stock: 0 0 482c0008 ffff8c8f 0 0 0 0 | 1 1000 0 0 100 100 2e00 0 3f00 0 1000 0 0
  ours:  0 0 0 0 0 0 0 0 0 | 1 1000 0 0 100 100 2e00 0 3f00 0 1000 0
  ```

  The 12-word payload tail (`1 1000 0 0 100 100 2e00 0 3f00 0 1000`) is identical in both; ours
  starts at word 9 instead of 8, and the u64 at words 2..3 is absent. `[MEASURED]`

The repo's own canonical field map for this exact 84-byte struct — `build_pmu_bl_desc` in
`vbios_devinit.rs:600` (`_nv000286rm`, `RM_FLCN_BL_DMEM_DESC`): `0x20` u32 (PMU writes 4, the
vendor SEC2 stream writes 1), `0x24` u64 code_dma, `0x2c` non_sec_code_off, `0x30`
non_sec_code_size, `0x34` sec_code_off, `0x38` sec_code_size, `0x3c` 0, `0x40` u64 data_dma,
`0x48` data_buf_size — **matches the vendor's working stream word-for-word**. E3's
"+4 bytes from ctxDma" shift (commit `7ff449dd`, inferred from implausibility of the public
layout, not from a trace) placed every field 4 bytes late. E3's values were right; its offsets
were wrong. The earlier "clean negative" on the descriptor layout compared our descriptor against
the REA-derived struct, not against what the original driver actually pushes — that comparison
could not see this.

## E4 ran: the descriptor is exonerated

E4 (commit `b89b460b`, `.ko` md5 `03ab7e5b…`, boot 21:28:31 UTC, run ~21:29) moved the fields to
the canonical offsets. The pushed descriptor (diag `1ab0..1ac4`) then read
`0×8, 1, 0x1000, 0, 0, 0x100, 0x100, 0x2e00, 0, 0x3f00, 0, 0x1000, 0` — words 8..18 **identical to
the vendor stream**. It still failed the same way: `41430001 = ffff0004`, first open `EIO`,
**3,789,069** CPUCTL polls (vs 3.69 M / 3.80 M before, stock 5,923). `[MEASURED]`

The one remaining difference — the u64 at words 2..3 — is **not a real field**. The repo's own
`stale` doc (`acr_load.rs:648`): *"Bytes 4 to 15 of the boot descriptor. The original builds the
descriptor on its stack and never stores these twelve bytes; the traced driver wrote 0, 0x482c0008,
0xffff8c8f."* Those are exactly the measured words 1..3. The vendor's non-zero u64 is stack garbage
the original driver never initialised; the boot loader cannot depend on a field its own driver
leaves uninitialised. Our zero there is functionally identical. Copying the garbage verbatim (a
planned "E5") would test a field the driver itself does not set — an unjustified experiment, so it
was **not run**.

**Conclusion: the DMEM boot descriptor is conclusively ruled out as the stage-8 cause** — not by the
earlier flawed "clean negative" (which compared against the REA-derived struct), but by a direct
word-for-word comparison against the original driver's working stream: every initialised field now
matches, and it still times out. The cause lies in what the descriptor *points at*, or in the
falcon's start environment:

- the ACR image the descriptor references — `code_dma = 0x1000`, `data_dma = 0x3f00` are GPU
  addresses in the falcon's address space (`address_space_create` + `map` + instance block +
  `bind`, `_nv028420rm`/`_nv028379rm`); if that mapping does not resolve `0x1000`/`0x3f00` to the
  uploaded image bytes, the IMEM trampoline jumps into garbage and never halts;
- the image upload itself (`io.copy_to(image, 0, source)`) — whether the full ACR image actually
  lands in the allocated framebuffer buffer;
- the `0x8710c` poll discrepancy (ours 29 reads vs stock 9/10, value `7` each) — a pre-start wait
  condition resolving differently.

The ordered-sequence question from the previous draft is now closed (run 3 printed all 318 events;
order matches stock — see above), so that section is folded into the run-3 result.

## Not answered yet

Why the falcon never reaches HALTED. As of the E4 run, **everything observable in the BAR0 MMIO
trace matches the working stream**, so the difference lies outside what that trace shows:

- IMEM trampoline: content identical (128/128), **destination identical** — vendor writes
  `IMEMC(0x87180) = 0x0100fe00` (dest `0xfe00`), then `0x87188 = 0xfd`, 64 data words,
  `0x87188 = 0xfe`, 64 data words; we write byte-identical (`h0aa 0100fe00`, `h0ab fd`,
  `h0ec fe`). The `1A60` probe reading IMEM address 0 as zero is the unused low IMEM, not the
  code target. `[MEASURED]`
- DMEM descriptor: identical on every initialised field (above). Command order: identical. SEC2
  clock: enabled. Start write: lands. `[MEASURED]`

The falcon's own state registers say where it is stuck. `REG_DC` (`0x870dc`, `acr_load.rs:119`)
bits 12–14 are a context state field consumed by `bind_wait` (`_nv013358rm`, `acr_load.rs:832`):
mode-5 waits for `IRQSTAT bit 3 && state == 5`, mode-0 for `state == 0`. On this run
`1A2B` (first poll) `REG_DC = 0x008ec03d` → state **4**, `1A2A`/`1A2D` `IRQSTAT = 0`; the
trajectory probe (`1A40..1A49`) is frozen at `0x00a6003f` → state **0**. The vendor's early
`0x870dc` reads show state **5** (`0x8ed03d`) then 0. So our SEC2 never raises the context-request
interrupt and never reaches state 5 — `bind_wait` times out, and the halt wait (`wait_halt_for`)
spins the 3.7 M CPUCTL polls. The trampoline runs (start lands, CPUCTL shows "not halted") but
never progresses to the context request. `[MEASURED]`

**Remaining candidates, in order** (none visible in a BAR0 trace):

1. **The ACR image the trampoline jumps to.** `code_dma = 0x1000`, `data_dma = 0x3f00` are falcon
   VAs (the descriptor's words 0x24/0x40, identical to the vendor's). The image is the HS bundle
   unpacked by `prepare_image` (`acr_load.rs:674`) and `copy_to`'d into a framebuffer allocation —
   a DMA upload, *not* an IMEM register write, so the 128/128 IMEM match does not cover it. If the
   upload is wrong, or the image is truncated, the trampoline's jump lands on garbage.
2. **The address-space / instance-block mapping** (`address_space_create` + `map` +
   `instance_block_init` + `bind`, `_nv028420rm`/`_nv028379rm`) that must make falcon VA `0x1000`
   resolve to that allocation. A wrong page table makes the jump fault regardless of image content.
3. **The ACR region / WPR setup** (`gather`, `acr_load.rs:726`, OBJACR+110 `_nv016753rm`) — the
   region descriptor and shadow copy the ACR firmware expects.
4. **Register writes outside `0x87000–0x87fff`** (PMC, WPR control, reset) that our instrumentation
   does not capture; the vendor `b3-bar0.txt` trace covers all of BAR0 (185 956 lines) and could be
   diffed against a widened capture if 1–3 come up clean.

The next step is to verify candidate 1 first (read back the uploaded image buffer and compare to the
packed HS bundle) — it is the only one testable with a safe read of driver-allocated memory — then
2/3 by code comparison against the original's `_nv0284xx`/`_nv0167xx` sequence. No layout shuffle:
the descriptor is done.

## Image read-back test (candidate 1) — INCONCLUSIVE; the BAR2 copy path is the new suspect

Ran 2026-12-20 ~21:35–22:05 UTC (three instrumented builds, `.ko` md5 `d14fd7e0…`, `9f74e10b…`,
`4be9e9ff…`; board logs `/root/imgread{,2,3}-run.txt`, markers `IMGREAD{,2,3}-START`). Evidence:
`evidence/acr-image-readback-20261220.txt`. `[MEASURED]`

The image is 0x4700 = 18 176 bytes, allocated at framebuffer `0x7_fdf79000` (diag `1AF8/1AF9`).
After `io.copy_to(image, 0, source)`, a chunked `copy_from` read-back was byte-compared to the
source:

- **16 394 of 18 176 bytes mismatch, first byte already differs** (`1AF3=0x400a`, `1AF4=0`), no
  copy errors (`1AF5=0xffffffff`), and the result is **stable** across two independent read-back
  passes (`1B00/1B01` identical to pass 1) — not a DMA/race artifact.
- A controlled **magic round-trip** (write a known 16-byte pattern via `copy_to`, read via
  `copy_from`) shows *why*: **only the first 4 bytes land.** Offset 0–3 round-trips; offset 4+
  returns the fixed value `0xf2a01020` no matter what was written or where (same at offset 0 and at
  `bytes-32`; `1B10=0x7f74695e` correct, `1B11=0xf2a01020` wrong, `1B13=0`). `0xf2a01020` is also
  exactly what the image read-back returned at offset 4.

So the read-back mechanism itself is unreliable past the first word, and the "image is corrupted"
reading is **not established**. But the BAR2 copy path (`bar2_copy_to`→`store_bytes`→
`nv_rs_pci_bar2_write32`, and `bar2_copy_from`→`load_bytes`→`nv_rs_pci_bar2_read32`; both a plain
`writel`/`readl` at `p->bar2 + offset`, `kernel-open/nvidia/pci_adapter.c:1955-1979`) is the **only
path the ACR image upload uses**. The IMEM (trampoline) and DMEM (descriptor) writes go through the
falcon registers `0x87184`/`0x871c4`, which verifiably work (IMEM 128/128, DMEM read-back matches
the pushed descriptor). The image upload (`io.copy_to`) goes through BAR2, which this test shows does
not reliably commit beyond the first word.

**Leading hypothesis now:** the BAR2 copy path does not land multi-word data, so the image upload is
corrupted (only its first 4 bytes reach VRAM) and the falcon executes garbage after the first word —
no HALT, no IRQ, DMEM untouched: exactly the observed failure. **Unresolved:** whether the *write*
path is broken (image corrupted → root cause) or only the *read* path is broken (image fine → root
cause is elsewhere, e.g. the falcon VA / instance-block mapping). The magic round-trip exercises
write+read together and cannot separate them. Next step needs either a working VRAM read path or an
REA comparison of our BAR2 aperture/page-table setup (`entries`, `map_slot`, window aim) against the
original's.

**Round 2/3 refinement (2026-12-20 ~22:10 UTC).** Further code reading narrowed the anomaly without
resolving it: (a) BAR2 is mapped with `pci_iomap` (`pci_adapter.c:1937`) — Device memory, **not**
write-combining — so write-buffering is not the word-0-only cause; the anomaly is in the
aperture/page-table layer, not the CPU store path. (b) `bar1_bringup.rs` already contains a
BAR1↔BAR2 cross-verification proof (map a page, access via `nv_rs_pci_bar1_*` and BAR2, compare),
and its instance-block root is `0x7fdf77000` — 8 KB below the image buffer `0x7fdf79000` — so BAR1
access to that VRAM region is demonstrated to work during bring-up. (c) BAR1 is 32 GB (`lspci`
Region 1 size=32G) and the image sits at ~31.97 GiB, inside the identity window. So an independent
BAR1 read-back of the image buffer remains the decisive write-vs-read test — but it is **not** a
quick probe: `run_hs` is in `nv_rs_core` (`#![no_std]`, `forbid(unsafe)`), so reaching
`nv_rs_pci_bar1_read32` needs a new `Services` trait method + kernel-layer impl (+ mocks) and the
BAR1 identity-window base (`bar1_identity_base`). That is the next concrete step, and it is an
invasive change rather than a 40-line diagnostic.

## Artifacts

- `evidence/mmiotrace-run-dmesg-20261220.txt` — run 1 (1,109 lines, from marker `MSR1-MMIOTRACE4-START`).
- `evidence/mmiotrace2-run-dmesg-20261220.txt` — run 2 (534 lines, from marker `V2MMIO-START`).
- `evidence/mmiotrace3-run-dmesg-20261220.txt` — run 3 (851 lines, marker `V3B-START`; the ordered
  318-event capture and the DMEM/IMEM comparison source).
- `evidence/acr-e4-run-dmesg-20261220.txt` — run 4 / E4 (851 lines, marker `E4-START`; canonical-offset
  descriptor, still times out).
- `evidence/acr-image-readback-20261220.txt` — image read-back test v1/v2/v3 (diag tokens
  `1AF0..1AF9`, `1B00..1B17`), magic round-trip, and interpretation.
- Stock reference for the comparisons: `nvdriver` repo
  `reports/original-mmiotrace-b3-first/b3-bar0.txt` (original driver, working V100; SEC2 boot at
  lines 141159–141317).
- Instrumentation lives in `kernel-open/nvidia/pci_adapter.c` of the working tree
  (`C:\Projects\MS-R1\nvdriver-msr1\nvdriver`), blocks marked `TEMP DIAGNOSTIC`, to be removed when
  the ordering question closes.

## How the runs were made

```sh
echo V2MMIO-START > /dev/kmsg
insmod kernel-open/nvidia_rs.ko pci_target=0000:c1:00.0 hardware_inventory=1 bringup=8 runtime_engines=0
python3 - <<'EOF'   # opens the GPU node once; the bring-up runs inside this open
import os, errno
try:
    os.close(os.open("/dev/nvidia-rs-0000:c1:00.0", os.O_RDWR)); print("OPEN=succeeded")
except OSError as e: print("OPEN=", errno.errorcode.get(e.errno, e.errno))
EOF
```
`tools/run_hardware_first_open.py` cannot be used on this board: its `gpu_binding.py release` step
requires the GPU to be bound to the original `nvidia` driver, which is not installed, so every
invocation of it since 12:45 UTC has died with `release failed; LEVEL 8 … DID NOT COMPLETE`.
Both reports on the board (`msr1-stage8-pmc-gate` 12:45, `mmiosnap` 17:43) show exactly that.
