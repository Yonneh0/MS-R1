# PATCH-AUDIT-09 — spec dflash2: graft n-gram suffix continuations onto the draft chain

Patch: `series/0009-...patch` (From e8b8d54c7; preimage blob verified against 8cd2b6b3e)
Scope: `common/arg.cpp` (+9), `common/common.h` (+1), `common/speculative.cpp` (+78). Default OFF
(`--spec-draft-suffix`).

## Verdict: NEEDS-REWORK — one memory-safety/UB defect and one stale-state defect must be fixed

## (a) Correctness

### F1 (BLOCKER — UB / OOB read): n-gram sizes 6..10 violate LLAMA_NGRAM_MAX = 4
`suffix_min = 6`, `suffix_max = 10` (speculative.cpp), but `common/ngram-cache.h` fixes
`LLAMA_NGRAM_MAX = 4` and `struct common_ngram { llama_token tokens[4]; }`. Consequences, verified
against `common/ngram-cache.cpp` at this tree:
- `common_ngram_cache_update` builds `common_ngram(&inp[start], ngram_size)`; the ctor copies only the
  first 4 tokens → **6..10-grams silently truncate to 4-gram prefixes**. The commit message's
  "suffix matches of length 6..10 over the live context" is not what executes; matching is 4-gram at
  staggered offsets.
- `common_ngram_cache_draft` builds `ngrams_cd` with `ngram_max - ngram_min + 1 = 5` entries, and
  `try_draft` indexes `draft_min_sample_size_lax[i]` / `draft_min_percent_lax[i]` for `i = 0..4` —
  those arrays have **4 elements** → out-of-bounds read on the 5th entry (UB; reads adjacent
  .rodata). Stock callers keep sizes ≤ 4, so upstream is safe; the graft breaks the invariant.
- Fix: clamp `suffix_min/suffix_max` to `[1, LLAMA_NGRAM_MAX]` (or extend `common_ngram` to hold longer
  n-grams — larger change, needs the threshold arrays extended too). Either way the doc text must match
  what executes.

### F2 (medium): stale n-gram cache across slot reuse
`sst.cache`/`cache_size` persist per slot for the life of the spec impl. 0009 has **no reset at all**:
a reused slot with a *longer* new prompt appends to the previous conversation's cache → graft can
suggest tokens from the old conversation (they verify as rejects — wasted work, and an empty-chain
fallback can be filled with irrelevant old tokens); the cache also grows unboundedly across
conversations. 0010 adds a shrink-reset only (`cache_size > inp.size()`); the replace-with-longer-prompt
hole remains. Fix: detect prefix mismatch (store a hash of the first K tokens, or the inp itself, and
rebuild when it differs).

### F3 (medium, fixed by 0010 — recorded for completeness)
0009 passes the live cache as `nc_context`, `nc_dynamic` AND `nc_static`: `part_static` (the validation
distribution) comes from the same cache → validation is self-referential and always passes the lax
thresholds. 0010 fixes this by passing empty dynamic/static caches; verified the empty-`nc_static` path
still drafts (missing static counts fall back to `count_static = 1`, neutral weighting) — the feature
keeps working after the fix.

### Minor
- Plain DFlash v1 never sets `suffix_enabled` (only the DFlash2 ctor does) → `--spec-draft-suffix` is
  silently ignored with `--spec-type draft-dflash`. Wire it or document DFlash2-only.
- `std::vector<llama_token> inp(prompt)` copies the whole prompt every draft round — O(prompt) per
  verification round; acceptable, but note it.
- Graft logic itself (empty-chain fill; extend-only-on-full-prefix-agreement; budget clamp
  `n_max - result.size()` with `n_budget <= 0` guard) is sound.

## (b) Memory safety — FAIL (F1)
OOB read of the threshold arrays (F1). No leaks/UAF found otherwise; `suffix_states.resize(n_seq)` is
safe (`common_ngram_cache` is a default-constructible unordered_map).

## (c) Dead code / leftovers — PASS
None introduced.

## (d) Style — PASS
Comment block explaining the corroboration rule is good; naming fine here (0010 introduces the awkward
`unused_*` names — see PATCH-AUDIT-10).

## (e) Documentation — PARTIAL
Commit message documents what/why and the default-off flag, but its "length 6..10" claim is inaccurate
(F1). Fix the message together with the clamp.

## (f) Upstream-PR outlook
Not PR-ready as-is: F1 is exactly the kind of invariant violation a reviewer will catch. With the clamp
(or a properly extended common_ngram) + F2 reset + honest doc text, it becomes a reasonable feature PR.

## Required fixes before release
1. Clamp suffix n-gram sizes to `LLAMA_NGRAM_MAX` (or extend the structure + threshold arrays) — F1.
2. Reset/rebuild the graft cache on prompt-prefix mismatch — F2.
3. Correct the commit-message/doc wording to match executed behavior.