<!-- STATUS 2026-12-21: findings verified and acted on. Disposition of every item, including the errors found in this very file, is in ../meta/consolidation-2026-12-21.md. Several "does not exist" statements here are now stale (patches/strata/, mali-thermal-gate.sh, the deleted temp trees). Do not re-run this audit; read the consolidation record. -->
<!-- legacy-paths -->
Some citations below deliberately quote a **wrong** path (e.g. a `.log` where the archive is
`.txt`) because the wrongness IS the finding; `tools/md-link-check.py` classifies them as
legacy-declared rather than missing. Read the consolidation record for what was fixed.

# Claims audit 2026-12-21 (auditor-claims, X1/qwen4-35b-a3b)

Method: every judgement below was checked by opening the cited file on this disk. No board, no
network, no git writes. Line numbers refer to the files as they exist now.

## Verdict at a glance

| Area | Claim as documented | Artifact status | Verdict |
|---|---|---|---|
| 1 — Mali | tzgt shim closes the thermal-name gap; `mali_kbase` probes clean with default params (power model on) | Strong: source + run record + console captures + clinfo (`evidence/mali/`, `reports/mali-clinfo-param-off.txt`) | **Backed for exactly what it claims** — a clean probe, not video. No display/video artifact exists anywhere; no doc claims the shim gives video (one doc explicitly disclaims it). the standing observation holds: still no video, and nothing on disk ever claimed otherwise. |
| 2 — V100 | Stage-8 ACR fails; locus pinned to the BAR2 window data path; everything else excluded | Strong: 6 dmesg captures in `reports/evidence/`, 5 reports, vendor trace in-repo | **Backed.** Progress is diagnostic (exclusions + locus), not functional. No CUDA run, no NVML device, no benchmark t/s from this card exists — and no doc claims one. |
| 3 — Strata backports | "7 commits" landed, board-built, correctness-gated | Partial: the git log is real but has **8** commits; build verified by the 2026-12-20 audit; **zero** perf artifact | Code is real. "Tested/benchmarked" = **no**: no measured performance number for the backports exists anywhere in this repo, and §5.1's list is one commit stale. |
| 4 — Mali thermal rule | "compute windows still log thermal_zone4 and abort at 85 °C" | **None.** Prose only. | **Not wired up.** No executable samples thermal_zone4, nothing aborts at 85 °C, nothing kills a workload on heat, nothing writes `/sys/cix_fan/mode`. `bench/gpu-sampler.sh` exists but is a passive V100 sampler with no threshold, and its "NOT YET RUN ON HARDWARE" header is true. |

## Area 1 — Mali

**Claim under audit.** The tzgt shim "fixed" the iGPU; still no video as of 2026-12-20.

**(a) The error chain the shim fixes.** Q3 DSDT binds the GPU to thermal-zone name `"tzgt"`;
Linux registers every AML zone as type `acpitz`, so `mali_kbase`'s
`thermal_zone_get_zone_by_name("tzgt")` fails −ENODEV (−19) → power-model recalc −517 →
`IPA initialization failed` → `Continuing without devfreq` → (with the sky1 power model on, the
shipped default) `sky1_power_wq` → `kbase_get_real_power_locked+0xc8` dereferences NULL+0x10 →
oops → panic → dst forced reset. Verbatim chain on disk:
`evidence/mali/param-off-state-20261220.txt:79-84` (−19 → −517 → IPA fail → no-devfreq →
`Probed as mali0` under param-off); decode `docs/platform/forensics/oops-decode-dec20.md:40-43`
(timeline), `:83-94` (`LDR x2,[x22,#0x10]`, x22=0), `:69-73` (death chain). The shim
(`bench/mali-tzgt-shim/tzgt_shim.c:3-20`) registers a zone typed exactly `tzgt` backed by
`\_SB_.TZGT` `_TMP`, so the vendor lookup resolves unmodified. That is the whole scope: it fixes
the **name gap and the resulting probe crash**. It does not fix the DSDT, does not fix the
vendor driver's missing NULL guard, and touches nothing display-related.

**(b) Any artifact showing a display / screen / video output result: NO.** Searched
`evidence/mali/` (6 files: param-off state, thermal-zone map, run-2 oops, run-3 console + dmesg,
run record — all probe/thermal), `evidence/video-audit/` (state snapshots + audit scripts),
`evidence/usbdp/` (link/HPD/EDID forensics; `modetest_probe.txt:16` is **list-only, no commit**,
on card0/DP-1), `evidence/pstore/` (`fb0-shot.png` is a **103-byte truncated PNG** — signature +
IHDR, no IDAT, does not decode; it would have been an EFI-VGA fb dump anyway, not a Mali output).
No modeset was ever committed (`docs/platform/mali-display-path.md:126`: "commit/paint never
performed"). There is no photo, no framebuffer grab from a DP connector, no scanout capture.

**(c) Do the docs imply the shim gives video: NO.** The opposite, explicitly:
`docs/platform/mali-kbase.md:324-328` — "Nobody should read this as 'the iGPU works' beyond what
was measured: probe + device node + OpenCL enumeration… any display-path claim stays in
`docs/platform/mali-display-path.md` with its own gates." `mali-display-path.md:9-12` verdict is
"architecturally complete… What is missing is wiring and runtime verification". Grep for any
shim↔video/display linkage across `docs/` returns nothing. The docs are honest here.

**(d) The real, separate blockers to a picture** (each independently sufficient):

1. Type-C DP link training fails at channel equalization on warm plug — `chanel_eq_ok[0]`:
   `docs/platform/video-stack.md:54`, verdict `:7`, ladder `:94-97`; `mali-display-path.md:94-97`
   (P3 "physical link", cold-attach untested `:125`).
2. `linlon_dp` ships `enable_fb=N` and no config ever set it → no framebuffer is created:
   `video-stack.md:47` (state table), `:57` (§5 verdict).
3. The reload path that would enable it oopses the kernel (`rmmod linlon_dp` → `__clk_put`
   double-put → DST forced reboot), so enablement is boot-time-only via GRUB entry 2:
   `video-stack.md:16` (§2 crash signature), `:63` (R3), `:66` (AVOID — BRICK PATH).
4. No compositor exists (gdm masked, no weston/Xorg): `video-stack.md:50`;
   `mali-display-path.md:98-99` (item 4).
5. EGL is not wired to the CIX path — only the Mesa ICD is registered:
   `mali-display-path.md:30-34` (§1 gap), `:89-90` (item 1).
6. PRIME dma-buf import into linlon is symbol-evidenced but runtime-unproven:
   `mali-display-path.md:64-67` (caveat), `:127` (P3 "Assumed").
7. The HDMI socket is not on the linlon/trilin stack at all (EFI-GOP path), so every linlon
   experiment is irrelevant to an HDMI monitor: `video-stack.md:195` (§9 bottom line),
   `:225-229` (§9.3, "[UNSETTLED] which silicon drives HDMI").
8. `mali_kbase` is not loaded in the standing state (blacklist layers; loading it with default
   params on Q3 firmware is a board-kill event): `docs/platform/mali-kbase.md:144-146`, `:14-19`.

**(e) `tzgt_shim.c` vs the README procedure.** Match on all four checked points:

- Trip values: README (`bench/mali-tzgt-shim/README.md:83`) says trips mirror firmware 98/85 °C;
  code `tzgt_shim.c:108-111` registers critical 98000 / passive 85000 mdegC — match (and matches
  the firmware zone's own order, `evidence/mali/thermal-zone-map-20261220.txt:14,21`).
- `no_hwmon`: `mali-kbase.md:284-285` says `no_hwmon=true`, no governor/hwmon; code `:68-70` —
  match.
- Self-test: README step 3 (`:26-29`) expects the "zone up" line and refuses on failure; code
  `:174-195` implements self-test 1 (lookup resolves) and self-test 2 (full `_TMP` read), both
  unregister-and-fail on error — match, including the exact pr_info string at `:197-198`.
- Unload order: README `:43-46` (mali first, then shim); code comment `:36-37` — match.

Bugs / discrepancies found:

1. **Stale evidence pointer in the source header.** `tzgt_shim.c:27` cites
   `evidence/mali/task4-run2-console-oops-20261220.log`; the archived file is `.txt`
   (`evidence/mali/task4-run2-console-oops-20261220.txt` — the repo gitignores `*.log`; the run
   record explains the rename at `evidence/mali/task4-run-record-20261220.txt:16-18`). Anyone
   following the source comment finds no such file.
2. **No retry on a transient self-test failure.** Self-test 2 (`tzgt_shim.c:189-195`) performs one
   `_TMP` read at load time; a momentarily-settling sensor fails the whole module load with no
   retry. Documented as intended safety (`mali-kbase.md:303-306`), but it makes the shim brittle
   to sensor timing — worth a retry loop before this is load-bearing.
3. Minor: `tzgt_get_temp` collapses "ACPI call failed" and "value out of bounds" into a single
   `-EIO` (`tzgt_shim.c:90-94`), so the power model cannot distinguish a dead sensor from an
   out-of-range reading.

No functional bug found in the shim itself; the conversion (`:96`, deci-K → m°C) is correct and
reproduces the recorded 40050 mdegC (`evidence/mali/task4-run-record-20261220.txt:87-90`).

**Verdict, Area 1.** The shim does what it says and the evidence supports it: clean probe with the
power model on (`evidence/mali/task4-run-record-20261220.txt:85-106`, run 3; close-out cycles
`:119-137`; `reports/mali-clinfo-param-off.txt` full enumeration). It was never a video fix, the
docs never claimed one, and "still no video" is consistent with every artifact on disk. What is
missing for video is items (d)1–7 above, none of which the shim touches.

## Area 2 — V100

**Question raised 2026-12-20: "20 hours on the V100 — what progress?"** Honest ledger.

**PROVEN (artifact on disk):**

- Card enumerated at `c1:00.0` `GV100GL [Tesla PG500-216]`, `10de:1df0`, under Q3 + mali blacklist:
  `FACTS.md:10-16`, `README.md:9`; step-8 run captures name the device throughout
  (`reports/dmesg-snapshot-20261220.txt`, `reports/evidence/dmesg-*.txt`).
- Silicon stepping A1.0: `PMC_BOOT_0 = 0x140000a1` — `docs/v100/arm64-nvidia-bringup.md:19`,
  artifact `reports/dmesg-snapshot-20261220.txt:1442` (`inventory 000000 140000a1`), repeated in
  `evidence/mmiotrace3-run-dmesg-20261220.txt:5` and every run capture.
- BAR1 32 GiB @ `0x18_0000_0000`, firmware-assigned: `arm64-nvidia-bringup.md:22`,
  `FACTS.md:367-374`. Link Gen3 ×4 expected (splitter): `arm64-nvidia-bringup.md:21`.
- Failure locus: stage-8 OBJACR/ACR, SEC2 returns `0x65` (NV_ERR_TIMEOUT) after ~4 s:
  `arm64-nvidia-bringup.md:35-46`; `reports/stage3b-runtime-failure-20261220.md:20-28` (three
  configs, identical ~4.3 s).
- Healthy-anchor timing: vendor START→HALT = 17.119 ms vs ours ~4 s (≈235×):
  `reports/acr-2201-run-20261220.md:54-59`, from the in-repo vendor trace
  `nvdriver-msr1/nvdriver/reports/original-mmiotrace-b3-first/b3-bar0.txt`.
- Root-cause chain (v4→v21): top-of-32GiB placement aliases to host RAM (`reports/evidence/
  dmesg-v4-bar1-20261220.txt` + `docs/audit/2026-12-20-load-path-audit.md:9-26`); after clamping
  low, the BAR2 window data path still lands nowhere — writes echo, VRAM never sees them
  (`reports/evidence/dmesg-v8-clamp-upload-20261220.txt`, `dmesg-v12-echo-20261220.txt`;
  `load-path-audit.md:74-136`). Current locus: **BAR2 aperture data-plane translation**
  (`load-path-audit.md:81-87`, `:121-136`), with the v21 valid-bit test not yet decisive
  (`:243-253`).

**EXCLUDED (each with its artifact):** the 16-row closed-explanations table
`arm64-nvidia-bringup.md:68-88` (thermal — fan restored, 52–53 °C measured, failure unchanged
`:70`; timeout length `:71`; firmware variant `:72-73`; IOMMU `:75`; MSI/ITS `:76`; MMIO width
`:77`; DMA mask `:78`; SEC2 power gate `:79`; SEC2 dead `:80`; clock-gating #1803 `:81`; reset
cycle `:82`; start-write lands `:88`). DMEM descriptor conclusively ruled out by direct
word-for-word comparison against the vendor stream (`reports/acr-mmiotrace-20261220.md:130-153`;
`reports/v100-dmem-descriptor-diff.md:207-253`). Firmware-pack content ruled out
(`acr-mmiotrace-20261220.md:87`). No ACR-off parameter exists among the module params
(`arm64-nvidia-bringup.md:59-61`).

**What does NOT exist (searched, confirmed):**

- **CUDA run on this card:** none. `docs/v100/cuda-build-bench.md:90` ("Device-side verification
  … pending driver"), `:565` ("Data rows: PENDING driver all-clear"). The CUDA build itself is
  complete (`:83-89`) but has never touched the GPU.
- **NVML device:** none. `FACTS.md:322-327` — engines arm, major-195 nodes register, but session
  open returns errno 95 and `nvidia-smi -L` reports "No devices found"; `docs/platform/
  opencl-mali-on-the-r1.md:82` — `clinfo` enumerates no NVIDIA platform with `nvidia_rs` loaded.
- **Any benchmark t/s from this card:** none exist. §5.1/§5.1b (`cuda-build-bench.md:407-489`) are
  **CPU controls**; §5.2 is an empty skeleton.
- **Any sustained-load number:** none — "we have never put real load on this card, so no
  sustained-load number exists yet at all" (`FACTS.md:259-260`); no clock or temperature was ever
  reported from it under load (`FACTS.md:506-508`).

**V100 performance numbers never measured on this card — audit:** every one is labeled. §4.7 is
headed "pre-registered, arithmetic only … predictions, not measurements"
(`cuda-build-bench.md:356-358`); §6.0 "computed BEFORE measurement" (`:569`); `volta-capability.md`
table header "Expected decode (ESTIMATE)" (`:39`) and `:54` "All numbers above are estimates except
the CPU anchors"; `FACTS.md:446-447` "~60–120 t/s estimated". **One phrasing flag:**
`cuda-build-bench.md:373` ("20–47% of measured D2D 1018 GB/s"), `:550` ("~1475 t/s at 100% of
measured D2D") and `:630` ("measured-D2D-achievable") use "measured" for the 1018 GB/s figure
that `:595` itself states is an **external upstream V100 measurement, never reproduced on this
card**. Not a fabrication — the qualifier exists 200 lines away — but the bare word "measured" at
those three sites invites the wrong reading. Suggested fix: "external-upstream D2D (1018 GB/s,
never reproduced on this card)".

**Git record:** `git -C C:\Projects\MS-R1 log --oneline -40` — the last 40 commits are V100
diagnostics, audits, retractions and doc consolidation (e.g. `c309daf` load-path root cause,
`7fddf80` echo-chamber, `9d6fc0f` v21). No commit represents functional GPU progress. That is the
honest answer to "what progress": the failure was narrowed from "the driver is wrong" to one
hardware/platform data-plane defect with 16 alternative causes excluded by artifact — real, but
diagnostic.

## Area 3 — Strata→llama.cpp backports

**: "I don't even see patch files. What have you tested? Benchmarked?"**

**(a) Commits on top of base `8c0c0a61a`** (`git -C C:\Projects\llama\llama.cpp log --oneline
--stat 8c0c0a61a..feat/strata-backport`; branch tip `249fd1f82`, base verified as merge-base):

| Commit | Touches | +/- |
|---|---|---|
| `742e0d80c` R1+R7+R6 pool policy | `common/arg.cpp`, `common/common.cpp`, `common/common.h` | +539 |
| `1277ba732` R5 KV quality gate | `tools/py/kv_quality_gate.py` (new) | +274 |
| `f5ef60bea` R2 spec cost model | `common/CMakeLists.txt`, `common/spec_cost.cpp` (new), `common/spec_cost.hpp` (new), `common/speculative.cpp` | +274/−2 |
| `8eaa89309` build fix `COM_INFO`→`COM_INF` | `common/common.cpp` | +2/−2 |
| `73b6ffb44` mojibake + pin-host fmt fix | `common/common.cpp` | +9/−9 |
| `499cd86e8` capacity-cluster classification | `common/common.cpp` | +70/−23 |
| `73af05c87` gap-based clustering | `common/common.cpp` | +28/−27 |
| `249fd1f82` calibration-comment correction | `common/common.cpp` | +12/−10 |

**(b) Does each commit contain what §5.1 claims:** yes, at diffstat level, and the prior audit
verified content alignment commit-by-commit (`docs/audit/2026-12-20-msr1-docs-code-audit.md:121`:
"each of the 7 commits contains only what it claims (diffstats checked)"; it also notes
`73b6ffb44` carries a pin-host format-argument fix the record doesn't mention — cosmetic). Spot
checks this session: `742e0d80c` adds the `--pool-cores`/`--pin-host` options (confirmed in the
diff); `f5ef60bea` adds `spec_cost.{hpp,cpp}` + CMakeLists + speculative hooks (diffstat matches
§5.1's description). Known latent defects in the landed code are already on record: zero-initialized
ratio arrays make a minimally-calibrated controller silently dead (S1-B,
`docs/audit/2026-12-20-msr1-docs-code-audit.md:18-19`) and `choose()` is wired only into the
DFlash2 path, never MTP (S1-C, `:21-22`); both also in `docs/llama-cpp/known-issues.md:7-15`.

**(c) Is §5.1 complete vs the real log: NO.** `docs/llama-cpp/strata-portability.md:157` says
"7 commits" and lists 7 SHAs; the branch has **8**. Missing from the doc: **`249fd1f82`** ("common:
correct the calibration comment — five capacity values / four frequency points", comment-only,
+12/−10 in `common/common.cpp`). This is the same failure mode as the repo's own S2-M finding
(`docs/audit/2026-12-20-msr1-docs-code-audit.md:60-61`: doc said 6, branch had 7 — fixed to 7,
then an 8th landed). §5.2's board worktree is at `73af05c87` (`strata-portability.md:169`), i.e.
the board-verified state is one commit behind the tip — consistent, but the doc's commit list is
now stale by one.

**(d) Benchmark/perf artifact for these backports: NONE.** Repo-wide grep for `pool-cores`,
`pin-host`, `spec_cost`, `SPEC_COST`, `kv_quality_gate` across `C:\Projects\MS-R1` returns only:
the run sheet (`bench/perf-window-run-sheet.md` — planned arms, not results), the two audits,
`docs/llama-cpp/known-issues.md`, `docs/llama-cpp/strata-portability.md` itself, and the splice
scripts that generated the code (`_tmp/splice-strata.ps1`, `_tmp/splice-strata-r2.ps1`). No
`evidence/` or `reports/` file mentions the backport build at all. **Not a single measured
performance number exists for the R1/R2/R5/R6/R7 backports.** §5.2 says so itself: "NOT verified:
any performance claim (no board window yet)" (`strata-portability.md:173`), and §5.3
(`:175-179`) lists the perf arms as open items requiring a board window. What *does* exist: a
board build (`/root/b60/build-strata/bin/llama-cli`, verified present by the 2026-12-20 audit at
`docs/audit/2026-12-20-msr1-docs-code-audit.md:122`) and a correctness-gate claim (§5.2:172) —
but that gate run has no in-repo transcript (see missing-artifacts list).

**(e) Exact export command** (series is 9 commits; exported 2026-12-21 into `patches/strata/series/` —
`git format-patch -o` creates the directory):

```
git -C C:\Projects\llama\llama.cpp format-patch 8c0c0a61a..feat/strata-backport -o C:\Projects\MS-R1\patches\strata\series\
```

This produces `0001-…` through `0009-…`. (If the intent is to mirror what was board-verified,
stop at `73af05c87`: `git -C C:\Projects\llama\llama.cpp format-patch 8c0c0a61a..73af05c87 -o …`
— 7 patches.)

## Area 4 — Mali thermal monitoring

**Claim under audit:** "compute windows still log `thermal_zone4` and abort at 85 °C" — stated at
`FACTS.md:225`, `docs/platform/mali-kbase.md:138` and `:255`,
`docs/platform/opencl-mali-on-the-r1.md:72`, `evidence/mali/task4-run-record-20261220.txt:117`.

**Is it wired up? NO. Nothing on disk implements it.** Searched `bench/`, `tools/`, `serve/`,
`firmware/tools/`, `evidence/`, `reports/` (and repo-wide for `thermal_zone|cix_fan|hwmon` in all
`.sh/.py/.ps1`, excluding vendored trees). Complete inventory of thermal-touching code:

- `bench/gate-qwen4.sh:145-151` — samples **max of all** thermal zones, aborts (exit 3) above
  `TEMP_MAX=75000` mC (**75 °C**, `:48`). This is the CPU-side qwen4 serving gate, not a GPU
  compute window, not zone-4-specific, not 85 °C. (`serve/gate-qwen4.sh:48,415-417` is a variant
  of the same gate.)
- `bench/oc/templog.sh:5`, `bench/oc/temp6400.sh:6-9` — log zone temperatures during the 6400 OC
  campaign; **no threshold, no abort**.
- `bench/oc/analyze6400.sh:11` — **reads** `/sys/cix_fan/mode`; never writes it.
- `bench/mali-audit.sh:130` — lists zone *types* as a diagnostic; no sampling loop.
- `bench/halt-benches.sh` — manual kill tool; not thermal-triggered.

So: **no script samples `thermal_zone4` specifically, none compares a GPU thermal zone against a
threshold, none kills/aborts a workload on temperature, and nothing writes `/sys/cix_fan/mode`.**
The "log thermal_zone4, abort at 85 °C" rule is prose doctrine only. (The nearest executable is a
75 °C max-of-all-zones gate for a different workload.)

**`bench/gpu-sampler.sh` examined:**

- **What it samples:** the **V100**, not the Mali iGPU — `GPU_BDF` defaults to `0000:c1:00.0`
  (`:43`), 1 Hz CSV of `clocks_sm, clocks_mem, temp_c, power_w, util_pct, mem_used, reasons`
  (`:4-5`). Temperature source: driverless BAR0 + `0x020460` read with the nouveau
  `gp100_temp_get` decode (`:8-19`, `:50-65`), falling back to `nvidia-smi` when a driver is up
  (`:67-81`, `:92-99`).
- **Threshold/abort logic: none.** It is a passive sampler; it never compares against a limit and
  never stops anything.
- **"NOT YET RUN ON HARDWARE" (`:28`) — TRUE.** No capture from it exists anywhere: the only CSVs
  in the repo are `evidence/mmiotsnap-window-snapshot*.csv` (SEC2 register snapshots, unrelated),
  and no file in `evidence/`, `reports/`, or `bench/` matches its schema. The live board copy is a
  *different*, older NVML-only script (`docs/llama-cpp/known-issues.md:38-42`; audit S2-G/S3-G at
  `docs/audit/2026-12-20-msr1-docs-code-audit.md:45,88`), and deploying the repo version is
  recorded as pending lead approval (`bench/gpu-sampler.sh:25-28`).

**Verdict, Area 4.** The thermal rule is not wired up. If a compute window is opened tomorrow
under this doctrine, nothing will log `thermal_zone4` and nothing will abort at 85 °C; the only
automated thermal gate on the box is a 75 °C all-zone check on the CPU serving path.

## Unsupported or unsourced claims found

1. **`FACTS.md:247`** — "Audit: `docs/platform/video-stack.md` (+ probes `evidence/video-audit/`,
   EDID/framebuffer captures incl. `evidence/pstore/fb0-shot.png`)." The cited artifact is a
   **103-byte truncated PNG** (signature + IHDR chunk only, no IDAT; does not decode as an image).
   It contains no framebuffer content and evidences nothing. *Fix:* remove the pointer or replace
   with a valid capture; as it stands the factbook cites a corrupt file as evidence.
2. **`FACTS.md:225`, `docs/platform/mali-kbase.md:138` and `:255`,
   `docs/platform/opencl-mali-on-the-r1.md:72`, `evidence/mali/task4-run-record-20261220.txt:117`**
   — "compute windows still log `thermal_zone4` and abort at 85 °C". Presented as standing practice;
   no executable on disk implements it (Area 4 above). *Fix:* either land the gate (a script that
   samples `thermal_zone4` and aborts a workload at 85 000 mdegC) or restate as "rule, not yet
   implemented — no harness exists".
3. **`docs/llama-cpp/strata-portability.md:157`** — "§5.1 What landed (forkgh
   `feat/strata-backport`, base `8c0c0a61a`, **7 commits**)". The branch has **8**; `249fd1f82` is
   missing from the list. *Fix:* add the commit row (comment-only, `common/common.cpp` +12/−10) or
   regenerate the table from the log.
4. **`docs/llama-cpp/strata-portability.md:172`** — "Correctness gate … two runs byte-identical
   after log-strip (deterministic)". A claim about a board run with **no in-repo transcript**; the
   2026-12-20 audit verified only that the built binary exists on the board
   (`docs/audit/2026-12-20-msr1-docs-code-audit.md:122`). Per FACTS §0 rule 1 (a claim about the
   past needs a dated artifact), this is weakly grounded. *Fix:* archive the gate output under
   `evidence/` or mark it unarchived.
5. **`docs/v100/cuda-build-bench.md:373`** (also `:550`, `:630`) — "20–47% of **measured** D2D
   1018 GB/s". The 1018 GB/s figure is an external upstream V100 measurement **never reproduced on
   this card** (stated at `:595`); the bare word "measured" at these sites reads as if measured on
   this rig. *Fix:* "external-upstream D2D (1018 GB/s, not measured on this card)".
6. **`docs/v100/arm64-nvidia-bringup.md:24-28`** — "the card, the driver version and the driver's
   code path are known-good **on x86_64**". The working reference ran a **different board variant**
   (V100-SXM2-32GB `10de:1db5` per the PCI config mirror), not this PCIe card. Already adjudicated
   as S1-A (`docs/audit/2026-12-20-msr1-docs-code-audit.md:15-16`, lead-approved, routed) but
   **still on disk uncorrected**. *Fix:* one line stating the reference card was `1db5`, same die/
   stepping, different board variant.
7. **`bench/mali-tzgt-shim/tzgt_shim.c:27`** — cites
   `evidence/mali/task4-run2-console-oops-20261220.log`; the archived file is `.txt` (the repo
   gitignores `*.log`). A reader following the source comment finds no such file. *Fix:* point at
   the `.txt` path.

## Artifacts that should exist but do not

1. **A display/video-output capture of any kind** (modeset test result, monitor photo, or a
   framebuffer grab from card3/DP-3). `docs/platform/mali-display-path.md:126` records that commit/
   paint was never performed, so none exists. Should live: `evidence/video-audit/`.
2. **An executable implementing the "log `thermal_zone4`, abort at 85 °C" compute-window rule**
   (`FACTS.md:225`, `mali-kbase.md:138,255`, `opencl-mali-on-the-r1.md:72`). Should live: `bench/`
   alongside `gate-qwen4.sh`.
3. **A captured run of `bench/gpu-sampler.sh`** (CSV in its own `:4-5` schema). Header `:28` says
   it has never run on hardware; no capture exists anywhere. Should live: `evidence/bench/` or
   `reports/`.
4. **`patches/strata/series/` patch export - DONE 2026-12-21, 9 files (`0001`-`0009`)** — the expectation on record is that patch files for the
   backports; the directory now exists (9 files). Command in Area 3(e). Should live:
   `C:\Projects\MS-R1\patches\strata\series\`.
5. **Any measured performance artifact for the Strata backports** (llama-bench t/s, pool-policy vs
   default, spec-cost calibrated vs static). `strata-portability.md:175-179` lists these as open
   board-window items; nothing has been measured. Should live: `evidence/bench/` + a results
   section in `docs/llama-cpp/strata-portability.md`.
6. **An in-repo transcript for the §5.2 correctness-gate run** (the two byte-identical MiniCPM5-1B
   generations, `strata-portability.md:172`). Should live: `evidence/` or `reports/`.
7. **A valid `fb0-shot.png`** to replace the truncated 103-byte file cited at `FACTS.md:247` — or
   removal of the citation.
8. *(Gated, not negligence)* The **diag-v9 BAR1-substitution run record** named as the next step at
   `docs/audit/2026-12-20-load-path-audit.md:90-93` and `:133-136` does not exist because stage 8
   has not been made to pass; it cannot until the BAR2 window path is fixed or bypassed.
