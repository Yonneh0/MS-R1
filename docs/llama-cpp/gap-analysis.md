# Qwen4-35B performance gap analysis — 2026-12-19 evening
> **STATUS 2026-12-19 late — synced with the three audits.** Where this file and they conflict, they are the source of truth: docs/llama-cpp/upstream-delta-2026-12.md (upstream delta + flags audit; b5 base = 075e6c75d + bfc82f02), docs/llama-cpp/strata-portability.md (Strata verdicts), docs/platform/forensics/oops-decode-dec20.md (kbase crash matrix: ONE fault class — the console-deadlock read corrected to an NMI bystander; 0429-BIOS = unfilled cell; vendor-kernel + Q3-generation pair = DOA; factory 10/25/2025 stable).
> Annotations below use '→ CORRECTED by <doc>:<line>' and are APPENDS to existing lines (originals kept for provenance; table-row annotations sit inside the last cell). This 5-line block is the only insertion: it shifts every line below by +5 (old GAP line N = new line N+5; e.g. REPO-QA's cites GAP:43/55/79/112 → 48/60/84/117). Lines too long to append carry a numbered footnote [^n] at file end.
> **Board contention rule (lead-authored, 2026-12-20).** One heavy workload at a time; no perf sweeps while firmware or driver bring-up owns the box; correctness/identity gates always fine. Earlier text here attributed a standing "BENCH BAN" to the operator — that attribution was unsupported (agent-authored, cross-referenced into seeming official) and has been withdrawn; see `bench/README.md`.
> F1 headline: 44907cc3 (SVE q4_K gemv) is IN-BASE for b5 and — per repo notes, b1 = b13501 tag 76559a2 (2026-12-19 07:29 UTC) + build-fix e010ee1, which post-dates the 12-18 18:44 UTC merge — very likely in b1 too; both binaries may already carry it → the F1 A/B expected-delta framing changes (F1-row annotation + footnote [^1]).
> Strata headline: NOT a llama.cpp fork and cannot run on aarch64 at all; R1+R7 combined = the candidate port, R2 conditional, R4/R5/R8 no-port (footnote [^3]). All numbers below remain valid as b1 measurements — re-baseline k0t8 on b5 before any b1-vs-b5 or spec-arm comparison (UPSTREAM-DELTA §c).

## Clean baseline (contention-free, verified solo, manual run pre-bq)
`qwen4exp 35B.A3B IQ4_XS 4.25bpw · 29.83 GiB · big8 t8 · build b1 e010ee1 (KleidiAI-OFF)`:
**pp512 37.2 · pp2048 33.7 · tg128 11.31 t/s** (measured 2026-12-19; DRAM rate at measurement unconfirmed — 5500 vs 6400 window, FACTS §4)
(The earlier 2.04 tg was two benches fighting over big8 — see bench/README.md incident ledger.)

## Reference point (unverified — no source on record; previously listed as operator-provided)
A claim of another MS-R1 at **32 t/s base / 40 MTP** — and that unit handicapped: overheating at
6500 MT/s, with **8-bit KV**. Treat the numbers as unreferenced hearsay, not a benchmark. Our board at comparison time: 6400 achieved 2026-12-19 @ 49 °C peak, rolled back the same day (FACTS §4) — now 5500 stock. If the 3×-under-sibling framing matters, re-derive it against a sourced reference; the software-gap localization below stands on our own measurements regardless.

## ~~Root cause found: build too old to spec-decode~~ — **RETRACTED (CORRECTIONS H8/H4, superseded by measurements below)**
The `strings` probe missed `--spec-type` because args live in usage text formatting; b1 HAS full
spec-decode (MTP/dflash2 both RAN same evening). The "28–35+ t/s at AL≈3–4.66" projection is
likewise retired (CORRECTIONS H8): RadixArk's AL came from CUDA + code/math/json prompt shapes;
on CPU, verify overhead + prompt-shape-dependent acceptance put us in the +15–32% band (PSHAPE
below), not 3×. Surviving facts from that section: MTP heads ship inside our GGUF (zero extra
disk); dflash2-f16 drafter staged and VALID (`target_feature_tap=attn_input` present in-file).

## Secondary levers (documented, smaller)
- **q8 KV** (reference unit's config): on this hybrid arch KV reads ≈ 20 KB/token × sparse layers;
  at 32K-context serving that's ~40% of per-token traffic → **-ctk q8_0 -ctv q8_0 ≈ +15–20%
  long-context decode**. Adopt in soak/serving config; tg128 (short ctx) unaffected. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:42 (sharpened: #33664's measured 2.2–3× ARM64 uplift is prefill-only — decode deliberately unchanged; the +15–20% decode figure remains an unverified hypothesis — do not cite #33664 as evidence for it).
- **Bench matrix (b1 build e010ee1, manual-verified-solo provenance, med t/s):**
  | arm | pp512 | pp2048 | tg128 |
  |---|---|---|---|
| k0 (KleidiOFF) t8  | 37.23 (true median 37.26, H7) | 33.69 | **11.31** |
| k0 t12             | 36.01 | 32.69 | 6.50 ⚠ |
| k1 (env KleidiON) t8 | 37.09 | 33.62 | 11.19 |
| k1 t12             | 35.97 | 32.35 | 5.54 — **single sample** (2nd run truncated; do not cite ±) |
  Verdicts so far: **t8 is the serving thread count** — t12 collapses decode −42% (big.LITTLE
  sync-stall; workers 9–12 land on little cores). GGML_CPU_KLEIDIAI=1 via env ≈ no-op (±1%):
  the flag is baked at build time; runtime env does not flip it (measured, matches audit).
- 6400 vs reference's 6500: ±1.5% — noise against a 3× gap. The 6400 profile was rolled back the same day it was achieved (FACTS §4); board is 5500 stock, re-apply pending operator go — "6400 stays the right config" is no longer the live state.

## Action queue (order matters; all under bq once matrix frees the board) — **Board window required (lead-authored contention rule, bench/README.md — not an operator order): assets pre-built/unrun; matrix already complete (22ced12), so "once matrix frees the board" is moot.**
## SPEC-DECODE MEASURED (2026-12-19 13:16Z; cli-regime `[Prompt | Generation]` t/s, -n 128, temp 0, fixed prompt; original bq IDs 1316*/1325* INVALIDATED per H9 hollow-capture — values corroborated by re-run output tails + valid re-runs)
| arm (Qwen4-35B big8 t8) | gen t/s | vs plain | note |
|---|---|---|---|
| spec-plain | 10.4 | — | prompt 34.5 t/s ✓ matrix-consistent; original run-ID invalidated per header — value corroborated by re-run tails |
| spec-mtp (`draft-mtp --spec-draft-n-max 3`) | **12.9** | **+24%** | temp-0 identity diff 1681 B vs plain → needle gate before serving (upstream #31472 open: spec breaks temp-0 identity on qwen35moe targets — GDN recurrent-state/batch numerics suspect, backend-independent; qwen4exp untested there, our diff is the first datapoint) |
| spec-dflash (`draft-dflash2 nmax7`) | 7.1 | **−32%** | NOT an acceptance≈0 or missing-patch story — PSHAPE below: prose-shape low accept × n7 verify cost. #33695 tap fix CONFIRMED PRESENT in our tree (ancestry-probed). #34109 rule confirmed: **n-max 3, not 7**. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:30,104 (caveat superseded: dflash numerics changed mid-window — #34431 erf GELU, #34791 draft-vocab export, #34202 buffer-sharing — re-run dflash arms on b5 before trusting any dflash conclusion; this −32% stands only as a b1 measurement) |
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
at −32% — later explained by PSHAPE (prose-shape low acceptance × n7 verify cost), **not** by a
missing tap fix (#33695 CONFIRMED present in-tree — see UPSTREAM HARVEST row + PSHAPE section). The
old "conditional on landing 6d44fea" framing and the 30+ projection are retired (CORRECTIONS H8).
**Spec-decode is workload-shaped** (PSHAPE below): dflash-n3 wins structured shapes (+15…+32%),
MTP-n3 wins prose (+24%). MiniCPM still proved its worth: it exposed the fallback mechanics and the
layer-tap facts in 45 s/arm.

## PSHAPE — spec-decode × prompt-shape battery (2026-12-19 13:51–13:53Z, bq run-ids psh-<label>, wall ≤32 s/arm)
Generation t/s, Qwen4-35B big8 t8, -c 4096, temp 0, -n 128; same fixed prompt per shape across arms:
| shape | plain | dflash n7 | dflash **n3** | MTP n3 |
|---|---|---|---|---|
| code (RFC3339 parser) | 11.2 | 9.2 (−18%) | **12.9 (+15%)** | pending (mtpshape.sh) |
| json (proxy config) | 11.3 | 12.9 (+14%) | **14.9 (+32%)** | pending (mtpshape.sh) |
| story (prose, earlier cli-regime) | 10.4 | 7.1 (−32%) | 10.4 (≈0) | **12.9 (+24%)** |
**Verdicts:** (1) DFlash2 works on Qwen4 — acceptance tracks structure (json > code ≫ prose); (2) **n3
dominates n7 everywhere** (upstream #34109 confirmed); (3) best measured board number: **json +
draft-dflash2 n3 = 14.9 t/s**; (4) serving config must be workload-aware: dflash-n3 for structured
output, MTP-n3 for prose/mixed (MTP subject to the needle gate); (5) CPU spec-decode band is
**+15…+32%**, RadixArk's 2.1× (51–61% accept, CUDA) does not transfer — verify cost on CPU eats
draft advantage at low acceptance. Provenance: pick2-build battery (results file /root/b60/pshape-results.txt); → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:30,104 (superseded caveat: every PSHAPE dflash cell above is a b1 measurement; #34431/#34791/#34202 changed dflash draft-scoring numerics mid-window → re-run the dflash arms on b5 before trusting any dflash verdict)
MTP cells by bench/mtpshape.sh (staged, unrun — no board window yet; see bench/README.md contention rule).

## UPSTREAM HARVEST (hunt-1 agent, Dec 9–19 window; verdicts pending board checks)
| upstream | what | ACTION for us |
|---|---|---|
| **PR #33695** `6d44fea` MERGED Dec16 | DFlash2 attn_mix tap fix for Qwen4-35B-A3B — upstream 210→434/510/495 t/s on 51–61% accept (code/math/json; prose 14%) | **RESOLVED: already in our tree** (base commit 76559a2 IS the b13501 tag; `merge-base --is-ancestor` YES; drafter GGUF carries `target_feature_tap=attn_input`). The real story is PSHAPE (workload-shaped acceptance), not the patch. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:27,104 (superseded: upstream #34791 (12-16) fixes the same DFlash vocab class; our tree carries a parallel local fix (8c0c0a61a + patches/platform/0004) — reconcile the two divergent vocab fixes, verify the drafter GGUF's converter vintage (pre-fix export can depress acceptance), re-export if stale, then re-run PSHAPE dflash arms) |
| issue #31472 open | temp-0 spec (dflash/dspark) ≠ plain AR output on **qwen35moe targets**, backend-independent, persists at 100% acceptance (title); GDN recurrent-state handling = suspect mechanism (body) | explains our MTP 1681 B diff class (first qwen4exp-adjacent datapoint); needle-gate is the right gate |
| **PR #35197** open Dec19 | OpenMP graph affinity leak → caller stuck on CPU0 (37→0.14 t/s incident) | big.LITTLE hazard; avoid growing thread teams w/ strict masks; watch → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:24 (#35197 is an ISSUE, not a PR — harvest-note correction; filed 12-19 08:21, open, 0 comments, no fix in window; nothing to cherry-pick; prefer external taskset over internal --cpu-mask/--cpu-strict for any long-running server) |
| PR #33664 merged Dec15 | quantized-KV tiled FA **prefill** 2.2–3× (ARM64 SD8E: 5.19→11.55 q8_0) | boosts our q8KV arm value at long ctx (prefill side; decode deliberately unchanged) |
| PR #33007 merged Dec10 `d521ac5` | QSA K/V row-lists: attention no longer scans whole cache — long-ctx decode enabler + greedy determinism fix | CHECK if in our tree (Dec10 cutoff — borderline); if absent = high-value pick |
| issue #34109 open | ARM64 measured: dflash n-max 7 SLOWER than no-spec; **n-max 3 wins**; adaptive draft-length NOT upstream (PR #25726 stale POC) | our nmax7 −32% matches; set nmax3 default for dflash |
| PR #34213 open | MTP pending-hidden-row not reset → repeated requests diverge on Qwen4 server | cherry-pick candidate once MTP goes into serving config |
| issue #34508 open | `LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output w/ both drafters | NEVER set; audit our unit files for it |
| issue #34225 / PR #34015 | **`--ple <file.gguf>` exists** (external PLE quant!); `--lazy-mode` = on-demand FILE reads w/ prefetch (PR open) | **engram-Q8 arm needs NO gguf surgery**: `--ple …engram-Q8_0.gguf_file --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU` + `--fit off` (issue #33908: -ot ignored when fit=on) → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:45,85 (nuance: --ple survives as an alias; canonical name is now --shard — cite both going forward; every flag in this row re-verified present on master) |
| issue #34331 open | UD-IQ4_XS stutters >40K ctx on prefix-resume | soak config: `cache_prompt:false` workaround until root-caused |
| issue #30944 | engram+prompt-cache reuse → single-token subs (branch-only) | keep cache_prompt off for engram arm regardless |

## Action queue (v7 — every step canary ≤ 2 min, all under bq) — **Board window required (bench/README.md contention rule; not an operator order): assets pre-built/unrun.**
## COMMUNITY HARVEST (forum-mine agent, ARM sweep 2026-12-19 — ranked; full source list in agent report)
**Sibling-board reframe (Radxa Orion O6 = same CIX P1 silicon):** our **pp512 37.23 is HEALTHY** (O6: 23–28 on a smaller model); **decode is the gap** — O6 does 15–16 t/s on 3.3B-active vs our 11.3 on 3B-active → ≈18 GB/s effective ≈ 30–45% of the 40–50 GB/s practical on this silicon. Kernel/flag/placement problem, not DRAM.
| # | lever | class | arm (≤2 min each) |
|---|---|---|---|
| F1 | **IQ4_XS gets NO ARM SVE/repack matmul kernels** (grep-verified: zero iq4/iq3 in arch/arm/quants.c vs full SVE coverage for K-quants/Q8_0) → generic-path decode | HIGH | UD-Q4_K_M shard1 is on X1 (23.7 GB; shard2 PLE already on board — shared) → transfer, same-model tg A/B → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:22,20,102 + b1-provenance check (grep wording imprecise — NEON iq4_nl/iq4_xs dot kernels pre-exist (quants.c L4429/L4489) + repack gemv iq4_nl 4x4 (L635); what is absent is SVE-vectorized IQ4 + IQ4 repack matmul, so F1 conclusion STANDS; and 44907cc3 (SVE q4_K gemv) is IN-BASE — likely in BOTH b1 and b5, changing the expected-delta framing of this A/B; full detail: footnote [^1] at file end) |
| F2 | big.LITTLE collapse precedents #21763 + O6 forum "**7 threads sweet spot**"; our taskset 0,1,6-11 already matches the split-big-core map | HIGH | t7 vs t8 with `--cpu-strict 1` (runtime, free) → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:24-25 (#35197 is an open ISSUE with no fix — the masked path is a long-soak hazard; --cpu-strict itself re-verified present on master, so the F2 sweep flag remains valid; for anything longer than a ≤2-min canary prefer taskset pinning) |
| F3 | gcc-12 + GGML_NATIVE silent ISA-kernel loss (#34700 1.65×, #26630 4.57× zero-kernels); Radxa CIX recipe pins `-DGGML_NATIVE=off -DGGML_CPU_ARM_ARCH=armv9-a+sve2+dotprod+i8mm+fp16` | HIGH | FREE check: readelf -A libggml + CMakeCache + startup feature line on b1 → decide b5 flags |
| F4 | 128-bit SVE2 prefill regression #34219 (SVE 2.6–3.4× slower than NEON+i8mm on Q8_0; A720 = 128-bit VL) | MED | `-DGGML_SVE=OFF` canary build if F3/F1 leave pp unexplained → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:23 (elevated from conditional to standing risk: #34219 open, created 12-09, last update 12-12, no window movement, no fix; A720 is also 128-bit SVE2 and b5 enables sve2 via ARM_ARCH → compare pp512 b5-vs-b1 in the gate; if pp512 regresses, run the SVE=OFF canary before blaming anything else) |
| F5 | **KleidiAI CLOSED**: regresses on RK3588 (#20386) AND O6; SVE kernels gated to 256-bit VL (excludes A720); matrix already showed ≤1% = consistent with zero kernels compiled | CLOSED | — |
| — | **New dead ends**: SME2 (no silicon), CIX iGPU Vulkan (freezes), CIX NPU (no llama.cpp path), `--threads auto`, naive armv9.2-a, llama-batched-bench+mask (#28650), `--moe-cache-cpu-share`+`--prio` hang (#35016) | | |
### forum-mine2 follow-up (primary-source pass — closes the open items)
- **gcc-12→13/14 perf claim: NO PRIMARY SOURCE EXISTS.** All real gcc-sensitivity on aarch64 is *feature detection*, not codegen (#34700: native-build lost dotprod/i8mm → 557→928 pp t/s restored by explicit arch string; armv9.2-a+full-SVE = 2.7× WORSE). Action: none for compiler; fix the FLAGS (F3) instead.
- **XDA "cache flag 30.8→40.7" claim: NO PRIMARY SOURCE EXISTS.** The real moe-cache family (--moe-cache-mib/-cpu-share/-fit, merged Dec 15–18) is expert-offload machinery — nothing to do on 62 GB all-resident CPU. CLOSED, no arms. Bonus hazard: #35182 — `--n-cpu-moe` on Qwen4-35B = full graph realloc every ubatch (Vulkan); keep it off.
- **Orion O6 verbatim recipe (post 1, topic 27813):** `cmake -B build -DGGML_CPU_ARM_ARCH=armv9-a+sve2+dotprod+i8mm+fp16+fp16fml+crypto+sha2+sha3+sm4+rcpc+lse+crc+aes+memtag+sb+ssbs+predres+pauth -DCMAKE_C_COMPILER=gcc-12 -DGGML_NATIVE=off` — without the arch string (their cmake misdetect, ours may too — F3 forensics decide): **pp512 14.85→23.31 (+57%)** on Qwen3-30B-A3B. Same silicon, same gcc-12. THIS is the F3 target build line. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:95-96 + repo fix c8cf066 (staged: the r1-build.sh drift it flagged — GGML_NATIVE=ON and no -DGGML_CPU_ARM_ARCH — is fixed; bench/r1-build.sh:19-20 now carries exactly this recipe (NATIVE=off + full armv9-a+…+pauth string), UNRUN pending a board window; r1-sync.sh now cherry-picks bfc82f02, not e010ee1)
- **O6 core map CONFIRMED identical to ours** (0,1,6-11 = A720, 2-5 = A520; numbering firmware-dependent; "cores reordered to respect clusters" in recent FW). Per-core proof: A720 62.2 vs A520 47.7 t/s single-core. `-t 7` sweet spot anecdote vs `-t 8` pinned practice — our t7-vs-t8 arm settles it for MS-R1.
- **Governor recipe (topic 30045): performance + scaling_max_freq per policy** (default schedutil; no mention in bench thread = unexploited on O6 too). Arm: governor flip → tg/pp re-run. Also `vm.overcommit_memory=2 + ratio 80` for big-model stability.
- **A720 SVE-VL: still no public runtime dump — read our own** (llama.cpp system_info `SVE_CNT` line = free at next bench start). 16 → 128-bit confirmed → KleidiAI-SVE excluded, #34219 relevant.
- **Dec-15..19 window deltas**: #34580 prefetch-for-tg merged (lands via b5 master-tip — expect tg bump); nothing for IQ4_XS ARM kernels (F1 conclusion STANDS); #35197 affinity-leak PR open (watch for long-server); #34219 unresolved (assigned, awaiting bisect). New spec merges: #34791 draft-vocab fix + #34647 Hadamard-folded weights Qwen4-Exp + #34462 NextN width — all in-tree once b5 builds. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:21,24,22,23,27,29 (four corrections on this line — full detail: footnote [^2] at file end: #34580 tg-bump expectation STRUCK (s390x-only); #35197 is an ISSUE not a PR; F1 conclusion STANDS with grep-wording nuance; #34219 no window movement; the three spec merges are in b5's base but conditional)

## Action queue (v7.1 — reordered by harvest; every step canary ≤ 2 min, all under bq) — **Board window required (bench/README.md contention rule; not an operator order): assets pre-built/unrun.**
## STRATA HARVEST (strata-mine agent — github.com/Niko1221/Strata @ reference/strata: active MIT engine, Qwen4-35B-A3B first-class, last commit 2026-12-19)
Separate engine (NOT a llama.cpp fork; own clean-room GGUF quant layer, ggml vendored only as test oracle). MIT ↔ llama.cpp MIT = port-compatible (keep copyright headers; avoid `terminal/ref/tqp/` which is verbatim fork code). Ideas ranked for OUR board (benefits Strata-measured on x86/GPU = INFERRED transfer; file:line anchors verified in-tree): → CORRECTED by docs/llama-cpp/strata-portability.md:17,26,28,145 (Strata ships NO linux-aarch64 engine at all — it cannot run on this board (targets.py:25-31); its vendored ggml also backs the legacy CPU-expert pool in non-release builds, not 'oracle only'; zero ARM big.LITTLE CPU-only measurements exist anywhere in the repo and their own docs demand re-measurement before any default change — 'inferred transfer' means re-measure-first, not a porting basis. 'NOT a llama.cpp fork' confirmed at :13)
| # | idea | Strata anchor | llama.cpp gap |
|---|---|---|---|
| R1 | **big.LITTLE worker policy**: P−1 + E/2 workers, affinity modes, timed auto-measure | pool_plan.hpp:103, generate.cpp:3304 (+27% i7-13700K) | none — `-t` has no P/E notion |
| R2 | **MoE-aware spec cost model** (expert-miss term; picks none/lookup/MTP per step, min-gain 5%) | spec/controller.cpp 73 lines | fixed draft length; no cost model |
| R6 | **host-thread pinning**: unpinned spinning host stole 1.35× pool bandwidth | pool.hpp:150-176 | main loop unpinned |
| R7 | pool sized from **sched_getaffinity, not hardware_concurrency** | nc_cpu_mxfp4.cpp:557 | -t defaults over-report under cpusets |
| R4 | expert-cache **budget + post-layout re-validation + learned routing profile** | DETAILS.md:452-471 | --n-cpu-moe has no budget/recheck (we'd OOM-kill, no swap) |
| R5 | KV ladder w/ measured KL: int8-K + rotated-Q4-V hybrid exact-scores | kv_q4.hpp/layer.cpp:211 | no rotation/E4M3/k8v4 |
| R8 | `--spec-min-p 0.5` confidence gate (+7%, verify-only, output exact) | QWEN4_35B.md:244 | no min-p gate |
**Strata-measured bugs in OUR class**: (1) IQ models' CPU 1-token vs multi-token expert-group rounding → T=0 output depends on drafting path (`STRATA_IQ_MT_MIN=1` analog) = prime suspect for our MTP 1681 B identity diff class; (2) oversized caches silently page instead of failing; (3) spinning workers > physical cores collapse; (4) stale cost tables never re-probed. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:41,103 (the prime suspects for a b5 identity-diff/tg shift are now the upstream numerics cluster #34215 (BF16 SSM_CONV/GDN q/k/v) + #34647 (Hadamard-folded QWEN4EXP) + #34462 (NextN width) — check the GGUF for hadamard keys before attributing anything; the Strata IQ-rounding analog remains a candidate but is no longer the prime suspect)
Queue: R1/R6/R7 are CONFIG-LEVEL canaries (taskset/pin/mask — no port needed to TEST the hypothesis); actual ports = upstream-PR material later. → CORRECTED by docs/llama-cpp/strata-portability.md:40-46,141-145 (queue verdicts superseded — R1+R7 as ONE patch = the candidate backport; R6 rides along inside R1, not a standalone PR; R2 = conditional port (free tuning first); R4/R5/R8 = NO PORT; execution order (a)→(c); full detail: footnote [^3] at file end)

0. **[F3-free] b1 ISA-flag forensics** + startup feature line; **[F2-free] t7 + `--cpu-strict 1` sweep** vs canonical t8.
1. **MTP needle gate** (gen-needle.sh/gate-qwen4.sh against the MTP config) → PASS ⇒ serving config `--spec-type draft-mtp --spec-draft-n-max 3`.
1b. **[F1] UD-Q4_K_M same-model A/B** (transfer shard1 from X1 kit outside bench windows — biggest decode lever per kernel-coverage evidence; note kit also holds standalone mtp-Q8_0 drafter for a later -md arm). → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:20,102 + footnote [^1] at file end (44907cc3 likely in BOTH binaries → this A/B isolates the IQ4_XS SVE/repack gap against a Q4_K_M arm that already carries the new SVE gemv; expect the Q4_K_M uplift ≥ the pre-audit framing; no b1→b5 delta may be attributed to 44907cc3)
2. **engram-Q8 arm** (21.76 GB on-board, md5-verified): `--lazy-mode on/off` A/B first (decides whether Q8 PLE streams from disk or pays RAM; `--ple-*` flags do not exist in b1) → then serve/engram-swap.py single-file variant; tg + quality. → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:40,107 (#34916 merged 12-18: qwen4exp now REJECTS PLE metadata with overlapping head ranges — b5 may hard-fail to load the engram PLE file that b1 accepted; validate the PLE GGUF or dry-load before scheduling this arm on b5)
3. **q8 KV** `-ctk q8_0 -ctv q8_0`, needle-gated (long-ctx claim +15–20% unverified). → CORRECTED by docs/llama-cpp/upstream-delta-2026-12.md:42 (#33664 validates this arm on the prefill side — 2.2–3× on ARM64, decode deliberately unchanged; re-measure pp at long ctx, not just tg128; the +15–20% decode figure remains unverified)
4. Video bounce: `grub-reboot 2` (vendor GRUB.CFG entry 2 = `linlon_dp.enable_fb=1`; see docs/platform/video-stack.md — initramfs plan RETRACTED).
5. clinfo/clpeak/vulkan audit (bench/opencl-audit.sh staged on board).
6. b3 native-march build (rebase e010ee1 onto upstream master; perf experiment only).
7. Memory-screen posture: this unit historically clean (README row 5); evaluate Armbian-merged ipbloq RSVL-DMA-pool fix for backport.

## UPDATE 2026-12-19 (engram + serving kit audit)
- Engram table audited via gguf-dtype-probe.py: shard2 = single tensor per_layer_token_embd.weight [128,160003584] = 20.48G elements at **IQ3_XS** (10.73 GB). The X1 kit has the **Q8_0 engram** (20.27 GB, exact 8-bit twin) + standalone **mtp-Q8_0.gguf (1.87 GB)** + DFlash2 dir + mmproj-BF16 + IQ3/Q4_K_M variants — `[MEASURED]` 2026-12-20 dir-listing of `D:\models\Qwen4-35B-A3B`. Local: D:\models\Qwen4-35B-A3B.
- Engram Q3->Q8 = free-accuracy lever: +9.5 GB resident -> ~41.5 GB on 62 GB board, fits. A/B as an arm under bq; measure tg delta (engram gather may cost bytes).
- MTP arm simplified: standalone mtp-Q8_0 drafter removes any 'quantized heads inside UD' concern (Unsloth: 'we embed MTP in all quants' AND 'official Qwen MTP = 15-20% faster').
- Unsloth quants are UD-dynamic blends (probe: experts=IQ4_NL x80, output=Q4_K, token_embd=Q3_K, 302x Q8_1, 40x Q2_K) - 'IQ4_XS' in filename is the expert-quant family name, not whole-model.

## Footnotes — annotation overflow (appended 2026-12-19 late; no original line was modified or renumbered in place)

[^1]: **F1 quant-kernel row — full update** (docs/llama-cpp/upstream-delta-2026-12.md:10,20,22,102 + repo provenance). (a) Grep precision: F1's "zero iq4/iq3 in arch/arm/quants.c" wording was imprecise — NEON iq4_nl/iq4_xs dot kernels pre-exist (arch/arm/quants.c L4429/L4489) plus repack gemv iq4_nl 4x4 (L635); what is genuinely absent is SVE-vectorized IQ4 + IQ4 repack matmul → F1's conclusion STANDS (UD:22). (b) Build provenance: 44907cc3 (SVE port of the q4_K gemv kernel, #27470, merged 12-18 18:44 UTC) is IN-BASE for b5 (base 075e6c75d + build-fix bfc82f02; UD:8-10). Per repo notes, b1 was built from base commit 76559a2 = the b13501 tag (tag commit dated 2026-12-19 07:29 UTC, release published 08:50Z — serve/research/rel-b13501.json; GAP line 79 pre-annotation; CORRECTIONS-2026-12-19 H8 "b13501-line") plus build-fix e010ee1 cherry-picked (bench/r1-sync.sh); bench/r1-build.sh:2,19-20 confirms b5's separate gated recipe (b1/b2 untouched). 76559a2 post-dates the 44907cc3 merge by ~12.7 h, and SPEC-DECODE-REFERENCE.md §4's b13501…master compare (fetched after b13508, 12-19 12:23Z) lists 15 commits with ZERO ARM-CPU changes → 44907cc3 is in b1's base as well. Standing caveat: UPSTREAM-DELTA:10 keeps the final word on-board (git merge-base --is-ancestor 44907cc3 <b1-base>) — not run: no board window yet. (c) Consequence for the planned F1 A/B: BOTH binaries (b1 now, b5 staged) likely carry the SVE q4_K gemv → the UD-Q4_K_M arm already enjoys it in every number measured to date (including the b1 k0t8 baseline 11.31/37.26); the A/B therefore isolates the IQ4_XS SVE/repack gap cleanly, its expected Q4_K_M uplift is ≥ the pre-audit framing, and NO part of a future b1→b5 tg/pp delta may be attributed to 44907cc3 — re-baseline k0t8 on b5 anyway per UD:102 (other window commits can move numbers; the #34215/#34647/#34462 numerics cluster per UD:103).

[^2]: **Window-delta line corrections** (docs/llama-cpp/upstream-delta-2026-12.md). "#34580 prefetch-for-tg merged … expect tg bump" is WRONG for this board: the diff is s390x-only (chunk_size 1024-vs-64 in ggml-cpu.c + arch/s390/quants.c) → strike the tg-bump expectation; do not cite #34580 as a b5 tailwind; if b5 tg moves, attribute elsewhere (44907cc3 / #34215) (UD:21). "#35197 affinity-leak PR open" → it is an ISSUE, not a PR (harvest-note correction); filed 12-19 08:21, open, 0 comments, no fix in window; prefer taskset for long servers (UD:24). "nothing for IQ4_XS ARM kernels (F1 conclusion STANDS)" — CONFIRMED (UD:22), with the grep-wording nuance in footnote [^1]. "#34219 unresolved (assigned, awaiting bisect)" → open, created 12-09, last update 12-12, no window movement, no fix (UD:23). "New spec merges #34791/#34647/#34462 — all in-tree once b5 builds" → yes, in b5's base (UD:8-9: the only 6 post-base commits are Vulkan/other), but conditional: #34791 needs the drafter-GGUF vintage check + reconciliation with local 8c0c0a61a/patches/platform/0004 (UD:27); #34647 is a no-op unless the GGUF carries Hadamard metadata (UD:29,103); #34462 is LOW for current benches (UD:28).

[^3]: **STRATA-PORTABILITY verdicts** (docs/llama-cpp/strata-portability.md:38-46,141-145). R1 (pool-worker count policy) + R7 (topology-derived pool sizing/placement) = ONE combined patch — the candidate backport and highest-value item (makes the measured t8-best the default; effort M, low risk); R6 host-thread pinning rides along inside R1 as its natural companion and is not worth a standalone PR (SP:81,143). R2 (MoE-aware spec cost model, min-gain off-switch) = conditional port — the only genuinely new algorithm: do the free tuning first (--spec-draft-p-min 0.5 --spec-draft-adaptive, zero code) and port only if workload-shape variance remains (SP:141). R4 (VRAM expert tier) = NO PORT — GPU-world cargo cult; on this CPU-only board every expert is already resident (SP:45,127). R5 (KV k8v4 ladder) = NO PORT — already expressible as -ctk q8_0 -ctv q4_0; borrow only their KL-vs-fp16 quality-gate method (SP:46,135). R8 (--spec-min-p) = NO PORT — tune existing --spec-draft-p-min/--spec-draft-adaptive; Strata's own calibrated window gate was removed as 2.7–4.9% slower (SP:43,103). Identity: Strata is NOT a llama.cpp fork (no shared git history; SP:11-13) and ships no linux-aarch64 engine at all — it cannot run on this board (SP:26); every Strata number is x86/GPU-measured, zero ARM big.LITTLE CPU-only data exists in the repo, and their own docs demand re-measurement before any default change (SP:28,145).
