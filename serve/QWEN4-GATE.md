# QWEN4-GATE — first-trial gate for Qwen4-35B-A3B serving on MS-R1 (CPU-only)

**Purpose:** one scripted measurement pass that converts "GO-WITH-CONDITIONS" (README row 14) into
a measured GO / batch-only / NO-GO, with thermal + RAM + corruption gates enforced by the script,
not by optimism. Board: 62 GiB RAM, big8 = CPU 0,1,6-11, LPDDR5-6400 (44.2 GB/s STREAM big8).

**Prerequisites:** models staged at `/root/b60/models` (`*-00001-of-00002.gguf`, ~32 GB pair),
KleidiAI-enabled llama.cpp build under `/root/b60` (binary autodetect, override `LLAMA_BIN=...`),
board otherwise idle, fan normal is fine (soak peaked 49 °C at full BW load).

## Usage (on the board)

```bash
bash gate-qwen4.sh check    # model sizes + sha256 + tensor-check + tiny generate, KLEIDIAI 0 and 1
bash gate-qwen4.sh bench    # llama-bench -p 512,2048 -n 128 × -t 8/12 × KLEIDIAI 0/1, 3 draws, medians
bash gate-qwen4.sh soak     # server @32K ctx big8 + 10-min temp/RAM sampler (auto-abort) + 32K needle
bash gate-qwen4.sh report   # structured summary of everything gathered so far
# any subcommand + --dry-run prints commands without executing
```

## Expected outputs (canary-anchored predictions)

decode **tg 12–19 t/s** · prefill **pp512 40–60 t/s** · KleidiAI: prefill **+9 %** / decode **−7 %** →
the bench subcommand A/Bs it; ship whichever wins per workload.

## Decision table (median tg at best config)

| median tg | verdict | action |
|---|---|---|
| ≥ 5 | **GO** — interactive-class | deploy; keep F16 KV, big8; KLEIDIAI per A/B winner |
| 2–5 | **BATCH-ONLY** | usable for offline gen, not chat; consider cache/offload tricks |
| < 2 | **NO-GO** | stop; revisit only with vendor kernel/firmware changes |

## Hard gates (script auto-FAILs, prints `GATE:<name>=FAIL`)

| gate | trigger |
|---|---|
| `GATE:load` | `--check-tensors` fail or garbled tiny generate |
| `GATE:thermal` | any thermal_zone > 75 000 m°C during soak |
| `GATE:ram` | MemAvailable < 4 GiB, or swap active under load |
| `GATE:needle` | 32 K synthetic needle answer wrong → `NEEDLE_CORRUPT` (STOP: memory-path suspect) |
| `GATE:kleidi_cliff` | KLEIDIAI=1 decode ≫ slower than 0 (kernel-miss) → note; ship `GGML_CPU_KLEIDIAI=0` |

All raw output lands in `/root/b60/gate/` (bench draws, `gate-temp.log`, needle files, `SUMMARY.txt`).
