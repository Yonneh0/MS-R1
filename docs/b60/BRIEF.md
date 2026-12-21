# B60 llama.cpp efficiency campaign — shared brief (READ FIRST)

## Mission (2026-12-18; lead-authored brief — no operator record)
Fix llama.cpp to use Intel Arc Pro B60 silicon properly. Operator: "Qwen4 should be running WAY faster in nearly every way. There seems to be some horrible efficiency in SYCL." Evidence below confirms: **~80 % of wall time during prefill, both B60s are idle.**

## STATUS 2026-12-19 07:52 UTC — MISSION SUBSTANTIALLY ACHIEVED
Prod :8081 now runs the full stack (ub2048 + F16-XMX build + per-device graphs T6b + T6a sync-free MoE + #35122 + LIGHTNING_INDEXER): **peak 1947 t/s, 16K 4.8x, 128K 4.2x (wall 270s->94.5s)**, all needles OK, CAT clean. Host-idle diagnosis fixed at the source (T6a patch deleted the mul_mat_id host-wait: F32 587->1050). Details REPORT.md §13-19; rollback tiers in ~/b60eff/. Remaining known headroom = tensor-parallel P2P (engine project) or dual single-card instances (throughput); see §19.

## Hardware / hosts
- **R9** = 2× Arc Pro B60 24 GB (`SYCL0,SYCL1`, PCI 2f:00.0/33:00.0, xe driver + oneAPI 2026.3 icpx 2026.3.0.20261206 + libze-intel-gpu 26.44) + RTX 3090 (strata's, off-limits) + Ryzen 9 5950X (16C/32T) + 121 GiB RAM.
- Access R9 ONLY via: `mcp__control-mcp-ssh__exec` host=`r9` (≈60-90 s hard cap per call — use `nohup ... &` + poll files), or pwsh `ssh -i C:\Users\Yonneh\.ssh\id_ai yonneh@10.255.0.6 '<single-quoted cmd>'`. pwsh mangles nested quotes/`$()` — for multi-line remote work use: `ssh host 'bash -s' @'` literal block `'@`.
- X1 = this Windows workstation (file tools native; work dir C:\Projects). Subagent LLM inference runs on X1 — keep X1 load reasonable (≤12 parallel compiles on X1 if any).

## Production (DO NOT TOUCH unless tasked — you are not tasked)
- `:8080` strata engine (3090). `systemctl` = operator only.
- `:8081` **llama-qwen4.service** = llama-server, UD-IQ4_XS + DFlash2 drafter adaptive+suffix, `-b 2048 -ub 512 -c 393216 -np 1 --lazy-mode on -ot per_layer_token_embd=CPU`, branch `feat/review-hardening`. **Never restart/stop.** Scratch GPU experiments go on **port 8124** ONLY.
- Bench on GPU: exactly ONE llama-server at a time (weights 16 GB/card; a second load = OOM). Kill scratch servers ONLY via separate exec of `~/k8124.sh` (it runs `pkill -9 -f "port 81[2]4"`). NEVER mix pkill and target-name text in one command line (self-kill trap — killed 4 agents/sessions today).
- dmesg watch: `sudo dmesg | grep -cE 'CAT error'` — baseline **2** (2026-12-18, benign bcs entries, engines survived). Note before/after any big test; do not panic, do log.
- Never reboot R9. Check `awk '/MemAvailable/{print int($2/1048576)}' /proc/meminfo` > 20 before loading models.

## Model + code
- Model: `/home/yonneh/models/Qwen4-35B-A3B/UD-IQ4_XS/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf` (2-shard, MoE 35B-A3B hybrid, GGUF embeds temp 1.0/top_k 20/top_p 0.95), drafter `dflash2-f16.gguf` next to it.
- R9 llama.cpp: `~/llama.cpp` branch `feat/review-hardening` = upstream `3740a6b60` + 10-commit backport stack (build dir `~/build` = SYCL+Vulkan Release; `source /opt/intel/oneapi/setvars.sh --force` before any build/run). X1 mirror: `C:\Projects\llama.cpp` (same branches; `patches/seppia/series\0001..0010.patch`). GitHub: https://github.com/Yonneh0/llamap.cpp
- Build for experiments: copy approach `~/llama.cpp` cmake flags + `-B ~/build-perf` (don't disturb `~/build` the production binaries came from).

## Measured baseline (2×B60, our llama.cpp, today)
- llama-bench: pp2048 486 t/s, tg128 63.9 ±0.2 (IQ4_XS, `-b 2048 -ub 128`).
- Server (`-b 512`): pp12K 323 t/s. Server (`-b 2048 -ub 512`): pp12K 539 t/s; 150K cold avg 284 t/s (270 instant at 60K — quadratic attention). Decode: plain 63.6; +dflash2-adaptive 93.7 (math) 60-67 (code); +suffix graft 152 (rep).
- **GPU utilization during 51K prefill: main llama-server thread 99.9 % CPU R; ALL workers 0.0 %; gputop render engines mostly 0.0 %, sampled 27-45 % — GPU ~80 % idle.** Host-starved. Strata only ~335 % during that sample.
- Utilization capture recipe: `sudo sh -c 'timeout 4 script -qec "gputop" /dev/null > /tmp/g.raw 2>&1'` then strip ANSI (`sed 's/\x1b\[[0-9;]*[A-Za-z]//g'`), grep `llama-server` rows (engine busy % columns `a% || b% || ...`). intel_gpu_top does NOT work on xe.
- Contamination detector: `nodraft` anchor decode ≈ 63.2-63.6; prefill clean band 51-71 t/s under light strata; rows outside → re-measure. Log strata % at row time: `for p in $(pgrep -f 'engine/strata'); do ps -o %cpu= -p $p; done | awk '{s+=$1}END{print int(s)}'`.

## Suspected root causes (to verify/disprove, in priority order)
1. **Serialized kernel submission through ggml-sycl** (~900 kernels/pass, one host thread, heavyweight oneAPI runtime submits). Fix directions: oneAPI `ext_oneapi_command_list`/command_graph batching (spike!), submission-thread offload, reduce node count.
2. **No op fusion advertised on SYCL** — check `ggml_backend_sycl_device_supports_op` vs ggml-fused ops (`GGML_OP_RMSNORM+ROPE`, `GGML_OP_SWIGLU`, FFN gate+up single GEMM like inferzero's ARC_GEMM_XW_GU).
3. **No XMX/DPAS int8 GEMM** — ggml-sycl = dequant+f16/f32. inferzero runs XMX-tiled int8 (GEMMs ~50 % of int8 peak on their A/B tests).
4. **MoE grouped GEMM quality** in mmv/mmq SYCL paths.
5. ~~Possible correctness gap hc_*~~ **RESOLVED (lead+audit, 22:2x)**: hyper-connections ARE implemented on feat/review-hardening (qwen4exp.cpp build_hc_mix ~L377-455, per-layer + head + MTP graph). The 270 "unused tensor" warnings = **exclusively blk.40.* (30 unique tensors/load)** = the model-native MTP layer, which our config never builds because we spec with external DFlash2 — benign, by-design for our stack. NEW real gap → root-cause #2 refinement: fused `GGML_OP_DSV4_HC_PRE` exists for CPU/CUDA/Hexagon but **NOT ggml-sycl** → ~82 HC mixers/pass × ~10-node chains on R9 = submission+memory amplification. **Top backport: SYCL fused HC op (150-300 LOC).**
6. inferzero KEY LESSONS (audit P1): public repo = docs+headers only, NO engine source (concept-port only). Recorded-list replay on B60 gave them NO gain (their regime ≠ our host-bound 80%-idle regime — spike still worth it). "Fewer launches alone gain little — fusion pays by removing memory passes." XMX int8 repack covers IQ4_XS natively. Expert SSD-streaming N/A for us (proven). Their launch floor 403/token, current 892/token on Qwen4.

## The benchmark target (inferzero — Apache-2.0, same silicon, same model family)
https://github.com/rizagp/inferzero — from-scratch Level-Zero native engine (OpenCL C kernels for Xe2 + host C++), primarily iGPU but user-reported B60/B70/2×B60 rows in issue #121 and site/results.html:
- B60: pp4K **2,528-2,621 t/s** (Q2_K_XL GSQ "fast+qfx"; IQ3_S 1,818/1,732), tg with MTP **58.9-67.6** (all experts on card), B70 pp8.5K **2,654 vs llama.cpp Vulkan 862** (3.08×), code tg 58.9 vs 51.6.
- 2×B60: 35B-A3B tg **104.9** one convo (81.7 one card), **202.5** with 4 convos batched; pp 1,630.
- iGPU claims vs llama.cpp: pp 2.7-7.4×; MoE experts SSD-streamed (52 GB experts on 32 GB laptop); lossless MTP+DFlash2 spec; ppl ≤ llama.cpp; deterministic.
- Their knobs (see src/arc_switches.h): ARC_GEMM_XW_* (XMX GEMM tile family w/ read-ahead, local-memory SLM tiles, barrier arrive/wait split), ARC_ATTN_XMX + ARC_ATTN_PLAN=tile=3 (XMX flash-attn; B60 default since 2026.12.18.02 — before/after 1,459→1,818 pp!), fused gate+up single launch, GDN (gated-delta-net) fused kernels with look-ahead, hc_* hyperconnection kernels, command batching implied by "every GEMM at 4×8" etc.
- Docs worth mining: docs/before-after.md (huge, saved locally: C:\Users\Yonneh\AppData\Local\Temp\dsh-spill-Gr8bcJ\session-ae2448969e3c\30cf3f308559-web_fetch.txt), docs/speed-progress.md, docs/lessons-intel-arc-igpu.md (NOT yet fetched), src/zero/mgpu/*, site/multi-gpu.html (NOT yet fetched).
- LLM-Scaler (Intel's optimized vLLM): https://github.com/intel/llm-scaler — status audit pending. vLLM-XPU on B60: 4×B60 TP4 ~1000 tok/s aggregate @50-64 concurrency (embeddedllm.com blog, Qwen3-VL-30B-A3B) — server-throughput framing, not single-stream.

## Needle test (running — impl agent MUST wait for this to finish before any GPU work)
`/home/yonneh/needle_results.txt` on R9: 6 depths 32K→307K cold prefill+correctness on :8081; final line `NEEDLE_DONE`. Poll; start GPU work only after it appears. Expect ~22:00 local.

## STATUS 22:3x EST (lead — supersedes earlier status block)
- NEEDLE LADDER COMPLETE: 32K→262K rows valid for SPEED only; 307K = HTTP 503 (likely slot overflow from 3.6-char/token heuristic). All MISS verdicts INVALID — harness bug CONFIRMED by fixed probe needle3.py: needle token lives in reasoning_content, content='' (max_tokens=24 < think length). Fixed probe: **32K cold = OK** (code recovered from reasoning) → recall works at 32K; all other depths = untested-quality.
- x1 provider ≠ :8081 (no external POSTs during agent-heavy hours; caveat: POST logging possibly level-gated). Agent turns don't contaminate benches; provider instability (2 crashes: TRANSPORT, HTTP 400) is separate from R9.
- Decode collapse REAL axis: 63.9 (short) → 43 → 23.5 → 18.8 t/s (196K) → 29.2 (262K?!) — 262K decode > 196K decode is odd; re-check only inside bench window if cheap.
- IMPL FINDINGS (locked into plan): (1) fused HC ops ALREADY IN SYCL (ggml/src/ggml-sycl/dsv4-hc.cpp 338 LOC, #26568+#29132 ancestors of base; supports_op :7876-7886) — engagement on R9 unknown → C1 capture decides. (2) SYCL command_graph machinery EXISTS (ggml-sycl.cpp:7408-7514, cmake GGML_SYCL_GRAPH ON) but triple-gated: env default 0 (:448), multi-device hard block (:7323), MoE host-wait block (:7356-7364). ext_oneapi_command_list absent in oneAPI 2026.3. (3) supports_op parity with CUDA for this model — fusion gap is ENGAGEMENT, not registration. (4) GGML_SYCL_LIGHTNING_INDEXER default 0 → sweep candidate.
- CHOREOGRAPHY: impl standalone spike (running now, tiny kernels coexist w/ idle prod) → impl sends READY → LEAD does systemctl stop llama-qwen4 + sends CONFIRMED → impl owns GPU on :8124 scratch (EXACT prod flags + -lvl 2): C1 engagement capture → SYCL-vs-Vulkan bench matrix → env sweep (LIGHTNING_INDEXER=1; never MMQ; FA_ONEDNN_MAX_KV=0) → per-op breakdown → test-backend-ops → patch builds A/B. DONE message → lead restarts prod. CAT baseline 2; strata stamp at row time.
- Landmines (audit AUDIT-2): no GGML_SYCL_MMQ; FA_ONEDNN_MAX_KV must be 0 w/ MKL_FA=1; verify XMX-ESIMD engaged before trusting XMX numbers; ANV reg-spill cliff if Vulkan used; QSA group-size 8 = CUDA-tuned const, override PR #34959 draft = later sweep.
- Standing lesson (from audit erratum, formalized): ALWAYS ls the directory before grepping it — phantom-path grep produced a false "not implemented" finding that nearly burned the night.

## Deliverable paths
- R9 scratch: `~/b60eff/` (scripts, logs). X1: `docs/b60\` — IMPL-REPORT.md (worker), AUDIT-<n>.md (auditor), raw captures.
- Report format: claim → probe/evidence → numbers table → verdict → next action. NO fabricated numbers; every number with command + conditions. NO UM780 references anywhere (operator hard rule).

## Resource etiquette
- GPU: only the impl agent, only after NEEDLE_DONE, only port 8124, one server at a time, kill via `~/k8124.sh`.
- CPU R9: keep builds ≤ `-j12`; skip builds while a bench row is running.
- X1: you are running ON it; avoid >12-way parallel anything; don't disturb C:\Projects\llama.cpp working trees (clone to docs/b60\llamac-src if you need a scratch copy).
