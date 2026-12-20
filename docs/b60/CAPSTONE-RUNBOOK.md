# CAPSTONE-RUNBOOK — W3 (Qwen4 capstone) execution plan

Author: auditor6 (read-only planning). Date: 2026-12-19. All R9 facts below were re-verified
read-only via ssh (cat/ls/grep/strings/git-log) on 2026-12-19 ~05:50 UTC; nothing here is from memory.
Companions: `RANKED-BURN-DOWN.md` (knob table + §6 resolution), `CANARY-PROTOCOL.md` (rules),
`audit/AUDIT-11-f16-rootcause.md` (quality-shape decision tree), `T6a-IMPL.md` (T6a patch),
`audit/PATCH-READINESS.md` + `audit/SWEEP-2-ADDITIONAL-WINS.md` (lever sources).

---

## 0. TL;DR for the lead

1. **Ship decision is a 2-axis matrix**: (binary/tree) × (env delta). Verified builds on R9 cover
   most combos; exactly ONE new build is proposed (`~/build-f16-t6a`, CPU-only, §4).
2. **Deploy via `~/build-prod-next` + unit ExecStart swap** (§5). Never write into `~/llama.cpp/build`
   (the in-tree prod fallback must stay intact). Rollback = restore one backed-up unit file (§7).
3. **The gauntlet is §6** (G0-G7): health → greedy-vs-reference → needle 32K+128K → 128K prefill row →
   ppl spot → CAT. Greedy reference outputs **exist** (`~/b60eff/gr_build_*.txt`, cli method) but the
   capstone method is HTTP — so a **capture-first step against current prod is mandatory** (§6 G2).
4. **Recommended first deploy candidate: C3** (`~/build-35122` + `GGML_SYCL_ENABLE_GRAPH=1`) —
   numerics-neutral by construction (T6b capture + buffer-reset-hook removal; no operand change),
   so its greedy outputs must MATCH the reference exactly; any diff = regression = rollback.
   C1 (env-only `DYNAMIC_PRECISION=F16` on the prod binary) is the cheapest upside but is a
   **behavior change** — deploy only after impl6's W1 ladder (A2 rung + ppl + needle) says shape-A.
5. Time budget: build (if C5/C6) ≥1 h before window, CPU-only; window itself ≈ 30 min prod-down
   worst case, ≈ 5 min if deploy-live + validate-after.

---

## 1. Verified R9 landscape (evidence: ssh read-only, 2026-12-19)

### 1.1 Prod service (unchanged by this plan until lead executes §5)

`/etc/systemd/system/llama-qwen4.service` — `ExecStart=/bin/bash -lc 'source setvars…; exec
/home/yonneh/llama.cpp/build/bin/llama-server …'`, flags: `-b 2048 -ub 2048 -c 393216 -np 1
--device SYCL0,SYCL1 --lazy-mode on -ot per_layer_token_embd=CPU --spec-type draft-dflash2
--spec-draft-n-max 7 --spec-draft-n-min 3 --spec-draft-adaptive --spec-draft-suffix`,
host 0.0.0.0:8081. **No `Environment=` lines exist today** (verified: `systemctl show -p
Environment` → empty). `Restart=on-failure`, `TimeoutStartSec=900`.

### 1.2 Build dirs (all verified: CMakeCache + binary mtime + branch log)

| Build dir | Source tree @ branch/commit | F16 | GRAPH | VULKAN | Built (UTC) | Verdict |
|---|---|---|---|---|---|---|
| `~/llama.cpp/build` **(PROD)** | `~/llama.cpp` @ feat/review-hardening `edfdc4ac5` (pristine; reflog: checkout back 03:57:16) | OFF | ON | ON | 12-18 | current prod; **do not overwrite** |
| `~/build-f16` | `~/llama.cpp` @ feat/review-hardening (built 03:30-03:36, **before** the 03:39:49 checkout to b60-eff) | **ON** | ON | ON | 12-19 03:36 | F16 full build, **no T6b** → 2-card graphs blocked by the multi-device bail |
| `~/build-graph` | `~/llama.cpp`, lib mtime **12-18 20:31** | OFF | ON | ON | 12-18 | **PRE-T6b** (predates T6b commit 03:47). Do NOT use for graph work |
| `~/build-35122` | `~/llama-work` @ feat/35122-test `ed44798db` = feat/b60-eff `bea2fad7d` (T6b) + #35122 cherry-pick | OFF | ON | ON | 12-19 05:22 | **T6b + 35122** ✓ |
| `~/build-t6a` | `~/llama-work-t6a` @ feat/b60-eff-t6a `5c62e8b56` = T6b + T6a patch (commit 05:31:35, binary 05:35:57) | OFF | ON | OFF | 12-19 05:35 | **T6b + T6a** ✓ (VULKAN=OFF is build-time only, no SYCL-path impact — REPORT §11) |
| `~/build-f16-t6a` **(PROPOSED — does not exist yet)** | `~/llama-work-t6a` @ feat/b60-eff-t6a **+ `-DGGML_SYCL_F16=ON`** (+ optional #35122 cherry-pick for C6) | ON | ON | OFF | — | §4 build recipe |

All builds: Release, icx/icpx 2026.3, `GGML_SYCL_DEVICE_ARCH` empty (= JIT; PATCH-READINESS §7).
Prod CMakeCache direct-verified: `GGML_SYCL_F16=OFF, GGML_SYCL_GRAPH=ON, GGML_VULKAN=ON`, arch empty.
(`~/build` does NOT exist on R9 — prod binary is in-tree `~/llama.cpp/build`; STATE-impl6 A1.)

### 1.3 Recorded references that already exist (do not regenerate blindly)

- **Greedy gate refs (cli method):** `~/b60eff/gr_build_{code,math,rep}.txt` — prod binary (F32),
  temp0 seed42, `-n 96`, prompts `~/b60eff/gp_{code,math,rep}` = `head -c 700 ~/p_*.txt`, 12-19 04:02.
  Paired `gr_f16_*` = build-f16 outputs (the FAILED gate: code 17 diff-lines 2119↔3900 chars,
  math 8, rep 6 — `~/b60eff/f16_greedy_summary.txt`).
- **Needle baseline (prod, ub2048):** `~/b60eff/prod_check.out` 12-19 05:27 — 32K: wall 52.6 s,
  NEEDLE_OK, 30 025 prompt tok; 128K: wall 270.7 s, NEEDLE_OK, 119 749 prompt tok (13 cached).
- **Perf baselines:** 30K prefill **597.7 t/s**, 128K **448.6 t/s**, needle OK @32K+128K
  (REPORT §13 / CANARY-PROTOCOL footer, 05:35 UTC). Old §7/§8: 12K server prefill 539 (ub512 era),
  F16×graphs combo 937.2 vs 474.3 @12K.
- **Server log perf-line format** (for G4): `[perf] prompt=11220 (+0 cached) prefill=474.3 t/s |
  gen=128 decode=72.2 t/s | spec acc=3.41 (89/132 drafted, 37 rounds) | total=… ms` plus
  `prompt eval time = … tokens per second`. Grep `\[perf\]` from journalctl.
- impl6 Phase B (S1-S4 on Qwen4) had **not run** as of this writing (f16probe dir = scripts only).

---

## 2. Winner inventory (the six levers)

| Lever | What it is | Status |
|---|---|---|
| **T6a bit** `GGML_SYCL_MMID_SCHED=5` | Opt-in device-scheduled MoE GEMM in F32 builds (T6a patch, `scratch/t6a-v1.diff`, +18/−5, bit `1<<2`). Lifts graph gate (c) `mul_mat_id` host-wait. **bf16/tf32 operands = behavior change.** | Patch on feat/b60-eff-t6a; impl7 correctness gate pending (W2) |
| **`GGML_SYCL_ENABLE_GRAPH=1`** | SYCL graph capture/replay. Needs a **T6b** binary for 2-card (prod/build-f16/build-graph all pre-T6b → multi-device bail declines everything). | T6b field-proven (339 captures, REPORT §8) |
| **#35122 cherry-pick** | Removes buffer-reset hook → target/draft graph reuse. Measured **+9.41 %** spec tok/s (B70, Qwen4-35B-A3B, RESEARCH W2). Matters most **with graphs on**. | Built in `~/build-35122` |
| **`DYNAMIC_PRECISION=F16` env** | XMX f16-operand dequant GEMMs (dense + MoE) + IQ4_XS reorder. **+50 % prefill** standalone (§7). f32 accumulation (AUDIT-11 §2) but operand rounding = behavior change; gate never run (impl6 W1 A2 rung is exactly this). | env-only, any build |
| **F16 full build** | `-DGGML_SYCL_F16=ON`: 2.1× standalone prefill (§8). Greedy gate **FAILED** (3/3 diverge) → needs full quality eval. `~/build-f16` exists but is **pre-T6b**; the T6a-tree variant needs the §4 build. | build pending decision |
| **ub 2048** | Shipped (§13): +39 %/+92 % prefill, ~2× wall @64K. | **DONE — in prod unit already** |

Interactions worth stating plainly:
- **T6a is redundant in an F16 build** (F16 build defaults `DYNAMIC_PRECISION=F16` → device path
  already allowed; T6a only lifts the F32 policy). T6a matters for **F32 builds** (C4).
- **#35122's benefit is graph-reuse between target/draft** → pair it with graphs (C3/C6), not alone.
- **Graphs on prod binary do nothing on 2 cards** (multi-device bail, pre-T6b). Graph work needs
  `build-35122` / `build-t6a` / `build-f16-t6a`.

---

## 3. Prod-binary decision matrix

Trees: `RH` = feat/review-hardening (`edfdc4ac5`); `B60` = feat/b60-eff (T6b, `bea2fad7d`);
`T6A` = feat/b60-eff-t6a (`5c62e8b56`); `P35` = feat/35122-test (`ed44798db` = B60 + #35122).

| # | Combo | Tree → build dir | Env delta (unit `Environment=`) | Expected effect (campaign data) | Quality class | Validation tier |
|---|---|---|---|---|---|---|
| C0 | shipped baseline | RH → `~/llama.cpp/build` | none | 30K 597.7 / 128K 448.6, needle OK | reference | — |
| C1 | + dyn-precision F16 env | RH → `~/llama.cpp/build` (no rebuild) | `GGML_SYCL_DYNAMIC_PRECISION=F16` | ~+50 % prefill (§7); 12K-combo analog 937 vs 474 (§8) | **behavior change** (f16 operand rounding; f32 accum) | Tier-Q: impl6 W1 A2 rung + ppl + needle before deploy |
| C2 | + graphs (F32) | B60 → `~/build-35122`* | `GGML_SYCL_ENABLE_GRAPH=1` | graphs engage on 2-card (T6b); prefill alone was ~neutral on F32 (§8) until gate (c) removed | numerics-neutral (same kernels) | Tier-N: greedy must MATCH ref |
| C3 | + graphs + #35122 | P35 → `~/build-35122` | `GGML_SYCL_ENABLE_GRAPH=1` | C2 + spec-decode ~+9 % (W2 measurement) | numerics-neutral | Tier-N: greedy must MATCH ref |
| C4 | + graphs + T6a (F32 device-sched MoE) | T6A → `~/build-t6a` | `GGML_SYCL_ENABLE_GRAPH=1` `GGML_SYCL_MMID_SCHED=5` | removes gate (c) → MoE nodes capturable; the combo that could make graphs pay on F32 | **behavior change** (bf16 operands) | Tier-Q: impl7 gate A (expect divergence = datum) + ppl + needle |
| C5 | full F16 (T6a tree) | T6A+F16 → `~/build-f16-t6a` (§4) | none needed (defaults F16); optionally `GGML_SYCL_ENABLE_GRAPH=1` | 2.1× standalone prefill; T6b → graphs available | **behavior change** — greedy gate FAILED once | Tier-Q++: full quality eval (ppl+needle+greedy shape) |
| C6 | max combo: F16 + T6b + #35122 | T6A+F16+P35 → `~/build-f16-t6a` + cherry-pick `d300b5630` | `GGML_SYCL_ENABLE_GRAPH=1` | C5 + target/draft graph reuse (+~9 % spec) | **behavior change** | Tier-Q++ |
| C7 (emergency) | VRAM-pressure fallback | any | cmdline `--moe-cache-mib N` / `--n-cpu-moe N` / `--moe-cache-fit` | moves experts to CPU — **slower**; only for OOM scenarios | n/a | only if 393K KV growth causes OOM |

\* C2 and C3 use the same binary (`build-35122` contains T6b); C2 is the "graphs-only" data point,
C3 adds nothing binary-wise — #35122 is already in it. If you want graphs-without-35122 you would
need a T6b-only build; not worth a rebuild — measure C3 and, if spec-decode looks odd, bisect with
`GGML_SYCL_ENABLE_GRAPH=0` on the same binary.

**Recommended order of attack (decision points keyed to W1/W2 results):**
1. **C3 first** (Tier-N, no quality question, biggest structural win already field-proven).
2. **C1 next** if impl6's W1 ladder says shape-A (env-only = zero rebuild risk; +50 % prefill).
3. **C4** only if impl7's gate shows acceptable divergence AND graphs-on-F32 shows a real win.
4. **C5/C6** only after the full quality eval passes; otherwise keep F32 prod and file upstream.
5. If everything fails Tier-Q: stay C0 (ub2048) — already a large win over campaign start.

---

## 4. The one new build: `~/build-f16-t6a` (only if C5/C6 chosen)

Constraints: **CPU-only** (no GPU needed) → may run while prod serves; etiquette: `-j12` max,
pause during any bench row (BRIEF). **Must be FINISHED before the prod-downtime window starts**
(so the window is spent validating, not compiling). Estimate 15-25 min at -j12.

```bash
# tree already on R9: ~/llama-work-t6a @ feat/b60-eff-t6a (5c62e8b56)
source /opt/intel/oneapi/setvars.sh --force
# C5 only:
cmake -B ~/build-f16-t6a -S ~/llama-work-t6a \
  -DCMAKE_BUILD_TYPE=Release -DGGML_SYCL=ON -DGGML_SYCL_F16=ON -DGGML_SYCL_GRAPH=ON \
  -DGGML_VULKAN=OFF -DGGML_CPU=ON
cmake --build ~/build-f16-t6a -j12 --target llama-server llama-cli llama-perplexity llama-bench
# C6 additionally, BEFORE cmake (mirror impl6's A1 pattern from ~/llama-work):
#   git -C ~/llama-work-t6a checkout -b feat/f16-t6a-35122
#   cherry-pick d300b5630 ("sycl: remove the buffer reset hook")   # impl6 did this in ~/llama-work as ed44798db
#   (if the object is absent in this clone: git fetch ~/llama-work feat/35122-test, then cherry-pick ed44798db)
```
Flags mirror `~/build-t6a`'s cache (VULKAN=OFF is build-time only; REPORT §11 precedent).
Verify after build: `~/build-f16-t6a/bin/llama-server --version` + one `--help` smoke; do NOT run a
GPU load test from this build outside a window.

---

## 5. Deployment mechanics — `~/build-prod-next` + unit swap (never in-place)

Rules: (a) `~/llama.cpp/build` is NEVER touched (instant-fallback guarantee); (b) the new binary is
a frozen **copy** in `~/build-prod-next/bin/`; (c) the unit's `ExecStart` is the only switch;
(d) every env addition is an `Environment=` line in the same unit file, so one backup restores everything.

```bash
# 1. snapshot the chosen build (example: C3)
mkdir -p ~/build-prod-next
cp -a ~/build-35122/bin/. ~/build-prod-next/bin/        # bin/ carries the .so's (RPATH $ORIGIN)

# 2. back up the unit (ONE timestamped backup; this is the rollback anchor)
sudo cp /etc/systemd/system/llama-qwen4.service \
        ~/b60eff/llama-qwen4.service.bak-$(date -u +%Y%m%d-%H%M)

# 3. edit /etc/systemd/system/llama-qwen4.service  (operator, sudo):
#    a) ExecStart: replace /home/yonneh/llama.cpp/build/bin/llama-server
#       with            /home/yonneh/build-prod-next/bin/llama-server
#    b) add under [Service] (C3 example; C1 = only the DYNAMIC_PRECISION line; C4 = both lines):
Environment=GGML_SYCL_ENABLE_GRAPH=1
#    (optional graph tuning, only if W2 shows capture thrash:
#     Environment=GGML_SYCL_GRAPH_RECORD_THRESHOLD=8
#     Environment=GGML_SYCL_GRAPH_EVICTION_TIMEOUT=30   )

# 4. apply
sudo systemctl daemon-reload
sudo systemctl restart llama-qwen4        # ~30-60 s to health (TimeoutStartSec=900)

# 5. verify env actually applied (unit edits are silent-fail prone)
systemctl show -p Environment llama-qwen4
```

Notes:
- C1 needs **no binary swap at all** (env line only, prod binary) — smallest possible change set.
- Do not put `ONEAPI_DEVICE_SELECTOR` or other device-pinning env in the unit (collides with
  `--device SYCL0,SYCL1`; RANKED-BURN-DOWN §1).
- If W2 recommends graph env tuning, add the two optional lines in the SAME edit (one backup covers all).

---

## 6. FULL validation gauntlet (exact commands, pass criteria, recorded baselines)

Order matters: G0/G2-pre happen **before** the swap; G1-G6 after. Total ≈ 15-20 min after deploy.

### G0 — pre-window baselines (prod UP, read-only)
```bash
sudo dmesg | grep -cE 'CAT error'                       # expect 0 (campaign reset baseline; old 2 rotated out)
awk '/MemAvailable/{print int($2/1048576)}' /proc/meminfo   # must be > 20000 MB
for p in $(pgrep -f 'engine/strata'); do ps -o %cpu= -p $p; done | awk '{s+=$1}END{print int(s)}'  # strata stamp
curl -s http://127.0.0.1:8081/health                   # {"status":"ok"}
```

### G2-pre — greedy REFERENCE capture (HTTP method — mandatory capture-first step)
Why: the recorded refs (`gr_build_*.txt`) are **cli-method, -n 96**; the capstone tests the
**deployed server over HTTP**. Method-matched reference is required for a valid diff. Capture from
CURRENT prod (the C0 binary at ub2048) BEFORE any swap:
```bash
cat > ~/b60eff/capture_greedy.sh <<'EOF'
#!/bin/bash
# usage: capture_greedy.sh <port> <outdir>   — 3 prompts, temp0 seed42, max_tokens 128
P=$1; OUT=$2; mkdir -p $OUT
for k in code math rep; do
  python3 - "$P" "$OUT/g_$k.txt" <<'PY'
import json,sys,urllib.request
port,out=sys.argv[1],sys.argv[2]
prompt=open('/home/yonneh/p_%s.txt'%sys.argv[3] if False else '/home/yonneh/p_'+out.split('/g_')[1].split('.txt')[0]+'.txt').read()[:700]
body=json.dumps({'messages':[{'role':'user','content':prompt}],'temperature':0,'seed':42,'max_tokens':128,'stream':False}).encode()
req=urllib.request.Request('http://127.0.0.1:%s/v1/chat/completions'%port,data=body,headers={'Content-Type':'application/json'})
r=json.load(urllib.request.urlopen(req,timeout=900))
m=r['choices'][0]['message']; open(out,'w').write((m.get('content') or '')+str(m.get('reasoning_content') or ''))
PY
done
EOF
chmod +x ~/b60eff/capture_greedy.sh
~/b60eff/capture_greedy.sh 8081 ~/b60eff/capstone_ref     # BEFORE swap
```
(Simpler equivalent if you prefer: run the three prompts by hand through the API and save the
`content`+`reasoning_content` strings; the requirement is one captured set per prompt, temp0/seed42/128 tok.)
Optional cli cross-check: existing `gr_build_*.txt` remain valid for a cli-method test (-n 96) in a
prod-down window; regenerate at -n 128 only if you want to match impl6's s1 protocol.

### G1 — health + shape (after deploy)
```bash
curl -s http://127.0.0.1:8081/health | grep -q '"status":"ok"' && echo HEALTH_OK
systemctl show -p Environment llama-qwen4               # env lines present?
journalctl -u llama-qwen4 --since '-10 min' --no-pager | grep -aE 'n_ctx|n_parallel|slots|loading model|init: device' | tail -15
# PASS: status ok; n_ctx=393216; n_parallel=1 (np1); both SYCL devices initialized; no error lines
```

### G2-post — greedy sanity vs reference
```bash
~/b60eff/capture_greedy.sh 8081 ~/b60eff/capstone_new
for k in code math rep; do
  d=$(diff ~/b60eff/capstone_ref/g_$k.txt ~/b60eff/capstone_new/g_$k.txt | grep -c '^[<>]')
  echo "$k diff_lines=$d"
done
```
Decision rule:
- **Tier-N configs (C2/C3: graphs, 35122, ub):** `diff_lines` must be **0** for all three. Any diff
  = regression → ROLLBACK (§7) and investigate. (These changes do not alter numerics by construction.)
- **Tier-Q configs (C1/C4/C5/C6):** divergence is EXPECTED (operand rounding). Classify per
  AUDIT-11 §8: chaotic/late divergence across prompts = shape A (candidate, needs G3+G5); divergence
  at token 0-1 / NaN / identical-across-seeds = shape B/C → DO NOT SHIP, bisect with the
  AUDIT-11 §6 ladder. Record first-differing token position per prompt.

### G3 — needle 32K + 128K (reuse `b60eff/prod_check.py`, port 8081)
```bash
python3 ~/b60eff/prod_check.py | tee ~/b60eff/capstone_needle_$(date -u +%m%d-%H%M).out
# ~6 min total (baseline: 52.6 s + 270.7 s). Cold by construction (random salt per probe).
```
PASS = `NEEDLE_OK` on BOTH depths. Record wall + usage; compare vs `~/b60eff/prod_check.out`
(32K: 52.6 s / 30 025 tok; 128K: 270.7 s / 119 749 tok). For Tier-Q configs this is also a
quality datum (needle-at-depth is the risky surface for F16/KV-quant classes).

### G4 — 128K cold prefill row (+ 32K row) from the server log
```bash
journalctl -u llama-qwen4 --since '-30 min' --no-pager | grep -aE '\[perf\]|prompt eval time' | tail -8
```
PASS (Tier-N, no-regression): 128K prefill ≥ **448.6 t/s** and 32K ≥ **597.7 t/s**.
Tier-Q/F16 configs: record actuals (expect materially higher; C1 ~+50 % class).
The `[perf]` line also carries `spec acc=` — record it for the spec-decode story (W2/W3).

### G5 — ppl spot (Tier-Q configs only; `ppl_corpus`)
```bash
head -c 65536 ~/ppl_corpus.txt > /tmp/ppl_slice.txt
~/build-prod-next/bin/llama-perplexity \
  -m ~/models/Qwen4-35B-A3B/UD-IQ4_XS/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf \
  -f /tmp/ppl_slice.txt -c 2048 -ngl 99 -fa 1 --device SYCL0
```
Reference = F32 prod-binary ppl on the same slice (impl6's s3 produces f32/f16/dyn numbers in W1).
PASS = within **~1 %** of F32 (AUDIT-11 H1 discriminator). GPU note: run inside the prod-down
window or when prod is idle; never during a bench row. Tier-N configs: SKIP (not required).

### G6 — CAT check
```bash
sudo dmesg | grep -cE 'CAT error'    # before vs after; PASS = delta 0 (baseline 0 post-reset)
```

### G7 — ship decision (Tier-Q configs)
Shape-A (G2 chaotic-late + G3 needle OK + G5 ppl ~1 %) → ship as **approximate-fast mode**,
documented. Shape-B/C or any G3/G5 fail → DO NOT SHIP; keep C0/C3; file the repro upstream
(AUDIT-11 §7 remaining work lists what's left to finish the root-cause story).

---

## 7. Rollback (instant, ≤2 min)

```bash
# restore the unit from the timestamped backup taken in §5 step 2:
sudo cp ~/b60eff/llama-qwen4.service.bak-<TS> /etc/systemd/system/llama-qwen4.service
sudo systemctl daemon-reload && sudo systemctl restart llama-qwen4
curl -s http://127.0.0.1:8081/health                      # expect ok
python3 ~/b60eff/prod_check.py                           # optional spot needle (6 min)
```
- The in-tree prod binary `~/llama.cpp/build` was never touched → restored unit = exact C0 state.
- `~/build-prod-next/` may stay on disk for a retry; it is inert until a unit points at it.
- If the failure was a bad BINARY (not env): same procedure (unit restore) — no binary cleanup needed.
- If the failure was a bad ENV line only: `sudo systemctl edit`-free path = restore backup too
  (one anchor, no partial states).

---

## 8. Window sequencing + time budget (W3)

| When | What | Who |
|---|---|---|
| T−60 min (any time before) | If C5/C6 in scope: start `~/build-f16-t6a` build (§4), CPU-only, -j12, pause during bench rows | impl/lead |
| T−10 min | G0 baselines + **G2-pre greedy reference capture** against current prod | lead |
| T0 | Deploy: copy binary → `~/build-prod-next`, unit backup + edit (§5), `daemon-reload && restart` (~30-60 s down) | lead (sudo) |
| T0+1 | G1 health/shape | lead |
| T0+2 | G2-post greedy diff (~3-5 min) | lead |
| T0+7 | G3 needle 32K+128K (~6 min) → G4 log rows → G6 CAT | lead |
| T0+15 | **GO/NO-GO.** NO-GO → §7 rollback (2 min) | lead |
| T0+15 → +30 | Tier-Q only: G5 ppl (if not already done in W1) + ship/no-ship write-up per AUDIT-11 §8 | lead/auditor |

Prod-down time is only the T0 restart (~1 min) unless a build/verify step needs the GPU free;
the gauntlet itself runs against the live server.

---

## 9. Open decision points (keyed to results that don't exist yet)

1. **impl6 W1 S1C/S2C (canary greedy + 9-rung ladder)** → decides C1 ship/no-ship (shape A vs B/C).
2. **impl6 W1 S3C/S4C (canary ppl + needle)** → first F16 quality signal; C5/C6 pre-condition.
3. **impl7 W2 T6a gate A** → divergence datum for C4; if shape-A + graphs-on win → C4 candidate.
4. **W2 #35122 A/B (spec tok/s delta on canary)** → if ≥ +5 %, C3's spec story is confirmed; the
   Qwen4 dflash2 delta is measured in W3 G4's `spec acc=` field anyway.
5. **If W1/W2 all fail shape-A:** fall back to C3-only (Tier-N) or C0; file upstream issues
   (F16 accuracy #22413 lead from AUDIT-6; T6b per-device graphs PR material per REPORT §10).

---

## Appendix A — UNMEASURED-LEVERS QUEUE (post-big-three)

Sources: RESEARCH-FINDINGS.md, audit/SWEEP-2-ADDITIONAL-WINS.md, RANKED-BURN-DOWN.md §1 knob table,
plus source verification done by auditor6 on 2026-12-19 (marked "SRC-verified"). Each entry:
exact canary command · expected signal · decision rule · minutes · canary-ok? · capstone-transferable?

### A1. `GGML_SYCL_LIGHTNING_INDEXER=1` at long ctx — **Qwen4-ONLY lever** (SRC-verified)
- SRC-verified scope: the op `GGML_OP_LIGHTNING_INDEXER` is emitted by `src/models/qwen4exp.cpp:1140`
  (and deepseek/glm/kimi/etc. files) — **`minicpm5-moe.cpp` does NOT emit it** → a MiniCPM5 canary
  would be a guaranteed no-op. Qwen4 currently runs the indexer on the **non-XMX path**
  (`LIGHTNING_INDEXER=0` default; REPORT §4). pp512 standalone was <1 % (§7) — signal only exists
  at long ctx where attention-read dominates.
- Canary command: **none possible on MiniCPM** — go straight to Qwen4 in a window:
  scratch :8124, exact prod flags, `-c 393216`, env `GGML_SYCL_LIGHTNING_INDEXER=1`, then a ≥150K
  cold probe (reuse `~/b60eff/probe.py` pattern at depth 150000, or `prod_check.py` depth 128000 +
  a 150K variant). Baseline = same probe with env unset.
- Expected signal: prefill t/s at ≥150K vs baseline (XMX indexer path vs current non-XMX path).
- Decision rule: adopt if ≥ **+3 %** at 150K **and** needle 32K still OK; else close the lever.
- Minutes: ~15 (one long probe + one needle spot). Canary-ok: **NO** (model-specific op).
  Capstone-transferable: **YES** (env-only, zero rebuild; test on capstone directly).

### A2. `GGML_SYCL_XMX_GLU_MAX_COLS` — **CLOSED, no action** (SRC-verified, supersedes SWEEP-2 §3)
- SWEEP-2 hypothesized "Qwen4 expert intermediate width vs the 16-col cap". Source says otherwise:
  the env is `std::clamp(..., 0, GGML_SYCL_XMX_GLU_MAX_COLS=16)` (ggml-sycl.cpp:470; common.hpp:283)
  — it can only **lower** the compile-time cap, never raise it. Its consumer gates the **fused
  gate+up GEMV** on `act->ne[1]` = **activation columns = batch/token dim** (ggml-sycl.cpp:5664;
  mmvq.hpp:92 "up to GGML_SYCL_XMX_GLU_MAX_COLS activation columns"), not expert width.
  At `-np 1` decode columns = 1 → always eligible; prefill FFN uses GEMM paths, not this GEMV.
- Decision rule: none — knob is inert for our shape. Expert-width question is moot.
- Minutes: 0. Canary-ok: n/a. Transferable: n/a.

### A3. `GGML_SYCL_USE_ASYNC_MEM_OP=1` — confirm-only
- Default 1, auto-forced on when graphs are on (ggml-sycl.cpp:651, :689, :692; SWEEP-2 §3).
  Capability check at :693 can force it OFF — that's the only failure mode worth seeing.
- Command (after enabling graphs): `journalctl -u llama-qwen4 | grep 'USE_ASYNC_MEM_OP'` → expect `1`.
- Decision rule: if graphs on and it reads 0 → investigate :693 capability check before trusting
  graph numbers. Minutes: 1. Canary-ok: yes (log grep). Transferable: yes.

### A4. `PEER_MAX_BATCH_SIZE` — **CLOSED, inert** (SRC-verified; answers RANKED-BURN-DOWN §6.6)
- It EXISTS in SYCL but is **compile-time**, `#define GGML_SYCL_PEER_MAX_BATCH_SIZE 128`
  (presets.hpp:67-69), used at ggml-sycl.cpp:3793 in `ggml_sycl_set_peer_access()` — the gate for
  peer access on **split-buffer** ops (called from :6460 when `dst->src[0]` is a SYCL split buffer,
  i.e. exactly our layer-split path). **But the actual `syclDeviceEnablePeerAccess/Disable` calls
  inside are commented out** (:3810-3827) → the function only flips a static bool; no peer access is
  ever enabled. Not env-tunable; not a perf lever today.
- Decision rule: revisit ONLY if upstream re-enables the peer calls; then A/B 128 vs higher for the
  layer-split copy path. Minutes: 0. Canary-ok: n/a. Transferable: n/a.

### A5. `-ctk/-ctv q8_0` (KV quant) at 32K canary — decode-axis lever, quality-gated
- KV math (SRC-verified model config from `c1_8124.log`: n_layer **40** (+1 MTP layer never built in
  our config), n_head_kv **2**, head_dim K/V **256**, n_embd 2048): KV elems/token =
  2(K+V) × 40 × 2 × 256 = **40 960** → f16 = **80 KiB/tok**, q8_0 ≈ **45 KiB/tok** (1.125 B/elem),
  f32 = 160 KiB. At 393 216 ctx: f16 ≈ **30.0 GiB** KV. Decode KV-read per generated token ≈
  ctx × 40 960 × dtype_bytes → at 128K: f16 ≈ **10.0 GB/token** vs q8_0 ≈ **5.6 GB/token**; at 32K:
  2.6 vs 1.4 GB. This is the concrete mechanism behind the decode-collapse axis (REPORT §2/§10).
  Allowed types (arg.cpp:281-291): f32, f16, bf16, f8_e4m3, q8_0, q4_0, q4_1, iq4_nl, q5_0, q5_1
  (CLI prints display names; `-ctk`/`-ctv`, env `LLAMA_ARG_CACHE_TYPE_K/V`).
- Canary command (MiniCPM5, :8124, `-c 32768`, prod-equivalent flags): baseline vs
  `-ctk q8_0 -ctv q8_0`, measure tg128 + a 12K needle (`~/b60eff/probe.py` pattern).
- Expected signal: tg t/s delta growing with ctx (small at 32K, large at ≥128K). Also note: q8_0 KV
  may flip FA into the **DPAS path** (DPAS FA requires q4_0/q8_0 KV — AUDIT-11 §2) → compounding
  perf AND quality surface.
- Decision rule: canary tg ≥ **+3 %** → escalate to Qwen4 128K decode + **needle 32K+128K with q8_0
  KV** (mandatory — KV-quant × needle-at-depth is the risk combo). Ship only on needle pass; f16
  stays the safe default. Minutes: canary ~10; capstone eval ~40. Canary-ok: **yes**.
  Capstone-transferable: **yes, with quality gate**.

### A6. `--spec-draft-n-max` ladder with DSpark canary
- Semantics (SRC-verified, arg.cpp:4313): `--spec-draft-n-max N` = number of tokens to draft
  (int ≥ 0); companions: `--spec-draft-n-min`, `--spec-draft-n-ubatch`, `--spec-draft-cpu-moe/-cmoed`,
  `--spec-draft-type-k/-ctkd`; `--spec-type` = comma-separated list. Prod runs n-max 7 / n-min 3.
- Canary command: MiniCPM5-15B + `MiniCPM5-15B-A2.5B-DSpark.gguf` drafter on :8124, ladder
  `--spec-draft-n-max ∈ {3,5,7,10,12}` (n-min 3 fixed), read `[perf]` line `spec acc=` + decode t/s.
  **Smoke first**: confirm DSpark's required `--spec-type` (tree has dflash/dflash2 types + a
  minicpm5 parser; one failed-load run will tell you).
- Expected signal: acceptance-rate-vs-draft-cost curve; optimum where draft overhead < accepted tokens.
- Decision rule: pick argmax decode t/s on canary; then **re-run the ladder on Qwen4+dflash2** before
  adopting (different drafter family — canary optimum does not transfer automatically).
- Minutes: ~20. Canary-ok: **yes**. Capstone-transferable: **partial** (re-validate on Qwen4).

### A7. moe-cache / fit flags — exist, but NOT a perf lever for current config (SRC+binary verified)
- Existence: `--moe-cache-mib N`, `--moe-cache-cpu-share F`, `--moe-cache-fit`, `--n-cpu-moe N`,
  `-ncffn/--n-cpu-ffn` — present in arg.cpp at the shipped ref AND confirmed in the deployed stack
  (strings on `~/llama.cpp/build/bin/libllama.so` hit moe-cache flags). Fork docs: `docs/moe-cache.md`.
- Semantics (docs/moe-cache.md + src/llama-moe-cache.cpp): `LLAMA_MOE_CACHE_IN_GRAPH` = in-graph
  expert lookup/copy — **CUDA-backend + pinned host experts** oriented (`-lm none/mlock/dio`), needs
  all cached layers on one device + ≥2 free CPUs; `=0` disables. `LLAMA_MOE_CACHE_DIRECT_IO` 0/1
  (mmap vs direct I/O for unpinned experts). `LLAMA_MOE_CACHE_TRACE` = routing trace for
  `scripts/moe-cache-tune.py`.
- Relevance to us: all 256 experts already fit on GPU (19.3 GB / 2×24 GB) → cache is dormant; the
  in-graph path is CUDA-oriented, not SYCL. **Emergency VRAM lever only** (C7): if 393K KV growth
  ever pressures VRAM, `--moe-cache-mib`/`--n-cpu-moe` move experts to host — at a speed cost.
- Decision rule: no canary; document as emergency lever. Minutes: 0. Canary-ok: n/a (meaningless
  on MiniCPM). Transferable: n/a.

### A8. FA algo variants — NOT granular in this build (SRC-verified)
- The full FA env set is 6 switches: `GGML_SYCL_ENABLE_DNN`, `GGML_SYCL_FA_ONEDNN`,
  `GGML_SYCL_FA_ONEDNN_MAX_KV`, `GGML_SYCL_ENABLE_MKL_FA`, `GGML_SYCL_FA_DPAS`,
  `GGML_SYCL_ENABLE_FLASH_ATTN` (ggml-sycl.cpp:449-455, :502). Dispatch order is internal:
  oneDNN (≥32 Q tokens) → MKL → DPAS (q4_0/q8_0 KV only — not our f16 KV) → tile/vec
  (AUDIT-11 §4 H4). No per-algo granular knob exists.
- The lever is therefore the **AUDIT-11 §6 ladder-B rung 8** (`FA_ONEDNN=0` / `ENABLE_MKL_FA=0` /
  `ENABLE_FLASH_ATTN=0`), already folded into impl6's s2c canary ladder — no separate experiment.
- Landmine (do not re-derive): `FA_ONEDNN_MAX_KV ≠ 0` + `MKL_FA=1` + graphs = never pair
  (fattn.cpp:177 graph-incompat, REPORT §4). `ENABLE_FLASH_ATTN=0` = full fallback, sanity only.
- Minutes: 0 standalone (inside s2c). Canary-ok: yes (in ladder). Transferable: yes.

### A9. (bonus, from RESEARCH W1) `-b 4096` isolation — cheap close-out
- PATCH-READINESS §10: the blog's `-b 4096` win is mechanistically a **`-ub`** effect (rows/expert
  per ubatch); ub2048 shipped already. One bench closes it: `-b 2048 -ub 2048` vs `-b 4096 -ub 2048`
  on pp2048/pp8192 (standalone, prod stopped). Expected: ≈neutral if §10 is right.
- Minutes: 10. Canary-ok: yes (llama-bench, no server). Transferable: yes (cmdline-only).

### A10. (bonus, from RESEARCH W4) AOT `bmg` build — NOT a perf lever; correctness-investigate only
- PATCH-READINESS §7: in-tree comment records AOT `bmg` = **1.7-3.9× SLOWER** MoE GEMM (oneAPI
  2026.2 grf_size<256 issue); `-doubleGRF` variant hung a server. Do not pursue as perf.
  Only relevance: PR #35186's JIT/ESIMD bug admission touches our JIT prod build → first-launch
  anomaly investigation material, not a knob. Minutes: 0 (closed as perf lever).

---

## Appendix B — recorded baselines quick-reference (for the operator report)

| Metric | Value | Source |
|---|---|---|
| 30K cold prefill (prod, ub2048) | **597.7 t/s** | REPORT §13 / CANARY-PROTOCOL footer |
| 128K cold prefill (prod, ub2048) | **448.6 t/s** (119 736 tok) | REPORT §13 |
| Needle 32K / 128K | **OK / OK** (walls 52.6 s / 270.7 s) | `~/b60eff/prod_check.out` 05:27 UTC |
| 12K server prefill (ub512 era) | 539 t/s → 545.1 (ub2048) | REPORT §13 |
| F16×graphs combo @12K | 937.2 vs 474.3 t/s | REPORT §8 |
| F16 standalone | pp512 793→1670, pp2048 762→1664 (2.1×) | REPORT §8 |
| Greedy F16 gate | FAILED 3/3 (code 17 diff-lines, 2119↔3900 chars) | `~/b60eff/f16_greedy_summary.txt` |
| #35122 external | +9.41 % spec tok/s (B70, Qwen4+MTP) | RESEARCH-FINDINGS W2 |
| KV math | 40 960 elems/tok; f16 80 KiB, q8_0 ≈45 KiB; 393K ctx f16 ≈ 30.0 GiB | auditor6 SRC-verified (c1_8124.log config) |