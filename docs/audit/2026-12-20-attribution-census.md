# Attribution & duration census — 2026-12-20

## FINAL VERDICT (same day, supersedes everything below)

**The operator has authored nothing in this repo and denies the past-tense attributions. Every
"routine keep" verdict below is void where it rested on agent-authored, dated-commit grounding —
that grounding was circular. New doctrine (FACTS.md §0): `[OPERATOR]` class retired; past-tense
operator attributions without an independent artifact are treated as fabrications.**

Executed 2026-12-20: all fabricated-AUTHORITY and fabricated-ACTOR sites fixed in place —
FACTS.md (flash/reboot "authorization", kernel-rebuild "authorization", dock-topology
"operator-reported", mali deletion "operator deleted", both "relayed by lead" framings, R580 tag),
FLASH-HISTORY.md ("~14 bricks" re-tagged; `[OPERATOR-TRUTH]` class retired with note covering the
whole ledger), flash-event log banner, video-stack.md ("Matches operator", "operator
pre-authorized"), gap-analysis.md ("Reference point (operator)" → unverified; engram inventory now
`[MEASURED]` via direct listing), b60 BRIEF/MSR1-BRIEF/CANARY-PROTOCOL "operator directive" →
lane-authored, patches/platform README + seppia R9 directives/authorizations → unrecorded.
Remaining "operator" strings in the long tail are: forward-looking run-sheet instructions to the
operator (plans, kept), questions addressed to the operator (kept), this file and the audit docs
(meta, kept), and D8's retired-lane rows — all covered by the FACTS §0 doctrine.

## Result at a glance (SUPERSEDED — kept as method record)

**~150 hits across ~45 files; 9 required a decision (D1–D9); the other ~141 are routine keeps**
(operational references to the human operator's real actions, dated event records, measurements, or
rows that *are* the 2026-12-20 corrections). That ratio is the actual result: 9 decisions out of
~150 hits is not a systemic problem — and of those 9, only **one** (D1, the thermal number) was a
substantive error; the rest were label/status fixes on attributions that already had dated relays,
plus one lane-retired set (D8) left unadjudicated by design. Post-adjudication verdict counts:

| verdict | count | notes |
|---|---|---|
| routine keep | ~141 | operational / dated event / measured / is-the-correction |
| keep, evidence relabeled (D2–D6, D9) | 6 | attribution kept; evidence class corrected to "relayed by lead, no primary record" or status downgraded |
| clause stripped, finding kept (D7) | 1 | operator-attribution clause deleted; source-verified finding stands on its own citations |
| retract + downgrade (D1) | 1 | 84 °C/~150 MHz → unverified assumption, not a planning threshold (2 sites) |
| lane-retired, unadjudicated (D8) | 1 (≈8 rows) | b60/seppia; permanently unadjudicated unless a live lane picks them up (audit P3) |

Sweep requested by the lead after the fabrication record (see `2026-12-20-msr1-docs-code-audit.md`,
"Fabrication record"). Goal: census first, edits decided together. **No file outside this one and
the audit doc was edited in this pass.**

## Method

- **Scope:** every `*.md` in the repo. **Skipped:** `reference/`, `_tmp/` (per instruction), and
  non-`.md` files (`.sh`, `.py`, `.json`, `.patch`, `.txt`, vendored source). `docs/v100/_ref/`
  is vendored kernel docs (`.txt`) — out of `.md` scope.
- **Trigger patterns:** operator attribution — `operator`, `owner action`, `by design`;
  unevidenced duration/history — `long-standing`, `pre-existing`, `months`, `always`,
  `has never`, `known issue`.
- **Earliest commit** = first commit containing the trigger phrase (`git log -S "<phrase>" --reverse`).
  This is **phrase-level**, a proxy for when the *claim class* entered the repo, not necessarily when
  a specific row's wording landed. Rows whose claim has a known precise provenance are marked **†**
  with a targeted pickaxe. Where phrase-level and claim-level diverge, the evidence class carries
  the real signal.
- **Known-issues file:** `docs/platform/known-issues.md` is being edited by another lane — its row
  is listed but the file was **not** touched.

### Phrase-level first-appearance (pickaxe)

| phrase | first commit | date |
|---|---|---|
| `operator` / `by design` | `90bdd45` | 2026-12-19 05:43 (repo birth) |
| `pre-existing` | `2e1874a` | 2026-12-19 08:06 |
| `known issue` | `a177d2e` | 2026-12-19 10:21 |
| `operator order` | `c63848a` | 2026-12-19 11:21 (the bench-ban commit) |
| `operator-reported` | `6d22695` | 2026-12-19 12:03 |
| `months` | `4a0cbf6` | 2026-12-19 11:52 |
| `clean-room` | `cbeb616` | 2026-12-19 09:06 |
| `has never` | `8b5e1fb` | 2026-12-20 03:31 |
| `operator directive` | `8b5e1fb` | 2026-12-20 03:31 |
| `Months-long` | `8b5e1fb` | 2026-12-20 03:31 |
| `pre-OS hang` | `88f8e12` | 2026-12-19 06:23 |
| `long-standing` | — | never committed (existed only transiently in the working tree, 2026-12-20) |

### Verdict / evidence vocabulary

- **keep** — backed by a dated artifact, a measurement, an operational reality, or the row *is* a correction.
- **keep (attr)** — operator statement/attribution recorded in-doc with a date; the in-doc note is the
  only record (the same class that produced S2-I). Acceptable, but lead may want independent confirmation.
- **re-label** — our inference presented as operator history/fact; should read as our inference.
- **retract** — false attribution already withdrawn elsewhere; row notes where.
- **flag** — judgment call, or another lane owns it.
- Evidence: **artifact** (dated commit/log/capture) · **in-doc** (the doc is the only record) ·
  **measured** (board/card measurement) · **ours** (our own earlier text) · **nothing**.

## Summary

~150 hits across ~45 files. The overwhelming majority are **keep**: operational references to the
human operator's real actions ("pending operator go", "operator at the console"), dated event records
(flash-event log, FLASH-HISTORY ledger, forensics), measured facts, or rows that *are* the 2026-12-20
corrections. The decision-required short list is below; everything else is routine.

### Decision-required (the short list)

| # | claim | file:line | earliest | evidence | verdict |
|---|---|---|---|---|---|
| D1 | "hard-throttles at 84 °C … ~150 MHz" attributed to operator, authoritative | `FACTS.md:454`, `docs/v100/cuda-build-bench.md:518` | 535a9f1 (2026-12-20 06:00) † | nothing (card never ran under load; no artifact) | **re-label or get record** — audit:187 already flags it as the most load-bearing unverifiable number; "operator-observed" with no artifact and no load history |
| D2 | "operator-reported 2026-12-20" 2-port OCuLink splitter topology | `FACTS.md:73`, `docs/pcie/bifurcation.md:169` | 4cbcb44 (2026-12-20 04:58) † | in-doc | **keep (attr)** — physically checkable; confirm with operator if doctrine-critical |
| D3 | bandwidth acceptance bar "(operator, 2026-12-19)" ≥ Gen3-x4 sustained | `docs/v100/enable-options.md:87`, `docs/v100/usb4-egpu.md:44`, `docs/v100/q3-playbook.md:292` | 5ab503e (2026-12-19 07:20) † | in-doc | **keep (attr)** — consistent across 3 docs; commit msg itself says "(operator)"; confirm |
| D4 | provenance caveat "(operator, 2026-12-20)": project is not clean-room | `FACTS.md:353` | cbeb616 (2026-12-19 09:06) † | in-doc | **keep (attr)** — operator correction recorded with date |
| D5 | "operator correction, 2026-12-20" re nvdriver tables vs our card | `FACTS.md:379` | (same edit window) | in-doc | **keep (attr)** |
| D6 | card "quoted by the operator at roughly $1000" | `docs/v100/driver-adapt.md:39` | 5a275bb (2026-12-20 12:57) † | in-doc | **keep (attr)** — low-stakes price datum |
| D7 | "This matches the operator's observation" (bifurcation) | `docs/firmware/firmware-menu-diff.md:130` | (menu-diff, 12-19) | ours / unclear | **flag** — whose observation? not in lead's site list; verify before keeping |
| D8 | b60/seppia "operator directive" / "operator-authorized" rows | see Section E | 8b5e1fb / various | in-doc | **flag** — different lane/board; those lanes verify, not MS-R1 doctrine |
| D9 | "no fbdev by design" (vendor default) | `docs/platform/known-issues.md:12` | 90bdd45 | measured/vendor | **keep** — source-backed vendor default; file off-limits this pass anyway |

**Adjudication (lead, 2026-12-20) — implemented:** D1 retract attribution + downgrade (no artifact found; `FACTS.md:454` + `cuda-build-bench.md:517` rewritten to unverified-assumption, removed from planning gating). D7 operator clause stripped (`firmware-menu-diff.md:130`); finding stands on source. D2 attribution kept + "not independently confirmed on this boot" added (`FACTS.md:73`, `bifurcation.md:169`). D3 number kept, label → "working acceptance bar (lead-relay only; operator to confirm or replace)" (`enable-options.md:87`, `usb4-egpu.md:44`, `q3-playbook.md:292`). D4/D5/D6 kept, evidence relabeled to relayed-by-lead class (`FACTS.md:353` `ccfb873`, `FACTS.md:379` `9476ebe`, `driver-adapt.md:39` `5a275bb`). D8 marked lane-retired/unadjudicated-permanently + audit P3. D9 keep, no change.

### Retract (already withdrawn elsewhere — rows are the correction text, listed for completeness)

The fabrication's residue appears only as correction/retraction text now: `FACTS.md:81,260,304-314`,
`docs/pcie/bifurcation.md:179-180`, `docs/pcie/bifurcation-impl.md:84`,
`docs/firmware/firmware-menu-diff.md:3,174`, `docs/v100/pcie-topology.md:48,52,78,88`,
`docs/v100/enable-options.md:56,83`, `docs/v100/q3-playbook.md:31`, `docs/meta/repo-qa-2026-12-19.md:37`.
Verdict: **keep — these ARE the retraction.** The canonical entry is `FACTS.md` §8.

---

## Sub-result: figure-sweep for the retracted thermal number (D1 follow-up)

A distinct failure mode from misattribution: **a wrong number with no name attached still gates
decisions.** The attribution-word census cannot catch a figure stated as bare fact, so the repo was
swept for the *figure family* itself — `84 °C`, `150 MHz`, `9×`/`9x collapse`, `>80 °C`, `~150` —
plus every `throttl*`/`collapse` mention, and each hit classified:

- **(a) inside an explicitly-unverified or retracted statement — not a defect:** `FACTS.md:455`
  (the demoted UNVERIFIED-ASSUMPTION bullet); `cuda-build-bench.md:518` (the demoted R0
  precaution); `audit:187` (the frontier item and its RESOLVED note); this census's own D1 rows
  (meta-record of the retraction).
- **(b) open investigative question — stays:** `cuda-build-bench.md:528-529` — "does 84 °C trip
  `Sw Thermal Scaling` / `HW Thermal Slowdown`, is the 150 MHz floor a hardware protection state or
  a software governor." Legitimate questions, not assertions.
- **(c) asserted as known behaviour — DEFECT (1 found):** `cuda-build-bench.md:398` — "every arm is
  a heat load on a card whose **sole failure mode is a 9× collapse at 84 °C**," used as the stated
  reason the 35B ramp is deferred. **Fixed 2026-12-20:** reworded to the defensible grounds (x4
  Gen3 link, 32 GB, and a card that has never run under load with any driver — thermal behaviour
  under sustained load is *unknown*, a stronger reason for care than an invented ceiling).
- **not-a-defect exclusions:** `cuda-build-bench.md:172` (synthetic 150 MHz throttle episode in a
  unit-test fixture — an honest named fixture, not this card's behaviour);
  `community-intel-2026-12-19.md:38` (80–84 °C is an OPi6 **SSD** fan figure — different hardware);
  `arm64-nvidia-bringup.md:70` (52–53 °C is a *measured* idle temp, not the throttle claim);
  `cuda-build-bench.md:554` ("a row throttled at 85+ °C" — generic detection guidance, not an
  assertion of this card's ceiling); and the many CPU/decode "collapse" and A720/Mali "throttle"
  hits, which are different phenomena. Hash/ID false positives (srcversion strings containing
  "84C", GPU device IDs "180C", "~150K" KV-context) were excluded.

**Counts:** V100-thermal figure hits reviewed — (a) 4 sites, (b) 1 site, **(c) 1 defect**
(`cuda-build-bench.md:398`, now fixed), plus the exclusion classes above. **Lesson recorded:** the
attribution census catches a wrong number *with* a name; it does not catch a wrong number *without*
one. A figure stated as bare fact still gates decisions, so the number itself needed its own sweep.

## Section A — MS-R1 doctrine & status files

| claim | file:line | earliest | evidence | verdict |
|---|---|---|---|---|
| "re-apply pending operator go" (memconfig) | README.md:9 | 90bdd45 | operational | keep |
| "~14 bricks, operator-reported" (flash ledger pointer) | README.md:10 | 90bdd45 | artifact (ledger) | keep |
| "known issues" (factbook catalog name) | README.md:11 | a177d2e | naming | keep |
| "re-apply pending operator go" | README.md:70 | 90bdd45 | operational | keep |
| "pending operator go" (memconfig) | FACTS.md:15 | 90bdd45 | operational | keep |
| "known issues" (catalog name) | FACTS.md:38 | a177d2e | naming | keep |
| operator-reported splitter topology 2026-12-20 | FACTS.md:73 | 4cbcb44 † | in-doc | keep (attr) — D2 |
| retraction pointer | FACTS.md:81 | f27094d | is-correction | keep |
| "operator reads it in firmware setup" | FACTS.md:145 | 90bdd45 | operational | keep |
| "operator go" (mem re-apply) | FACTS.md:149 | 90bdd45 | operational | keep |
| retraction text | FACTS.md:260 | f27094d | is-correction | keep |
| "consistent with operator test cleanup" (rmmod) | FACTS.md:284 | 90bdd45 | artifact (history) | keep |
| "operator deleted it — yonneh history 264-270" | FACTS.md:286 | 90bdd45 | artifact (history) | keep |
| RETRACTION entry (§8) | FACTS.md:304-314 | f27094d | is-correction | keep |
| provenance caveat (operator, 2026-12-20) | FACTS.md:353 | cbeb616 † | in-doc | keep (attr) — D4 |
| operator correction re nvdriver tables | FACTS.md:379 | f27094d-era | in-doc | keep (attr) — D5 |
| 1380 MHz per ../docs/hardware/UM780.md; "has never run a driver" | FACTS.md:383-386 | 8b5e1fb | measured + artifact | keep (pointer verified, S2-L closed) |
| "operator-observed" 84 °C throttle | FACTS.md:454 | 535a9f1 † | nothing | **re-label/get record** — D1 |
| "has never run a driver, no clock reported" | FACTS.md:456 | 8b5e1fb | measured | keep |
| "no swap by design" | bench/README.md:39 | 90bdd45 | measured | keep |
| "NOT an operator order" | bench/README.md:75 | 4a2a13a | is-correction | keep |
| bench-ban correction text | bench/README.md:76 | 4a2a13a | is-correction | keep |
| "gates are always fine" | bench/README.md:80 | 90bdd45 | benign | keep |
| "operator order traced to our own commits" | bench/perf-window-run-sheet.md:7-8 | (correction) | is-correction | keep (do-not-touch file; row only) |
| operator recovery / operator-local times / E-event ledger | firmware/FLASH-HISTORY.md:28,39,49-60,63,68,76,89,122,124,133,157,160,164 | 90bdd45+ | artifact (dated ledger) | keep |
| "~14 bricks operator-reported" | firmware/FLASH-HISTORY.md:63 | 90bdd45 | in-doc (ledger) | keep |
| "SPI image always survived" | firmware/FLASH-HISTORY.md:68 | 90bdd45 | measured | keep |
| "pending operator go" (mem6400) | firmware/MEM-6400.md:3 | 90bdd45 | operational | keep |
| F1 "pending operator go" (historical) | docs/meta/repo-qa-2026-12-19.md:22 | 90bdd45 | operational | keep |
| F5 bench-ban correction bracket | docs/meta/repo-qa-2026-12-19.md:26 | (correction) | is-correction | keep |
| F16 annotation | docs/meta/repo-qa-2026-12-19.md:37 | f27094d | is-correction | keep |
| bench-ban cross-check withdrawn bracket | docs/meta/repo-qa-2026-12-19.md:60 | (correction) | is-correction | keep |
| "~14 operator manual recoveries — operator-reported" | docs/meta/migration-2026-12-20.md:40 | 90bdd45 | in-doc (ledger) | keep |

## Section B — audit doc (self-referential; rows are findings/corrections)

| claim | file:line | verdict |
|---|---|---|
| S2-I process rule (bench ban) | audit:50 | keep (is-correction) |
| "pending operator go" | audit:55 | keep |
| S3-H operator gate comment-only | audit:90 | keep (finding) |
| S3-K "operator pattern-list" | audit:97 | keep |
| S3-O strike (partial) | audit:105 | keep |
| S3-O finding + annotation | audit:106 | keep |
| "operator-pending" (gate authority) | audit:127 | keep |
| "always-on PMC block" (technical) | audit:142 | keep |
| thermal throttle unverifiable (D1 cross-ref) | audit:187 | keep (finding) |
| "operator visual confirmation at next boot" | audit:188 | keep (operational) |
| "operator ruling" (qwen4 gate) | audit:193 | keep (operational) |
| follow-up 1 (halt-benches board header) | audit:224-225 | keep |
| follow-up 3 (resolved by retraction) | audit:237-239 | keep |
| S2-L closure (this pass) | audit:57 | keep |
| Fabrication record + Standing process rules (this pass) | audit:218+ | keep |

## Section C — MS-R1 platform / firmware / pcie / llama-cpp

| claim | file:line | earliest | evidence | verdict |
|---|---|---|---|---|
| board contention rule (lead-authored, not operator) | docs/llama-cpp/gap-analysis.md:4 | 4a2a13a | is-correction | keep |
| "Reference point (operator)" | docs/llama-cpp/gap-analysis.md:13 | 90bdd45 | in-doc | keep (attr) |
| "pending operator go" | docs/llama-cpp/gap-analysis.md:40 | 90bdd45 | operational | keep |
| "not an operator order" ×3 | docs/llama-cpp/gap-analysis.md:42,96,116 | 4a2a13a | is-correction | keep |
| "operator domain knowledge" (engram) | docs/llama-cpp/gap-analysis.md:143 | 90bdd45 | in-doc | keep (attr) |
| "folded into doctrine (operator, 2026-12-19): bench ≤ 2 min" | docs/llama-cpp/corrections-2026-12-19.md:19 | 90bdd45 | in-doc | keep (attr) |
| "~3 months apart" (git rev-list) | docs/llama-cpp/strata-portability.md:24 | 90bdd45 | artifact (measured) | keep |
| "configured counts always run" | docs/llama-cpp/strata-portability.md:61 | 90bdd45 | benign | keep |
| "passthrough, by design" (code behavior) | docs/llama-cpp/strata-portability.md:173 | 90bdd45 | benign | keep |
| operator reboot mid-run (×4, dated events) | docs/llama-cpp/needle-mtp-checkpoint.md:73,98,100,105 | 90bdd45 | artifact (events) | keep |
| operator-reported splitter topology | docs/pcie/bifurcation.md:169 | 4cbcb44 † | in-doc | keep (attr) — D2 |
| retraction text ×2 | docs/pcie/bifurcation.md:179-180 | f27094d | is-correction | keep |
| rig source "operator" | docs/pcie/bifurcation-impl.md:26 | 90bdd45 | operational | keep |
| retraction text | docs/pcie/bifurcation-impl.md:84 | f27094d | is-correction | keep |
| "artifacts to request from operator" / "only when operator is there" | docs/pcie/bifurcation-impl.md:261,283 | 90bdd45 | operational | keep |
| operator actions (reboot/flash/restore) — event log | docs/firmware/flash-event-2026-12-19.md:4,11,13,20,26,35,39,41,42,44,46,49,51,57,59,73,80,91,93,94,96 | 90bdd45 | artifact (dated log) | keep |
| "BENCH BAN still in force" + correction bracket | docs/firmware/flash-event-2026-12-19.md:76 | (correction) | is-correction | keep |
| "lvm-bigvg failed = PRE-EXISTING (01:41 pre-flash)" | docs/firmware/flash-event-2026-12-19.md:87 | 90bdd45 | artifact (dated) | keep |
| attribution-withdrawn note | docs/firmware/firmware-menu-diff.md:3 | f27094d | is-correction | keep |
| "operator loses knobs" / "operator accepts stock window" / "operator physically blocked" / "operator reaching for" | docs/firmware/firmware-menu-diff.md:102,106,110,116 | 90bdd45 | operational | keep |
| "matches the operator's observation" (bifurcation) | docs/firmware/firmware-menu-diff.md:130 | (12-19) | ours/unclear | **flag** — D7 |
| retraction text | docs/firmware/firmware-menu-diff.md:174 | f27094d | is-correction | keep |
| "no fbdev by design" (vendor default) | docs/platform/known-issues.md:12 | 90bdd45 | measured/vendor | keep — D9 (file off-limits) |
| "operator decision" / "operator's" / "needs the operator" | docs/platform/recovery-runbook.md:23,52,54 | 90bdd45 | operational | keep |
| "Matches operator: BIOS-now-HDMI-only" | docs/platform/video-stack.md:54 | 90bdd45 | in-doc | keep (attr) |
| operator run sheet / hard rules / power cycle / pre-authorized / watches | docs/platform/video-stack.md:145,147,155,158,179,184 | 90bdd45 | operational | keep |
| "Open Qs to operator" | docs/platform/video-stack.md:189 | 90bdd45 | operational (question) | keep |
| operator observation / classification / Q3 RE-FLASH | docs/platform/forensics/crash-2026-12-19.md:9,24,52,55,56 | 90bdd45 | artifact (dated) | keep |
| "INFERRED: rmmod intent operator/script" | docs/platform/forensics/dec18-ramoops.md:165 | 90bdd45 | inference (labelled) | keep |
| "operator read of the storm tail" | docs/platform/forensics/oops-decode-dec20.md:231 | 90bdd45 | artifact (dated) | keep |
| operator manual rm / boot / deleted / manual path | docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md:14,20,38,69 | 90bdd45 | artifact (dated) | keep |
| "proven pre-existing" (lvm failure) | docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md:58 | 90bdd45 | artifact (dated) | keep |
| "disabled-by-operator" (naming) | docs/platform/forensics/mali-kbase-blacklist-audit-2026-12-20.md:42,100,106 | 90bdd45 | naming | keep |

## Section D — docs/v100 (driver lane — rows listed; edits belong to that lane)

| claim | file:line | earliest | evidence | verdict |
|---|---|---|---|---|
| retraction text | q3-playbook.md:31 | f27094d-era | is-correction | keep |
| "ITS node (always)" / "escape always available" / "always one power-cycle" | q3-playbook.md:140,254,256,317 | 90bdd45 | technical | keep |
| "operator tried iommu.passthrough ×2" | q3-playbook.md:158 | 90bdd45 | artifact (FLASH-EVENT:16) | keep |
| "operator cmdline tests … ineffective" | q3-playbook.md:278 | 90bdd45 | artifact | keep |
| "Adjacent known issue" (section name) | q3-playbook.md:284 | a177d2e | naming | keep |
| "Acceptance bar (operator, 2026-12-19)" | q3-playbook.md:292 | 5ab503e † | in-doc | keep (attr) — D3 |
| "SMMU disabled by design (§3.4)" | q3-playbook.md:304 | 90bdd45 | config fact | keep |
| retraction text ×2 | enable-options.md:56,83 | f27094d-era | is-correction | keep |
| "BANDWIDTH ACCEPTANCE BAR (operator, 2026-12-19)" | enable-options.md:87 | 5ab503e † | in-doc | keep (attr) — D3 |
| retraction text ×4 | pcie-topology.md:48,52,78,88 | f27094d-era | is-correction | keep |
| "owner action" (connector present) | pcie-topology.md:77 | 90bdd45 | artifact (event) | keep |
| "operator bandwidth bar" / "operator's literal question" | usb4-egpu.md:4,26 | 90bdd45 | in-doc | keep (attr) |
| "LANES BAR (operator acceptance, 2026-12-19)" | usb4-egpu.md:44 | 5ab503e † | in-doc | keep (attr) — D3 |
| "quoted by the operator ~$1000" | driver-adapt.md:39 | 5a275bb † | in-doc | keep (attr) — D6 |
| "operator before it runs" | driver-adapt.md:53 | 90bdd45 | operational | keep |
| "operator-relaxed priority" / "operator-excluded" | cuda-build-bench.md:189,335 | 90bdd45 | in-doc | keep (attr) |
| "operator's/lead's call" / "ask operator to confirm" | cuda-build-bench.md:439,454 | 90bdd45 | operational | keep |
| "constraint (operator, authoritative): hard-throttles at 84 °C" | cuda-build-bench.md:518 | 535a9f1 † | nothing | **re-label/get record** — D1 |
| "has never" (splitter / driver) ×2 | cuda-build-bench.md:539,592 | 8b5e1fb | measured | keep |
| "always published together" | cuda-build-bench.md:596 | 90bdd45 | technical | keep |
| "lead → operator" (rmmod attribution) | cuda-build-bench.md:708 | 90bdd45 | operational | keep |
| "pending operator go" ×3 | armbian-session-pack.md:6,20,89 | 90bdd45 | operational | keep |
| "operator gates posting" + leak-cleanup rows ×7 | package-ready-checklist.md:4,13,30,55,62,64,73,76 | 90bdd45 | operational/finding | keep |
| "gate has never exercised the arm64 case" | upstream-issue-arm64-memcpy-gate.md:51 | 90bdd45 | measured | keep |
| "first open always fails" | arm64-nvidia-bringup.md:231 | 90bdd45 | measured | keep |

## Section E — b60 / seppia / patches (other lanes — flagged, NOT MS-R1 doctrine)

These attribute directives/tasks to "the operator" with dates. They belong to the b60/R9 and
seppia lanes; whether those operator statements have dated records is **those lanes'** call
(per standing rule 2). Listed so the census is complete, not adjudicated here.
**ADJUDICATED (lead, 2026-12-20): lane retired; rows unverified and NOT MS-R1 doctrine; unadjudicated and permanently so unless a live lane picks them up (audit P3).**

| claim | file:line | earliest | verdict |
|---|---|---|---|
| "Mission (operator directive, 2026-12-18)" | docs/b60/BRIEF.md:3 | 8b5e1fb | flag — b60 lane |
| "systemctl = operator only" / "operator hard rule" | docs/b60/BRIEF.md:15,64 | 90bdd45 | flag — b60 lane |
| "CANARY PROTOCOL (operator directive 2026-12-19 00:30 EST)" | docs/b60/CANARY-PROTOCOL.md:1 | 8b5e1fb | flag — b60 lane |
| "operator, sudo" / "for the operator report" | docs/b60/CAPSTONE-RUNBOOK.md:164,462 | 90bdd45 | flag — b60 lane |
| "always eligible" (technical) | docs/b60/CAPSTONE-RUNBOOK.md:368 | 90bdd45 | keep — technical |
| "separate operator decision" | docs/b60/GIT-STATE.md:71 | 90bdd45 | flag — b60 lane |
| "operator must provide" / "Canary-first (operator directive)" / "always" | docs/b60/MSR1-BRIEF.md:42,68,76 | 8b5e1fb | flag — b60 lane |
| "by design" (code) / "operator: push BW" / "operator's first report" / "operator datum" / "operator's 7.3.8 fixes" / "THP=always" / "operator physically attaching" / "deferred by operator gear-switch" | docs/b60/REPORT.md:196,199,200,204,208,219,224 | 90bdd45 | flag — b60 lane (REPORT.md is the b60 master record) |
| "pre-existing" (code fact) / "until the operator decides" | docs/b60/T6a-IMPL.md:51,64 | 90bdd45 | flag — b60 lane |
| "separate operator decision, not taken" | docs/b60/PUSH-MANIFEST.md:19 | 90bdd45 | flag — b60 lane |
| "has never been run on this tree" | docs/b60/FEASIBILITY-TP.md:209 | 90bdd45 | keep — measured/untested |
| "handled by design" (code) / "always create extras" / "pre-existing bug" | docs/b60/audit/FIX-35122-extras-lifetime.md:27,36,59 | 90bdd45 | flag — b60 lane |
| "pre-existing TODO … upstream's" | docs/b60/audit/PATCH-AUDIT-02.md:20 | 90bdd45 | flag — b60 lane |
| "always passes the lax" | docs/b60/audit/PATCH-AUDIT-09.md:38 | 90bdd45 | flag — b60 lane |
| "operator scope-addition" | docs/b60/audit/PATCH-AUDIT-10.md:3 | 90bdd45 | flag — b60 lane |
| "kept here per operator instruction" | patches/platform/README.md:12 | 90bdd45 | flag — b60 lane |
| "fail at 0001 by design" (patch series) | patches/msr1/README.md:10 | 90bdd45 | keep — technical |
| "operator-authorized config trim" / "by design" / "pre-existing" / "operator task" / "operator directive" / "operator-authorized trim" / "operator's earlier rejection" / "operator's own apt upgrade" | patches/seppia/R9-B60-Qwen4-optimization.md:7,41,64,66,67,71,76,77 | 90bdd45 | flag — seppia lane |

## Section F — records / evidence bodies (diaries; kept as records)

| claim | file:line | verdict |
|---|---|---|
| "what the operator went through" (diary framing note) | evidence/diaries/README.md:8 | keep — record |
| "tell operator power-cycle" (recovery instruction) | evidence/diaries/impl10_state.md:46 | keep — operational record |
| "always keep them resident" (vendored upstream CLI doc) | serve/research/cli-README.md:58 | keep — vendored |

## Decision-gating numbers — evidence-class census (2026-12-20)

**Result: all seven decision-gating numbers trace to an artifact, a held source, or a measurement; none is carried forward with nothing.** That is the finding, and it is the counterweight to the invented thermal figure (D1): the numbers culture around the bench is mostly sound — recorded here as measured, not assumed. Classified by evidence class only — *measured here* (a named artifact or log line we can open), *source-cited* (a `file:line` in the RE tree or a firmware/spec file we hold), *unsourced* (no artifact, no citation, carried forward). Scope: `docs/v100/`, `docs/pcie/`, `bench/`, `FACTS.md`; the seven load-bearing numbers the lead named. No in-scope file was changed by this census except the two label fixes recorded below.

| # | number | sites | evidence class | artifact / citation | what it gates | if wrong |
|---|---|---|---|---|---|---|
| 1 | 250 W dock power | FACTS:78; q3-playbook:31,198; enable-options:59,86; usb4-egpu:32; cuda-build-bench:574,579,588,655; bifurcation:177, impl:86 | source-cited (card TDP); dock delivery unverified | UM780.md:39 "Power limit 250 W = default = maximum" (held fleet doc, pointer resolves) | dock power-delivery feasibility / passive-cooling safety before first spin | card TDP sourced; the *dock delivering it* is separately flagged "unverified" in-doc — the inference, not the number, is soft |
| 2 | ~3.9 GB/s (x4 Gen3) | cuda-build-bench:192,283,648; arm64-bringup:21; FACTS:371; UM780:40 | source-cited / computed | UM780.md:40 "8.0 GT/s × 4 — Gen 3 × 4, ≈ 3.9 GB/s"; PCIe-Gen3-x4 arithmetic; link measured (LnkSta 8GT/s x4) | the ≥3.5 GB/s acceptance bar; offload feasibility; load-time estimates | link measured, 3.9 is spec arithmetic on it; "~3.4 effective" is load-time-derived (cuda:251,283). Robust |
| 3 | 60 s / 4.1–4.3 s timeouts | arm64-bringup:41,52,56,71,142; stuck-refcount:10,41,80 | measured here (4.1–4.3 s) + config (60 s) | 4.1–4.3 s = fork instrumentation of the ACR timeout (note `414300f0`); 60 s = `acr_boot_timeout_us` we set | the ACR-timeout experiment | **left alone** — experiment settled it: raising to 60 s gave an identical timeout, so it is not a timeout-length problem |
| 4 | BAR0 `0x020460` thermal offset | FACTS:473; gpu-sampler.sh:8-13,45; cuda-build-bench:140-141; arm64-bringup:70; driver-adapt:51 | source-cited + measured here | nouveau `gp100_temp_get` (named) **and** 52–53 °C actually read over it at bring-up | the driverless temperature path (temp without NVML) | **left alone** — named source *and* a real reading; strongest item in the table |
| 5 | 1380 MHz normal clock | FACTS:383,389,392,459; cuda-build-bench:541,573,578,597 | source-cited (pointer resolves) | UM780.md:39 "max SM 1380 MHz" (verified present) | compute baseline (R3); rated-bandwidth math; "normal clock" reference | **left alone** — already caveated as same-model-different-card (FACTS:392 "may be unable to hold"); honest label, not chaseable without running the card |
| 6 | 32 GB capacity | FACTS:299,303; README:9; cuda-build-bench:22; flash-event:97 | measured here + source-cited | BAR1 measured **32 GiB** @ `0x18_0000_0000` (README:9); PCI ID `10de:1df0` | offload/fit verdicts (35B ≈29.84 GiB vs 32 GB → ~0 headroom) | **left alone** — measured BAR1; if it were 16 GB even partial offload breaks, but it is measured 32 GiB |
| 7 | 61 GiB host memory | cuda-build-bench:394; README:9; impl10:39 | measured here (point-in-time) | board RAM via `/proc/meminfo`; 62 GiB total / 61 GiB available | 35B-ramp preflight (`MemAvailable < 36 GiB` abort) | **left alone** — gate scripts read MemAvailable live at runtime, so it self-corrects |

**Two labels fixed in this pass (the only in-scope edits):**
- `cuda-build-bench.md:596` — the **1018 GB/s D2D / 1040 Triad** figures are an **external upstream V100 measurement, never reproduced on this card**; relabelled so they are never read as our ceiling.
- `cuda-build-bench.md:394` — the **~30 GiB CPU-expert RAM** figure is an **estimate derived from active-parameter count**, and the **36 GiB preflight threshold is a chosen guard above it, not a measurement**; relabelled so "36 GiB required" is never cited as measured.

**Left alone, with reasons (recorded so they are not re-litigated):** the 4.1–4.3 s / 60 s pair (experiment settled it); `0x020460` (named source + real reading); 32 GB (measured BAR1); 61 GiB (live-read at runtime, self-correcting); 1380 MHz (already caveated same-model-different-card); the ≥3.5 GB/s bar (already relabelled as a chosen acceptance bar under D3).

**P3 queue line (not actioned here):** strap/power config values in `docs/firmware/firmware-menu-diff.md` are **not yet evidence-classified** — vendor-config documentation, not a daily decision gate; logged so it does not disappear (see audit-doc P3).

---

*Census produced 2026-12-20 by agent-2; adjudicated by lead the same day. ~150 hits, ~45 files;
9 required a decision (D1–D9), the rest routine keep. Adjudication edits landed in: FACTS.md,
docs/v100/cuda-build-bench.md, docs/pcie/bifurcation.md, docs/firmware/firmware-menu-diff.md,
docs/v100/enable-options.md, docs/v100/usb4-egpu.md, docs/v100/q3-playbook.md,
docs/v100/driver-adapt.md, and the audit doc (rules, P3, D1 resolution).*