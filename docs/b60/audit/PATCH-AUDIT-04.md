# PATCH-AUDIT-04 — docs: ground static-baseline cells; correct telemetry-overhead claim

Patch: `series/0004-...patch` (From 984c2c9e3). Docs-only (`docs/um780-backports.md`, +35/-17).

## Verdict: RELEASE-READY

- Replaces extrapolated static-baseline cells (n3/n7) with same-day measured values and adds the code
  domain row; adds an explicit trade statement (gives up ~10% of static-n7 math peak to erase the
  static-n7 prose collapse 78.0 → 103.5 t/s). Consistent with §6.3 data.
- **Retracts** the earlier "Verified zero overhead" claim to the honest formulation: structurally zero
  (emitted inside `print_timings()` after generation; nothing added to the decode hot path), with the
  caveat "(No isolated A/B was run; the structural argument is the guarantee.)" — exactly the kind of
  correction an audit wants; do not "restore" the old claim.
- Adds methodology caveats: ±15% run-to-run spread on the code domain; §6.1 sweep predates the two
  backport commits (flag-off behavior identical).
- No code, no build impact. Shares the document with 0003–0007; the stale §1/§9 base-commit problem is
  tracked under PATCH-AUDIT-03 and is not reproduced here.