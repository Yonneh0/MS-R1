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
- `git apply --check` CLEAN vs pristine 6.6 refs; applied output BYTE-IDENTICAL to reference tree.
- All 6 fix components present & wired: clear_local_aer, spurious-guard (64-strike disable +
  rearm budget), guard_init in probe (L2693), aer_stop in remove (L2817) and disable_irq (L1007),
  Root Error Command offset fix, NULL guards. Struct members carried by the patch itself.
- **NOT compiled** — needs real 6.6.10 headers; first application should ride the next planned
  kernel build (EntropyGenerator/linux-sky1 or vendor-source rebuild).

## Deployment reality
Host-bridge driver can't rmmod with live root ports → no hot-swap; blind-board safety = GRUB menu
auto-fallback to previous entry (jbuck2005/orangepi6 sky1-grubenv pattern); rollback = stock package.

## Files
`4016-final` = THE artifact · `inner-7.3.patch` + `4016-6.6.10-attempt.patch` = derivation trail ·
`refs/` = actual vendor 6.6 files the port was anchored to · `PARTIAL-STATUS.md` = the archaeology
of how three agent attempts died and the fuzz-triage that finished it.
