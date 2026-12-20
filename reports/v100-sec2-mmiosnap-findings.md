# SEC2 HS ACR timeout — MMIO window snapshot + wait-loop analysis

**Run:** 2026-12-20, diagnostic `.ko` md5 `e8efce54c77c5a567e81042800a23cd7`, one-shot first open on
sky1 (Tesla V100S, `0000:c1:00.0`). Answers bring-up §4 item 2 (the write-order log) and the question
*"is SEC2 signalling anything the wait loop ignores?"* `[MEASURED]` throughout unless noted.

## Artifacts (this repo, `evidence/`)

| File | md5 | Content |
|---|---|---|
| `mmiosnap-run-dmesg-20261220.txt.gz` | `381dc9eb28179efc6149bab4d0c798a0` | full dmesg of the run (1,113,545 B raw) |
| `mmiosnap-window-snapshot.csv` | `a7b54afd91d76fdaffb3b3ecdfa2371a` | SEC2 window `0x87000–0x87fff`, 1024 words, `offset,value` (board-faithful) |
| `mmiosnap-window-snapshot.decoded.csv` | `dceac6bb579426d568b98fd2aa57305f` | same + `register` column from the tree's falcon map (36 named / 1024) |

The snapshot is the window read word-by-word after the ACR load timed out; SEC2 is demonstrably still
powered there (the existing after-notes read its registers at the same point). The MMIO op log covers
the same window via the `nvrs-diag` markers.

## 1. IRQSTAT / REG_DC at timeout — is SEC2 telling us something the wait loop misses?

- **IRQSTAT (`0x87008`) = `0x00000000`.** No bits set. Defined at falcon offset `0x008` `[SOURCE]`
  (`tools/analyze_acr_bootstrap.py` FALCON_REGISTERS; `acr_load.rs:111`). The per-bit names are not in
  this tree, but the value is unambiguously zero: **no error / halt-change / exception / completion bit
  is raised.** Matches the earlier probe's "IRQSTAT reads 0 throughout" (bring-up §4).
- **REG_DC (`0x870dc`) = `0x00a6003f`.** The tree's falcon map lists offset `0x0dc` as **unnamed
  (`+0dc`)** — no published definition here. The driver uses only bits 12–14 as a state field
  (`acr_load.rs:117,767,770`). For this value bits 12–14 = **0**; the other set bits (0–5, 17, 18, 21,
  23) are **undefined** in this tree. Consistent with §4's "frozen at `0x00a6003f`, state field 5→0."

**Verdict:** no non-completion bit is set in IRQSTAT, so the ~4.3 s timeout is **not** a reporting
failure masking a named fault through IRQSTAT — SEC2 is silent. (The only `IRQSCLR` write,
`acr_load.rs:1036`, runs on the success path, not the timeout path, so nothing clears IRQSTAT before
the snapshot.)

## 2. Does the wait loop inspect IRQSTAT?

**No.** The HS ACR completion wait is `flcn::wait_halt_for` (`acr_load.rs:1034`); `flcn` is
`nvdec_hs_run` aliased (`acr_load.rs:63`). `nvdec_hs_run.rs:761–776`:

```rust
while rd(io, falcon, CPUCTL)? & CPUCTL_HALTED == 0 {
    status = io.timeout_check(&mut timeout, HALT_CHECK_LINE)?;
    if status == TIMEOUT { break; }
}
```

It re-reads **only `CPUCTL` (0x87100) for `HALTED` (0x10)** + the deadline; never IRQSTAT. (The
context-bind wait, `acr_load.rs:766–777`, *does* read IRQSTAT + REG_DC — the pattern exists in the
tree; the boot-completion wait just doesn't use it.) Because IRQSTAT is 0 the CPUCTL-only loop misses
nothing **here**, and the criterion is the correct one: the healthy board re-reads `CPUCTL = 0x10`
~17 ms after start (bring-up §2); ours never does. This is genuine non-completion, not a missed
signal. *Optional hardening:* sample IRQSTAT/REG_DC on the timeout branch so a future run cannot
silently miss a signal — it would not change this outcome.

## 3. The "all-ones" banks at 0x872c0–0x872ec

Measured, and **not** uniformly all-ones: `0x872c0–c8 = ffffffff`, `0x872d0–e0 = 00000000`,
`0x872e4 = 7fffffff`, `0x872e8 = ffffffff`, `0x872ec = 00000000`. These offsets are absent from the
tree's falcon map (named only up to `0x3c0 ENGINE_RESET`), so they are undefined here.

A **mixed** read-back argues *against* a single uniform cause: whole-block-unimplemented, no-connect,
and held-in-reset would each read back uniformly across the range. A mix fits an implemented, powered
block holding per-register values. **This is not a conclusion** — separating the three needs evidence
this snapshot cannot give: (a) the published reset default for `0x2c0–0x2ec` (reset = all-ones ⇒ the
all-ones reads are "at reset"; reset = 0 ⇒ they are not); (b) a write/read-back probe (a value that
sticks ⇒ implemented; one that doesn't ⇒ no-connect/unimplemented); (c) a known-good boot's snapshot
of the same offsets for comparison.

## 4. The STARTCPU write, and what this log can support

The start write is `flcn::wr(io, falcon, CPUCTL | CPUCTL_ALIAS, CPUCTL_STARTCPU)`
(`acr_load.rs:1027–1031`; `flcn::wr` → `io.write32`, `nvdec_hs_run.rs:288–295`). It **lands** —
established independently by the start-write probe (bring-up §3, `1A30–1A39`: pre-write `CPUCTL=0x10`,
`0x2` written to `0x87100`, read-back `0x0`), **not** by this log.

This log (hooked at `AcrIo::register_read/register_write`, `acr_bringup.rs:455–460`) captured **60
writes** — `IMEMC(0x87180)×24`, `DMEMC(0x871c0)×31`, `ENGINE_RESET(0x873c0)×2`, `IRQMCLR(0x87014)×1`,
`IRQSCLR(0x87004)×1`, `MAILBOX0(0x87040)×1` — plus all reads. It did **not** capture the start write
(`CPUCTL`/`CPUCTL_ALIAS`), `BOOTVEC(0x87104)`, the `IMEMD(0x87184)`/`DMEMD(0x871c4)` data writes,
`IMEMT(0x87188)`, or the config writes `0x87048/0x87054/0x87058/0x87090/0x870a4/0x87604` — all of
which the source and the stock trace show happening. So **the log's write coverage is incomplete; it
cannot support write-order claims for the full SEC2 boot sequence.** The read side is sound:
**3,805,708 `CPUCTL` polls** (`0x3a120c`, the `0x49` note) vs the stock trace's **5,923** wait-loop
reads (5,922 × `0x0` running + 1 × `0x10` halted, trace lines 141317–147239; the healthy-ops
table's `run_len` 5,922 is the running-reads run only), the snapshot, and IRQSTAT = 0.

The uncaptured writes' accessor is **not pinned**: the SEC2 boot io is a wrapper chain (`Bar2Services`
forwards to an inner io, `acr_load_bar2.rs:333–339`), and the BAR2 accessors (`bar2_word`/`bar2_store`
→ `nv_rs_pci_bar2_read32/write32`, `acr_bringup.rs:461–477`) definitively bypass
`register_read/register_write`. Pinning the exact path needs more source tracing and/or a re-run with
the hook verified against the concrete io.

## 5. Bottom line

The falcon is started, executes, and never reaches `HALTED` (3.8 M polls vs 5,923). IRQSTAT stays 0,
so there is no hidden error/completion signal the CPUCTL-only wait loop is missing — the timeout is a
true non-completion, not a reporting failure. The write-order log answers bring-up §4 item 2 only
partially: it confirms the poll behaviour + the register state, but its write coverage is incomplete,
so the traced-order diff is not yet conclusive. Next hardware step (needs lead sign-off + a power
cycle): re-instrument with the MMIO hook on the concrete SEC2 boot io, and sample IRQSTAT/REG_DC on
the timeout branch.