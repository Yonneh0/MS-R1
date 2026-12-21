# LOAD-PATH AUDIT — the ACR image is fed to an address that is not framebuffer (2026-12-20)

Operator instruction: *"something in your driver loading is completely wrong, feeding the card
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

## Safety notes

- Writes to the host reserved region are known from this run: image `0x7_fdf79000..+0x4700`,
  v3 magic + probe words. Region is memblock-reserved (no owner); board stable across three such
  runs. Checked same session: `dmesg | grep -icE 'smmu.*(fault|error)'` → **0**; c1:00.0 has no
  iommu_group (outside the SMMU domains — inbound identity-routed), so the writes reached host
  physical directly, matching the observed coherent probe.
- Module currently loaded with refcount 1, no open sessions — the documented stuck-refcount class
  (`docs/v100/upstream-issue-stuck-refcount.md`); left loaded, not forced.
