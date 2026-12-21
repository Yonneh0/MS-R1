# PATCH-AUDIT-06 — docs: close graph-captured spec-rounds candidate with measured A/B

Patch: `series/0006-...patch` (From d407e812f). Docs-only (+23/-8).

## Verdict: RELEASE-READY

- Closes the previously "largest remaining win" candidate (graph-captured speculative rounds) with a
  controlled A/B: `GGML_CUDA_DISABLE_GRAPHS=1` 94.3/95.0 t/s vs graphs-on 97.4/97.5 t/s → ~3% value,
  already captured upstream on this hardware (V100 sm_70 passes the arch gate). Evidence quality good
  (same 256-gen greedy probe, 2 runs each, same server state; live-capture counters quoted).
- Bounds the remaining fuse-draft+verify idea at <1% (one launch overhead per ~20 ms round) and closes
  it as not worth it. Sound reasoning.
- Renumbers §7.4 → §7.5 and updates the cross-reference in §9.4 consistently.
- Nit (non-blocking): cites `ggml-cuda.cu:3539` and `:3659` by line number — these drift across upstream
  syncs; prefer function names or re-verify at each rebase.
- No code impact. Shares the doc with 0003; stale §1/§9 base tracked under PATCH-AUDIT-03.