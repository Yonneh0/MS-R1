# CANARY PROTOCOL (2026-12-19 00:30 EST; lane protocol, agent-authored — no record)

MiniCPM5 GGUFs copied from X1 D:\models to R9 ~/models/MiniCPM5/ :
- MiniCPM5-15B-A2.5B-Q4_K_M.gguf   <- PRIMARY canary: MoE (A2.5B active) -> exercises mul_mat_id / device-sched / graphs / spec paths
- MiniCPM5-15B-A2.5B-DSpark.gguf   <- drafter for fast spec-decode canaries
- MiniCPM5-2B-Q4_K_M.gguf          <- fast smoke (load, toolchain, env flags)
- MiniCPM5-1B-Q4_K_M.gguf          <- instant smoke

RULES:
1. All iterative A/B (patches, env knobs, graph gates) runs on canaries FIRST. Qwen4-35B runs ONLY as capstone/validation of a canary-won result.
2. Canary runs may use SYCL0 single-card + small ctx (e.g. -c 32768) for speed; graphs/env/policy verdicts are largely ctx/model-independent — validate transferability once per lever at capstone.
3. Standard canary bench (single card, prod-equivalent binary except the tested delta):
   llama-bench -m ~/models/MiniCPM5/MiniCPM5-15B-A2.5B-Q4_K_M.gguf --device SYCL0 -ngl 99 -fa on -b 2048 -ub 2048 -p 2048,8192 -n 128 -r 2   (pp + tg)
   Server variant: :8124, -c 32768 -np 1, same binary/env delta, 12K cold probe via b60eff/probe.py pattern (port-ized), [perf] log parse.
4. Verdicts recorded in REPORT.md table rows stamped "canary"; capstone rows stamp "Qwen4".
5. Correctness canary: greedy temp0 seed42 on ~/p_code.txt head-700 — text-IDENTICAL expected for policy-neutral changes (graphs on, sync removal); divergence = operand change -> escalate to quality eval (ppl+needle), same decision tree as F16.
6. Kill scratch ONLY via ~/k8124.sh. Canary servers are small — two may coexist only with an explicit note in the run registry (default one server at a time).

BASELINES (fill in as measured):
| canary | binary | flags/env | pp2048 | pp8192 | tg128 | server 12K prefill | greedy |
|---|---|---|---|---|---|---|---|
| 15B-A2.5B | build-f16 (no T6b) | SYCL0 -c 32768 | — | cold 17958 tok = **1114.4 t/s** | 65.4 (server) | — | NEEDLE_OK@20K |
| (S1C greedy: f16 first-diff char109 vs f32; dyn-env char1293; none identical; ppl+S2C pending) | | | | | | | |

Capstone baselines for reference (ub2048 prod, Qwen4): 30K prefill 597.7 t/s / 128K prefill 448.6 t/s / needle OK @32K+128K (2026-12-19 05:35 UTC).
