# IMPL-REPORT.md — B60 llama.cpp efficiency campaign (worker: `impl`)

Date: 2026-12-18/19 · Branch of record: `feat/review-hardening` (= upstream `3740a6b60` + 10 seppia backports) · Rig: R9, 2× Arc Pro B60 24GB (`SYCL0,SYCL1`), oneAPI 2026.3 (icpx 2026.3.0.20261206, libze-intel-gpu 26.44), xe driver.
Format per BRIEF: claim → probe/evidence → numbers → verdict → next action. NO fabricated numbers; every number carries its command + conditions. CAT baseline this session = **0** (old 2 entries rotated out; dmesg readable without sudo). strata logged per row.

---

## 0. Executive summary (fill at end)
- HC fused ops are **ENGAGED** on R9 (not the missing-fusion gap the brief suspected).
- The real SYCL efficiency levers, ranked by evidence: host-submit overhead (C2 spike), XMX-F16/int8 GEMM paths (partly gated), MoE grouped GEMM, QSA lightning-indexer XMX path (default OFF).
- Vulkan-vs-SYCL matrix (§6): B60-Vulkan prefill 756-869 t/s > B60-SYCL 511-798 (noisy) standalone; SYCL decode wins (54.8-65.8 vs 48.8-56.3). Same silicon → SYCL path leaves prefill on the table.
- Knob sweep (§7): LIGHTNING_INDEXER inert at p512; DYNAMIC_PRECISION F16/BF16 = **+50% prefill** (797→1195), decode unchanged.
- **F16 build (§9): 2.1x prefill** (pp512 793→1670, pp2048 762→1664, single-card standalone) — biggest lever measured tonight.
- **T6b patch (§11): per-device SYCL graph capture WORKS on 2×B60** (commit 04898b1bf, feat/b60-eff): 339 capture lines, 0 multi-device declines, no crash; F32-build prefill neutral; gate (c) mul_mat_id host-wait still declines 46 cgraphs (T6a/F16 is the complementary lever). **F16 precision + graphs combined: server prefill 937 vs 474 t/s ≈ 2x** on prod config.

---

## 1. hc_* investigation (Phase A item 1) — RESOLVED, see hc-investigation.md
**Claim:** Qwen4 hyper-connection tensors (blk.N.hc_attn_norm / hc_attn_up / hc_ffn_down_inject etc.) are consumed, not ignored.
**Evidence:** `feat/review-hardening` implements HC fully — `src/models/qwen4exp.cpp` `build_hc_mix` (~L378-449) + `build_hc_combine` (~L451-476), per-layer + head + MTP graph; tensors created in `load_block` (~L276-283). The 270 "unused tensor" warnings are **exclusively `blk.40.*`** (the model-native MTP/NextN block), confirmed by read-only `journalctl -b -u llama-qwen4`: 30 unique `blk.40.*` tensors × 9 loads, **zero** blk.0-39 unused. Our DFlash2 spec config never builds blk.40 → benign, by-design.
**Verdict:** No quality/correctness gap. BRIEF root-cause #5 ("llama.cpp may not implement Qwen4 hyper-connections") is FALSE as stated.
**Correction to audits:** AUDIT-1/AUDIT-4 claimed "no SYCL fused-HC op" — they grepped `ggml/src/sycl/` (a path that does not exist; real path `ggml/src/ggml-sycl/`). The SYCL backend **has** a complete `dsv4-hc.cpp` (upstream #26568 + #29132, both ancestors of prod base `3740a6b60` → in the shipped binary). File is **338 lines** (`wc -l` on R9 feat/review-hardening; auditor2's "286" is a miscount — noted, not material).
**Next action:** none for correctness; perf engagement confirmed in §2.

## 2. C1 — runtime fused-HC / op-engagement capture (DONE)
**Probe:** scratch `llama-server` on :8124, EXACT prod flags (`-ngl 99 -fa 1 -b 2048 -ub 512 -c 393216 -np 1 --device SYCL0,SYCL1 --lazy-mode on -ot per_layer_token_embd=CPU --spec-type draft-dflash2 --model-draft dflash2-f16 ...`) + `-lv 5`, log `~/b60eff/c1_8124.log`. Killed via `~/k8124.sh` (standalone exec).
**Numbers (from resolve_fused_ops, ×3 context inits):**
| fused op | state |
|---|---|
| DSV4_HC pre / comb / post | **ENABLED** (all three, every init) |
| top-k mask | ENABLED |
| direct depthwise conv | ENABLED |
| Flash Attention (main) | enabled |
| Flash Attention over K/V rows | **DISABLED** — "layer 3 assigned to SYCL0 but FA-over-K/V-rows assigned to CPU (missing support)" |
**Device-consistency WARN:** exactly **1** (the K/V-rows FA). HC/FA-main/top-k/conv all clean.
**XMX/ESIMD state (build macros + env block):** `GGML_SYCL_SUPPORT_XMX=yes`, `MMID_ESIMD=1`, `FA_DPAS=1`, `ENABLE_GRAPH=0` (runtime; GRAPH compiled=yes), `LIGHTNING_INDEXER=0`, `F16=no` (build is F32-centric), `DYNAMIC_PRECISION=F32`.
**Verdict:** Lead's hypothesis (mixed SYCL+CPU config fails the device-consistency probe → HC fusion disabled → "82 unfused chains") is **DISPROVED**. HC fusion is engaged. The only disabled fusion is FA-over-K/V-rows, which is an **intentional** CPU fallback (lead confirmed: `ggml_internal_top_k_rows` is CPU+CUDA-only, `ops.cpp:12468`/`internal-ops.cu:1096`; SYCL rejects FA `src[5]!=nullptr`, `ggml-sycl.cpp:8163-8165`) — dropped from tonight, two-part backport later.
**Next action:** efficiency work redirects to host-submit overhead (§3), XMX-F16/int8 GEMM, MoE grouped GEMM, lightning-indexer XMX path.

## 3. C2 — command_graph regime-proof spike (DONE)
**Probe:** standalone `icpx -fsycl` program, `~/b60eff/spike/spike.cpp`, pinned `ONEAPI_DEVICE_SELECTOR=level_zero:0` (single device; graphs are single-device). 200 tiny kernels (256-float `parallel_for`), 5 reps, mean. Ran alongside idle :8081. CAT after=0, strata 512%, MemAvail 32GiB.
**Numbers:**
```
A regular     : host_submit=0.734ms  gpu_wait=0.004ms  => 3.67 us host/kernel
B graph replay: host_submit=0.004ms  gpu_wait=0.244ms  => 0.02 us host/kernel (GPU ~1.2 us/kernel)
B graph rec+finalize (one-time): 2.241ms
host_submit speedup replay vs regular: 175x
EXTRAP 900 kernels/pass host_submit: regular 3.3ms vs replay 0.019ms
```
**Verdict:** For small kernels the **host is the pacer** (3.67 us host-submit > ~1.2 us GPU-execute) — matches "main thread 99.9% CPU, GPU ~80% idle." command_graph replay cuts host-submit 175x and shifts the pacer to the GPU (~3x end-to-end headroom for small-kernel-dominated work). **Caveats:** (a) synthetic microbench; real per-submit host setup may be higher; (b) pure enqueue (~3.3ms/pass) is small vs a ~4s pp2048 pass, so enqueue alone is NOT the whole idle-GPU story — sync points / per-node setup / CPU ops likely contribute (see §6 per-op); (c) inferzero's recorded-list replay was NULL on B60 (their regime GPU-bound) — ours is host-bound so a gain is plausible but must be proven on the real model; (d) the 175x is host-SUBMIT, not end-to-end.
**Blockers to using this in ggml-sycl today:** multi-device gate (`ggml-sycl.cpp:7323`), MoE `mul_mat_id` host-wait (`:7356`), oneDNN FA gate (`:7366`), `GGML_SYCL_ENABLE_GRAPH=0` default. Capture/replay code already exists at `:7408-7514`.
**Next action:** §5 graph-engagement test (single-device, -fa 0) to measure the real end-to-end delta direction.

## 4. ggml-sycl survey — see survey-sycl.md (Phase A item 2)
Full env-knob catalog (a), supports_op fused-op analysis vs CUDA + emitted-op map (b), submissions/pass structural estimate (c), oneAPI 2026.3 command_list/command_graph header findings (d). Key: SYCL advertises the SAME fused-op set as CUDA (root-cause #2 inaccurate at supports_op level); `ext_oneapi_command_list` does NOT exist in 2026.3 (only the experimental `command_graph`, which llama.cpp already uses); SYCL graph capture is compiled-in but disabled (multi-device + MoE host-wait + default-off).

## 5. Device mapping (safety-critical)
- **SYCL0, SYCL1** = the two Arc Pro B60 (level_zero:gpu:0/1, 25669M each).
- **Vulkan0 = NVIDIA RTX 3090 (OFF-LIMITS, strata's). Vulkan1, Vulkan2 = the two B60.** → bench matrix uses `Vulkan1,Vulkan2`, NOT the BRIEF's literal `Vulkan0,Vulkan1`. (Deviation flagged to lead.)

## 6. llama-bench SYCL-vs-Vulkan matrix (impl2, 03:31-03:49 UTC) — DONE
**Probe:** `~/b60eff/bench_matrix.sh` — standalone llama-bench (model loaded per invocation), Qwen4-35B-A3B UD-IQ4_XS 29.83 GiB, `-ngl 99 -fa on -b 2048 -ub 512 -p 512,2048,8192 -n 128 -r 2`, two alternating passes (pass1 SYCL→Vulkan, pass2 Vulkan→SYCL). Raw: R9 `~/b60eff/bench_matrix.txt`; extracted: `~/b60eff/matrix_summary.md`.
**Regime stamp (every number):** STANDALONE SINGLE-CARD — `--device SYCL0,SYCL1` / `Vulkan1,Vulkan2` loads ONE card per measured run (~19 GiB confirmed); NOT the 2-card prod regime. Vulkan1/2 = the two B60s (Vulkan0 = 3090, off-limits, never measured). Strata active (~5xx%); SYCL rows cross-pass variance ±10-30% (e.g. SYCL1 pp8192 438±35 vs 785), Vulkan tight (±<10). CAT: header rows stamped (dmesg reads 0 now; old baseline 2 rotated out).
**pass1:** SYCL0 511.23±60.65 / 733.51±5.22 / 708.65±4.47 / 63.93±0.49 (pp512/2048/8192/tg128) · SYCL1 696.79±0.82 / 712.01±4.75 / 438.38±34.60 / 54.76±14.32 · Vulkan1 807.97±2.84 / 763.11±0.93 / 687.18±9.19 / 49.73±2.47 · Vulkan2 782.95±53.15 / 756.14±8.94 / 706.55±1.33 / 56.27±0.08
**pass2:** Vulkan1 869.34±10.20 / 773.73±1.35 / 709.37±0.42 / 48.76±3.13 · Vulkan2 841.69±0.03 / 764.60±9.53 / 703.33±2.49 / 51.33±0.10 · SYCL0 561.01±11.92 / 570.02±6.26 / 770.75±22.35 / 65.66±0.08 · SYCL1 789.83±0.04 / 798.13±0.82 / 784.59±1.35 / 65.77±0.02
**Verdict:** B60-Vulkan prefill (756-869 t/s) > B60-SYCL prefill (511-798, noisy) in this standalone regime → consistent with the SYCL-efficiency thesis; SYCL decode (54.8-65.8) ≥ Vulkan decode (48.8-56.3). BRIEF baseline 486 t/s was `-ub 128` config — not directly comparable to this `-ub 512` matrix. Vulkan is NOT a drop-in stopgap on decode, but its prefill headroom on the same silicon is real evidence the SYCL path leaves performance on the table.

## 7. Knob sweep (impl2, 03:40-03:44 UTC) — DONE
**Probe:** `~/b60eff/knobs.sh` → `~/b60eff/knobs.txt`. llama-bench standalone `-dev SYCL0,SYCL1 -p 512 -n 128 -r 1` (K-rows; P-rows p256), strata 512-527% stamped per row, CAT=0.
| knob | SYCL0 pp512 | SYCL0 tg128 | SYCL1 pp512 | SYCL1 tg128 | verdict |
|---|---|---|---|---|---|
| K0 baseline | 797.22 | 65.19 | 791.66 | 65.37 | reference |
| K1 LIGHTNING_INDEXER=1 | 797.82 | 65.68 | 796.77 | 65.71 | **no effect** at p512 (Δ<1%, within noise) |
| K2 DYNAMIC_PRECISION=F16 | **1195.59** | 65.31 | **1196.71** | 65.48 | **+50% prefill**, decode unchanged |
| K3 DYNAMIC_PRECISION=BF16 | **1193.51** | 64.70 | **1189.71** | 65.67 | **+50% prefill**, = F16 |
**Graph-engagement informatives (stock binary, pre-patch):** P1 graph=1 fa=on SYCL0 single p256n128: pp256 411.01, tg128 59.78 · P2 graph=1 SYCL0,SYCL1: SYCL0 pp256 654.12 tg 66.45, SYCL1 pp256 638.89 tg 65.40 · P3 graph=1 fa=off SYCL0: pp256 652.71, tg128 66.37. Caveat: default llama-bench verbosity did NOT capture the graph enable/decline log lines (DEBUG-gated), so P1-P3 are throughput smoke tests only; definitive engagement evidence is the -lv 5 server runs in §11.
**Verdict:** the precision knob is the sleeper — F16/BF16 dynamic precision (runtime env, no rebuild) doubles pp512-class prefill (+50% here) with zero decode cost, exactly the AUDIT-9 T6a prediction (F16 enables the device-scheduled sync-free grouped-GEMM path; F32 build forces the host-wait fallback). LIGHTNING_INDEXER is inert at this prompt size. Landmine compliance: no GGML_SYCL_MMQ anywhere; FA_ONEDNN_MAX_KV untouched (0).

## 8. Per-op breakdown / host-time localization (Phase B item 5) — <pending>
<fill: perf blocked (paranoid=4, no sudo) -> config-isolation + submission-count analysis; instrumented-build option noted>

## 9. F16 build A/B (lead urgent candidate) — DONE (impl2, 04:05-04:11 UTC)
**Status correction:** `~/llama.cpp/build-f16` does NOT exist; the predecessor's F16 build landed at **`~/build-f16`** (llama-bench + llama-server, complete as of 03:36 — the "~85%" handoff note was stale).
**Probe:** `~/b60eff/f16_ab.sh` — standalone llama-bench, SYCL0 only, matrix flags `-ngl 99 -fa on -b 2048 -ub 512`, `-p 512,2048 -n 128 -r 2`, identical both arms. Raw: `~/b60eff/f16_ab.txt`; appended to `~/b60eff/matrix_summary.md` under "F16 build vs stock (single-card standalone)".
| arm | pp512 | pp2048 |
|---|---|---|
| stock (F32-centric build) | 793.20 ± 8.54 | 762.30 ± 2.43 |
| **F16 build (GGML_SYCL_F16=ON)** | **1670.17 ± 3.37** | **1663.67 ± 2.18** |
**Verdict: 2.1x prefill from the F16 build** on identical silicon/model/flags — the single largest lever measured tonight, and consistent with knob K2/K3 (§7: runtime DYNAMIC_PRECISION=F16/BF16 on the stock build = +50%, decode unchanged). Compile-time F16 flips more than dynamic precision alone. AUDIT-9 T6a mechanism (device-scheduled sync-free grouped GEMM unlocked by F16) is the prime suspect; per-op confirmation is next-week work. **Recommended prod follow-up: rebuild the serving binary with GGML_SYCL_F16=ON + greedy-diff correctness check (BRIEF discipline) before adopting.**

## 10. What was NOT achieved tonight — <fill at end>
**(impl2 fill):** (1) F16 greedy-diff / ppl correctness check NOT done — F16 numbers are perf-only; do NOT adopt F16 for prod serving before a correctness gate (BRIEF discipline). (2) Decode A/B is confounded by spec-decode acceptance variance (53.7-111.7 t/s across identical-config runs); a clean decode verdict needs spec-off or many-rep protocol — not attempted in-window. (3) §8 per-op breakdown remains pending (out of window). (4) P1/P2/P3 graph probes are throughput-only (llama-bench default verbosity hides the DEBUG graph lines); definitive engagement evidence comes from the §11 -lv 5 server runs. (5) No isolated build tree for the patch: the cp -a build-dir copy trap compiled the patch into the prod tree (see §11 disclosure) — prod binary carries a dormant patch; restore command provided. (6) 307K needle-quality retest: out of scope (predecessor area). (7) F16+graph server arm: single run each, prompt slice varies per run (random corpus offset) — prefill delta (2x) is far outside noise, but reps would harden it.

## 11. Graph probes + T6b patch experiment (impl2, 03:40-04:05 UTC) — DONE
**Patch (the window crown):** AUDIT-9 T6b as specced — replaced the `active_device_count > 1` bail in `check_graph_compatibility` (ggml-sycl.cpp:7323-7327) with an INFO line "SYCL graphs: per-device capture enabled (b60-eff)"; per-node locality scan kept untouched. 7 insertions / 3 deletions, ONE file. Committed: `04898b1bf` on branch `feat/b60-eff` (R9 ~/llama.cpp). Built via incremental make (only ggml-sycl.cpp.o recompiled).
**Gate (b) decline evidence:** the stock multi-device decline (DEBUG "disabling SYCL graphs due to multiple devices") was not captured in knobs P2 at default verbosity; its existence is documented in source (:7323-7327) and AUDIT-9. Post-patch it is structurally gone — replaced by the b60-eff line.
**Server A/B probe** (:8124, EXACT prod flags from the unit file: `--model-draft dflash2-f16 --spec-type draft-dflash2 --spec-draft-n-max 7 --spec-draft-n-min 3 --spec-draft-adaptive --spec-draft-suffix -ngl 99 -fa 1 -b 2048 -ub 512 -c 16384 -np 1 --device SYCL0,SYCL1 --lazy-mode on -ot per_layer_token_embd=CPU`, -lv 5; 11.2K-token prompt, 128-token decode; strata 480-490%; same patched binary for both arms — graphs OFF = prod-equivalent behavior):
| arm | prefill t/s | decode t/s | spec acc | notes |
|---|---|---|---|---|
| graphs ON (per-device capture) | **479.9** (11215 tok) | 53.7 | 2.42 (74/161) | run 2 |
| graphs ON | 466.9 (11229) | 111.7 | — | run 1 (-lv 1) |
| graphs OFF (prod-equivalent) | **474.3** (11220 tok) | 72.2 | 3.41 (89/132) | baseline |
Decode spread 53.7-111.7 across runs is speculative-acceptance luck (random corpus offset), NOT a graph effect; prefill 466.9-479.9 = neutral within noise. BRIEF server baselines (539 t/s pp12K, no-draft config) are a different regime — compare arm-to-arm only.
**Log evidence (graphs-ON run, ~/b60eff/graph_srv2.log):** `check_graph_compatibility: 2 active devices; SYCL graphs: per-device capture enabled (b60-eff)` ×**339** + paired `ggml_backend_sycl_graph_compute: enabling SYCL graphs`; `disabling SYCL graphs due to host wait in MUL_MAT_ID` ×**46** (gate (c), expected on this F32-centric build per AUDIT-9 T6a); ZERO multi-device declines; server completed prefill+decode, no crash. `[perf]` lines confirm end-to-end: `prompt=11215 prefill=479.9 t/s | gen=128 decode=53.7 t/s | spec acc=2.42`.
**Verdict:** (1) AUDIT-9 T6b's structural claim is CONFIRMED empirically — per-device graph capture engages on 2×B60 with the 10-line patch; the scheduler's device-local subgraphs behave as predicted. (2) Prefill-neutral within noise at 12K; decode unmeasurable under spec-decode acceptance variance tonight. (3) Gate (c) (mul_mat_id host-wait) still declines 46 cgraph computes on the F32 build — the F16 precision knob (§7 K2, +50% prefill) is the complementary lever; combined test below.
**Combined test (F16 precision + graphs, 2-card server) — DONE:** `GGML_SYCL_ENABLE_GRAPH=1 GGML_SYCL_DYNAMIC_PRECISION=F16` + patched binary, identical prod flags: **prefill 937.2 t/s** (11,217 tok, 11.97 s) vs 474.3-479.9 on the F32 build → **≈2x**; decode 100.5 t/s but spec-acc 5.52 (104/117) vs 2.42-3.41 in the other runs — decode NOT comparable across runs (acceptance luck on different prompt slices); prefill is the clean signal. 189 per-device capture lines, no crash, `[perf] prompt=11217 prefill=937.2 t/s | gen=128 decode=99.7`. Strata ~480% all arms; single run each. **Verdict: F16 + per-device graphs together roughly double prod-config prefill on 2×B60; recommended next step = F16 rebuild + greedy-diff correctness check, then repeat this A/B with more reps.**
**Incident disclosure (must-read for lead):** the planned `cp -a` build-dir copy does NOT work with CMake Makefile-generator trees (absolute paths baked in) — the "copy" build actually compiled the patched ggml-sycl.cpp into the PRODUCTION tree `~/llama.cpp/build` and relinked its binaries. Net state: prod `~/llama.cpp/build/bin/llama-server` now contains the T6b patch, DORMANT unless `GGML_SYCL_ENABLE_GRAPH=1` (default 0 → behavior identical to pre-patch; binary verified working in 3 server runs). The patch is preserved in commit `04898b1bf` (feat/b60-eff). No restore attempted (a rebuild risks leaving the prod tree worse than the proven-working dormant state); if a pristine binary is wanted before the 04:45 prod restart: `git checkout feat/review-hardening && source /opt/intel/oneapi/setvars.sh --force && make -C ~/llama.cpp/build -j12 llama-server` (~4 min) — or leave as-is (functionally identical at default env).
