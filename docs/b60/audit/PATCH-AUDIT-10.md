# PATCH-AUDIT-10 — upstream PR #35122 "sycl: remove the buffer reset hook" — cherry-pick assessment

Date: 2026-12-19 · Author: impl4 (git/integration) · Trigger: operator scope-addition, prioritized check.

## What the PR is
- ggml-org/llama.cpp PR **#35122**, opened 2026-12-18T17:15Z, status **OPEN** (not merged).
- Head commit (fetched read-only as `pr-35122` in `~/llama-work`): `d300b5630` "sycl : remove the buffer reset hook".
- Diff: **1 file, +3/−17** — `ggml/src/ggml-sycl/ggml-sycl.cpp` only. Removes the `ggml_vbuffer_has_reset()`-driven pool-generation bump on buffer allocation (hunks at `@@ -1266,22 +1266,6 @@` in `ggml_backend_sycl_buffer_memset_tensor` and `@@ -1293,7 +1277,9 @@` in `ggml_backend_sycl_buffer_interface`).
- Mechanism per PR: since #34202 ("llama : share the compute buffers of a draft context with its target"), the reset hook bumps the memory pool generation on every alloc, **invalidating captured graphs between target/draft contexts** → graph recapture thrash in speculative decoding.
- Claimed measured effect (B70 + Qwen4-35B-A3B + MTP): **+9.4% spec-decode tok/s, −7% ms/step**.

## Our exposure (verified on R9, not assumed)
1. Bug is LIVE in our base: `3740a6b60` history contains `d316259b1` "(#34202) llama : share the compute buffers of a draft context with its target", and `git grep ggml_vbuffer_has_reset 3740a6b60` → 2 hits in `ggml/src/ggml-alloc.c`. Our prod (`feat/review-hardening` @ old base) and the rebased stack both carry the hook.
2. NOT fixed in the sync gap: `git log 3740a6b60..origin/master | grep -icE 'reset|vbuffer'` → **0** of the 16 upstream commits touch this. The M2 rebase does NOT acquire it free.
3. Directly hits our path: prod runs DFlash2 adaptive + suffix graft spec-decode (context switching target↔drafter every round) — exactly the shape the PR describes.

## Conflict risk with our stack: NONE measured
- `git apply --check` of the PR patch onto rebased `feat/b60-eff` (79513e8fb base): **APPLIES CLEAN**.
- PR hunks sit at ggml-sycl.cpp:1266/1293 (buffer interface); our T6b graph-capture change is at ~L7406. Disjoint regions, disjoint concerns.
- auditor3 was asked (via lead) to verify overlap independently.

## Verdict
**TOP cherry-pick candidate** — small, surgical, measured on near-identical hardware+model, zero overlap with our 11-commit stack, addresses a live defect in our base.
**NOT cherry-picked**: PR is open upstream and policy requires lead GO before picking open PRs. `pr-35122` ref preserved in `~/llama-work` for the decision; cherry-pick would be 1 commit onto whichever branch lead designates (stack tip `feat/b60-eff`, or separate branch off `feat/review-hardening` to keep prod-lineage clean).

## Follow-ups if GO given
1. Cherry-pick + re-verify `git apply --check` on final base.
2. Perf proof needed before/after on :8124 scratch (lead coordinates GPU window; spec-decode tok/s A/B with DFlash2 adaptive+suffix, contamination detector per BRIEF).
3. If merged upstream later, drop our pick at next sync to avoid double-application.