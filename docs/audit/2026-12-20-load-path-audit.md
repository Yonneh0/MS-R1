# LOAD-PATH AUDIT — the ACR image is fed to an address that is not framebuffer (2026-12-20)

instruction recorded 2026-12-19, origin unsourced: *"something in your driver loading is completely wrong, feeding the card
corrupt data. it's not processing anything — just random noise."*
Verdict: **confirmed and root-caused.** The card has been executing stale host-RAM contents since
the first stage-8 attempt. Evidence: `reports/evidence/dmesg-v4-bar1-20261220.txt` (this run,
notes `1af0..1b17` v2/v3 read-backs + `1c00..1c0a` diag v4), host `/proc/iomem` read same session.

## Measured (all `[MEASURED]`, board 02:01-02:05 UTC Dec 21, module md5 `b8a5b8fe…`)

1. **BAR1 independent read-back** of the HS image region (`nvrs-diag 1c00..1c0a`, new diag v4):
   window mapped OK at fb-claimed `0x7_fdf79000` (`1c07=0`, size `0x4700` `1c08`); reads return
   `00000000 d503201f d503201f d503201f` (words 0-3) and `00000000 d503201f` (v3-magic tail words
   — which v3 had written through BAR2 and read back as `7f74695e f2a01020`).
   `d503201f` = ARM64 **`PACIASP`** — kernel function prologue bytes, structured, not random.
2. **BAR1 write/read probe** one page past the image (`1c06=3`): coherent round-trip — the memory
   behind that aperture behaves like real RAM, and v3's BAR2 magic "round-trip" was round-tripping
   through the same non-FB backing.
3. **Host `/proc/iomem`**: `7f0cd0000-7ffffffff : reserved` — a ~243 MiB memblock-reserved region
   directly below the 32 GiB line **covers `0x7_fdf79000` and the whole top-of-aperture placement
   zone**. Host RAM is 64 GiB, so the address is real host DRAM (reserved; owning nothing — which
   is why ~18 KB + probe-word scribbling there never harmed the host).
4. The two read paths disagree on *content* (BAR2 window: `f2a01020…`; BAR1 aperture:
   `d503201f…` at the same nominal offset) — two translation paths to two different host pages.
   Neither path reaches VRAM.

## Causal chain

- The bring-up placement model grants the ACR HS image (and derives the flush-page constant) at
  the **top of a 32 GiB flat-FB identity assumption** — the `0x7_fdf7_f000` neighborhood is the
  geodd03 reference card's placement end (`bar1_bringup.rs` fixtures, `acr_load_tests.rs:720`,
  flush_page constants throughout).
- On **our** card/board that top-of-aperture zone is not decoded as framebuffer: it aliases
  through the PCIe peer path to host physical `0x7_fdf79000` (host reserved region). The exact
  boundary of our card's true FB decode is not yet measured — that is the next measurement.
- Therefore: image upload = writes into dead host memory; SEC2 trampoline fetches stale ARM64 host
  bytes; SEC2 "executes" ~4 s of noise and halts with error status (`1aa7=0`), `IRQSTAT` never
  fires — every stage-8 symptom to date follows from this single defect.
- The v1-v3 "write-vs-read" framing was the wrong question: **both paths faithfully reach the
  address they were given; the address is not framebuffer.** No BAR-path bug is required to
  explain any read-back anomaly.

## What this says about prior repo claims

- 22:01 run report ("write-bug vs read-bug cannot be separated from BAR2"): superseded by this
  audit (see pointer added there).
- "Firmware container wrong / RTX-2000-derived": never supported — container hash-verified
  `681b0cee…`; the corruption is placement, not content.
- Healthy timing anchor 17.119 ms vs our ~4 s error halt: unchanged, consistent.

## Next (in order)

1. Measure our card's true FB decode end — deployed as diag v5 (nvdriver commit `b5e252c2`):
   `1C0B` = `NV_USABLE_FB_SIZE_IN_MB` (0x1183a4), `1C0C` = `NV_PFB_CSTATUS` (0x100800).
2. Move placement end + flush constant for stage-8 allocations to a region measured below the FB
   boundary (single placement change on `msr1-acr-optional`), rebuild, re-run diag v4: expect the
   image read-back to match source through BOTH BAR2 and BAR1, and SEC2 to halt status-OK.
3. Re-verify DMEM descriptor contents land (1ab0..1ac7 range still correct after placement move).
4. Only then re-ask whether stage 8 completes.

## Follow-up runs the same day — v5..v8 (each: build, unbind/rmmod, run, decode)

- **v5/v6 (FB size truth):** `1C0B = 0xbadf1100` — `NV_USABLE_FB_SIZE_IN_MB` (0x1183a4) does not
  exist on Volta (classic bad-read; carried unchanged). `1C0C = 0x10` (`0x100800`) — not a size
  here. `1C0D = 0x20a`: raw `placement::FRAMEBUFFER_RANGE` (0x100ce0) — `usable_bytes` decodes
  `32<<30` = **32 GiB**: the card reports full FB; the model was never fed a wrong size. The
  top-of-aperture zone is aliased by the platform, not by a model constant.
- **v7 (clamp):** `vram_limit_mb=4096` now applied to the first-open word (nvdriver `39dbc0f9`,
  reusing the production #174 opt-in ceiling; unset = production word exact). Placement moved:
  HS image at **`0x00ff779000`**. BAR1 there reads `00000000`×6 (clean VRAM — **no host code**),
  probe coherent — **BAR1 is the real aperture at low addresses**. But the BAR2-path read-backs
  (v2/v3 diag notes) returned the *same* constant garbage (`f2a01020 f2c00080 d5380501`) as at
  the dead top address — independent of the moved placement.
- **v8 (upload verify/rewrite, nvdriver `93f1e338`):** right after the BAR2 image upload, BAR1
  comparison: **`1C10 = 0x119d` of 0x11C0 words mismatch** — the upload landed nowhere real.
  Full-image rewrite through BAR1: **`1C11 = 1`, `1C12 = 0x004000d0`** (verified word 0 = image
  header) — the real ACR image is *in* the framebuffer at `0xff779000` before SEC2 start.
  SEC2 still ran ≈3.73M polls (~4 s) and halted with value `0x10` (same shape as healthy halt;
  second auto-open at +455 s reproduced identically).

**Verdict (measured):** on this board the BAR2 **window data path** is a black hole — writes
vanish, reads return constant register-ish garbage, *independent of placement address* — while
BAR1 identity reads/writes behave as coherent RAM. IMEM/DMEM/falcon-register paths (BAR0) work
(SEC2 starts and executes). Everything stage-8 writes through BAR2 window memory — image, GMMU
page tables, instance blocks, region contents — therefore never reaches VRAM: SEC2 executes
zeros/stale memory whatever placement is. The alias of the top 243 MiB to host RAM (above) is
one symptom of the same platform; the fix target is the window path.

**Next:** (a) compare our window control/data offset arithmetic against the vendor healthy
stream in the clone's `reports/gpu-acr-bootstrap-rea/` (and the b3 trace's `b2=[…]` snapshots),
and (b) diag v9 candidate: kernel `Io` captures the window BASE register write at `map_slot`
time and re-routes all window data traffic through BAR1 at the mapped FB address — a
transparent substitute that could make stage 8 complete *and* pin the offset arithmetic.
Unbind-escape (`upstream-issue-stuck-refcount.md:120`) exercised ~6×, every time refcnt→0.

## v9..v12 — the BAR2 aperture is an echo chamber (same evening, commits `d70d1365`..`c1593d6f`)

**v9 (nvdriver `36b2fe88` part):** the kernel bring-up `l2_invalidate_evict` stub returned
`unavailable(0x56)` — which made `pattern_test` abort **at its first cache call**, so the BAR2
directions of the first-open aperture test had **never executed in any build in the campaign**
(the constant `42320005 = 50000056` was the stub, not a BAR2 result). With the stub returning
OK for the diagnostic, the test completed: **`42320005 = 42320100/01` = `Bar2ToPramin(word 0/1)`**
— PRAMIN→PRAMIN steps pass, but a word written through the BAR2 aperture is not in VRAM.

**v10 (serialize + value capture):** `bar2_write_serialize=1` (read-back after every BAR2
`writel`) changed nothing. Mismatch values captured via the left-over PRAMIN window:
`42320030 = abcdabdd` (the page's pre-test restored content — the write never arrived),
`42320031..33 = 0`. Word-to-word failure position varies run to run (`01` then `00`) — not a
deterministic offset bug.

**v11+v12 (PTE ground truth, decisive):**
- `42320034/35 = 00000008 / 00000000` — the PTE slot for `verify_va` read through PRAMIN holds
  exactly `SPARSE_PTE (8)`: the aperture's self-map **PTE writes do land in memory** (the last
  sparse write of `verify()` is visible). Earlier hypothesis "self-map writes vanish" refuted.
- We then wrote a **valid** PTE (`mapped_entry(verify_page)`) through **PRAMIN** — confirmed in
  memory (`42320037 = 0ff77e01`), invalidated the BAR space twice, wrote marker `a5a51234`
  through BAR2 at `verify_va`, and read both directions:
  - **`42320038 = a5a51234`** — the BAR2 read-back **sees the marker through the aperture**;
  - **`42320036 = abcdabdd`** — the verify page in **VRAM (PRAMIN view) never sees it**.

**Conclusion (measured):** on this board the BAR2 aperture data path is an **echo chamber**:
reads and writes through it are mutually consistent but **disconnected from framebuffer
memory**, regardless of PTE content (sparse or valid), invalidation, or write posting
(serialize). Every consumer of aperture memory (ACR image upload, GMMU PTE streams, instance
blocks) therefore never writes or reads real VRAM — which is exactly the stage-8 symptom, and
consistent with `0x1183a4`-era anomalies. The aperture *control* plane (block register
`c00fffa1`, PRAMIN, BAR0 falcon path, BAR1 identity) all works; only the BAR2 aperture
**data-plane translation** is wrong. `NV_PBUS_BAR2_BLOCK = c00fffa1` vs placement
`RESERVED_BASE = 0x000fffa0 (pages)` suggests the hardware is treating the aperture as a
plain block window at a page-offset base (and ignoring our PTE tree) — i.e. writes land at
`BLOCK_BASE + (offset & mask)`, a different page than intended.

**Next (v13):** locate the marker physically — BAR1 scan over the block window + offset-mask
candidate laws for `verify_va`, one run pins the exact translation law; then decide the fix:
program the aperture the way this board/GPU actually wants (if the block-window law is what
the vendor programs on *this* SKU) or route aperture traffic via BAR1/PRAMIN in bring-up.
## v14..v16 — the PDE chain does not fully land (same evening, commits `cc644390`..`9a1914f0`)

v14 (walk VA 0 through **PRAMIN**, plus instance block read-back):
- Instance block reads back **correct**: PDB `fffa2c00|00000000` (root FB
  `0xfffa2000`, version2|64K bits), address limit `0a090fff` ✓.
- Root slot 0 (at `0xfffa2000`) = `0fffa302` = exactly
  `directory_entry(page_directory()+PAGE)` — the level-0 chain write landed.
- Level-1 slot 0 (at `0xfffa3000`) = **`00000000`** — the level-1 write of the
  same PRAMIN loop (a few writes earlier in the run) is **absent**. The walk
  therefore dies one level in: `3a=0`, deeper levels unreached.
- Raw `0x1710` = `0` — **healthy**: the vendor trace's `R 001710 0x0`
  (line 138315, immediately after its bind write) shows the same.
- Our own falcon trace shows `W 00fae0b0.. → 0ff69401..0ff69a01` — sequential
  valid PTEs written through the aperture at self-map offsets.

v15 (**BAR2 mirror-walk** of the same levels, `42320043..48`): the read of the
root PDE slot through the aperture returns `a5a51234` — the marker a *previous
run* (v11/v12, before `rmmod`) wrote through the aperture — not the `0fffa302`
PRAMIN sees in FB. So the aperture's read/write plane and the PRAMIN plane
disagree on the *same* intended address, and aperture reads return data from
aperture writes of an earlier module lifetime: the two planes are not
coherently addressing the same framebuffer.

v16 dumps raw slots 0/1 of the five reserved pages (`42320047..51`) to pin
which chain/table writes landed and which did not.

**v16 result — the page tables are perfect.** Slots (low words) read through
PRAMIN: root(`0xfffa2000`)[0] `0fffa302`, [1]`0`; `+1`[0] `0fffa402`;
`+2`[0] `0fffa502`; `+3`[0] `0`, [1] `0fffa602` (dual child at +8 exactly as
`setup_gpu_va_space` writes); `+4`[0] `0ff77e01` (our v11 PRAMIN PTE rewrite,
valid Video K4), [1] `00000008` (SPARSE — verify's teardown). Root re-read
last (`51`): unchanged. So every write of the PDE chain and the PTE landed;
the structure matches the PDB/limit in the instance block bit-for-bit.

**v17 — RETRACTED (see v20 note below): described as "not staleness, a read-path race."** The same word
(`page_directory()+PAGE` slot 0) read four times in one run through the same
PRAMIN window path (`52` first in the diag block, `53` right after the walk,
`54`/`55` later): **all four read `0fffa402`** — while the walk read `3a=0`
microseconds between probes `52` and `53`. The walk's read of the *same
address*, minutes of code apart from the raw dump, differs run-to-run: v14/v16
runs read 0 there, v17's probes read the truth. A first read of an address
sometimes returns zeros; the identical read shortly after returns the written
value. This is the same family of non-determinism as the aperture echo (v12/
v15: BAR2 read of a level slot returning a marker written in an earlier module
lifetime) — the two access planes disagree on individual reads, not on
writes. Evidence: `reports/evidence/dmesg-v17-visibility-20261220.txt`.

**v18 (in build):** read the descent word twice back-to-back (`56` = first,
`57` = second). If `56` is the flaky zero and `57` the truth (or the pair
flips across runs), per-read flake confirmed with a rate; the candidate
production fixes after that are (a) read-back-verify every page-table write
and rewrite until stable, (b) the vendor's repeated `W 100cb8/cec/cbc`
invalidate sequence around setup (our port invalidates once after bind; the
vendor repeats it through SEC2 activity), or (c) whatever makes PRAMIN-window
reads consistent for this board (read posting? a status read between the
window switch and the windowed read — the vendor interleaves its invalidate
triple `W 100cb8/100cec/100cbc` repeatedly around this activity).

**v20 — ROOT CAUSE OF THE "FLAKE": the walk read the wrong page.** The PDE
encodes the child as `child >> 4` (`directory_entry = (table >> 4) | 2`), but
the v14 walk descended with `pa = entry & !0xfff` — pointing at FB
`0x0fffa0000`, a genuinely-zero page, instead of the level page at
`0x0fffa3000`. Every "zero level" (v14 `3a`, v18 `56/57`, v19 handshake) was a
read of the WRONG ADDRESS; the correct-address probes (`52..55`, raw dump)
read the truth every time — which is exactly what they showed: **the PDE chain
and the leaf PTE are complete and correct in FB** (root `0fffa302` →
`0fffa402` → `0fffa502` → dual `0fffa602` at +8 → leaf `0ff77e01` → SPARSE `8`
after teardown). v18's double-read and v19's vendor window handshake (trace
lines 138316..138319: read/write/read-back/rewrite of `0x1700`) both
"confirmed" the zero because both read the same wrong page twice — accidental
negative controls. v20 (commit `75b079bf`) fixes the descent to
`(entry << 4) & !0xfff`; the expected run is a fully-valid chain.

**Consequences.** "Two planes disagree on individual reads" is dead, and with
it the v16/v17 flake narrative. What SURVIVES of the echo-chamber finding is
what used explicit offsets, no descent arithmetic: the v12 test (BAR2 write of
a marker at the mapped verify VA echoes back through BAR2 while PRAMIN keeps
showing the page's old content `abcdabdd`), and v15 `43 = a5a51234` (a BAR2
read of the *correct* root-slot self-map offset returning a marker written
through BAR2 in an earlier module lifetime). So the divergence is real:
**the BAR2 plane and the PRAMIN plane see different memory for the same
address.**

**v20 — the corrected walk reads a fully-valid chain** (`39 → 3a → 3b → 3c`
`0fffa302 → 0fffa402 → 0fffa502 → 0fffa602`, leaf `3d = 0ff77e01`, bind
`3e = 0`): `reports/evidence/dmesg-v20-walk-ok-20261220.txt`.

**v21 — the leading root-cause hypothesis: wrong VALID bit.** Our
`directory_entry` writes `((table >> 4)) | 2` — bit 1 — which is the **v1**
(MMU ver1) VALID bit. On GV100 the MMU is **v2**, where **VALID = bit 0**
(`v2_map.rs:228`; consistent with `SPARSE_PTE = 8` = `VOL=1, VALID=0`,
`bar1_dynamic.rs:69`). The healthy GV100 trace confirms: the vendor's
directory entries are `W 70dd50 0x7fffca01`-style — flag `0x0001`. So every
PDE this port wrote is INVALID on GV100, the GMMU walk fails below the root,
and the aperture plane serves stale/garbage data for every address — while
the control plane, the PRAMIN writes, and the leaf PTE (written with
`encode_pte`, which IS v2, bit 0) are all fine. That fits every surviving
observation, including a stage-8 failure if SEC2 fetches through the BAR2
aperture. v21 (board test, notes `42320058..5a`): rewrite the four chain PDEs
as `(child >> 4) | 1` via PRAMIN, `invalidate_bar`, then BAR2-read the root
PDE slot (expect FB truth `0fffa301` instead of an echo), write `beef0001`
via BAR2 at VA 0 through the mapping v11 restored, read back via BAR2 (`59`)
and PRAMIN (`5a`). If all three read the expected values, the production fix
is architecture-aware PDE flags in `bar2_setup::directory_entry` (and an
audit of every other hardcoded v1 bit in this file).

**v21 result — bit0 alone is not the lever**
(`reports/evidence/dmesg-v21-flag-test-20261220.txt`): rewriting the four
chain PDEs with `(child >> 4) | 1` via PRAMIN + `invalidate_bar` changed
nothing on the BAR2 plane — `58` = `a5a51234` (the root-slot read still
echoes the v11/v12 marker, not FB), `59` = `beef0001` (fresh BAR2 write
echoes), `5a` = `abcdabdd` (FB unchanged by the BAR2 write). Two readings
remain: the PRAMIN rewrite never reached what the walker reads, or the BAR2
translation never consults our page tables at all. v22 (note `4232005b`)
re-reads the root PDE slot through PRAMIN after the rewrite: `0fffa301`
splits toward the second reading (walk config), `0fffa302` toward the first
(write visibility).

**Also surviving:** in the vendor trace *every* page-table word is written
through the PRAMIN window (zero writes at self-map offsets); the port's
`map_slot` writes PTEs through the BAR2 self-map instead. On r1 that plane
echoes, so `map_slot`'s PTE write — like the pattern writes — never lands:
the leaf stays SPARSE. The end-to-end consequence is identical whichever
plane-config reason holds, and it explains `42320005 = 42320100` directly.
Production fix candidate regardless of the v22 outcome: make `map_slot` (and
`verify`'s pattern path) write page entries and data through the PRAMIN
window — the vendor's op class, proven 100%-landing on r1 by the v16 raw
dump — with `invalidate_bar` after each batch (the vendor repeats the triple
throughout).

## Geometry reconciliation (before v13 ran)

The "hidden VAs sit beyond the 32 MiB BAR" suspicion is **refuted for the pattern test**:
`Plan::verify_va()` is **0**, `page_levels_va()` = `rm_aperture_limit + 1 − PAGE −
level_pages·PAGE` ≈ 15.9 MiB, `bar2_mapping_bytes` = 16 MiB — all inside the 32 MiB BAR
(`lspci` Region 3 = 32 M; the vendor healthy transcript uses offsets 0–0xc / 0xfa9000 /
0xfae000 / 0xfb5d48 — same layout class). `hidden_limit` from our placement = `0x0a090fff`,
**bit-identical to the vendor-verified VA limit**. The BAR2 **host** address (`0x20_00000000`)
is inside the host-bridge window (`18_00000000-27_ffffffff`) and the c0:00.0 bridge prefetch
window (`...-23_ffffffff`); host RAM ends at 0x8_87ffffff, so no RAM alias; iomem shows no
conflicting claim. The walk itself is therefore the next suspect: **v13** walks VA 0
root→leaf through PRAMIN (`42320039..3d`) plus the raw `0x1710` bind status (`3e`). If every
level is valid, the remaining self-referential object is the **instance block itself**
(`0x1714` → FB `0xFFFA_1000`): if its PDB words were written through the aperture they too
never landed, the aperture walks a bogus PDB, and everything above falls out — v14 reads it
via PRAMIN.

## Safety notes

- Writes to the host reserved region are known from this run: image `0x7_fdf79000..+0x4700`,
  v3 magic + probe words. Region is memblock-reserved (no owner); board stable across three such
  runs. Checked same session: `dmesg | grep -icE 'smmu.*(fault|error)'` → **0**; c1:00.0 has no
  iommu_group (outside the SMMU domains — inbound identity-routed), so the writes reached host
  physical directly, matching the observed coherent probe.
- Module currently loaded with refcount 1, no open sessions — the documented stuck-refcount class
  (`docs/v100/upstream-issue-stuck-refcount.md`); left loaded, not forced.
