# V100 stage-8 SEC2 DMEM descriptor — word-by-word diff

Artifact for [arm64-nvidia-bringup.md](../docs/v100/arm64-nvidia-bringup.md) §4 item 1.
Sources: vendor trace `reports/original-mmiotrace-b3-first/b3-bar0.txt` (fork
`/root/nvdriver/checkout`), probe run dmesg (nvrs-diag `1A40..1AA9`, `.ko` md5
`3db45981066e172b91b41fbb5724ae1c`, one run, board clean after), driver source on the
board branch `msr1-acr-optional`, public struct
`/root/nvdriver/open-gpu-kernel-modules/src/nvidia/arch/nvalloc/common/inc/rmflcnbl.h`.

## 1. Placement and image — measured identical to vendor `[MEASURED]`

Probe notes from the failing run (stage 8, `41430030=0x65`):

| note | value | meaning |
|---|---|---|
| `1A4A` | `0x20420100` | SEC2 HWCFG on this chip; `& 0x1ff` = 256 |
| `1A4B` | `0x200` | IMEM payload = 512 B (metadata header word 3) |
| `1A4C` | `0xfd` | boot entry |
| `1A4D` | `0xfe00` | computed IMEM destination = (256 − 2) × 256 |
| `1A4E` | `0xfd00` | BOOTVEC = entry × 256 |
| `1A50..1A57` | `004000d0 0004fe00 107ea4bd 02f800fd 00000089 98099e98 12f90a9d b6129b98` | IMEM read-back at `0xfe00` |
| `1A58..1A5F` | (same eight words) | source words at `code_area[0..32]` |
| `1A60..1A6F` | all zero | IMEM at address 0 — no wrap fragmentation |
| `1A70..1A7F`, `1A98..1A9F` | all zero | IMEM at `0xfd00` (boot vector) |
| `1AA0..1AA7` | (same eight words) | IMEM at `0xfe00` again (read stability) |
| `1A40..1A49` | `0x00a6003f` ×10 | REG_DC, ~20 ms apart over ~200 ms after start |
| `1A2B` | `0x008ed03d` | REG_DC pre-start (bind_wait first iteration) |

Vendor values `[TRACED]` (segment 61, lines 141023–141316): IMEMC `0x0100fe00`
(dest `0xfe00`), IMEMT `0xfd` then `0xfe` (words 0 and 64), BOOTVEC `0xfd00`,
128 IMEMD writes (512 B; last 36 words zero), first eight stream words
`4000d0 4fe00 107ea4bd 2f800fd 89 98099e98 12f90a9d b6129b98`.

Every placement number and the first eight image words equal the vendor's.
`REG_DC` is constant after start (state field 0; pre-start field 5; low 12 bits
`0x03d → 0x03f` then frozen); `CPUCTL` stays `0x0` (`41430023`); elapsed
`414300f0 = 0x10b3` (probe delay accounted). The placement/wrap theories are
closed; the falcon leaves halt and never advances.

## 2. The DMEM descriptor — structure and word diff

Both vendor DMEM transfers are 21 words (84 B): segment 61 (HS launch,
`DMEMC=0x01000000` + 21×`DMEMD`, lines 141159–141180) and segment 71 (LS SEC2
start, line 165052 + 21). 84 B = `RM_FLCN_BL_DMEM_DESC`, public in `rmflcnbl.h`:

| offset | field | offset | field |
|---|---|---|---|
| 0x00 | `reserved[4]` | 0x2C | `nonSecureCodeOff` |
| 0x10 | `signature[4]` | 0x30 | `nonSecureCodeSize` |
| 0x20 | `ctxDma` | 0x34 | `secureCodeOff` |
| 0x24 | `codeDmaBase` (u64) | 0x38 | `secureCodeSize` |
| — | — | 0x3C | `codeEntryPoint` |
| 0x40 | `dataDmaBase` (u64) | 0x48 | `dataSize` |
| — | — | 0x4C/0x50 | `argc` / `argv` |

Vendor 21 words (trace lines 141160–141180):

```
w0  0x0          w7  0x0          w14 0x100
w1  0x0          w8  0x0          w15 0x2e00
w2  0x482c0008   w9  0x1          w16 0x0
w3  0xffff8c8f   w10 0x1000       w17 0x3f00
w4  0x0          w11 0x0          w18 0x0
w5  0x0          w12 0x0          w19 0x1000
w6  0x0          w13 0x100        w20 0x0
```

Our builder (`acr_load.rs` `run_hs` ~1452 + `launch` ~1085, on `msr1-acr-optional`):
`stale[3]` → w1–w3 (`acr_bringup.rs:1756`, `stale: [0; 3]`); then
`(0x20, 1)`, `(0x2c, layout[0])`, `(0x30, layout[1])`, `(0x34, layout[5])`,
`(0x38, layout[6])`, `(0x40, layout[2])`, `(0x48, layout[3])`; `launch` adds a
u64 (`address`) to `descriptor[0x40..0x48]`. Layout record (pack tag 0x19) =
`[0, 0x100, 0x2f00, 0x1000, 1, 0x100, 0x2e00, 0x100, 0]`.

**Our field offsets match the public struct exactly** — ctxDma@0x20,
nonSecureCodeOff@0x2C, nonSecureCodeSize@0x30, secureCodeOff@0x34,
secureCodeSize@0x38, dataDmaBase@0x40, dataSize@0x48. There is no error on our
side relative to `rmflcnbl.h`.

### Word-by-word, public layout vs vendor stream

| field (public offset) | vendor value at that offset | our value | verdict |
|---|---|---|---|
| `reserved[1..3]` (w1–w3) | `0, 0x482c0008, 0xffff8c8f` | `0, 0, 0` | reserved words; original's values undefined — see §3 |
| `signature[4]` (w4–w7) | `0,0,0,0` | `0,0,0,0` (never written) | match ("0s if no secure code") |
| `ctxDma` (0x20) | w8 = `0` | `1` | differ |
| `codeDmaBase` (0x24) | (w9,w10) = `(1, 0x1000)` → `0x0000100000000001` | `(0,0)` | vendor value not a plausible 256B-aligned FB address |
| `nonSecureCodeOff` (0x2C) | w11 = `0` | `layout[0]` = `0` | match |
| `nonSecureCodeSize` (0x30) | w12 = `0` | `layout[1]` = `0x100` | differ |
| `secureCodeOff` (0x34) | w13 = `0x100` | `layout[5]` = `0x100` | match |
| `secureCodeSize` (0x38) | w14 = `0x100` | `layout[6]` = `0x2e00` | differ |
| `codeEntryPoint` (0x3C) | w15 = `0x2e00` | never written (`0`) | differ |
| `dataDmaBase` (0x40) | (w16,w17) = `(0, 0x3f00)` | `layout[2]+address` = `0x2f00+addr` | differ |
| `dataSize` (0x48) | w18 = `0` | `layout[3]` = `0x1000` | differ |
| `argc` (0x4C) | w19 = `0x1000` | never written | differ (argc=4096 implausible) |

Read under the public layout, the vendor's values are implausible
(`codeDmaBase = 0x0000100000000001`, `argc = 4096`, `dataSize = 0`).

### The same stream under a +4-byte layout (one extra u32 before ctxDma)

| field (+4 offset) | vendor | our intended value | match |
|---|---|---|---|
| `ctxDma` @0x24 (w9) | `1` | `1` | **exact** |
| `codeDmaBase` @0x28 (w10–w11) | `0x1000` | (not written) | plausible 256B-aligned FB address |
| `nonSecureCodeOff` @0x30 (w12) | `0` | `0` | exact |
| `nonSecureCodeSize` @0x34 (w13) | `0x100` | `layout[1] = 0x100` | **exact** |
| `secureCodeOff` @0x38 (w14) | `0x100` | `layout[5] = 0x100` | **exact** |
| `secureCodeSize` @0x3C (w15) | `0x2e00` | `layout[6] = 0x2e00` | **exact** |
| `codeEntryPoint` @0x40 (w16) | `0` | (not written) | match |
| `dataDmaBase` @0x44 (w17–w18) | `0x3f00` | `0x2f00 + address` | same shape, different value |
| `dataSize` @0x4C (w19) | `0x1000` | `layout[3] = 0x1000` | **exact** |
| `argc` @0x50 (w20) | `0` | (not written) | match |

Five fields land on exactly our intended values, the addresses become plausible,
and nothing is implausible. The working driver's effective descriptor layout is
therefore +4 bytes from `ctxDma` onward relative to the public header — one
extra u32 at 0x20 (or `reserved[5]`; indistinguishable from the trace), with the
tail unchanged at 84 B total.

**Mechanism `[INFERRED]` from the measured values:** the 512 B boot loader in
IMEM parses DMEM at the closed layout. Our descriptor hands it every field one
word early: `ctxDma` reads as 0 (our `codeDmaBase.lo`), `codeDmaBase` reads as
`(0, 0x100)` → `0x0000010000000000`, sizes read shifted, `codeEntryPoint` reads
as our `dataDmaBase.lo`, `dataSize` reads as 0. A loader that starts, resolves a
nonsense code address or zero sizes, and then sits live-but-not-progressing with
`REG_DC` frozen and `IRQSTAT` silent is exactly the observed signature.

## 3. The reserved words are noise `[SOURCE]`

`analysis/closed-driver-580/acr-load-implementation-notes.md` line 296 (evidence
classes S/E/T, "settled by decision"): the stale words are `reserved[1..3]` of
`RM_FLCN_BL_DMEM_DESC`; "the traced load ran with 0, 0x482c0008, 0xffff8c8f in
the reserved words and SEC2 halted with MAILBOX0 0"; "the level passes zeros for
all of them; this is the one place where the original's value is undefined". The
vendor's own successful run carried non-zero garbage in those words; our zeros
are equivalent. Reading (b) — leftovers — wins; the words are not the divergence.

The 64-bit reading of the vendor pair, `0xFFFF8C8F482C0008`, is a canonical
kernel VA inside the physmap range (`0xFFFF8880…–0xFFFFC87F…`); the implied
physical offset under base `0xFFFF888000000000` is ~4.4 TB, which only makes
sense with a KASLR-shifted base or a different mapping — not resolvable from the
trace. Reappearance search over the whole trace: `0x482c0008` occurs exactly
once (the descriptor write itself); `0xffff8c8f` occurs 10 times — the write plus
9 reads at `0xa?315c` (a different engine block, ~20 s later; consistent with an
unrelated status register, not consumption of the descriptor). No traceable
consumer of either value exists.

## 4. Oracle-test provenance

`src/nvidia/src/gpu/acr_load_tests.rs` `compare_original_acr_load` is
`#[ignore]`d; it reads a transcript from `NV_RS_ACR_LOAD_ORACLE` ("run the oracle
harness first") and compares the full `model.trace` — DMEM writes included —
against recorded rows. It is oracle-derived, not a mirror of our builder's
output. But it does not run under `cargo test`, no transcript exists on the board,
and whether it was ever run against rows covering the HS launch is unverifiable
here. `run_hs` "passing" it has been weak evidence either way.

## 5. Static pack vs runtime image

The 0x78-byte descriptor embedded in the image (at `0x200 + layout[2]` = 0x3100,
filled by `gather()` with region fields; the falcon reads it via DMA from the
image buffer — distinct from the DMEM push above) is **all zeros for both image
tags** (0x24 debug / 0x26 production; identical heads and layout). Static decode
head matches the runtime/trace image for words 0–2 and differs from word 3
(static `02f80000 ffffffd9 01008d0f …` vs runtime `02f800fd 00000089 98099e98
…`); the runtime image equals the vendor stream words 0–7 exactly. The
implementation notes record the signature patch location as tag-0x3b record =
`0x3e20`, which does not by itself explain the word-3+ divergence — an additional
load-time transform is unattributed (low priority; does not affect the DMEM
conclusion). `REGIONS = 2` (`acr_wpr_region.rs`); the `gather()` comment "for the
one region" is stale.

## 6. Discriminator: does the vendor burst start at DMEM +4? (zero-hardware)

No. Both vendor 21-word DMEMD bursts (HS launch, line 141159; LS SEC2 start, line
165052) are preceded only by **`DMEMC` (0x871c0) = `0x01000000`** — the same
control word our `dmem()` writes for destination 0. No other index/address
register write precedes either burst. Both bursts therefore start at the same DMEM
offset. The +4 content shift is **structural** (mechanism (a): the closed boot
loader's descriptor has one extra leading u32 relative to the public
`rmflcnbl.h`), not a start-offset difference (mechanism (b) ruled out). Fix =
insert a zero u32 at 0x20 and shift the fields +4; not "write at +4".

## 7. E3 prediction (written before the run; falsifiable)

Run: builder shifted +4 (zero word at 0x20, `ctxDma`@0x24, `codeDmaBase`@0x28 =
`address`, sizes/offsets +4, `dataDmaBase`@0x44, `dataSize`@0x4c; 84 B total),
E1 read-backs riding along, `reset_method=bus` (default path; no override
parameter exists in the tree), one run.

**Shift correct** — the loader acts on real fields:
- `41430014` / `41430024` / `41430025` move away from the frozen
  `0x1ffffe04` / `0x7fdf79` / `0x7fdf78` (allocation/instance notes change);
- `504d0001` is no longer `STAGE_NOT_RUN` (PMU stage proceeds past the ACR gate);
- `REG_DC` leaves the frozen `0x00A6003F` (state field moves off 0);
- `41430030` changes value or timing (success → not `0x65`, or a different
  timeout profile).

**Shift wrong** — byte-identical signature to the baseline run: `41430030 =
0x65`, elapsed ≈ 4.1–4.3 s, `REG_DC` frozen at `0x00A6003F` across the sampling
window, `41430023 = 0`, `CPUCTL` 0 throughout, notes identical. That outcome is
a strong closure, not a failure to interpret: everything else is held constant,
so a byte-identical repeat eliminates the descriptor layout as the cause and
leaves only what the read-backs of the DMEM/IMEM windows show.

## 8. Run history, build identity, and the contamination window

> **Authoritative verdict (read this, not any older commit message):** Run 1 was
> a **VALID** E3 test. The pushed descriptor was the correct new/closed layout
> (table below). The `+4` descriptor layout is **RULED OUT** as the stage-8
> cause. An earlier analysis pass — and commit `309a91b`'s message — described
> run 1 as "invalid / half-shifted descriptor"; that was a one-word transcription
> error, **retracted**. Nothing below is superseded by that older text.

**Build identity (record per-run from now on).** `.ko` md5
`8f6d06572c37944947b9e74f82987904`, Rust blob (`nv-rust.o_binary`) md5
`78cb6c1e3bae038f117de500e0177360`, `modinfo -F srcversion`
`EB9713E6807FDC0B705584C`. A forced clean rebuild (kernel rlib + `.a` +
`.kernel.a` + blob deleted, `make modules` rerun) reproduces both md5s
byte-for-byte — the build is deterministic and faithful to the tree.

**Run 1 (2026-12-20 23:26 board-local time, uptime ≈11542 s) — a VALID E3 test.**
The written-word notes (`1AB0..1AC4`, code = `0x1AB0 + word`) show the pushed
descriptor is exactly the new (closed) layout:

| word | off | value | field |
|------|------|--------|-------|
| 0–8 | 0x00–0x20 | 0 | reserved/signature/zero-word |
| 9 | 0x24 | `1` | ctxDma |
| 10–11 | 0x28 | `0x1000`,0 | address (codeDmaBase) |
| 12 | 0x30 | `0` | layout[0] |
| 13 | 0x34 | `0x100` | layout[1] |
| 14 | 0x38 | `0x100` | layout[5] |
| 15 | 0x3c | `0x2e00` | layout[6] |
| 16 | 0x40 | `0` | (never written by this layout) |
| 17 | 0x44 | `0x3f00` | dataDmaBase = layout[2]+address |
| 18 | 0x48 | `0` | dataDmaBase hi |
| 19 | 0x4c | `0x1000` | layout[3] |
| 20 | 0x50 | `0` | (argc, unwritten) |

The `dataDmaBase` patch lands at `0x44` (word 17), **not** `0x40` — the source
and the binary agree. *(Correction: an earlier pass misread these notes by one
word and reported a "half-shifted descriptor / chimera" with `0x3f00` at `0x40`.
That was a transcription error, retracted here; `0x40` is zero as the new layout
requires.)*

**Result: the `+4` shift did not fix bring-up.** The run spent ≈4.30 s
(11542.03→11546.33) — the ACR-wait/timeout signature — and ended on PMU stage
statuses (`504d0001=ffff0003`, `41430001=ffff0004`); `nvidia_rs` is left stuck
at refcnt 1 (failed-unwind leak). The DMEM descriptor layout is therefore
**ruled out as the cause** of the stage-8 OBJACR/HS timeout: pushing the
vendor-matched closed layout changes nothing.

**Open (alignment).** The DMEM read-back (`1A88..1A9C`) returns the descriptor
shifted one word low (read-back w8=1 where the buffer holds ctxDma at w9) with
the `dataDmaBase`/layout[3] tail (w16–w20) reading zero. Either the indexed-read
path is off by one (what the `1A9D..1AA6` ±4 alignment controls exist to pin) or
the push lands one word low in DMEM — the latter would misalign every field the
falcon reads and *would* explain the timeout. Resolving read-back vs push offset
is the next discriminator; it does not change the build-identity facts above.

**Contamination window (disclosed by the other agent, 2026-12-20).** 23:21–23:26
board-local time: heavy external I/O on the same board — a 4.46 GB LAN download
(23:21–23:24) and a 34.5 GiB image decode (23:24–23:26, multi-threaded CPU +
~34 GB disk writes), overlapping run 1. **Absolute timings from run 1 are
suspect** (the ~4.3 s ACR wait, millisecond sequencing). The descriptor contents
and register values are unaffected (they are not timing-derived), so the
"shift did not fix bring-up" conclusion stands; only any fine-grained progress
timing would be unreliable.
