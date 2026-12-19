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
1. ~~b3 build as spec-unlock prerequisite~~ — MOOT: `--spec-type` verified present in our b1
   binary (b13501 already contains #33626/#33778/#33695 per spec-mine). b3 demoted to a
   native-march perf experiment, after spec numbers exist.
2. `spec-chain.sh` (STAGED on board): plain → `--spec-type draft-mtp --spec-draft-n-max 3` →
   `-md dflash2-f16.gguf --spec-type draft-dflash2 --spec-draft-n-max 7`, each `bq run`,
   temp-0 fixed prompt, **byte-identity diff vs plain** (gotcha #25618) + accept-len capture.
3. Engram-Q8 swap arm (20.27 GB from operator kit) once transferred — accuracy lever, watch tg.
4. Report: base / +MTP / +DFlash2 t/s + acceptance + identity verdict; soak = best path + q8 KV.

## Standing correction to row 14
Desk projection (12–19 t/s) holds for the PLAIN path (11.34 = low end). The serving plan's
target should be stated as **30+ t/s via spec-decode** — the hardware is ready; only the binary was old.

## UPDATE 2026-12-19 (engram + serving kit audit)
- Engram table audited via gguf-dtype-probe.py: shard2 = single tensor per_layer_token_embd.weight [128,160003584] = 20.48G elements at **IQ3_XS** (10.73 GB). Operator's X1 kit has the **Q8_0 engram** (20.27 GB, exact 8-bit twin) + standalone **mtp-Q8_0.gguf (1.87 GB)** + DFlash2 dir + mmproj-BF16 + IQ3/Q4_K_M variants. Local: D:\models\Qwen4-35B-A3B.
- Engram Q3->Q8 = free-accuracy lever (operator domain knowledge): +9.5 GB resident -> ~41.5 GB on 62 GB board, fits. A/B as an arm under bq; measure tg delta (engram gather may cost bytes).
- MTP arm simplified: standalone mtp-Q8_0 drafter removes any 'quantized heads inside UD' concern (Unsloth: 'we embed MTP in all quants' AND 'official Qwen MTP = 15-20% faster').
- Unsloth quants are UD-dynamic blends (probe: experts=IQ4_NL x80, output=Q4_K, token_embd=Q3_K, 302x Q8_1, 40x Q2_K) - 'IQ4_XS' in filename is the expert-quant family name, not whole-model.
