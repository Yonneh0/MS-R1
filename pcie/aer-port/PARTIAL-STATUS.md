# AER port — working state (2026-12-19, lead)

Goal: port upstream PR #103 (AER storm fix, written against cix 7.3 tree) to vendor 6.6.10 lineage.

## Validated pipeline (do not redo)
1. `4016-original.diff` is a GitHub PR diff ADDING an inner patch → `inner-7.3.patch` = unwrapped
   (strip outer header + one `+` per line; 597 lines; touches pci-sky1-cix.c/.h).
2. Mechanical renames ALL confirmed against `refs/` (actual 6.6 files):
   - `pci-sky1-cix.c/.h` → `pci-sky1.c/.h` (file names differ in 6.6 lineage)
   - `sky1_cdns_pcie_find_*` → `cdns_pcie_find_*` (refs .c: 12 bare hits, zero prefixed)
   - `CDNS_PCIE_HPA_RP_BASE` → `CDNS_PCIE_RP_BASE` (refs .c L224/521/565/694 identical shape)
3. `4016-6.6.10-attempt.patch` = inner + those renames. `git apply --check` vs stub tree
   (refs files at proper paths) → **fails at exactly two anchor clusters** (below). Everything else resolves.

## Remaining drift (the actual porting work)
- **A. pci-sky1.c, near 7.3-line 306 region** (`sky1_pcie_get_ep_pci_dev` NULL-guard hunk): patch
  context expects `u16 vid = 0, pid = 0;` + `bridge = pci_host_bridge_from_priv(pcie->cdns_pcie_rc);`
  + `if (!bridge) return NULL;` + `list_for_each_entry(child, &bridge->bus->children, node)` —
  6.6 `refs/6.6-pci-sky1.c` differs in this function (member `cdns_pcie_rc` likely named differently,
  maybe `rc`, and/or guard structure). FIX: locate the 6.6 function by name, re-wrap the patch hunk
  to 6.6's actual lines (preserve intent: NULL-guard bridge + bridge->bus before list walk).
- **B. pci-sky1.h struct hunk - MISDIAGNOSED; this bullet was false.** It claimed the anchors are
  "7.3-era members that DO NOT EXIST in 6.6 (verified: no aer_* in refs .h)". They do exist: our own
  `refs/6.6-pci-sky1.h` has `struct sky1_aer_stats` at :85, `struct sky1_aer_stats aer_stats;` at :165
  and `bool aer_uncor_dump;` at :166, re-read on 2026-12-21, and the same members are in the public CIX
  6.6.89 BSP. So the .h hunk anchors on lines that are present; the error came from the stub harness
  below (two vendored files, no real tree), and "verified" was the worst word in the sentence. Real
  remaining work: A only, plus the Root-Error-Command offset bug that PR #103 fixes - the 6.6.89 BSP
  still writes `reg_base + offset + PCI_ERR_ROOT_COMMAND` with the PCI_EXP `offset` (`pci-sky1.c:623`).
- Also watch: predecessor noted one hunk with 7.3 `return -EINVAL` where 6.6 has `return ret`
  (context-only fix, will surface when A/B resolved).

## Test harness (recreate in 5 commands)
%TEMP%\aert: git init; drivers/pci/controller/cadence/{pci-sky1.c,.h} = copies of refs/6.6-*;
commit; `git apply --check -v ..\..\..\..\Projects\MS-R1\pcie\aer-port\4016-6.6.10-attempt.patch`.
Iterate on the generated patch until check CLEAN, then ALSO eyeball that all 6 fix components
landed: clear_local_aer(), spurious-guard in aer_irq_handler, guard init in probe, stop in
remove/disable_irq, Root Error Command offset bugfix, NULL guards (+ rate-limited logging).

## Deployment reality (unchanged from original plan)
Host-bridge driver cannot rmmod with live root ports → this rides the NEXT kernel build/deploy
(EntropyGenerator/linux-sky1 or self-built). Blind-board safety: GRUB menu auto-fallback to
previous entry (jbuck2005/orangepi6 sky1-grubenv pattern). Rollback = stock .ko/package.
