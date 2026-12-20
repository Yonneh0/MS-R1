# V100 DMEM transport-probe diagnostic build

Companion to `reports/v100-dmem-descriptor-diff.md` §8. This records the
separate **diagnostic** build used for the clean DMEM transport measurement
("push, don't start, read back"), its build identity, and how to reproduce it.

## Why a separate build

The transport measurement needs the 21 DMEM words read back **immediately after
the descriptor push and before `MAILBOX0`/`BOOTVEC`/`STARTCPU`** — the falcon has
not run, so DMEM still holds exactly what `dmem()` wrote, with no execution to
clobber it (the post-run read-back `1A88..1A9C` is confounded by the falcon
using DMEM as scratch).

A default-off knob was the preferred shape, but a `const`-gated read-back was
**measured to perturb the binary**: building the gate with the probe `false`
produced `.ko` md5 `a3d69abef08b574e707e019d74000096`, *not* the production
`8f6d06572c37944947b9e74f82987904`. The dead branch shifts the binary even when
off, so a knob cannot keep the normal path byte-identical. Per the fallback, the
production tree stays **pristine** (no read-back) and the probe is a **separate
diagnostic build** with its own identity. Its register stream is never compared
against production runs — the read-back itself is a difference.

## Build identity

| artifact | md5 | notes |
|----------|-----|-------|
| production `.ko` (pristine source) | `8f6d06572c37944947b9e74f82987904` | normal runs; byte-identical to the E3 reference |
| diagnostic `.ko` (probe ON) | `264c393bf7c3529b8c14f7ae5b3addd6` | preserved at `/root/nvdriver/nvidia_rs.ko.dmemprobe` |
| `srcversion` (both) | `EB9713E6807FDC0B705584C` | not discriminating here; use the `.ko` md5 |

Production `.ko` is reproducible from the pristine tree (`make modules`); the
diagnostic `.ko` is the preserved file above.

## The probe (applied to a pristine tree, then reverted)

Inserted in `src/nvidia/src/gpu/acr_load.rs`, `launch()`, immediately after
`dmem(io, falcon, 0, descriptor)?;` and before `let hardware = flcn::rd(...)`:

```rust
    // DIAGNOSTIC BUILD ONLY — never in production source. Reads the 21 DMEM words
    // back immediately after the push above and before MAILBOX0/BOOTVEC/STARTCPU
    // below, so the falcon has not run and DMEM holds exactly what dmem() wrote:
    // a clean transport measurement with no execution to clobber it. Notes
    // 0x1AD0..0x1AE4. This block shifts the binary, so production stays pristine
    // (md5 8f6d0657…); build the diagnostic from a pristine tree by applying this,
    // then revert.
    const DMEM_TRANSPORT_PROBE: bool = true;
    if DMEM_TRANSPORT_PROBE {
        for index in 0..21u32 {
            let addr = index.wrapping_mul(4);
            flcn::wr(io, falcon, flcn::DMEMC, 0x0100_0000 | (addr & 0xfffc))?;
            let value = flcn::rd(io, falcon, flcn::DMEMD)?;
            io.diag_note(0x000D_1AD0 + index, value);
        }
    }
```

Reproduce: apply the block (probe `true`) to a pristine `acr_load.rs`,
`make modules KERNEL_SOURCES=/root/nvdriver/kbuild`, preserve the resulting
`.ko`, then revert the block. The gate constant exists only so the block reads
as a deliberate, markable diagnostic; production never carries it.

## Reading the result

- `0x1AD0..0x1AE4` — the clean transport read-back (DMEM right after the push).
- `0x1AB0..0x1AC4` — the written-word notes (the descriptor buffer before push).
- `0x1A88..0x1A9C` — the post-run DMEM read-back (confounded by falcon execution).

Compare `1AD0..1AE4` against `1AB0..1AC4`: agreement confirms the descriptor
lands in DMEM exactly as built (transport intact), which would point the
stage-8 timeout away from the DMEM path and toward what the ACR waits on behind
`504d0001`. A one-word shift or a missing tail would indicate a real push
misalignment instead.

## Result (2026-12-20) — transport intact, no push misalignment

Run on the diagnostic `.ko` `264c393b…`, bring-up fired by opening
`/dev/nvidia-rs-0000:c1:00.0`. **Boot class: warm boot after a host fault, not a
cold boot** (see the pre-driver-read hazard note). Board clock is UTC from this
run onward.

- `1AD0..1AE4` (clean transport read-back) matches `1AB0..1AC4` (pushed buffer)
  **word-for-word**: `w9=1`, `w10=0x1000`, `w13=0x100`, `w14=0x100`, `w15=0x2e00`,
  `w16=0`, `w17=0x3f00`, `w19=0x1000`, `w20=0`. The descriptor lands in DMEM
  exactly as built — **no shift, no missing tail, transport intact.**
- The post-run read-back `1A88..1A9C` also still shows the descriptor (nine
  leading zeros then the same pattern), i.e. the falcon did **not** substantially
  clobber DMEM — consistent with the ACR timing out in a wait rather than
  corrupting memory.
- The ACR reproduced the E3 signature: `504d0001=ffff0003`, `41430034=1fec9ff1`.

**Conclusion:** the stage-8 OBJACR/HS timeout is **not** a DMEM push
misalignment. The remaining question is what the ACR waits on behind `504d0001`
(option b), using the vendor's healthy trace as the dictionary for those PMU
stage statuses.