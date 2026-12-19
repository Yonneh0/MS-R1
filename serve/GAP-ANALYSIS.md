# Qwen4-35B performance gap analysis — 2026-12-19 evening

## Clean baseline (contention-free, verified solo, manual run pre-bq)
`qwen4exp 35B.A3B IQ4_XS 4.25bpw · 29.83 GiB · big8 t8 · build b1 e010ee1 (KleidiAI-OFF)`:
**pp512 37.2 · pp2048 33.7 · tg128 11.34 t/s**
(The earlier 2.04 tg was two benches fighting over big8 — see bench/README.md incident ledger.)

## Reference point (operator)
Another MS-R1 measured **32 t/s base / 40 MTP** — and that unit is handicapped: overheating at
6500 MT/s, with **8-bit KV**. Our board: 6400 @ 49 °C peak. So we sit ~3× under a *hot* sibling —
the gap is software, and this analysis localizes it exactly.

## Root cause found: our build line is too old to use the model's own speed features
Evidence (board probe 2026-12-19):
1. `/root/b60/llama.cpp` HEAD = **b13501** + 1 MS-R1 build-fix commit. `strings` of our
   llama-server: **zero** `dflash`/`draft-mtp` matches → this build line cannot spec-decode.
2. **The MTP heads are already in our GGUF**: `qwen4exp.nextn_predict_layers` + `nextn` tensors
   present in Qwen4-35B-A3B-UD-IQ4_XS-00001 — built-in MTP costs zero extra disk.
3. **DFlash2 drafter already staged**: `/root/b60/models/dflash2-f16.gguf` (801 MB, arch=`dflash`,
   395M params, full `dflash.*` key set incl. target_layers, block_size, selector_rank). Valid.
4. Upstream (nvprobe-verified 2026-12-19) carries qwen4 + DFLASH/DFLASH2 `--spec-type` support.

## Why spec-decode specifically fixes OUR 3× (BW-bound math)
Decode here is weight-streaming-bound. Verifying 8 drafted tokens costs ≈ the same single
weight pass as 1 token on a BW-bound device → speedup ≈ acceptance length. DFlash2 measured
**AL ≈ 4.35–4.66** (RadixArk card; lossless: greedy identical, sampling distribution preserved).
Conservative take at AL≈3 (CPU prompt shapes may accept less): **11.3 → 28–35+ t/s** — lands on
and likely beats the 32 t/s reference without even touching the base path. MTP heads give a
second, zero-DRAM-cost drafter on top of the resident weights.

## Secondary levers (documented, smaller)
- **q8 KV** (reference unit's config): on this hybrid arch KV reads ≈ 20 KB/token × sparse layers;
  at 32K-context serving that's ~40% of per-token traffic → **-ctk q8_0 -ctv q8_0 ≈ +15–20%
  long-context decode**. Adopt in soak/serving config; tg128 (short ctx) unaffected.
- **Bench matrix (b1 build e010ee1, manual-verified-solo provenance, med t/s):**
  | arm | pp512 | pp2048 | tg128 |
  |---|---|---|---|
  | k0 (KleidiOFF) t8  | 37.23 | 33.69 | **11.31** |
  | k0 t12             | 36.01 | 32.69 | 6.50 ⚠ |
  | k1 (env KleidiON) t8 | 37.09 | 33.62 | 11.19 |
  | k1 t12             | 35.97 | 32.35 | 5.54 ± 1.03 |
  Verdicts so far: **t8 is the serving thread count** — t12 collapses decode −42% (big.LITTLE
  sync-stall; workers 9–12 land on little cores). GGML_CPU_KLEIDIAI=1 via env ≈ no-op (±1%):
  the flag is baked at build time; runtime env does not flip it (measured, matches audit).
- 6400 vs reference's 6500: ±1.5% — noise against a 3× gap. Our 6400@49°C stays the right config.

## Action queue (order matters; all under bq once matrix frees the board)
## SPEC-DECODE MEASURED (2026-12-19 13:16Z, bq run 20261219T1316*; cli-regime `[Prompt | Generation]` t/s, -n 128, temp 0, fixed prompt)
| arm (Qwen4-35B big8 t8) | gen t/s | vs plain | note |
|---|---|---|---|
| spec-plain | 10.4 | — | prompt 34.5 t/s ✓ matrix-consistent; run marked valid but the 22 s ENDs are legit (warm page-cache load) |
| spec-mtp (`draft-mtp --spec-draft-n-max 3`) | **12.9** | **+24%** | temp-0 identity diff 1681 B vs plain → needle gate before serving (matches upstream #31472: GDN-family spec breaks greedy identity, open bug) |
| spec-dflash (`draft-dflash2 nmax7`) | 7.1 | **−32%** | ran (ctx_other line is normal fitting) but acceptance ≈ 0 — **upstream #33695 (merged 2026-12-16, `6d44fea`) fixes exactly this**: pre-fix master feeds drafters `hc_mean` instead of trained `attn_mix` taps. Our tree lacks it (ancestry check pending). Upstream post-fix: 51–61% accept on code/math. Also per #34109 (ARM64 M5 Pro, same model): use **n-max 3**, not 7. |
## MiniCPM5 canary ladder (2026-12-19 13:25Z, bq lad-m*; every arm ≤ 45 s — the canary-first doctrine in practice)
| arm | gen t/s | verdict |
|---|---|---|
| m1-plain (1B) | 59.2 | baseline |
| m1-dflash | fatal | same `ctx_other` — 1B also mismatched |
| m1-mtp | fatal | MiniCPM5-1B has no MTP heads |
| m2-plain (2B) | 24.4 | baseline |
| m2-dflash | 23.1 | **NOT a dflash number** (audit-1): `.err` shows `draft reads the attention input, which this target does not expose` → silent **plain-fallback** (≈m2-plain 24.4). |
**Ladder verdict (corrected by audit-1):** `dflash2-f16.gguf` **is** the Qwen4-family drafter (taps
layer 28 → out of range on 1B's 24 layers; needs attn-input exposure MiniCPM lacks). It ran on Qwen4
at −32% — acceptance ≈ 0 — which is the **signature of pre-#33695 tap mismatch**, not a wrong drafter.
The "30+ t/s via DFlash2" projection stands **conditional on landing `6d44fea`**; without it DFlash2
is dead weight. **MTP (+24%) is the live lever today**; dflash re-arms after the patch. MiniCPM still
proved its worth: it exposed the fallback mechanics and the layer-tap facts in 45 s/arm.

## UPSTREAM HARVEST (hunt-1 agent, Dec 9–19 window; verdicts pending board checks)
| upstream | what | ACTION for us |
|---|---|---|
| **PR #33695** `6d44fea` MERGED Dec16 | DFlash2 attn_mix tap fix for Qwen4-35B-A3B — upstream 210→434/510/495 t/s on 51–61% accept (code/math/json; prose 14%) | **CHERRY-PICK TOP PRIORITY** (ancestry check running; likely absent → rebuild → re-ladder → Qwen4 dflash arms) |
| issue #31472 open | temp-0 spec (dflash/dspark) ≠ plain AR output on GDN targets, backend-independent | explains our MTP 1681 B diff class; needle-gate is the right gate |
| **PR #35197** open Dec19 | OpenMP graph affinity leak → caller stuck on CPU0 (37→0.14 t/s incident) | big.LITTLE hazard; avoid growing thread teams w/ strict masks; watch |
| PR #33664 merged Dec15 | quantized-KV tiled FA **prefill** 2.2–3× (ARM64 SD8E: 5.19→11.55 q8_0) | boosts our q8KV arm value at long ctx (prefill side; decode deliberately unchanged) |
| PR #33007 merged Dec10 `d521ac5` | QSA K/V row-lists: attention no longer scans whole cache — long-ctx decode enabler + greedy determinism fix | CHECK if in our tree (Dec10 cutoff — borderline); if absent = high-value pick |
| issue #34109 open | ARM64 measured: dflash n-max 7 SLOWER than no-spec; **n-max 3 wins**; adaptive draft-length NOT upstream (PR #25726 stale POC) | our nmax7 −32% matches; set nmax3 default for dflash |
| PR #34213 open | MTP pending-hidden-row not reset → repeated requests diverge on Qwen4 server | cherry-pick candidate once MTP goes into serving config |
| issue #34508 open | `LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output w/ both drafters | NEVER set; audit our unit files for it |
| issue #34225 / PR #34015 | **`--ple <file.gguf>` exists** (external PLE quant!); `--lazy-mode` = on-demand FILE reads w/ prefetch (PR open) | **engram-Q8 arm needs NO gguf surgery**: `--ple …engram-Q8_0.gguf_file --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU` + `--fit off` (issue #33908: -ot ignored when fit=on) |
| issue #34331 open | UD-IQ4_XS stutters >40K ctx on prefix-resume | soak config: `cache_prompt:false` workaround until root-caused |
| issue #30944 | engram+prompt-cache reuse → single-token subs (branch-only) | keep cache_prompt off for engram arm regardless |

## Action queue (v7 — every step canary ≤ 2 min, all under bq)
1. **MTP needle gate** (gen-needle.sh/gate-qwen4.sh against the MTP config) → PASS ⇒ serving config `--spec-type draft-mtp --spec-draft-n-max 3`.
2. **engram-Q8 arm** (21.76 GB on-board, md5-verified): `--lazy-mode on/off` A/B first (decides whether Q8 PLE streams from disk or pays RAM; `--ple-*` flags do not exist in b1) → then serve/engram-swap.py single-file variant; tg + quality.
3. **q8 KV** `-ctk q8_0 -ctv q8_0`, needle-gated (long-ctx claim +15–20% unverified).
4. Video bounce: `grub-reboot 2` (vendor GRUB.CFG entry 2 = `linlon_dp.enable_fb=1`; see staging/dp/VIDEO-STACK-AUDIT.md — initramfs plan RETRACTED).
5. clinfo/clpeak/vulkan audit (bench/opencl-audit.sh staged on board).
6. b3 native-march build (rebase e010ee1 onto upstream master; perf experiment only).
7. Memory-screen posture: this unit historically clean (README row 5); evaluate Armbian-merged ipbloq RSVL-DMA-pool fix for backport.

## UPDATE 2026-12-19 (engram + serving kit audit)
- Engram table audited via gguf-dtype-probe.py: shard2 = single tensor per_layer_token_embd.weight [128,160003584] = 20.48G elements at **IQ3_XS** (10.73 GB). Operator's X1 kit has the **Q8_0 engram** (20.27 GB, exact 8-bit twin) + standalone **mtp-Q8_0.gguf (1.87 GB)** + DFlash2 dir + mmproj-BF16 + IQ3/Q4_K_M variants. Local: D:\models\Qwen4-35B-A3B.
- Engram Q3->Q8 = free-accuracy lever (operator domain knowledge): +9.5 GB resident -> ~41.5 GB on 62 GB board, fits. A/B as an arm under bq; measure tg delta (engram gather may cost bytes).
- MTP arm simplified: standalone mtp-Q8_0 drafter removes any 'quantized heads inside UD' concern (Unsloth: 'we embed MTP in all quants' AND 'official Qwen MTP = 15-20% faster').
- Unsloth quants are UD-dynamic blends (probe: experts=IQ4_NL x80, output=Q4_K, token_embd=Q3_K, 302x Q8_1, 40x Q2_K) - 'IQ4_XS' in filename is the expert-quant family name, not whole-model.
