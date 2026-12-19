# QWEN4-GATE — Qwen4-35B-A3B first-serving gate (MS-R1)

**Purpose.** One-shot acceptance gate for the first CPU-serving trial of
Qwen4-35B-A3B (UD-IQ4_XS GGUF, 2 shards, ~32 GB staged) on the MS-R1 board
(CIX CP8180 Sky1, aarch64, 62 GiB LPDDR5-6400, Debian 12, llama.cpp
CPU-only, BUILD_KLEIDIAI runtime-switch build). Runs on-board from
`/root/b60`; all model/binary locations are discovered or env-overridden —
nothing hardcoded.

**Calibration facts.** STREAM big8 44.2 GB/s · canary MiniCPM5-2B pp512 83.2 /
tg 20.9 · predicted 35B: tg 12–19 t/s, pp512 40–60 · KleidiAI: prefill +9%,
decode −7% (patch 0003; `GGML_CPU_KLEIDIAI=0` opts out, unset/1 = on).

## Prerequisites
- BUILD_KLEIDIAI binaries (`llama-cli`, `llama-bench`, `llama-server`) on the
  board; auto-discovered under `/root/b60` (incl. `BUILD_KLEIDIAI*`,
  `build*`, `llama.cpp*` layouts) or pinned via `GATE_BIN_DIR` /
  `GATE_LLAMA_CLI|GATE_LLAMA_BENCH|GATE_LLAMA_SERVER`.
- Model staged: `*-00001-of-00002.gguf` + shard 2 under `/root/b60/models`
  (override `GATE_MODEL_DIR`).
- Tools: bash, curl, taskset, sha256sum, awk, sort. No swap activity at start.
- Copy this dir to the board (`/root/b60/serve/`) and `chmod +x *.sh`
  (or run via `bash`). All files are LF.

## One-command usage
```
cd /root/b60/serve && bash gate-qwen4.sh check && bash gate-qwen4.sh bench && bash gate-qwen4.sh soak && bash gate-qwen4.sh report
```
Each stage exits non-zero when a gate fails, so `&&` stops at the first
failure. `--dry-run` on any stage prints the commands without executing.

| stage | does | expected output |
|---|---|---|
| `check` | discovers model, prints shard sizes + sha256 of shard 1, loads model with `llama-cli -p "Reply with OK" --check-tensors -t 8` under `GGML_CPU_KLEIDIAI=0` and `=1` | `GATE:model_found=PASS`, `GATE:model_shards=PASS`, sha256 line, `GATE:tensor_check_kleidi0=PASS`, `GATE:tensor_check_kleidi1=PASS` |
| `bench` | `llama-bench -ngl 0 -p 512,2048 -n 128` at `-t 8` and `-t 12`, KLEIDIAI 0/1, 3 draws each; prints median table | `GATE:bench_verdict=PASS/FAIL` (+ `bench_tg`, `bench_pp512`); medians in the 12–19 / 40–60 range if healthy |
| `soak` | `taskset -c 0,1,6-11 llama-server -ngl 0 -t 8 -c 32768 -b 2048 -ub 512 -fa on` in background; 10-min sampler → `/root/b60/gate-temp.log` every 5 s; then ~32K needle via `POST /completion` | `GATE:soak_server/temp/ram/swap/needle=PASS`, `NEEDLE_OK`; loud `!!! ERROR` + abort on gate trip |
| `report` | tails `gate-report.txt` + latest verdict per gate + last temp samples | summary table |

Artifacts: `gate-report.txt`, `gate-temp.log`, `gate-logs/` (bench + check
logs, server log, needle response), `gate-needle/` — all under `/root/b60`.

## Decision table
| measured (best t=8 arm, medians) | verdict |
|---|---|
| tg128 < 2 t/s | **NO-GO** |
| 2 ≤ tg128 < 6 t/s | **BATCH-ONLY** (offline batch OK, not interactive) |
| tg128 ≥ 6 t/s and pp512 ≥ 25 t/s | **GO** |
| tg128 ≥ 6 t/s but pp512 < 25 t/s | BATCH-ONLY |
| tensor-check fail or garbled reply (either KLEIDIAI arm) | **NO-GO** |
| `NEEDLE_CORRUPT` | **NO-GO** (corruption suspect) |
| swap active / MemAvailable < 4 GiB / any zone > 75 °C during soak | **ABORT** — treat as NO-GO until retested |

Thresholds overridable: `GATE_TG_NOGO=2`, `GATE_TG_BATCH=6`,
`GATE_PP512_GO=25`, `GATE_TEMP_MAX=75000` (m°C), `GATE_MEM_MIN_KB=4194304`.
Bench duration is substantial (12 runs incl. pp2048 ×3 draws) — plan for it.

## KleidiAI decode-penalty note
KleidiAI pre-packs weights: **+9% prefill, −7% decode** on this board (M=1
GEMV dislikes the pre-packed layout; patch 0003 runtime switch). The gate
A/Bs both arms everywhere via `GGML_CPU_KLEIDIAI=0/1`; the bench verdict uses
the better tg128 arm at t=8. Soak defaults to `GATE_SOAK_KLEIDIAI=0`
(decode-serving regime, matches desk guidance); if bench shows the K=1 arm
winning tg, re-run soak with `GATE_SOAK_KLEIDIAI=1`.

## Kill criteria (recap)
tg < 2 → NO-GO · tg 2–5 → batch-only · tensor-check fail / garbled output →
NO-GO · swap active → abort · thermal > 75 °C → abort · MemAvailable < 4 GiB
under load → abort.

## Files
`gate-qwen4.sh` (driver) · `gen-needle.sh` (needle harness generator) ·
`gate-needle.txt` (needle protocol) · this file.