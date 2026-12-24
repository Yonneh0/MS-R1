# AER storm fix → vendor kernel 6.6.10 lineage — PORTED (2026-12-19)

**Deliverable: `4016-6.6.10-final.patch`** (522 lines, sha256 `3e9f44e0f912ae036f04aeff08f50be24366b0a3be78f4cb329929f154ca9e79`)
Port of cix-linux-main PR #103 (AER interrupt-storm fix, originally for the 7.3 tree) onto the
MS-R1 vendor 6.6.10 driver `drivers/pci/controller/cadence/pci-sky1.c/.h`.

## What it fixes
LTSSM-transition latch (`I_LOCAL_ERR_STS_REG0` bit 31) arrives unmasked on `aer_nf` and is never
acked → level IRQ storm (62k lines/13 min; hard lockups; silent resets under load — the mechanism
suspected in our V100 retest hangs). Plus: Root Error Command restore wrote to the wrong register
(cap offset instead of AER offset), NULL-guard gaps in `get_ep_pci_dev`, unrate-limited IRQ logging.

## Provenance & derivation (all local, reproducible)
`4016-original.diff` (PR verbatim) → `inner-7.3.patch` (unwrapped: it's a patch-adding-a-patch)
→ renames mechanically validated against the actual 6.6 files (`refs/`):
`pci-sky1-cix.* → pci-sky1.*`, `sky1_cdns_pcie_find_* → cdns_pcie_find_*`,
`CDNS_PCIE_HPA_RP_BASE → CDNS_PCIE_RP_BASE` — then GNU-patch apply (16 hunks at clean offsets,
1 fuzz-2 = the probe guard_init, manually verified) → re-exported as canonical git diff.

## Verification status (honest bounds)
- `git apply --check` CLEAN only against a **stub tree** built from the two vendored files in `refs/`
   (`drivers/pci/controller/cadence/pci-sky1.{c,h}` at their proper paths) - never against a complete
   kernel tree. Applied output BYTE-IDENTICAL to that same stub.
- **Measured 2026-12-21 22:26 UTC on-board:** against real upstream `v6.6.10` (commit `c9a51ebb4`,
   shallow clone of `gregkh/linux`), `git apply --check` **fails**: `drivers/pci/controller/cadence/`
   `pci-sky1.c: No such file or directory`, same for `pci-sky1.h`. `pci-sky1.c` is a CIX BSP file, so
   a vanilla 6.6.10 rebuild cannot carry this fix at all - route D needs vendor BSP source. Read any
   piped `git apply` verdict from git's own exit code, not `$?` after `head` (mine read 0 from `head`:
   a check that cannot fail).
- All 6 fix components present & wired: clear_local_aer, spurious-guard (64-strike disable +
  rearm budget), guard_init in probe (L2693), aer_stop in remove (L2817) and disable_irq (L1007),
  Root Error Command offset fix, NULL guards. Struct members carried by the patch itself.
- **NOT compiled** — and no public CIX 6.6 source exists to compile it against (`git ls-remote`
  measured 2026-12-21: `Sky1-Linux/linux-sky1` = one branch + tag `v6.18.1-1`; `RandomLemon/linux-sky1`
  = one branch). **[CORRECTED 2026-12-22]** the premise "no public CIX 6.6 source exists" is false —
  those two mirrors were the wrong places to look: **`cixtech/cix_opensource__linux` @ `cix_p1_k6.6_master`
  is a public 6.6 BSP tree** (plus `cixtech/linux-mainline`), so this patch *can* be compiled and
  bisected against vendor 6.6 (6.6.89; the board's exact 6.6.10 tree is still unpublished). The
  public BSP lineage is **6.18.1**, so either the fix is already upstream there
  (unverified - check before porting again) or it rides a 6.18.1 BSP build.

## Deployment reality
Host-bridge driver can't rmmod with live root ports → no hot-swap; blind-board safety = GRUB menu
auto-fallback to previous entry (jbuck2005/orangepi6 sky1-grubenv pattern); rollback = stock package.

## Files
`4016-final` = THE artifact · `inner-7.3.patch` + `4016-6.6.10-attempt.patch` = derivation trail ·
`refs/` = actual vendor 6.6 files the port was anchored to · `PARTIAL-STATUS.md` = the archaeology
of how three agent attempts died and the fuzz-triage that finished it.
