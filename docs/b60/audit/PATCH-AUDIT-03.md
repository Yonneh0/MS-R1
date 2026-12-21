# PATCH-AUDIT-03 — docs: UM780 backport proof record

Patch: `series/0003-docs-UM780-backport-proof-record-environment-method-.patch` (From 603107556; creates `docs/um780-backports.md` + 2 bench scripts, +429 lines)

## Verdict: NEEDS-REWORK (documentation accuracy — the record describes a different tree than the one it ships in)

## Findings

### F1 (major): §1 branch layout and §9.6 base commit do not match the shipped series
The doc states: work sits on upstream master `a105b1924` (#33702), with branches
`dflash2-qwen4 @ a64a7caf7`, `feat/perf-telemetry @ 2a22c587c`, `feat/adaptive-spec-width @ 17d09d8a0`.
Verified against the mirror:
- The actual series base is upstream **`3740a6b60`** ("tests: fix CI … #35125"), not `a105b1924`.
- The series' own commits are `cb19d2d35 / ad404400a / 603107556 / …` — the hashes cited in §1 are **not ancestors** of the series tip (`a64a7caf7` is not an ancestor of `cb19d2d35`; verified via `git merge-base --is-ancestor`, exit 1).
- `docs-um780` (the currently checked-out branch) is the old lineage that still carries those hashes plus an extra commit `8c0c0a61a` ("convert dflash: run the target vocab handler on a typed instance", conversion/qwen.py) that is **not** in the 10-patch series.
A reviewer diffing doc-vs-tree will find the document describes a tree that is not the one being shipped.

### F2 (major): §2 reproduction story is broken for the shipped tree
§2 says the DFlash2 drafter was "converted with this tree's `convert` scripts — see commits `ec6b4ca5a`, `263d5a192`, `243040a2f`". Those Qwen4-DFlash2 conversion commits are **not in the series lineage** (verified: `ec6b4ca5a` is not an ancestor of `edfdc4ac5`; `conversion/` at the series tip contains only `qwen4exp.py`). Someone reproducing from the shipped stack cannot convert the drafter as documented.

### F3 (minor): bench scripts are clean but rough
`deep_probe2.py` / `qwen4_verify.py`: localhost:8080 only, no secrets, no destructive ops. Rough edges: `words = text.split( " ")` (stray space), no error handling around `urlopen` (acceptable for bench tools), metrics parsing assumes `llamacpp:spec_decode_num_*` names exist (they do upstream).

### F4 (minor): internal references
UM780 hostname, `switch.sh`, `q4kv.service`, "seppia" — fine for an internal proof record; would need scrubbing for any public/upstream destination.

## What is good (keep)
Unusually strong record otherwise: exact environment/build/service lines, measured tables with dates, methodology (§5), negative results (§7), reproduction (§8), references (§9). The honesty in 0004's correction of the overhead claim builds on this doc.

## Required fixes
1. Update §1 + §9.6 to the actual base (`3740a6b60`) and actual commit hashes, **or** add an explicit "rebased onto 3740a6b60; original proof performed on a105b1924 + dflash2-qwen4" note so the hashes are labeled historical.
2. Fix §2's conversion-commit references (carry the dflash2-qwen4 conversion commits into the series lineage, or point at the branch that has them, or state the drafter GGUF is a build artifact not reproducible from this tree).
3. Decide with lead/impl4 whether `8c0c0a61a` (qwen.py vocab-handler fix) belongs in the series — it exists only on docs-um780.