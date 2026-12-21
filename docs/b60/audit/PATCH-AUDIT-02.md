# PATCH-AUDIT-02 — spec dflash2: adaptive draft width from acceptance EMA

Patch: `series/0002-spec-dflash2-adaptive-draft-width-from-acceptance-EM.patch` (From ad404400a; preimage blobs verified against cb19d2d35)
Scope: `common/arg.cpp` (+9), `common/common.h` (+2), `common/speculative.cpp` (+34/-1).

## Verdict: RELEASE-READY (two minor nits; one fixed downstream by 0010)

## (a) Correctness — PASS
- EMA init sentinel `-1.0`; `note_acceptance` seeds on first observation, then `0.75*ema + 0.25*v`. Sound.
- `adaptive_n_draft`: cold start returns static `n_max` (optimistic, documented); target `floor(ema + 1.5)` clamped to `[max(n_min,1), n_max]`. Bounds safe: `lo <= n_max` assumed by caller (n_min <= n_max is an existing invariant); `std::min(std::max(target, lo), n_max)` cannot go negative or exceed n_max.
- `n_block_tokens = n_draft + 1` keeps the +1 anchor token; per-seq block sizes already supported by the batch builder (stated in docs 0003 §4).
- `note_acceptance` is called from the generic `common_speculative_accept()` for every impl, but early-returns unless `adaptive` — only DFlash2 sets it. No effect on eagle3/ngram/etc.
- Known limitation (fixed in 0010): single shared EMA let one slot steer all slots' widths with `--parallel > 1`. 0010 makes it per-seq. Ship 0010 with this patch.
- Thread model: EMA mutated on the accept path without synchronization. Same exposure as neighboring counters (`n_acc_tokens` etc.); acceptable under the existing per-slot threading, but worth a comment.

## (b) Memory safety — PASS
No allocations per call; no lifetime changes. (0010 adds a per-seq `std::vector<double>` with resize-on-demand and bounds-checked read.)

## (c) Dead code / leftovers — PASS
No new TODOs. The pre-existing `// TODO: track performance of most recent calls` directly above is upstream's, not introduced here.

## (d) Style — PASS
Flag plumbing (`add_opt` + `set_spec().set_examples(...).set_env(...)`, `--no-` twin, help via `string_format` with current state) matches surrounding arg.cpp idiom exactly. `SPC_INF` logging matches dflash2 init style.

## (e) Documentation — PASS
Commit message states what/why/how-verified with measured numbers (math/prose/essay + quality gates). One inaccuracy: message and the `SPC_INF` banner say `round(ema + 1)` / "clamp(round(accepted_ema + 1), ...)" but the code computes `(int32_t)(ema + 1.5)` = `round(ema) + 1` for typical values. Behavior is fine; the text should say `floor(ema + 1.5)` or the code should be `+ 1.0` with an explicit round. Minor.

## (f) Upstream-PR outlook
Would survive review after: (1) fixing the log/message wording, (2) folding in 0010's per-seq EMA (otherwise a reviewer will spot the parallel-slot contamination immediately).

## Required fixes before release
None blocking (ship with 0010). Recommended: align the banner text with `floor(ema + 1.5)`.