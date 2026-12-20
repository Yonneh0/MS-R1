# R9 — Qwen4-35B-A3B on 2× Arc Pro B60 (llama.cpp SYCL) — final report 2026-12-18

## Environment (all probe-verified)
- `~/llama.cpp` @ `3740a6b60` (upstream Dec-18) + port stack: `cb19d2d35` (server per-request `[perf]` summary) + `ad404400a` (**adaptive DFlash2 draft width, acceptance EMA**) + 5 UM780 docs backports. Port 0001–0008 verified already upstream in squashed form (`#33695`/`#34791` fingerprints in-tree); not duplicated.
- Extra branches (stacked): `feat/gguf-sampling-defaults` (G, `8cd2b6b3e`) → `feat/spec-suffix-graft` (B, `e8b8d54c7`) → `feat/review-hardening` (`edfdc4ac5`). Full stack as 10 numbered patches in `series/` (base `3740a6b60`); apply order = file order.
- Build: SYCL (oneAPI 2026.3) + Vulkan, Release, `-j 24`, BUILD_RC=0 ×6 builds.
- Hardware: 2× Arc Pro B60 (Battlemage G21, xe driver, blacklist re-enabled 15:22 UTC today), 5950X, 121 GiB RAM. RTX 3090 untouched (strata's CUDA serve; `:8080` healthy throughout, one operator-authorized config trim below).

## llama-bench (quant table, 1×B60 vs 2×B60, -ngl 99 -fa 1 -b 2048 -ub 128, lazy on, PLE host)
| Quant | card(s) | pp512 | pp2048 | tg128 |
|---|---|---|---|---|
| UD-IQ4_XS | 1×B60 | 497.5 | 330.1 | 48.0 ±14.5 |
| UD-IQ4_XS | **2×B60** | 477.9 | **486.0** | 63.9 ±0.2 |
| UD-IQ3_XXS | 1×B60 | 411.8 | 343.3 | 67.8 ±0.05 |
| UD-IQ3_XXS | 2×B60 | — | 398.5 | 67.2 |
| UD-Q4_K_M | 2×B60 | 463.3 | 472.2 | 63.9 |

## Drafter matrix (IQ4_XS, 2×B60, llama-server rig `-b 512 -ub 128 -c 2048`, temp 0, warm, decode t/s)
| Arm | code | math | prose | notes (AL = acceptance length) |
|---|---|---|---|---|
| nodraft | 63.6 | 63.1 | **63.2** | |
| draft-mtp n-max 2 | **73.5** | 84.6 | 56.1 | AL 2.18/2.52/1.67 |
| DFlash2 static n-max 3 | 59.9 | 87.6 | 40.1 | AL math 3.31 |
| DFlash2 static n-max 7 | 42.4 | 84.0 | 34.1 | AL math 4.81 but draft cost dominates |
| **DFlash2 adaptive n-min 3 / n-max 7** | 63.6 | **93.7 (+49%)** | 43.0 | best DFlash2 arm on every domain |
| DFlash2 adaptive n-min 1 / n-max 7 | 59.1 | 79.7 | 42.3 | floor 1 doesn't amortize — min 3 is the setting |

- Contaminated-then-rerun rows are excluded (strata-reload window; caught via prefill fingerprint 27 vs 51–71).
- `--moe-cache-mib/--moe-cache-fit`: **N/A on this rig** — fit says "no layer keeps experts in CPU, nothing is changed"; lever lives only in CPU-offload configs.
- n-gram = architectural PLE (20.5 GB table, layer-2): keep host-resident (`--lazy-mode on -ot per_layer_token_embd=CPU`); never conflated with ngram drafters.

## Recommended configurations (2×B60)
1. **General/prose serve**: UD-IQ4_XS, `-ngl 99 -fa 1`, `--lazy-mode on -ot per_layer_token_embd=CPU`, **no drafter**, sampling from GGUF (now automatic with patch G: temp 1.0 / top_k 20 / top_p 0.95).
2. **Math/STEM workload**: add `--model-draft dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7 --spec-draft-n-min 3 --spec-draft-adaptive` → **+49% decode** (93.7).
3. **Code**: `--spec-type draft-mtp --spec-draft-n-max 2` (embedded MTP heads) → +16% (73.5). If already on the DFlash2-adaptive line, add `--spec-draft-suffix` → 67.0 (beats nodraft 63.4; mtp still leads).
4. **Structured/JSON/agentic output**: DFlash2-adaptive **+ `--spec-draft-suffix`** → 152.4 t/s (AL 7.73).
5. **Max throughput (quality trade)**: UD-IQ3_XXS (tg 67.2) with the same per-domain drafter rules.
6. Keep engram table on host; do NOT force it into VRAM; GTT wedge never triggered (dmesg: one `bcs CAT error` at bench9-moment, engine kept running, zero recurrence under hours of load).

## Seppia backport review (Dec-14→18 v0.8.0 cycle) — outcomes
- **G — GGUF `general.sampling.*` defaults**: DONE. Branch `feat/gguf-sampling-defaults`, commit `8cd2b6b3e`, patch `series/0008-...` (supersedes the earlier standalone root patch). Verified live: no-`--temp` load logs the applied values `temp=1.000 / top_k=20 / top_p=0.950`; `--temp 0.7` keeps 0.7 (per-parameter precedence works; top_k still applies — by design).
- **A — exact verify width (#345)**: **no-op** — no SYCL graph capture in this stack; llama.cpp already sends draft+1 exact verify batches (GGML_CUDA/HIP_GRAPHS only in cmake cache).
- **B — SuffixHint graft on DFlash2 (hybrid math 659.8 t/s row)**: **DONE** — implemented & measured (see below). Branch `feat/spec-suffix-graft`, patch `series/0009-...`.
- **E — moe-host-budget**: N/A here (see moe-cache above).
- **C — indexer sparse-attention prefill** (XL) / **D — KV tier spill** (M): roadmap items for long-context serve.

## Backport B — SuffixHint→DFlash2 graft (`--spec-draft-suffix`, patch 0009)
Faithful adaptation of seppia's `SuffixHint` (same min-match 6 as their `k_suffix_hint_min_match_len`; n-gram lengths 6..10 over the live context, per-slot cache). Positionally correct for chain verification: continuations anchored at the last verified token **replace an empty chain** or **extend a chain only when corroborating it across its full length** — a blind append would predict already-occupied positions and verify as guaranteed rejects.
Measured (bench15: hardened build, 3 iters/domain, per-row strata-load stamps, nodraft anchor flat 63.2–63.4 = clean):

| Arm (DFlash2 adaptive n3/n7) | code | math | prose | rep (JSON array gen) |
|---|---|---|---|---|
| adapt | 60.4 (AL 2.29) | **103.0** (AL 4.40) | 41.8 (AL 1.56) | 148.9 (AL 7.50) |
| adapt + suffix | **67.0** (AL 2.55) | 85.1 (AL 3.36) | 41.8 (AL 1.56) | **152.4** (AL 7.73) |

- **Code +11%** vs adapt (and +5.7% over nodraft — the only drafter config that beats nodraft on code), repetitive-JSON +2.3% (AL 7.50→7.73), prose unaffected.
- **Math −17%**: appended-tail rejections feed the acceptance EMA → adaptive width collapses where full chain width matters most (AL 4.40→3.36). Keep suffix **off** for math. Follow-up idea (not implemented): feed chain-only acceptance to the EMA to decouple the two.
- Config rule: code → add `--spec-draft-suffix` to the DFlash2-adaptive line; math → adaptive without suffix; prose → no drafter.

## Review-hardening pass (patch 0010, all 10 commits reviewed)
- `ad404400a` (adaptive width): **found & fixed — acceptance EMA was shared across all slots**; with `--parallel > 1` one slot's content steers every other slot's draft width. Now per-`seq_id` (both call sites already seq-keyed).
- graft (0009): fixed self-validating ngram caches (context cache was passed as its own static validator) + stale n-grams leaking across slot resets (cache now dropped on prompt truncation).
- G (0008): log lists only parameters actually changed. Decision: no `--no-gguf-sampling-defaults` flag — per-parameter user precedence *is* the opt-out.
- `cb19d2d35` perf summary: reviewed clean (guarded division, log-only, pre-existing stats infra). Docs commits text-only. clang-format: **0 warnings** across all 7 touched files (v23.1.8, repo config). Rebuilds green (`~/build4/5/6.log` RC=0).

## Production service (installed 2026-12-18, operator task)
`llama-qwen4.service` on R9 — enabled at boot, `0.0.0.0:8081`, `User=yonneh`, `Restart=on-failure`: the full stack (IQ4_XS + DFlash2-adaptive+suffix, `-c 393216 -np 1` — single full-context slot per operator directive, PLE host-resident, no `--temp` → GGUF sampling via patch G in production).
**Batch-size finding:** the bench rig ran `-b 512 -ub 128` (decode-tuned); for real long-context prefill `-b 2048 -ub 512` measures **539 t/s vs 323 (+67%)** on a 12 K prompt (gputop: per-card render busy oscillates 20–80% mid-prefill — submission-side stalls; llama.cpp has no SYCL graphs, the adaptive/suffix work is what buys back throughput). 150 K-token prefill processes correctly on this config (attention-quadratic: 539 → ~270 t/s instantaneous at 60–70 K).
Watch-item seen during the 150 K tests: 2 × benign `bcs` CAT errors (one per B60, engines survived, zero functional loss, no hangs).

## Strata (operator-authorized trim)
`--ple-io ram → mmap` in `strata-unsloth-ud-iq4-xs-v31-cuda.json` (backup `*.bak-ple-io`), `systemctl restart strata-agent` at zero live connections: **VmLck 28.1 GB → 0, swap 7.8→0 GB, MemAvailable 34.6→53.6 GB**, engine healthy & fingerprint unchanged.

## Honest notes
- Port-series application on R9 (`git am` chain 19:08:56 UTC) provenance not fully attributable from my logs; content verified by inspection (EMA code in `common/speculative.cpp`, flag in `arg.cpp`, compiles, performs in bench).
- Docs staleness (R9.md: "no Intel Arc", strata "retired/disabled") — probe-truth documented above; files left untouched per operator's earlier rejection.
- R9 booted 3× today (15:30/16:37/17:54 UTC) consistent with GPU reinstall + apt upgrade cycle; no NVIDIA driver packages auto-touched beyond operator's own `apt upgrade`.

## Artifacts
X1: this report + `series/0001..0010.patch` (complete stack on `3740a6b60`; local branches `feat/gguf-sampling-defaults`, `feat/spec-suffix-graft`, `feat/review-hardening` fetched in `C:\Projects\llama.cpp`).
R9: `~/bench_results_prepatch.txt` (llama-bench), `~/bench_matrix2.txt` (main matrix), `~/bench_matrix5.txt` (min1 rerun), `~/bench_matrix6/7.txt` (contaminated, kept for audit), `~/bench_matrix8.txt` (final suffix A/B), `~/bench1*.sh`, `~/models/Qwen4-35B-A3B/dflash2-f16.gguf`, branches `master`(port) + the three stacked feat branches; builds `~/build3/4/5/6.log`.
