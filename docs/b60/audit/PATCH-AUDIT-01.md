# PATCH-AUDIT-01 — server: one-line per-request perf summary

Patch: `series/0001-server-add-one-line-per-request-perf-summary.patch` (From cb19d2d35, series base = upstream 3740a6b60)
Scope: `tools/server/server-context.cpp`, +22 lines inside `print_timings()`/slot log block.

## Verdict: RELEASE-READY (two cosmetic nits)

## (a) Correctness — PASS
- Division guarded: `spec_part` only built when `stats.n_draft_verif_steps > 0`; no div-by-zero.
- Format specifiers match arg types: `%llu` with explicit `(unsigned long long)` casts; `%.1f` for `n_prompt_tps()`/`n_gen_tps()` doubles; `total=%.1f ms` = `t_prompt_total + t_gen_total`.
- Empty `spec_part` degrades cleanly (`... decode=90.0 t/s | total=...`).
- Emitted after generation completes (inside the existing per-request log block) — nothing added to the decode hot path; docs patch 0004 independently argues structural zero overhead.
- `SLT_INF(*this, ...)` matches the file's existing slot-logging idiom.

## (b) Memory safety — PASS
No allocations, no lifetime changes; `std::string spec_part` is local and scoped.

## (c) Dead code / debug leftovers — PASS
None. (No stray prints; the line itself is the feature.)

## (d) Style — PASS with nit
- Nit 1: comment `// one-line per-request summary, seppia [seppia:perf] style (backport target: UM780)` leaks internal stack names ("seppia") and machine codename into source. Fine for the internal fork; scrub before any upstream PR.
- Nit 2: block wrapped in bare `{ ... }` — consistent enough with surrounding code; acceptable.

## (e) Documentation — thin but covered
Commit message is one line; the patch body has no what/why/verification. Companion docs patch 0003 §3 carries the full record (verbatim output samples, zero-overhead argument). Acceptable **only if 0003 ships in the same series** — it does.

## (f) Upstream-PR outlook
Logic would survive review; the two nits above are the only blockers, both trivial.

## Required fixes before release
None. Recommended (non-blocking): reword the comment to drop "seppia"/"UM780" if this tree is ever published.