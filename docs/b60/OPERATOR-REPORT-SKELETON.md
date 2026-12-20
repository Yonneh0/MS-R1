# OPERATOR REPORT — SKELETON (B60 llama.cpp efficiency campaign)

Fill each `▢` slot from the stamped results. Rule (BRIEF): every number carries command + conditions;
canary rows stamped "canary", capstone rows stamped "Qwen4". No fabricated numbers — leave a slot
empty rather than guessing.

---

## 0. Headline (fill last)

- Prod Qwen4-35B-A3B (2×B60, SYCL, DFlash2 spec): prefill **▢ t/s @30K** / **▢ t/s @128K**
  (campaign start: 377 / ~234-300 interp; ub2048 ship: 597.7 / 448.6).
- Deployed config: **▢ (binary tree + build dir + env lines)**. Rollback state: **▢**.
- Quality gate: **▢ PASS/FAIL** (greedy ▢, needle ▢, ppl ▢). CAT errors: **▢** (baseline 0).
- One-line mechanism story: **▢**

## 1. W1 — canary matrix (MiniCPM5, impl6) — slots

| Item | Result | Source |
|---|---|---|
| S1C canary greedy (3 cfgs × code prompt, temp0 seed42 -n128) | f32 vs f16 vs dynF16: ▢ diff-lines / first-diff token | ~/b60eff/f16probe/s1c_* |
| S2C 9-rung env ladder (canary) | rungs r1-r9: ▢ (which rung first diverges / NaN) | s2c_results.txt |
| S3C ppl (canary, 64KB slice) | f32 ▢ / f16 ▢ / dyn ▢ (Δ% vs f32) | s3c_results.txt |
| S4C needle canary (build-f16 server, depth 20000) | ▢ OK/MISS + perf row | s4c_results.txt |
| Canary baselines for CANARY-PROTOCOL.md table | pp2048 ▢ / pp8192 ▢ / tg128 ▢ / 12K ▢ / greedy ▢ | |
| Verdict shape (AUDIT-11 §8) | A / B / C / D: ▢ | |

## 2. W2 — T6a + #35122 (impl7 + impl6) — slots

| Item | Result | Source |
|---|---|---|
| T6a correctness gate (test A: stock F32 vs F32+MMID_SCHED=5, 3 prompts) | divergence: ▢ (datum, not pass/fail; shape class ▢) | T6a-IMPL.md §5 |
| T6a graph engagement (test B: ENABLE_GRAPH=1 + bit) | "enabling SYCL graphs" ▢; declined cgraphs ▢ (was 46) | |
| T6a perf A/B (test C: pp512/pp2048/server pp12K, 3 variants) | stock ▢ / +bit+graphs ▢ / +bit-nograph ▢ | |
| #35122 A/B (spec tok/s, :8124, graphs ON) | baseline ▢ vs 35122 ▢ (Δ% ▢; external ref +9.41%) | |
| T6a test D (test-backend-ops MUL_MAT_ID with bit) | ▢ | |
| REPEAT-anomaly follow-up (T6a-IMPL §8 optional) | REPEAT us/node under bit: ▢ (was 162 ms pp) | |

## 3. W3 — capstone (Qwen4, THIS runbook) — slots

| Item | Result | Source |
|---|---|---|
| Deployed combo (matrix row C▢) | binary ▢ + env ▢ | CAPSTONE-RUNBOOK §3 |
| G1 health / np1 / 393216 | ▢ | journalctl |
| G2 greedy vs reference (3 prompts) | diff-lines ▢/▢/▢; shape ▢ (N: must be 0 / Q: classify) | capstone_grep |
| G3 needle 32K / 128K | ▢ / ▢ (walls ▢ / ▢ s; baseline 52.6 / 270.7) | prod_check.out |
| G4 128K cold prefill row | ▢ t/s (baseline 448.6); 30K ▢ (baseline 597.7); spec acc ▢ | journalctl [perf] |
| G5 ppl spot (Q configs) | ▢ vs f32 ref (Δ% ▢; pass ≤ ~1%) | llama-perplexity |
| G6 CAT | before ▢ / after ▢ (delta must be 0) | dmesg |
| Ship decision | ▢ (ship / no-ship / approximate-fast-mode) + AUDIT-11 §8 shape | |
| Rollback executed? | ▢ (if yes: reason ▢, restored at ▢) | |

## 4. Levers queue outcomes (CAPSTONE-RUNBOOK Appendix A)

| Lever | Outcome | Decision applied |
|---|---|---|
| A1 LIGHTNING_INDEXER @150K | ▢ | adopt/close ▢ |
| A2 GLU_MAX_COLS | CLOSED (source) | — |
| A3 ASYNC_MEM_OP confirm | ▢ | — |
| A4 PEER_MAX_BATCH | CLOSED (inert) | — |
| A5 -ctk/-ctv q8_0 | canary ▢ → capstone ▢ | ship/no-ship ▢ |
| A6 spec-n-max ladder (DSpark) | optimum ▢; Qwen4 re-run ▢ | adopt ▢ |
| A7 moe-cache flags | documented (emergency only) | — |
| A8 FA variants | folded into s2c rung 8 | ▢ |
| A9 -b 4096 isolation | ▢ | close ▢ |
| A10 AOT bmg | closed (known negative) | — |

## 5. Carry-forward / upstream

- Upstream PR material: ▢ (T6b per-device graphs; SYCL top_k_rows pairing #33487; F16 accuracy issue).
- Open web check (RANKED-BURN-DOWN §6.5): ▢ assigned to ▢.
- Next campaign axes: ▢ (long-ctx decode collapse; spec-acceptance variance 53.7-111.7; MXFP4-expert
  quant candidate per RESEARCH W3).

---
*Skeleton authored by auditor6, 2026-12-19. Baselines it references: REPORT.md §13, CANARY-PROTOCOL.md
footer, ~/b60eff/prod_check.out, ~/b60eff/f16_greedy_summary.txt.*