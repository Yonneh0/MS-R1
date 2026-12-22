# `docs/llama-cpp/` — what belongs here

llama.cpp performance work on R1. **Benchmark target is MiniCPM5-1B only** — Qwen4/35B serving
benchmarking is withdrawn (see [`../POST-REFLASH-LEDGER.md`](../POST-REFLASH-LEDGER.md) and
[`../../bench/README.md`](../../bench/README.md)).

| File | What it is |
|---|---|
| [`bench-minicpm5-1b.md`](bench-minicpm5-1b.md) | ★ **Canonical record** — every MiniCPM5-1B bench row with provenance + the "not measured yet" list. |
| [`gap-analysis.md`](gap-analysis.md) | Historical Qwen4-35B ledger (numbers preserved as anchored fact, not a plan). |
| [`strata-portability.md`](strata-portability.md) | Strata backport portability + the 2026-12-21 A/B (null result). |
| [`upstream-delta-2026-12.md`](upstream-delta-2026-12.md) | Upstream delta / flag audit. |
| [`spec-decode-reference.md`](spec-decode-reference.md) | Speculative-decode reference. |

Bench policy (`bq` wrapper, citability rules): [`../../bench/README.md`](../../bench/README.md).
