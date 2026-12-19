# SPEC-DECODE-REFERENCE — qwen4 MTP + DFlash2 on llama.cpp (upstream master, Dec 2026)
Researched 2026-12-19 from: llama.cpp master `common/arg.cpp` + `common/speculative.cpp`, releases b13501→b13508 (GitHub API), https://huggingface.co/blog/qwen4, https://github.com/merveenoyan/specbench. Flag spellings quoted from source.

## 1. `--spec-type` and qwen4 MTP
Exact values (`common/speculative.cpp:74-86`, comma-separated list): `none`, `draft-simple`, `draft-eagle3`, `draft-mtp`, `draft-dflash`, `draft-dspark`, `draft-dflash2`, `draft-lilicorr`, `ngram-simple`, `ngram-map-k`, `ngram-map-k4v`, `ngram-mod`, `ngram-cache`.
Drafter file: `--spec-draft-model` / `-md` / `--model-draft` (`arg.cpp:4439`); HF repo: `--spec-draft-hf`/`-hfd`/`--hf-repo-draft`; draft length: `--spec-draft-n-max N` (`arg.cpp:4313`).
**qwen4 MTP needs NO drafter file** — nextn heads are inside the target GGUF. With `--spec-type draft-mtp` and no `-md`, llama.cpp builds the MTP draft context from the target model itself (`speculative.cpp:3336-3347`, log "creating MTP draft context against the target model"). Blog-verified invocation: `llama serve -hf ggml-org/Qwen4-35B-A3B-GGUF:Q4_K_M --spec-type draft-mtp --spec-draft-n-max 3` → +22% on Apple M5, Q4 ([blog](https://huggingface.co/blog/qwen4)). Chained multi-head MTP draft files clamp `n_max` to `nextn_predict_layers` (specbench README).
Support matrix: `--spec-type`/`-md` are registered for server + cli examples only (`arg.cpp:4455`, `4445`); **llama-bench and llama-perplexity take no spec flags** (0 `draft|spec` matches in `tools/llama-bench/llama-bench.cpp`; perplexity.cpp has none). `--spec-draft-n-max` also exists for the lookup-draft example.
Auto-detect without `--spec-type`: draft GGUF containing `blk.<block_count-1>.nextn.eh_proj.weight` → `draft-mtp`; `general.architecture=dflash` → `draft-dflash` (`speculative.cpp:3038-3071`).

## 2. DFlash / DFlash2 drafter usage
Invocation: `-m <target.gguf> -md <drafter.gguf> --spec-type draft-dflash` (family driver; the loaded head picks dflash/dflash2/dspark/lilicorr) or explicit `--spec-type draft-dflash2`, which then MUST match the head's variant or errors (`speculative.cpp:3440-3466`). `-md` alone also works via metadata auto-detect. DFlash-family types cannot be combined (`speculative.cpp:3389`).
`block_size` comes from GGUF key `dflash.block_size`, not a flag; `--spec-draft-n-max` is clamped to `block_size - 1` (recorded as `effective_draft_n_max`; specbench README). `dflash.selector_rank/top_k` are read from the draft GGUF (`llama_model_dflash_selector_top_k`, `speculative.cpp:1698`).
qwen4 target support: fixed by [#33695](https://github.com/ggml-org/llama.cpp/pull/33695) (merged 2026-12-16, "qwen4 : Qwen4-35B-A3B - fix Dflash2 support"). Drafters: `RadixArk/Qwen4-35B-A3B-Dflash2`, `incoai/Qwen4-35B-A3B-DFlash2` (+ community GGUF mirrors) on HF. These tap the attention input (`dflash.target_feature_tap=attn_input` → `llama_set_embeddings_layer_inp_attn`); targets that cannot supply it refuse the flag and speculation does not start. Qwen3.8-Flash-Next drafts tap `hc_mean` instead. Other DFlash targets: Muse-Glimmer, Recursive Ripple-65B (#31904), Nemotron, Gemma4, HunyuanOCR, mimo, qwen35moe.
CPU caveats: draft follows `--device` (CPU-only fine; `-ngl` ignored with warning, `arg.cpp:4431-4435`); draft KV via `--spec-draft-type-k`/`-ctkd`, `--spec-draft-type-v`/`-ctvd` (`arg.cpp:4263-4288`). Draft context is allocated with the TARGET's full `n_ctx` per sequence (`speculative.cpp:3308-3309`) — KV memory doubles; a DFlash block that doesn't fit the draft ctx fails the whole draft (`speculative.cpp:1564-1565`). Compute buffers are shared draft↔target since #34202 (2026-12-15; `LLAMA_SHARE_COMPUTE_BUFFERS=0` disables); #33537 (open) fixes dflash output-row reserve bloat.
Reported CPU acceptance lengths / speedups for qwen4 (MTP or DFlash2): **none found** in issues/PRs/blog (only the M5 MTP figure above). Genuinely undiscovered.

## 3. Known issues (all OPEN at research time)
- [#25618](https://github.com/ggml-org/llama.cpp/issues/25618): draft-mtp / draft-dspark greedy output diverges from vanilla on **quantized targets** (IQ4_XS is exactly this case).
- [#31472](https://github.com/ggml-org/llama.cpp/issues/31472): draft-dflash/dspark breaks temp-0 output identity on qwen35moe targets, divergence at 100% acceptance.
- [#34508](https://github.com/ggml-org/llama.cpp/issues/34508): `LLAMA_MOE_CACHE_IN_GRAPH=1` breaks qwen4 results.
- [#35115](https://github.com/ggml-org/llama.cpp/issues/35115): GGML_ASSERT in CPU MUL_MAT_ID (expert id OOB) with `--n-cpu-moe`.
- [#34774](https://github.com/ggml-org/llama.cpp/pull/34774) (PR): warn when MTP drafter + CPU-pinned experts share the memory bus.
- [#33776](https://github.com/ggml-org/llama.cpp/issues/33776): qwen4exp QSA decode runs dense with a q4_0 KV cache (KV-dtype perf item, CUDA).
- "MTP needs unquantized heads": **not found** — in-file MTP heads quantize with the GGUF; no such gotcha in source or issues.
- `-ctk/-ctv q8_0` × MTP: no direct reports found either way; q8_0 is a valid KV type (allowed: f32,f16,bf16,f8_e4m3,q8_0,q4_0,q4_1,iq4_nl,q5_0,q5_1).
- Extra memory enabling MTP: draft-context KV at full target `n_ctx` + small nextn weights. DFlash2: +395M weights + own KV (buffers shared per #34202).
- Drafter vocab must match target (`common_speculative_are_compatible`, `speculative.h:50`); sharded drafts need explicit `--spec-type` (`arg.cpp:588`).

## 4. b13501..HEAD — rebuild verdict
b13501 published 2026-12-19T08:50Z; HEAD tag b13508 published 2026-12-19T12:23Z. `compare/b13501...master` = **15 commits**: vulkan×7, CUDA MXFP4 few-row MMQ, opencl fix, mtmd×2, tests, ui, server /v1/models, one llama fix (re-create KV cache when flash-attn resolves disabled, #26460). **Zero ARM-CPU / qwen4 changes → plain-decode base NEUTRAL; rebuild alone does not raise 11.31.**
Premise flag: upstream b13501 (Dec 19) already contains qwen4 (#33626, Dec 3), MTP hidden-input normalization (#33778, Dec 5), PLE `ggml_conv_2d_dw_direct` (#34164, Dec 9), Hadamard-folded Qwen4-Exp weights (#34647, Dec 14), dflash/qwen4 sanity checks (#29286, Dec 13), DFlash2 qwen4 fix (#33695, Dec 16). A b13501 binary without these is NOT vanilla upstream — verify the actual build's origin.
ARM-CPU perf PRs all still OPEN (in no build): #33872 (i8mm 2×2 MUL_MAT_ID/Q5_K), #34600 (MUL_MAT_ID counter chunks, small batches), #33976 (qwen4exp hot PLE rows cached in RAM).

## 5. Bench recipes (CPU-only Linux aarch64, local GGUFs)
llama-bench: plain target only (no drafter flags). llama-perplexity: prints `llama_perf_context_print` timings + memory breakdown; no acceptance rate, no spec args.
Spec stats: `common_speculative_print_stats` at TRACE log level → `#mean acc len`, `#acc rate/pos`, `dur(b,g,a)` (`speculative.cpp:3773-3816`); llama-server timing JSON carries per-token acceptance (what specbench parses); `/props` reports loaded quants.
Community harness: **specbench** (`pip install specbench-cli`, [repo](https://github.com/merveenoyan/specbench)) — acceptance rate, `speedup_vs_baseline`, memory overhead, auto draft-token sweeps per spec type; needs `llama serve`/`llama-server` on PATH (local-file `-m` handling unverified).
(a) plain tg128:      `llama-bench -m /models/qwen4-iq4xs.gguf -ngl 0 -t <N> -p 0 -n 128`
(b) +MTP:             `llama cli -m /models/qwen4-iq4xs.gguf -ngl 0 -t <N> --spec-type draft-mtp --spec-draft-n-max 3 -p "<prompt>" -n 128`   (no drafter file)
(c) +DFlash2:         `llama cli -m /models/qwen4-iq4xs.gguf -md /models/qwen4-dflash2.gguf -ngl 0 -t <N> --spec-type draft-dflash2 --spec-draft-n-max <block_size-1> -p "<prompt>" -n 128`   (`-md` alone auto-detects `draft-dflash`)

## Known unknowns
- CPU-only acceptance length / speedup figures for qwen4 MTP or DFlash2 — none published anywhere found.
- Whether the frozen "b13501" is vanilla upstream (upstream records say it must already have these spec paths).
- Exact final timing-line format of `llama cli` in this build (spec stats are trace-gated).
- specbench with local (non-HF) model paths.
- `-ctk/-ctv q8_0` × MTP interaction — no reports either way.
- llama-bench drafter support — none today; no open issue requesting it found.