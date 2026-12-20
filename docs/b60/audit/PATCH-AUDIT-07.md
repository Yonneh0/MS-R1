# PATCH-AUDIT-07 — docs: close KV-lowbit, ngram-drafter, and sm_70 tuning-surface candidates

Patch: `series/0007-...patch` (From 4068b226f). Docs-only (+39/-9).

## Verdict: RELEASE-READY

- §7.1 (q4_0 KV): strengthens the negative result with short-context numbers (69.3/70.5/71.3 vs
  97.4/97.5/96.9) and source-level evidence that the low-bit path is fused, not naive
  (`fattn-common.cuh:953/:977`); closes the SealKV-style idea with a concrete reason (ALU-bound 4-bit
  unpack on sm_70). Good.
- §7.4: adds an A/B for `GGML_CUDA_GRAPH_OPT=1` (no effect; remains off) — closes the loop opened in 0006.
- §7.5 (new): measures and rejects suffix/ngram self-speculative drafters (ngram-cache alone 58.9/51.5
  t/s; stacked with DFlash2 78.5/58.2 vs 97 for DFlash2 alone). Honestly notes the stacked-regression
  root cause was not investigated because the recommendation is unchanged — acceptable, but if this
  section is ever used to justify dropping stacking permanently, re-measure first.
- §7.6 (new): sm_70 tuning-surface inventory, closes the assessment at "<1% headroom, architectural".
  Reasonable and evidence-linked.
- Nits (non-blocking): file:line refs (`fattn.cu:306`) drift across syncs; "The tree ships 13
  speculative types" — count not independently verified by this audit; renumbering §7.5→§7.7 and the
  §9.4 cross-reference are consistent.
- No code impact. Stale §1/§9 base tracked under PATCH-AUDIT-03.