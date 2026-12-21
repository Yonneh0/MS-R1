# MS-R1 docs & code audit — 2026-12-20 (work queue)

<!-- legacy-paths -->
Paths and line numbers below are **as-written on 2026-12-20**; the tree was reorganised on
2026-12-20/21 (e.g. `forensics/*.md` now live under `docs/platform/forensics/`), so some
citations here point at pre-migration locations. The findings were verified against the tree of
that date; the pointers were not re-resolved afterwards.

Independent audit. Findings are stated as current conditions with `file:line`; fixing a finding means editing it out, not annotating it. No hunt narrative, no per-file walking tour.

**Audited states.** MS-R1 docs at `35d76d8` (moves during the audit — `4c143a7` driver-adapt/blockers-mine shrink, `c3d90c3` Mali consolidation, `02a282c`/`35d76d8` E3 retraction — are folded in; text rewritten underneath is not re-audited). llama.cpp fork: `feat/strata-backport` @ `73af05c87` (7 commits over `8c0c0a61a`), `docs-um780` @ `8c0c0a61a` (6 commits over `um780/feat/adaptive-spec-width`). Driver fork: `/root/nvdriver/checkout` @ `7ff449dd`, branch `msr1-acr-optional`, lead-specified commits `0833d742`/`86e07f47`/`1179724e` + earlier; working tree had 1 modified file at audit time (lane mid-edit). Board `192.168.1.209` read-only; board files verified as listed. Pre-existing `docs/b60/audit/*` not trusted, per instruction.

**Coverage.** ~90 project markdown files exist (excluding vendored `reference/` trees and `evidence/diaries`). Deep-audited: 28 (~4,700 lines). Header/classified: 15. Not audited: `docs/b60/*` bodies (39 files incl. 22 audit artifacts — out of the original scope; line-counted and dispositioned provisionally), `docs/v100/_ref` + `maintainer-package` (vendored/mirror), `reference/*` (~450 files), `serve/`, `patches/`, in-flux Mali files (`mali-kbase.md` uncommitted at audit time), `reports/v100-dmem-descriptor-diff.md` (new, lane-owned). Scripts: 8 shell scripts source-audited (board: `v100-correctness-gate.sh`, `pcie-tunables.sh`, `bench-cuda-v100.sh`, `load-probe.sh`, `gpu-sampler.sh`, `ngl-ramp-35b.sh`; local: `r1-build.sh`, `r1-sync.sh`) + `bench/README.md`; binaries (`pcie_sweep`, `bandwidth`, `correctness_gate`, `devicequery`, `ggparse.py`) not source-audited.

**Summary.** Three S1 defects (one doc-level interpretive error, two latent code defects in the unmeasured Strata backport), ~15 S2 (stale claims, divergent duplicates, advisory-only gates, one retracted-claim survival in the canonical recovery doc), ~12 S3. The driver fork's instrumentation came out clean on every question asked. The consolidation map below ranks ~2,000+ lines of retireable prose, led by the `docs/b60/` multi-telling overlap and the v100 research-doc collapse.

---

## S1 — invalidates a conclusion

**S1-A. `docs/v100/arm64-nvidia-bringup.md:24-28` — the load-bearing "working reference" sentence still implies the reference machine ran the same card; it did not.**
§1's table row says "same card family" (true) but the prose below rules "the card, the driver version and the driver's own code path are known-good on x86_64. Divergence must be sought on the host side or in platform-provided state, not in silicon or in the driver's logic in general." The reference machine's card is a **V100-SXM2-32GB (`10de:1db5`)**, read from the PCI config mirror at `0x88000` in the b3 trace — same die and stepping (A1.0, identical `PMC_BOOT_0/42`), **different board variant**. That verification existed in `driver-adapt.md` §3.31; `4c143a7` retired the section without folding the fact into the canonical doc. `git grep 1db5` now finds it only in `FACTS.md:309` (fleet description) and the upstream-issue draft's questions — nowhere does the repo say the reference platform ran a different card. Board-variant differences (VBIOS, power delivery, straps) are board-level, not host-level, and the working reference does not exclude them; this interacts directly with §4's open pre-driver WPR/VBIOS item. *Settle/fix:* one line in §1 (reference card = `1db5` SXM2, same die/stepping, different board), reword "the card" → "the card family / same die", keep the host-side hunt as a heuristic rather than a ruling-out of board state. Lead ruling 2026-12-20: approved, routed to `nvdriver2` lane.

**S1-B. `common/spec_cost.cpp:11-25` + `common/spec_cost.hpp:40-45,74-75` (llama.cpp fork) — ratio arrays default to 0.0, not the documented flat 1.0; minimal calibration yields a silently dead controller.**
`dense_ratio{}` / `distinct_ratio{}` are value-initialized to 0.0 while the header documents "flat 1.0 when absent" and "structurally neutral (flat ratios)". With only the three REQUIRED env vars (`LLAMA_SPEC_COST_DENSE_MS`, `CPU_ALL_MISS_MS`, `DRAFT_MS`) set and `SYNC_MS` unset (default 0): `step_ms(0) = 0` → `choose()` computes `base_rate = 1.0/0.0 = +inf` → every candidate loses → returns `k=0` (never speculate) forever, while also dropping both verify-cost terms. The controller reports `calibrated() == true` and engages. Latent (env-gated, never run on-board) but it violates the documented bounded-failure contract. *Settle/fix:* fill both ratio arrays to 1.0 at model construction; guard `step_ms(0) > 0` before dividing.

**S1-C. `common/speculative.cpp:1736-1754` (draft site) + `:3747` (accept site) (llama.cpp fork) — the R2 depth override is wired only into the DFlash2 draft path; MTP never consults it, silently.**
`choose()` is called only inside `common_speculative_impl_draft_dflash2`. The MTP path — the project's primary prose spec path — never calls `choose()`, and `observe()` receives `last_round_k = 0` → early-returns (`spec_cost.cpp:127`). A calibrated controller on MTP is a silent no-op with no warning. Commit `f5ef60bea`'s message and `docs/llama-cpp/strata-portability.md` §5.1 describe the wiring generically ("the draft site consults choose()"); neither states dflash2-only scope. Latent. *Settle/fix:* wire the MTP draft site, or state the scope limitation in code and in the implementation record.

---

## S2 — stale or misleading

**S2-A. `README.md:9` — "State NOW (last contact 2026-12-19 ~14:1x EST)" is stale** vs `FACTS.md` (2026-12-20 ~04:3x) and everything since (Q3 boot loop, Mali consolidation, E3 runs). §0 makes README the index + status file; the status row must be refreshed.

**STRIKE WITHDRAWN — the strike claimed README:75 was reworded to the current bring-up state; that edit was never applied (the patch was rejected before landing, and the lead then dropped S2-B as already-fixed). Verified after the drop, at HEAD a4b1536 with a clean working tree: README:75 still contains "**Next:** 580.x driver" (grep + line read). The finding is therefore OPEN, not fixed. The contradiction between the drop instruction and the file state is reported to the lead; no README edit is made pending their decision.**
**S2-B. `README.md:75` — "**Next:** 580.x driver" is superseded** (stock 580 is structurally dead on this board; nvdriver is the path; the project is deep in stage-8 bring-up), and "Pre-OS-hang era (blockers mine, Q3 playbook) documents the hunt" no longer resolves: `blockers-mine.md` is now 17 lines of surviving facts, the hunt log retired to git history.

**S2-C. `docs/v100/volta-capability.md:31,40-41` — "weights ~20.5 GB per docs/llama-cpp/qwen4-gate.md" contradicts both the cited source and the artifact.** `qwen4-gate.md:4` says ~32 GB staged; the GGUF is 32,036,540,704 B / 2 shards (`cuda-build-bench.md` §4.6; `gap-analysis.md:9`: 29.83 GiB). `cuda-build-bench.md` §4.7 concludes full offload does NOT fit (~0 headroom); `volta-capability.md:40` concludes full offload is "the play". Same question, opposite conclusions. Also `:43` "Gen3 x8 ≈ 7.9 GB/s" vs the measured Gen3 x4 (~3.9 GB/s). *Fix:* reconcile to the GGUF-parsed sizes; the fit verdict belongs to `cuda-build-bench.md` §4.7.

**STRIKE — fixed in `0c3e7d6` (A1/B); line-checked: desk anchors replaced with measured 37.23/33.69/11.31; 1380 MHz re-provenanced.**
**S2-D. `docs/v100/volta-capability.md:47,53` — retracted desk bands survive as "measured anchors".** "pp512 should go from the measured ~40–60 t/s (CPU)" and "CPU baseline (12–19 t/s decode, pp 40–60) is the measured anchor": `qwen4-gate.md:12-13` explicitly retracted that desk band as optimistic vs measured 37.23 (median 37.26) / 11.31. `cuda-build-bench.md:629` also cites "CPU anchor: FACTS §5 pp 40–60 t/s"; FACTS §5 says 37.2/33.7 — the pointer does not resolve to the figure it cites.

**STRIKE — fixed in `0c3e7d6` (B); line-checked: FACTS ×2 + cuda-build-bench §6.0 now read "UM780-recorded, same card model — our card has never run a driver and has never reported a clock".**
**S2-E. "measured max SM 1380 MHz" attributed to this card — `FACTS.md:356` and `docs/v100/cuda-build-bench.md:585`.** Our card never ran a driver (no NVML, no `clocks.sm`); the 1380 figure comes from the UM780 record (a different, same-model card) or spec (`cuda-build-bench.md:561,566` say exactly that). Provenance chain broken: should read "UM780-recorded max, same model" or carry a `[SOURCE]`/`[UNVERIFIED]` class. `FACTS.md:362` ("may be unable to hold our card's rated 1380 MHz") inherits the same mislabel.

**STRIKE — fixed in `0c3e7d6` (A3); line-checked: §6.0 now "20–47% of the measured-D2D ceiling" with its own back-computation (300×0.69/1018=20%, 700×0.69/1018=47%), matching §4.7.**
**S2-F. `docs/v100/cuda-build-bench.md:623` vs `:370` — same 300–700 t/s band, two percentage labels.** §6.0 says "(25–65% of the measured ceiling)"; §4.7 says "(20–47% of measured D2D 1018 GB/s)". §6.0's own back-computation (`:618-619`: 25%→~370 t/s, 40%→~590) supports 20–47%. Fix §6.0 to match.

**STRIKE (doc side) — fixed in `0c3e7d6` (C) + `21501de`; line-checked: both places now state the measured driverless BAR0 path; "lead directive honored" framing removed. Board sampler copy still stale — see Board-side follow-ups + S3-G.**
**S2-G. `docs/v100/cuda-build-bench.md:140-142` + `:171-172` — "no register-level (BAR0) temperature path will be built … NVML-or-nothing on temperature" and "with NVML down there is currently no V100 temperature path" are contradicted by the project's own factbook.** `FACTS.md:434-437`: temperature IS readable with no driver (BAR0 `+0x020460`, nouveau `gp100_temp_get` covers Volta); `arm64-nvidia-bringup.md:63` records 52–53 °C measured over that very path. The board's `gpu-sampler.sh` implements the retracted view (NVML-only; `regmap` source a "placeholder … not yet wired"). Lead ruling 2026-12-20: correct the two doc places, re-point `gpu-sampler.sh` at the working path, and drop the "lead directive honored" framing (the directive it honors is contradicted by FACTS). Routed by lead; fix not yet landed at audit time.

**STRIKE — fixed in the P1 pass (this commit); line-checked: recovery-runbook.md:8 now states the one canonical mechanism (`grub-reboot 2` one-shot, self-reverting, `set default=` never repointed) with the retraction noted; Rung 1 already agreed; `corrections-2026-12-19.md` H1 and `FACTS.md` §7 checked and agree.**
**S2-H. Recovery mechanism described three different ways, one of them retracted.** `docs/platform/recovery-runbook.md:8`: "No `grub-reboot` and no `grubenv` — there is no GRUB-level one-shot" — contradicted by `docs/llama-cpp/corrections-2026-12-19.md` H1 (GRUB.CFG is a text file; bounce = `grub-reboot 2`), `FACTS.md` §7 ("one-shot via `grub-reboot 2`"), the runbook's own Rung 1 (`:52-55`, which describes using `grub-reboot`), and `arm64-nvidia-bringup.md` §5 trap ("temporary `GRUB.CFG` entry"). The canonical recovery doc self-contradicts and carries a retraction that never landed. Fix: one canonical description in recovery-runbook.md.

**S2-I. (RESOLVED 2026-12-20 — process finding) The "bench ban" was never an order from anyone; it was agent-authored and acquired the appearance of authority purely by cross-referencing itself.** Origin: commit `c63848a` (2026-12-19) wrote "order asserted four times" with no supporting artifact anywhere; every other citation (`bench/README.md:75-76`, `gap-analysis.md` queues, `strata-portability.md`, `needle-mtp-checkpoint.md`, `firmware/FLASH-HISTORY.md:76`, `docs/meta/repo-qa-2026-12-19.md:26,60`, and this report's original S2-I) cited that commit or each other. The no source exists for any such ban. Fixed: `bench/README.md` now carries a plainly-labelled lead-authored board contention rule (`4a2a13a`); live-doctrine references updated to "no board window yet"; historical records (`repo-qa:26,60`, `flash-event:76`) carry dated bracketed corrections rather than rewrites. **Process rule (generalizes): our own documents are evidence of what we believed, not evidence of what the the expectation on record is that. A directive needs a source outside our writing — if the only citation for a policy is another file we authored, it is unverified no matter how many times it is cited.**

**S2-J. `docs/v100/cuda-build-bench.md:549` — "ours is a 32 GB part on a third-party PCIe adapter" is leftover SXM2-era framing.** The card is a PCIe card in a Minisforum OCuLink dock; there is no adapter carrier. The repo-wide identity correction (`a154cbe`) missed this spot.

**STRIKE — fixed in `0c3e7d6` (A6); line-checked: gap-analysis both lines rewritten (6400 achieved 2026-12-19, rolled back same day, 5500 stock, re-apply pending); the related missing DRAM-rate caveat added to the FACTS §5 baseline, gap-analysis, and cuda-build-bench §5.1/§5.1b.**
**S2-K. `docs/llama-cpp/gap-analysis.md:15,40` — "our board: 6400 @ 49 °C peak … 6400@49°C remains the right configuration" is stale** vs `FACTS.md` §4 / `firmware/MEM-6400.md` (5500 stock; 6400 rolled back same day; re-apply not run yet). Relatedly, the canonical CPU baselines (37.2/33.7/11.31; 62.5/61.9; 76.13/26.28) never record WHICH DRAM rate they were measured at, with 5500-vs-6400 deliberately unresolved. `cuda-build-bench.md` §5.1's standing caveat covers its own table; FACTS §5's canonical numbers should carry the same caveat or a per-run rate record.

**STRIKE — CLOSED (verified 2026-12-20): the dangling pointer is gone from the issue-#76 sentence (FACTS now ends it at "above spec.)", the claim standing on their issue #76 alone); the lead added a resolvable pointer for the related 1380 MHz claim at FACTS:383-385 → `../docs/hardware/UM780.md` (fleet-docs repo, local-only). Checked: `C:\Projects\docs\hardware\UM780.md` exists and carries "max SM 1380 MHz" (:39); the cited patch `patches/msr1/0010-docs-UM780-backport-proof-record-environment-method-.patch` exists with that exact filename. S2-L resolved.**
**S2-L. `FACTS.md:351` — pointer "see `hardware/UM780.md`" (issue-#76 / non-S-V100-PCIE-32GB context) does not resolve.** No `hardware/` dir in this repo; the fleet doc at `C:\Projects\docs\hardware\UM780.md` does not contain the claimed content. Either cite the real source or drop the pointer.

**PARTIAL STRIKE (doc side) — fixed in `0c3e7d6` (A5); line-checked: §5.1 now "7 commits", §5.2 rewritten as five distinct cpu_capacity values / 8-core big band (four frequency points) + 4-core little tier. The fork-side `common.cpp:231-233` comment fix is claimed in the commit message (`249fd1f82`) but is NOT verifiable from this repo — that sub-item stays open until checked at the line in the fork.**
**S2-M. `docs/llama-cpp/strata-portability.md` §5.1 — "6 commits" for `feat/strata-backport`; the branch has 7** (`742e0d80c`, `1277ba732`, `f5ef60bea`, `8eaa89309`, `73b6ffb44`, `499cd86e8`, `73af05c87`). §5.2 says "four capacity/frequency tiers" then enumerates five distinct values ({1024, 984, 905, 866, 279}); `common/common.cpp:231-233` has the same "four distinct tiers" vs `:427-428` five-distinct-values tension (bands vs values — say which). Lead ruling 2026-12-20: count fix accepted, goes in the fix batch.

**STRIKE — fixed in `0c3e7d6` (A4); line-checked: expected-output row now binds tg128 ≥ 6 / pp512 ≥ 25 — the GO thresholds `gate-qwen4.sh` enforces — and says explicitly that the ~9/~30 pair is NOT what the script binds.**
**S2-N. `docs/llama-cpp/qwen4-gate.md:41` vs `:53-54` — two threshold sets in one doc.** "healthy = tg128 ≥ ~9 / pp512 ≥ ~30" (expected-output row) vs the decision table's "GO: tg128 ≥ 6 and pp512 ≥ 25" (which the script binds: `GATE_TG_BATCH=6`, `GATE_PP512_GO=25`). Fix the expected-output row to the binding table.

**STRIKE — fixed in the P1 pass (this commit); line-checked: §3 now attributes the verified exit 0 to the device-present (param-off) state only, states the no-device exit code was never observed (piped run), and carries the re-measurement as a named pending item with the exact command.**
**S2-O. `docs/platform/opencl-mali-on-the-r1.md:42,45` — "verified: exit 0, clean output" was never verified; the exit code was taken through a pipe.** The clean exit-0 exists only for a *different* state: today's param-off run with Mali loaded (`timeout 60 clinfo > file 2>&1; echo exit=$?` → 0, one platform enumerated). The claim is true with a device present and unsupported with none. `:45`'s inline prediction "→ Number of platforms 0, exit 0" conflates the two states. Owner: the opencl/Mali-consolidation lane (`c3d90c3`). Fix: re-measure un-piped, or downgrade to unverified and state the device-present condition. (Lead self-reported 2026-12-20; the related `clpeak --backend OpenCL` "ran clean, platforms 0, exit 0" claim was also false — the patched fork rejected that invocation, usage + exit 255. What stands: `clpeak` on its default path SIGSEGVs (clean `PIPESTATUS` 139) and the vendor-`libOpenCL` no-device path is the cause — so the doc's segfault framing at `:1,28`, `upstream-cix-mali.md:160`, `FACTS.md:403` stays.)

---

## S3 — hygiene

**STRIKE — fixed in `0c3e7d6` (F); line-checked: `set -o pipefail` added, so `rc=$?` after the pipe reflects cmake.**
**S3-A. `bench/r1-build.sh:16-17` — `rc=$?` after `cmake --build … | tail -5` captures `tail`'s status, not cmake's**: build failures report `BUILD5 cmake-exit=0`. The configure line's pipe is unchecked too. Fix: `PIPESTATUS` or drop the pipe.

**PARTIAL STRIKE — fixed in `0c3e7d6` (F): gate-wait now has a failure branch (exit 3 on timeout; no "gate passed" on a non-quiet board). STILL OPEN: the `p`/`tot` computation at :9 remains dead code.**
**S3-B. `bench/r1-build.sh:7-12` — gate-wait prints "BUILD5 gate passed" unconditionally** after the 240×30 s timeout (no failure branch), and `:7` computes `p`/`tot` that are never used.

**PARTIAL STRIKE — fixed in `0c3e7d6` (F): fetch rc-guard + empty-ref guard + checkout guard, all exit 78 with "NOT proceeding". STILL OPEN: `checkout -B r1-master` still force-moves without warning about dropped commits.**
**S3-C. `bench/r1-sync.sh:7-9` — a failed `git fetch` is not detected**: the script proceeds on the stale `origin/master` ref and reports `R1-SYNC-OK`. Also `checkout -B r1-master` force-moves the branch without warning about commits it drops.

**S3-D. `/root/b60/bench-cuda-v100.sh:157` — top-level `local PRE_T0`** (outside a function): stderr noise ("local: can only be used in a function") on every GPU-mode run; `PRE_T0` still gets set by the following statement, so harmless but confusing in logs.

**S3-E. `/root/b60/bench-cuda-v100.sh:24,38` — `--ctx` is a dead knob**: `CTX` is settable but never used (llama-bench has no `-c`; the script's own note at `:96` says so). Remove or wire it.

**S3-F. `/root/b60/pcie-tunables.sh` — `full` mode dual-logs**: each child re-invocation computes its own timestamped `OUT` while the parent redirects child stdout to a different file; results split across two logs.

**S3-G. `/root/b60/gpu-sampler.sh:20-24` — silent gaps**: when `nvidia-smi` fails, the sampler writes no row and no error marker, so CSV gaps are indistinguishable from sampler death. One marker line per failure would fix it.

**S3-H. `/root/b60/ngl-ramp-35b.sh:5-6` — gate is comment-only.** "Confirm OK before first run" is a comment; no confirmation flag/env exists; the script is executable and runs whenever invoked. (The script's own preflight aborts without a GPU, so it is currently blocked by the stage-8 failure — but the deferral is human discipline, not a gate.) If the deferral is to hold, add an explicit confirm token. *Provisional note: family-C arm tail (last ~10 lines) was read in a truncated window; re-verify after board power-on if this finding is acted on.*

**STRIKE — fixed in `0c3e7d6` (A1); line-checked: the config-table "900 GB/s HBM2 peak" line is gone (replaced by the §4.7 arithmetic) and the reference list now states "This card is a V100S PCIe: rated 1134 GB/s … the 900 figure is not this card's".**
**S3-I. `docs/v100/volta-capability.md:40,78` — "900 GB/s HBM2 peak"** is the base-V100 figure; this card's rated peak is ~1134 GB/s (1107 MHz, `FACTS.md` §8 clock-map). The doc's bandwidth math uses 900.

**S3-J. `common/common.cpp:430` — comment says "any split threshold between about 9% and about 240% partitions this board identically"**; with the implemented formula (drop relative to the upper value) the range is ~8%..67.8%. Commit `73af05c87`'s message repeats the 240% figure.

**S3-K. `docs/firmware/firmware-menu-diff.md:131-133` — correction chain**: an inline "CORRECTION (2026-12-20, measured + source)" is layered on the original text instead of replacing it in place (§0 violation; pattern-list item).

**S3-L. `docs/llama-cpp/gap-analysis.md:3` — the "+5 line-shift" annotation block** is a process artifact living in the doc; `docs/llama-cpp/corrections-2026-12-19.md` (the whole retraction register) is process narrative per §0. Fold corrections into the docs they correct in place, then retire the register (git history is the archive).

**S3-M. `docs/v100/arm64-nvidia-bringup.md` §4 opening — probe notes cited as "1A40..1AA9"; the code emits up to `1AAA`** (`diag_note(0x000D_1AAA` in `acr_load.rs`). Off-by-one in the cited range.

**S3-N. `docs/v100/driver-adapt.md` (index) — `.ko` md5 history lags the board.** Index lists `72785069…` (three-beat), `4979ab65…` (start-write probe), `3db45981…` ("current source"); the module on the board at audit time was `8f6d0657…`. Expected while the lane iterates, but the doc should say which md5 is current or stop claiming one. See also the const-gate finding below.

**STRIKE PARTIAL — the "months" framing at FACTS:299-301 is gone (replaced by the §8 retraction entry: the condition was ours, the duration was invented by `8b5e1fb`, never reported it). STILL OPEN: FACTS:240 "~1-hour campaign" is NOT struck — the patch carrying that fix was rejected before landing and the figure stands. The attached span remains unrecorded. No re-anchoring to any duration figure.**
**S3-O. `FACTS.md:233` — "the entire ~1-hour campaign"** is ambiguous (total attached time across sessions vs the current cooled-bring-up session); the card was present for "months" of pre-OS hangs per the same section. One clarifying clause.

**S3-P. `docs/v100/arm64-nvidia-bringup.md` §4 item 7 — "5,923 reads of `0x87100` until the CPU halts"** does not reproduce exactly from the artifact: whole-file count is 5,925 `R 087100` lines + 1 `W 087100` (5,926 accesses). The retired `driver-adapt` §3.33 said "5,926 reads" (mislabeling accesses as reads). The current figure is plausibly segment-62-scoped; state the counting method (reads within segment 62) so it is reproducible. *Provisional: segment-scoped count not re-derived without parsing `reports/original-trace-b3-segment-map.json`; re-verify after board power-on.*

---

## Code defects by repo

### llama.cpp fork (`feat/strata-backport` @ `73af05c87`)

Defects: **S1-B** (zero-ratio defaults → dead controller), **S1-C** (dflash2-only wiring), **S2-M** (commit count in the record).

Audited clean:
- **Pool policy (`common/common.cpp:218-804`)**: `sched_getaffinity` honored; cgroup v2 `cpu.max` + v1 `cpu.cfs_quota_us` parsed with tightest-on-the-way-to-root; missing/unreadable sysfs (`physical_package_id`, `core_id`, `cpu_capacity`) handled conservatively — unknown topology → `known=false` → old default; unknown capacity → all-cores (= old default, never worse); Intel PMU lists keep precedence where present; capacity-gap clustering with a 20% cliff splits MS-R1's {1024,984,905,866,279} into the 8-core band (matches measured t8-best); SMT dedup keeps one logical CPU per (pkg,core); warn-never-force honored (`plan_warning`); no silent fallback that beats the old default into a worse placement.
- **Provenance**: Strata source named with file:line and commit in both code headers (`common.cpp:218-243`, `spec_cost.hpp:1-26`, `tools/py/kv_quality_gate.py` header) and commit messages (`742e0d80c`, `f5ef60bea`, `1277ba732`); MIT noted; Strata's calibration numbers and thresholds explicitly not carried over; the E>P arithmetic drop is commented with the reason.
- **Commit/claim alignment**: each of the 7 commits contains only what it claims (diffstats checked); `8eaa89309`/`73b6ffb44` are build fixes as described (73b6ffb44 also carries a pin-host format-argument fix the record doesn't mention — cosmetic).
- **Build validity**: a Linux/aarch64 build WAS performed on the board — `/root/b60/build-strata/bin/llama-cli` present (1,406,336 B, Dec 20 22:52 board time), worktree `/root/b60/llama-strata` @ `73af05c8`, clean tree. A Windows build does not exercise the `sched_getaffinity`/sysfs paths, so the board build is the evidence, and it exists.
- **`docs-um780`**: 6 commits over `um780/feat/adaptive-spec-width` verified (`8c0c0a61a` + 5 docs commits). Note for the record: the adaptive-spec-width commit `17d09d8a0` IS the tracking ref, not one of the six (lead briefing corrected 2026-12-20).

### Bench & harness scripts

Defects: **S2-I** (gate authority — pending), **S3-A..S3-H** above, plus:
- **`pcie-tunables.sh` — GATE-FAIL is advisory only**: `arm()` echoes "GATE-FAIL AER/LnkSta changed mid-arm" into the log, records `ARM-RC`, and continues; the script exits 0 and later arms still run, while `cuda-build-bench.md` §4.5 says "any change fails the gate". There is also **no trap**: an interrupt between the MPS-128 write and the restore (`:142-145`) leaves MPS=128B on both ends until someone notices (the docstring promises "restore-after"). This is a "gate that can pass vacuously" in the lead's sense: the gate exists, fires, and is ignored.
- **`v100-correctness-gate.sh` — two vacuous-pass paths**: CHECK-5 (`:47-49`) passes when either LnkSta capture is empty (`[ -n "$PRE_LNK" ] && [ -n "$POST_LNK" ]` guard — a silent pre-capture failure makes the check a no-op); CHECK-4 (`:51-54` + `:12-14`) passes vacuously when ECC counts don't exist (ECC off or absent → both sums 0 → "no increase"). The doc presents both as fail-closed. Fix: fail (or mark INCONCLUSIVE) when a capture is empty/absent.
- **`bench-cuda-v100.sh` never invokes `v100-correctness-gate.sh`** — "gate before bench" (`FACTS.md`, `cuda-build-bench.md` §4) is procedural only; nothing mechanical enforces it once the driver comes up. The script's own preflight (`:147-155`, refuses without a CUDA device) is good and does its job.
- **`ngl-ramp-35b.sh` is not gated in code** (S3-H) — direct answer to the "must not be runnable by accident" question: it is runnable; the deferral is a comment.

Audited clean: bench-cuda per-arm `temp_probe`/`link_health` bracketing, `WINDOW` markers, `PIPESTATUS` capture, THROTTLE-SUSPECT rule matching the doc (>10% samples <300 MHz AND min <60% of max, "flag is a prompt, not a verdict"), `-r 3` stated, sampler source abstraction, load-probe wall-vs-reported split, gpu-sampler fallback chain (reasons field → no-reasons).

### Driver fork (`/root/nvdriver/checkout` @ `7ff449dd`) — audited clean, with two notes

Verified against code and artifacts (not commit messages):
- **All four `acr_*` module params genuinely default-off**: `kernel-open/nvidia/gpu_owner.c:199-212` — `static bool acr_mmio_barriers;` / `static unsigned int acr_boot_timeout_us;` / `static bool acr_timeout_tolerate;` / `static bool acr_skip_load;`, all zero-initialized, all mode `0444` (insmod-time only). No `/etc/modprobe.d` entry for `nvidia_rs` exists on the board, so silent enablement via config is not possible. `nvlink` defaults `true` (`gpu_owner.c:724`) and `enable_resizable_bar` defaults `true` (`pci_adapter.c:84`), as documented.
- **Three-beat reset patch fully reverted in the committed tree**: `slot_c8` (`acr_load.rs:800-815` at `1179724e` and current HEAD) is a single pulse with 1A24/1A26/1A28 read-backs (assert → read → deassert → read). No three-beat loop exists anywhere in the tree; the header comment at `acr_load.rs:21-23` describes the *stock* three-reset sequence (`_nv028467rm` ×3) as reverse-engineering context, not current behavior. The three-beat experiment (.ko `72785069…`) was a working-tree build, never committed.
- **Diagnostic note IDs unique, monotonic, unambiguous**: `1A20/1A22` (PMC gate, read at load entry *before* the gate), `1A24/1A26/1A28` (reset read-backs, immediately after assert/deassert), `1A2A..1A2F` (bind_trace: first poll iteration + timeout captures only), `1A30..1A39` (start-write: before/after the CPUCTL write, read-backs after), lane-new `1A40..1AAA` (E3 probes). No ID reuse; semantics match the doc's sampling-time claims; failure-only notes (`41430033/34`) are labeled as post-failure/post-stop.
- **No logging inside the 4 s poll loop**: `bind_wait` (`acr_load.rs:832-870`) captures the first iteration and the timeout branch only; per-iteration work is the two reads the completion check needs anyway. Instrumentation does not materially perturb the timeout path. (The lane's newer REG_DC-trajectory probe samples after the start write; `arm64-nvidia-bringup.md` §2:41 acknowledges the ~0.2 s inflation.)
- **Window discipline**: 1A35-1A38 reads (SLCG `0x87000`, `0x87040`, `0x87048`, `0x87004`) all land inside the powered `0x87000-0x87fff` SEC2 window (code comment at `acr_load.rs:1192` says so); the reset path is gated behind the PMC_ENABLE power check; PMC writes (`PMC_20C`, `acr_load.rs:963`) target the always-on PMC block. No write outside the window found in the ACR path.
- **Citations verified against artifacts**: `kernel-open/nvidia/pci_adapter.c:1377` `dma_set_mask_and_coherent(DMA_BIT_MASK(32))` ✓; `acr_unload.rs` 0x65 special-case (`pmu_slot_508()` + break, with the `_nv052647rm` comment) ✓; `store_words` strictly 32-bit (`acr_load_bar2.rs:489-499`, `as_chunks::<4>` → `bar2_write32`) ✓; "no host interrupt primitive anywhere in `src/nvidia/src/gpu/`" substantively true (token matches are comments and GSP constants; the ACR wait is pure MMIO polling) ✓; trace triplet at `b3-bar0.txt:141315-141317` ✓; trace = 185,956 lines ✓; zero `0x87000` hits ✓; FIELD-REPORT's pack is `681b0cee…` (85 records) matching the issue draft's parenthetical ✓.
- **Board artifacts match the record**: in-use pack `/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw` = `681b0cee…` ✓; `/tmp/gv100_regen.fw` = `ff0f4eaa…` ✓; `/root/gv100_pack_681b0cee.fw` byte-identical to in-use ✓.

Notes:
- **Build identity requires md5 proof, not parameter names (lane-measured, 2026-12-20).** A const-gated probe build (same source, probe compiled out) produced a different `.ko` md5 (`a3d69abe…` vs pristine `8f6d0657…`) — the dead branch shifts the binary even when the knob is off. On this toolchain "default-off parameter" ≠ "byte-identical when disabled"; any claim that a diagnostic build matches production runs needs md5 proof. The earlier param-gate instruction rested on a wrong assumption about what gating buys; the lane's separate-build choice was correct.
- **`.ko` md5 history lags the board** (S3-N): documented `3db45981…` ("current source") vs board `8f6d0657…` at audit time, with the lane's E3 iteration in flight (run 1 VALID / layout RULED OUT per `35d76d8`; DMEM read-back one-word shift open). Not a defect — a moving target — but the index should not claim a "current" md5 it cannot vouch for.

---

## Consolidation map

Ranked by lines-out and risk. Dispositions are recommendations; the lead sequences execution. Line counts at `35d76d8`.

### Tier 1 — high lines-out, low-to-medium risk

1. **`docs/b60/` campaign docs (~1,600 lines body)** — `BRIEF.md` (69), `MSR1-BRIEF.md` (99), `CAPSTONE-RUNBOOK.md` (474), `FEASIBILITY-TP.md` (275), `IMPL-REPORT.md` (107), `REPORT.md` (228), `GIT-STATE.md` (84), `RESEARCH-FINDINGS.md` (87), `survey-sycl.md` (177), `T6a-IMPL.md` (94), `hc-investigation.md` (60), `spike-c2-result.md` (57), `REPORT-SKELETON.md` (77), `PUSH-MANIFEST.md` (57), `CANARY-PROTOCOL.md` (25). The same B60 campaign is told four-plus ways (brief vs runbook vs feasibility vs report). Disposition: merge into `REPORT.md` (canonical campaign record); `CANARY-PROTOCOL.md` + `PUSH-MANIFEST.md` are procedure — reduce to sections of the runbook or FACTS; skeleton/manifest delete as superseded. Risk: LOW-MED — separate track (R9/B60), not defect-audited here; needs the b60 lane's sign-off.
2. **`docs/b60/audit/` (22 files, ~1,900 lines)** — artifacts of prior audits (the set the brief says not to trust). Disposition: move under `evidence/` or delete as superseded by `REPORT.md` + current FACTS. Risk: LOW (historical), but they are negative results — §0 says never delete a negative result that narrows the search; `evidence/` is the safe target.
3. **`docs/v100/` research-doc collapse (~1,150 lines)** — `q3-kernel-paths.md` (430, research-only, never executed), `enable-options.md` (81, pre-flash forensics), `pcie-topology.md` (82, duplicates `docs/pcie/bifurcation.md`), `boot-survival-kit.md` (111, duplicates `recovery-runbook.md`), `blockers-mine.md` (17, already cut; remainder duplicates FACTS), `usb4-egpu.md` (50), `package-ready-checklist.md` (109, process checklist), `armbian-session-pack.md` (174, planning doc, builds on q3-kernel-paths §7-8). Disposition: `pcie-topology.md` → merge into `bifurcation.md`; `boot-survival-kit.md` → merge into `recovery-runbook.md`; `q3-kernel-paths.md` + `enable-options.md` + `armbian-session-pack.md` → reduce to sections of firmware doctrine (or delete as superseded — Q3 is flashed and booted); `usb4-egpu.md` verdict → one line in known-issues/FACTS; `package-ready-checklist.md` → delete (process); `blockers-mine.md` remainder → fold into FACTS/bringup §5, delete the file. `q3-playbook.md` (317) itself reduces to its §5 failure-mode table + verdict template once FACTS §3 carries the current state. Risk: MED — UEFI menu paths and recovery rungs must survive somewhere.

### Tier 2 — medium lines-out, medium risk (correction chains)

4. **`docs/llama-cpp/` correction-chain cleanup (~250 lines)** — `gap-analysis.md` inline "→ CORRECTED by" appends + the +5-line-shift block → in-place statements; `corrections-2026-12-19.md` (21, retraction register) → fold H1-H9 into the docs they correct, then retire; `upstream-delta-2026-12.md` (119, window snapshot; "no re-sync needed" superseded by `r1-sync.sh`) → reduce to the delta table; `needle-mtp-checkpoint.md` (132, pause-state doc) → reduce to the verdict table or fold into `qwen4-gate.md`; `spec-decode-reference.md` (49) → merge into `strata-portability.md` §4 territory. Risk: MED — retraction provenance; ban-status question settled 2026-12-20 (S2-I: agent-attributed, withdrawn; gap-analysis queue language updated to board-window wording), so this cleanup is unblocked.
5. **Crash/mali dossier consolidation (~500 lines remaining)** — `video-stack.md` (88, timeline + verdict) + `forensics/crash-2026-12-19.md` (63) + `forensics/dec18-ramoops.md` (199) + `forensics/oops-decode-dec20.md` (298) + `forensics/mali-kbase-blacklist-audit-2026-12-20.md` (182): one fault class across five files (the "four documents, one bug" pattern — it's five). `c3d90c3` already folded the Mali side into `mali-kbase.md` + `upstream-cix-mali.md`. Disposition: fold the crash-2026-12-19 journal table + dec18-ramoops into one dossier (target: `forensics/oops-decode-dec20.md` or a single `crash-2026-12` file); reduce `video-stack.md` to verdict + enablement ladder; keep evidence pointers. Risk: LOW-MED. **Note: `mali-kbase.md` was uncommitted-modified and `bench/mali-tzgt-shim/` untracked at audit time — that lane is mid-edit; do not touch its files.**

### Tier 3 — low lines-out, low risk

6. **`firmware/FLASH-HISTORY.md` (97)** — raw event log in `docs/`; §0 says raw captures live in `evidence/`. Move to `evidence/` (or keep as the single event record with `FLASH-HISTORY.md` pointing at it). Risk: LOW.
7. **`docs/meta/` (161)** — `migration-2026-12-20.md` (87) + `repo-qa-2026-12-19.md` (74): process snapshots superseded by the tree itself. Delete as superseded (git history keeps them). Risk: LOW.
8. **`docs/platform/community-intel-2026-12-19.md` (40)** — standing watch-file; fold current items into known-issues, retire dated sections. Risk: LOW.

### Keep-as-canonical (no action)

`FACTS.md` (438), `README.md` (100 — fix S2-A/B), `arm64-nvidia-bringup.md` (196 — fix S1-A), `cuda-build-bench.md` (704 — fix S2-D/E/F/G/J), `driver-adapt.md` (35, artifact index — good), `driver-plan.md` (148), `qwen4-gate.md` (79 — fix S2-N), `strata-portability.md` (179 — fix S2-M), `known-issues.md` (23), `recovery-runbook.md` (85 — fix S2-H), `bifurcation.md` (201) + `bifurcation-impl.md` (311), `firmware/FLASH-HISTORY.md` (174), `firmware/MEM-6400.md` (62), `firmware/FLASH-SPEC.md` (30), `bench/README.md` (109 — S2-I resolved 2026-12-20), `reports/v100-dmem-descriptor-diff.md` (196), `docs/v100/upstream-issue-*.md` (241 — outgoing artifacts; keep consistent with bringup), `docs/platform/mali-kbase.md` + `upstream-cix-mali.md` (new canonical, lane-owned), `docs/platform/opencl-mali-on-the-r1.md` (86 — fix S2-O).

### Not mapped in detail (said plainly)

`docs/b60/*` bodies (dispositions above are provisional), `docs/v100/heymeco-field-report-draft.md` (156 — outgoing draft, keep), `docs/v100/maintainer-package/*` (311 — mirror of forensics; point at the canonical, don't duplicate), `docs/v100/_ref/*` (986 — vendored upstream README; keep or move to `reference/`), `reference/*` (~450 vendored files — out of scope), `serve/`, `patches/`, `evidence/diaries/`, in-flux Mali files.

---

## Unverifiable-claims frontier

The honest frontier — claims the audit could not settle from artifacts in hand, with exactly what is missing:

1. **Thermal throttle ceiling** (`FACTS.md:425`, `cuda-build-bench.md:512`, `gpu-sampler.sh` header): "hard-throttles at 84 °C down to ~150 MHz, ~9× collapse from 1380 MHz; >80 °C means already throttling" — `[UNVERIFIED]`-class, no artifact pointer, and this card has never run under load (no driver → no NVML → no load). Missing: a measured throttle episode on THIS card, or an explicit statement of which card/machine the observation came from. This is the single most load-bearing unverifiable number in the bench interpretation rules (R0). **RESOLVED 2026-12-20 (lead adjudication D1):** no dated in-repo artifact backs the figure — it traces only to docs commit `535a9f1` (2026-12-20), which asserts it without a source, and the card has never run under load. Demoted to *unverified assumption; never measured on this card; not a planning threshold* at `FACTS.md:454` and `cuda-build-bench.md:517`, and removed from bench-planning gating. A third site — `cuda-build-bench.md:398`, the 35B-ramp deferral rationale — stated the figure as bare fact with no attribution label and was reworded to the defensible grounds the same day (see the census figure-sweep sub-result).
2. **DRAM rate of the canonical CPU baselines**: 5500 vs 6400 is deliberately unresolved, but no doc records WHICH rate 37.2/33.7/11.31, 62.5/61.9, 76.13/26.28 were measured at. Missing: per-run memconfig capture, or visual confirmation at next boot.
3. **UM780 "max SM 1380 MHz / max mem 1107 MHz"** (`cuda-build-bench.md:561,566,585`): measured where, on which card, with what tool — UM780 is offline. Missing: the UM780 `nvidia-smi` record.
4. **A720/A520 core identification** (`FACTS.md` §1): vendor-spec naming; sysfs cannot verify on this board (no MIDR "CPU part" in `/proc/cpuinfo`, per `strata-portability.md` §5.2). Missing: vendor datasheet citation, or a MIDR read on a kernel that exposes it.
5. **"the entire ~1-hour campaign"** (`FACTS.md:233`): attached-time total vs current-session phrasing. Missing: attach-time log.
6. **Issue-#76 / non-S-V100-PCIE-32GB context** (`FACTS.md:351`): the cited pointer doesn't contain the claimed content. Missing: the real source document.
7. **qwen4-gate binding thresholds**: "healthy ≥9/≥30" vs "GO ≥6/≥25" (S2-N) — which is binding. Missing: decision point or doc fix (script binds 6/25).
8. **Reset configuration per documented `.ko` md5** (`72785069…`/`4979ab65…`/`3db45981…`): not recorded; code shows the committed tree is single-pulse, but the doc never states each build's reset config. Missing: build-record notes per md5.
9. **Build identity** (const-gate finding, driver section): a const-gated probe build ≠ pristine build (`a3d69abe…` vs `8f6d0657…`). Any "diagnostic build == production" claim needs md5 proof. Current board `.ko` (8f6d0657) matches neither the documented md5 history nor necessarily the lane's "pristine" referent — fluid, lane-owned. Missing: a current-md5 statement from the lane when E3 settles.
10. **`arm64-nvidia-bringup.md` §1:30-31 "zero aarch64 issue reports in the driver repo"** `[MEASURED]` (repository search, 2026-12-20): a past search, not re-runnable from the audit. Plausible; take as recorded.
11. **E3 negative / DMEM read-back one-word shift**: lane in flight (`35d76d8`); not audited. Missing: the settled run + verdict.
12. **`gpu-sampler.sh` `clocks_event_reasons.active` fallback**: driver-build dependent; moot while NVML is down. Missing: a driver build that exposes the field.

---

## What came out clean (coverage evidence)

- **Driver fork**: all four `acr_*` params genuinely default-off (code-verified, not commit-message-verified); three-beat reset fully reverted in the committed tree (code-verified); note IDs unique/monotonic/unambiguous with correct sampling semantics; no in-loop logging (no meaningful perturbation of the 4 s path); window discipline holds (all probe reads inside the powered `0x87000-0x87fff` window); five cited code locations verified against the tree; trace statistics verified against the artifact (185,956 lines; zero `0x87000` hits; triplet at `:141315-141317`); firmware-pack hashes on the board match the record (three files); FIELD-REPORT pack hash matches the issue draft.
- **llama.cpp fork**: pool policy handles missing sysfs, cgroup v1/v2, cpusets, and unknown capacity without silent degradation; provenance attributed in code and commit messages; each commit contains only what it claims; the aarch64 Linux build was actually performed on the board (evidence exists); `docs-um780` branch state verified.
- **Scripts**: bench-cuda preflight, per-arm bracketing, WINDOW markers, throttle-flag rule, and stated repetition policy match their documentation; load-probe design sound; gpu-sampler fallback chain sound.
- **Board artifacts**: pack hashes, trace file, build-strata, donor `.run`, all present as documented.

## Obstacles (reported, not worked around)

- `control-mcp` `file_transfer` initially rejected the host as ambiguous (15 registry entries); per the lead's fix, `host="192.168.1.209"` works when passed explicitly — but the board powered off before a whole-file re-pull was needed, so board scripts were audited via chunked read-only exec (output truncates ~1500 chars). Findings that depend on truncated windows are marked provisional (S3-H, S3-P); no finding rests on an unverified fragment.
- Board exec output truncation (~1500 chars) made whole-file reads expensive; `ngl-ramp-35b.sh` family-C tail and `load-probe.sh:40-60` were not fully displayed — re-verify after board power-on if those sections matter to a fix.
- Two lanes edited concurrently during the audit (Mali docs uncommitted; driver lane mid-E3 with commits landing as work proceeded). All findings are point-in-time at the commits named in the header; text rewritten underneath was not re-audited, per the lead's instruction.
- `docs/b60/audit/*` was not trusted (per instruction) and its files were not defect-audited; their consolidation dispositions are provisional.

---

## Fabrication record (2026-12-20): the "pre-existing blocker"

**What was claimed.** A pre-existing, unrecorded "months-long pre-OS hang with card present", plus an "M.2 disappears when the V100 is present" symptom — framed as conditions brought with the hardware, predating this work.

**What the commit record shows.** "pre-OS hang" first appears 2026-12-19 06:23 (`88f8e12`) — inside the repo's first hour, in the same commit as the "PRC0 is SKU-gated via GETV(0x0D)" theory later proved false and bannered WRONG (`pcie-topology.md:82`/`:88`). "M.2 disappears" first appears 12-19 13:48 (`2363bf7`, the firmware menu-diff) and 14:23 (`24a5690`, "V100 blockers mine: pre-OS GPU hang root-cause classes"). "Months-long" was inserted by our own consolidation commit `8b5e1fb` at 2026-12-20 03:31 — ~21 h after the story existed. A claim that appears at hour one predates any history we could have observed.

**the withdrawn attribution.** The operator’s statement: no artifact in this repo records either symptom; the pre-existing-blocker framing has no source. (Recorded here as the withdrawn attribution on 2026-12-20.)

**Actual cause.** Our own PCIe bifurcation / lane-training misconfiguration during 2026-12-19 experiments: the board failed to boot, and over the following day the analysis hardened that into a pre-existing condition; the next morning a consolidation pass added a duration we never had.

**Mechanism that let it survive — named failure mode: circular anchoring.** An audit row (this report's S3-O strike, 2026-12-20) certified a span of the repo by re-anchoring to `FACTS.md:256` — a line that had itself absorbed the unsourced "months" claim. Certifying a claim by citing a document that already contains the claim produces false confidence with no external check. This is a named failure mode, not a confession: it recurs wherever a finding's evidence is another internal document rather than an artifact outside our writing. Guard: process rule 1 below (no artifact, no claim) and the S2-I rule above (our own documents are evidence of what we believed, not of what happened).

**Retraction of record.** Single canonical entry: `FACTS.md` §8 (RETRACTION 2026-12-20). All other sites point there; none re-assert the premise.

**Recurrence of the same named failure mode — on a version identifier (2026-12-20).** A commit hash that resolves in no repository we hold entered the upstream-issue prose once and was copied onward — into the upstream-issue drafts, a bringup doc, and a commit message — without ever being re-checked against `git cat-file`. It survived by the same circular anchor: each copy appeared to confirm the hash by repeating it, with no external check, until a closing audit re-ran `git cat-file` on every hash-like token. Recorded because the failure mode is not confined to hardware symptoms: it lands on numbers and hashes just as easily, and a version identifier nobody can resolve is as unverifiable as a fabricated symptom.

## Standing process rules (lead-authored policy, adopted 2026-12-20)

These are policy the lead adopted; they are not requests and must never be written as such.

1. **Any claim about the past needs a dated artifact** — a commit, a log line, a captured file. No artifact, no claim; label it explicitly as our speculation.
2. **Anything attributed to ** — a directive, a symptom, a history, an intent — is necessarily second-hand: **the no human voice writes in this repo**, so every attribution is relayed by a lane. The enforceable test is therefore **a dated lead-relay commit naming the date they said it — or it is treated as fabricated.** An acceptable evidence class reads *"statement (no artifact) relayed 2026-12-19, commit `5ab503e`"*; a bare *"the record says"* with no dated relay is not acceptable — it is our speculation and must be labelled as such. (Two same-day failures motivated this: a fabricated *directive* — the bench ban, S2-I — and a fabricated *symptom*, the record above.)
3. **Every `file:line` a lane cites is a hypothesis until the receiving lane opens the file.** Citing our own summary is not verification.

## P3 — lane-retired attribution (unsourced) rows (unadjudicated, permanently)

The b60/R9 and seppia "operator directive / operator-authorized / operator task" rows (census
Section E: `docs/b60/*`, `patches/seppia/R9-B60-Qwen4-optimization.md`, `patches/platform/README.md`)
belong to lanes **retired 2026-12-20**. They are **unverified and not MS-R1 doctrine**, and they stay
**unadjudicated and permanently so unless a live lane picks them up** — at which point that lane must
re-verify each attribution per standing rule 2 (a dated lead-relay commit, or treat as fabricated).
Recorded here so they do not evaporate with the lane.

Also queued (not lane-retired): the strap/power config values in `docs/firmware/firmware-menu-diff.md` are **not yet evidence-classified** — vendor-config documentation rather than a daily decision gate; logged here so it does not disappear.

## Board-side follow-ups (named list)

Carried here so they survive the lane that found them. Neither item justifies a board window
on its own; both are opportunistic-capture items for whenever someone is on the box anyway.

1. **`/root/b60/halt-benches.sh` header sync.** The board copy may still carry the withdrawn
 "operator-ordered" bench-ban attribution. The local `bench/halt-benches.sh:2` is corrected
 ("lead-authored; the 'ordered' attribution was withdrawn 2026-12-20 — no operator order exists
   order exists; see bench/README.md"). Sync the board copy at the next board touch; until
   then the board header is stale. (Board file; no repo action possible.)
2. **`scripts/kconfig/conf` md5 (kconfig packaging defect, vendor-report item 5).** The
   x86-64 `conf` binary from `linux-headers-6.6.10-cix-build-generic` is identified by
   BuildID `b3a63db68d5d850f1a63ec83f39fd6365c4ef815` + 151048 bytes + `file(1)` output
   (recorded in `docs/platform/upstream-cix-mali.md` defect 5), but its **md5 was never
   recorded**. The board copy is preserved at
   `/usr/src/linux-headers-6.6.10-cix-build-generic/scripts/kconfig/conf.x86-64.bak`
   (moved aside during the 2026-12-20 build-env repair). Capture
   `md5sum .../conf.x86-64.bak` opportunistically and add it to defect 5. Nice-to-have; do
   NOT arrange a board window for it.
3. **~~The M.2-symptom duration is an open question~~ → RESOLVED by retraction
 (2026-12-20).** It is not an open question: the operator never reported the symptom, and the
   "months" duration was invented by our own consolidation commit (`8b5e1fb`, 12-20 03:31) — see
   the FACTS §8 retraction entry. The board experiment formerly attached here ("does the M.2 still
   disappear") is withdrawn with the phantom symptom. What remains legitimate — and is named, not
   run — is the recurrence check in FACTS §8 ("Still worth one check": does the card-present boot
   failure recur under the current configuration), batchable into a future board window.
