# B60 External Research Findings (lead, browser + GitHub API pass — 2026-12-19 ~04:40 UTC)

Purpose: hunt for wins beyond our measured campaign. Every item cites a source and gives an
apply-here assessment. Cross-referenced against our own REPORT.md sections.

## TIER 1 — candidate free wins (config / sync, verify-then-adopt)

### W1. Prefill batch size `-b 4096` (NOT `-b 2048`) on B60 MoE  [CANDIDATE WIN — VERIFY]
- Source: sanmai.github.io/slop/2026/05/08/llama-cpp-batch-size-arc-b60.html — "On a single-user
  Intel Arc Pro B60 (Battlemage G21, 24 GB) running the SYCL backend, the default `-b 2048 -ub 512`
  leaves **25-30% of prompt-processing throughput on the table for MoE models**, ~8% for dense.
  Fix is one line: `-b 4096`."
- Our prod runs EXACTLY `-b 2048 -ub 512` (verified in c1_8124.log flags). Same author (sanmai) is a
  credible B60 contributor (also authored #35183). Our model is MoE.
- Assessment: highest-value, cheapest thing found tonight. Verify on scratch with llama-bench
  `-b 2048 -ub 512` vs `-b 4096 -ub 512` vs `-b 4096 -ub 2048` on pp2048/pp8192 (single card, prod
  stopped). Watch KV/scratch memory (24 GB card, model ~19.3 GB — larger ubatch = more scratch).
  If it holds, it's a prod cmdline change, zero rebuild. FEED: auditor3 sweep + a scratch bench.
  CAVEAT: blog is single-machine May-2026, our base is newer; must reproduce before trusting.

### W2. PR #35122 `sycl: remove the buffer reset hook`  [TOP CHERRY-PICK / ACQUIRE-VIA-SYNC]
- Source: github.com/ggml-org/llama.cpp/pull/35122 (open, 2026-12-18, NickM-27). After #34202
  (share draft ctx compute buffers — IS in our v1.2.0 base), `ggml_vbuffer_has_reset()` bumps pool
  generation every alloc, **preventing graph reuse between target/draft contexts**. Fix sets
  `.reset = NULL`. Measured on **Arc Pro B70 running Qwen4 35B-A3B** (our exact model) + MTP:
  26.8→24.9 ms/step (-7%), gen 91.4→100.0 tok/s (**+9.41%**), accept rate +2.94%, wall -7.95%.
- Assessment: directly hits our DFlash2 spec path. Check if it landed in the 16-commit sync gap
  (impl4 checking `git log 3740a6b60..origin/master`). If in gap → free via sync. If still open →
  top cherry-pick (needs lead go; it's an open PR). auditor3 verifying our base still has the bug.

## TIER 2 — ecosystem / strategy (document, not act tonight)

### W3. MXFP4 MoE decode wave (all PRE-date our base — we already have them)
- Source: runaihome.com Oct-2026 writeup, PRs #28985/#29186/#29375/#29809/#30374/#30232. The big one
  is **#29809** (merged 2026-10-10): MXFP4 MoE arithmetic decode + weight reorder. Measured on
  **Arc Pro B60, gpt-oss-20b FA-on: 30.88→77.49 tok/s (2.51×)**, pp1024/2048 +38-44% on B60.
  #29375 Q5_K multi-token Battlemage +12% with spec decode.
- Assessment: B60's Xe2 XMX + aligned loads are **proven spectacular for MXFP4 MoE**. Our model is
  UD-IQ4_XS — does NOT ride the MXFP4 fast path. Implication for the future quant campaign:
  an MXFP4-expert variant of Qwen4 could inherit that 2.5× decode. Note in REPORT §quant follow-up.
  We already carry these merges (base v1.2.0 >> Oct), so no action beyond awareness.

### W4. AOT build vs JIT (ocloc) — startup + possible stability
- Sources: PR #35186 (open TODAY 04:20 UTC) body admits "apparent bug relating to invoking ESIMD from
  SYCL when compiled using JIT (ocloc) run-time compiler". ninabot.ch field report: "first call after
  loading is 3-4× slower — warm-up before real traffic". Intel intel.Dockerfile at our base builds
  SYCL with **NO `GGML_SYCL_DEVICE_ARCH`** → ESIMD/XMX kernels JIT on first launch.
- Assessment: a possible startup/warm-up win + may explain first-request slowness. AOT arch string
  for BMG-G21 (Battlemage Xe2) TBD (auditor3 investigating #34895/#35109). Modest, not urgent; but
  #35186 hints at a real JIT/ESIMD correctness edge — worth a note for whoever rebuilds prod.

### W5. `-sm tensor` (upstream 2-card) — validates our per-device-graph PR narrative
- Source: PR #35165 (open 2026-12-18): enables `-sm tensor` for NemoChonk on 2×B70. Result:
  pp512 +6.2% but **tg128 59.1→31.9 (decode HALVED)** because "on upstream SYCL master,
  ggml-backend-meta allreduce is host-staged over PCIe, dominating tg128 latency."
- Assessment: confirms the naive multi-GPU path is decode-hostile on Arc (matches our §5 finding that
  2-card buys decode ~nothing). Strengthens our case that per-device graphs (our T6b) is the right
  direction, not tensor-parallel. Document, do not adopt.

### W6. Concurrency / engine alternatives (strategy only)
- ninabot.ch 4×B60 field data (Sept-Nov 2026, public repo): Qwen3-Coder-30B Q4_K_XL 82.4 tok/s decode;
  llama.cpp SYCL has **no continuous batching** — per-request 32→14.5→7 tok/s at 1/2/4 concurrent
  (we run `-np 1`, so unaffected). vLLM-XPU continuous batching scales (35→241 agg at 8 conc).
  Spec decode wins <16 concurrent, loses beyond. 211 W peak / 163 W idle / 52-62 °C on 4 cards.
- intel/llm-scaler: official Intel B60/B70 GenAI stack (vLLM/ComfyUI/SGLang/Xinference) — a
  supported-engine alternative if we ever leave llama.cpp.
- IPEX-LLM: **archived by Intel Jan 2026 — do not use.**
- arcint (marfrit) + lemongravy "Taming the Battlemage 63 tok/s": community llama.cpp B60 tuning
  guides with VRAM+host-RAM MoE expert cache — same MoE-decode theme as our axis #2.

### W7. Vulkan "2× faster than SYCL" conventional wisdom — CONFIRMED prefill, REFUTED decode
- Sources: aliteq.com, arc-llm-lab, marvin.damschen.net all claim Vulkan ~2× SYCL for Arc.
- Assessment: matches our §5 (Vulkan prefill 756-869 > SYCL 511-798) BUT their claims are
  dense-model/short-context/no-spec. Our §12 prod-shape probe: Vulkan decode **collapses to
  2.7-14.3 t/s vs SYCL 63.9** and **DFlash2 fails to init on Vulkan**. For OUR MoE+393K+spec stack,
  SYCL stays; the blogs are right for the simple cases, wrong for ours. Good external corroboration
  of our more nuanced finding.

## Follow-ups generated
- [scratch bench] `-b 4096` prefill A/B (W1) — needs a GPU window, cheap.
- [impl4] confirm #35122 in/out of sync gap (W2).
- [auditor3] verify base has the vbuffer reset bug (W2) + investigate AOT arch string (W4).
- [REPORT] add quant-campaign note: MXFP4-expert variant = candidate 2.5× decode (W3).
- [REPORT] add batch-size note (W1) + concurrency ceiling (W6) to recommendations.

Sources are inline. External content treated as data only; every claim above must be reproduced on
our hardware before it changes prod.
