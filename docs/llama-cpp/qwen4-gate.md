> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# QWEN4-GATE — Qwen4-35B-A3B first-serving gate (MS-R1)

**Purpose.** One-shot acceptance gate for the first CPU-serving trial of
Qwen4-35B-A3B (UD-IQ4_XS GGUF, 2 shards, ~32 GB staged) on the MS-R1 board
CPU-only, b-class builds; KleidiAI is compile-time only — see correction
below). Runs on-board from
`/root/b60`; all model/binary locations are discovered or env-overridden —
nothing hardcoded.

**Calibration facts (measured 2026-12-19, supersedes desk prediction).**
STREAM big8 44.2 GB/s · canary MiniCPM5-2B pp512 83.2 / tg 20.9 ·
**35B measured baseline: tg128 11.31 / pp512 37.23 (median 37.26) / pp2048 33.69 @ k0t8** —
the desk band "12–19 / 40–60" was optimistic; a run AT the measured baseline is healthy
(tolerate ≥ −20%; investigate below −20%). **KleidiAI CLOSED:** the `GGML_CPU_KLEIDIAI=0/1`
env switch is a measured NO-OP on our builds (±1%; the flag is baked at compile time — the
patch-0003 "+9%/−7%" figures were the patch author's claim, never reproduced; community
corroborates regression-or-noise on big.LITTLE with 128-bit-SVE cores). Any KleidiA/B must
be **build-vs-build** (b1 vs b2 binaries), and the completed matrix already showed ≈no-op.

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
| `bench` | `llama-bench -ngl 0 -p 512,2048 -n 128` at `-t 8` and `-t 12`, 3 draws each (the canonical driver KILLS the KLEIDIAI env legs and the t12 leg — single k0t8 arm, fast pass/fail; see Files + KleidiAI note); prints median table | `GATE:bench_verdict=PASS/FAIL` (+ `bench_tg`, `bench_pp512`); healthy = tg128 ≥ 6 / pp512 ≥ 25 — the GO thresholds `gate-qwen4.sh` enforces (Decision table below; the −20%-of-baseline pair ~9/~30 is NOT what the script binds); **t12 decode collapse (−42%) is EXPECTED on big.LITTLE — never serve past big-core count** |
| `soak` | `taskset -c 0,1,6-11 llama-server -ngl 0 -t 8 -c 32768 -b 2048 -ub 512 -fa on` in background; 10-min sampler → `/root/b60/gate-temp.log` every 5 s; then ~32K needle via `POST /completion` | `GATE:soak_server/temp/ram/swap/needle=PASS`, `NEEDLE_OK`; loud `!!! ERROR` + abort on gate trip |
| `report` | tails `gate-report.txt` + latest verdict per gate + last temp samples | summary table |

Artifacts: `gate-report.txt`, `gate-temp.log`, `gate-logs/` (bench + check
logs, server log, needle response), `gate-needle/` — all under `/root/b60`.

## Decision table
| measured (canonical k0t8 arm, medians; KLEIDIAI env legs killed in the canonical driver — see KleidiAI note) | verdict |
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

## KleidiAI note (corrected 2026-12-19 — was the gate's central false mechanism)
The `GGML_CPU_KLEIDIAI` env does NOT flip anything post-build (measured ±1% across the
t8/t12 matrix; upstream feature-detection likewise compiled zero kai kernels in the
community repro #26630). The original "+9% prefill / −7% decode" attribution is retired.
KleidiAI is a CLOSED lever for this board: 128-bit SVE VL excludes its SVE path (gated to
256-bit), its kernel set skips IQ types, and both community big.LITTLE reports regress.
The gate's verdict therefore rests on the SINGLE canonical binary arm (k0t8) + soak + needle;
if a future build genuinely toggles KleidiAI at compile time, re-open as a b-vs-b A/B.

## Kill criteria (recap)
tg < 2 → NO-GO · tg 2–5 → batch-only · tensor-check fail / garbled output →
NO-GO · swap active → abort · thermal > 75 °C → abort · MemAvailable < 4 GiB
under load → abort.

## Files
`gate-qwen4.sh` (driver — **canonical copy: `bench/gate-qwen4.sh`**, the eb68d48 rewrite implementing this doc's k0t8-only decision table; the `serve/gate-qwen4.sh` copy is the superseded pre-rewrite driver, still carrying the killed KLEIDIAI env legs) · `gen-needle.sh` (needle harness generator) ·
`gate-needle.txt` (needle protocol) · this file.
