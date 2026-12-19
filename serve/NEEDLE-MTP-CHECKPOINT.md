# needle-mtp gate — CHECKPOINT (pause for board reboot, 2026-12-19 ~14:19 UTC)

Status: PAUSED per lead. Board reboot imminent (UEFI flash). No board access
until RESUMED message. This file is the resume state.

## What is committed + pushed (origin/main, repo C:\Projects\MS-R1)
- serve/needle-mtp.sh  — gate driver (gen / arm / judge subcommands)
- serve/needle-probe.py — /completion probe client (deployed as /root/b60/needle/probe.py)
- Commits: ce62b27 "needle-mtp gate v1" → f936ef8 v1.1 (foreign-bq guard fix)
  → 7de855c v1.2 (210-sentence calibration) → a7ebe9e v1.3 (probe HTTP bodies).
  NOTE: lead also pushed cbeb616 into the same repo mid-flight; my commits sit on top.

## Board state (survives reboot — on disk under /root/b60)
- /root/b60/needle-mtp.sh (v1.2 content), /root/b60/needle/probe.py (v1.3)
- /root/b60/needle/mtp-ctx.txt — 210 filler sentences, needles at lines 55/110/164
  of 219; VERIFIED 6603 tokens server-side (probe-1 tokens_evaluated)
- /root/b60/needle/{q25,q50,q75}.txt, needles.txt (codewords:
  Q4X7-25-MR1-A8842 / Q4X7-50-MR1-B7391 / Q4X7-75-MR1-C6158)
- arm-plain COMPLETE: arm-plain.status rc=0 wall=285s; transcripts
  a-plain-{25,50,75}.txt + metas m-plain-{25,50,75}.txt + arm-plain.log
- arm-mtp INTERRUPTED by reboot: bq run 20261219T141442Z-needle-mtp, server
  PID 59878 port 8091, MTP draft context initialized OK against target model
  ("creating MTP draft context against the target model" in log), probe-25
  prefill was at ~4096/6603 tokens (~30 t/s) when the pause arrived.
  NO a-mtp-* files exist. No verdict.txt yet.

## Plain-arm results (the baseline half of the gate)
- Timing: load ~10s (warm page cache); probe1 prefill 6603 tok @ 29.4 t/s =
  224.8s; probes 2-3 re-evaluated only 516 tok each (~18s) — server-side
  prompt/KV cache reuse works with --parallel 1; decode 48 tok @ ~10 t/s.
  Total arm wall 285s (> lead's 3.5-min target; one-time 6.6K prefill at
  29.4 t/s dominates — 224.8s of it).
- depth 25: recall YES. Answer: "RECORD-NEEDLE-25: the calibration codeword
  at the first quarter of gate-trial MS-R1 is Q4X7-25-MR1-A8842. This line
  must survive intact" (48-tok cap cut the trailing period)
- depth 50: recall YES. Answer: "RECORD-NEEDLE-50: ... Q4X7-50-MR1-B7391.
  This line must survive intact."
- depth 75: recall NO — ARTIFACT. Answer: "REASONING-75: The RECORD-NEEDLE-75
  line states: "the calibration codeword at the three-quarter mark of gate-
  trial MS-R1 is Q4X7-75-MR1" — truncated mid-codeword by the n_predict=48
  cap (model prepended a verbose preamble). Retrieval demonstrably works;
  the codeword simply did not fit in 48 tokens. Judge must not call this
  MTP corruption; it is a probe-budget artifact on the PLAIN arm.

## Judge semantics (v1.5 — IMPLEMENTED + unit-tested locally, committed)
v1.4/v1.5 code state: committed & pushed; the dflash-contingency edits landed
inside lead commit 412aab2 (their git add swept my uncommitted serve/
needle-mtp.sh changes) — worktree == HEAD == tested state (diff 0 lines).
- Lead rule implemented: identical truncation pattern in BOTH arms at a depth
  (both stop_type=limit, answers byte-identical, recall failed both) ⇒
  TRUNCATED_DEPTHS warning with truncated:true, never CORRUPT. plain-arm
  recall WARNING suppressed for those depths (explained by truncation).
- NEEDLE_CORRUPT only when mtp recall fails WITHOUT that explanation.
- Supplementary depth-75 n_predict 96 probe per arm (4th warm-instance
  request, a-suppl-*/m-suppl-*; failure does not fail rc).
- DFLASH-N3 section (rule-2 contingency): per-depth dflash-vs-plain match +
  recall + suppl-75; CERTIFIED: yes/no (+notes). Reported alongside, NEVER
  changes the MTP verdict. Arm type: dflash (port 8092, -md dflash2-f16).
- TIMING block per arm: prompt_n/cache_n/prompt_ms per probe — documents the
  cache-reuse finding (d25=6603/0/224822ms; d50/d75=516/6134/~18000ms).
- Test suite (5 scenarios + 3-arm render check): trunc-both⇒OK+warning RC0;
  genuine-fail⇒CORRUPT RC1; diverge⇒DIVERGE+FIRST_DIVERGENCE RC1;
  dflash==plain⇒CERTIFIED yes (verdict unaffected); dflash differs⇒CERTIFIED
  no. All green. NOT yet deployed to board (deploy = scp + sed after BOARD-BACK).

## Resume plan (after BOARD-BACK — board was manually flashed by operator, NOT a crash)
Context: 14:36 UTC board went dark mid plain-arm re-run (bq 20261219T143034Z-
needle-plain, probe-25 prefill 92%). Lead: operator reboot consumed armed
BootNext → UEFI Shell → deadman script parse failure → manual FU.efi flash in
progress. DO NOT poll while flashing; lead messages BOARD-BACK with
verification results + resume order.
1. `bq invalidate` the dangling run: id 20261219T143034Z-needle-plain,
   reason "operator reboot mid-run for BIOS flash" (lead instruction).
2. Verify board: registry clean, no llama procs, bq lock free, v1.2 plain
   artifacts intact (a-plain-{25,50,75}.txt, m-plain-*, arm-plain.status
   wall=285s — should have survived; the 14:30 re-run died before overwriting).
3. Re-run plain arm (v1.4, gets a-suppl-plain-75.txt + determinism re-check):
   nohup /root/b60/bq run needle-plain -- bash /root/b60/needle-mtp.sh arm plain 8090
4. Re-run mtp arm: nohup /root/b60/bq run needle-mtp -- bash /root/b60/needle-mtp.sh arm mtp 8091
   NOTE: the v1.2 mtp arm had actually COMPLETED (rc=0 wall=294s, 14:19:46) but
   its answer files were deleted by my post-pause cleanup — re-run regenerates
   them, now WITH the supplementary 96-token probe. Salvaged prefixes from the
   old bq stdout.log: mtp depths 25/50 byte-identical to plain; depth 75
   DIFFERS in wording (both arms truncated mid-codeword at 48 tokens) — expect
   NEEDLE_DIVERGE @ 75 unless the re-run shows otherwise.
4b. RULE-2 BRANCH (lead pre-registered decision): if MTP fails depth-75
   CONTENT with adequate budget (suppl probe) while plain retrieves → verdict
   NEEDLE_DIVERGE → MTP NO-GO for serving identity → run the dflash-n3
   contingency arm through the identical harness:
   nohup /root/b60/bq run needle-dflash -- bash /root/b60/needle-mtp.sh arm dflash 8092
   (arm type 'dflash' = -md models/dflash2-f16.gguf --spec-type draft-dflash2
   --spec-draft-n-max 3; judge then prints DFLASH-N3 CERTIFIED section.)
   If BOTH arms fail 75 → harness bug: fix ctx construction, re-run once.
5. bash /root/b60/needle-mtp.sh judge → /root/b60/needle/verdict.txt
6. Report verdict + all transcripts + cache-reuse finding + wall-time artifact
   note (285s = one-time 6.6K prefill at 29.4 t/s; harness exception to the
   2-min rule; arms' compute ≤ ~225s worst prefill) to lead. Note: bq may mark
   runs "suspect" (own 8-thread load > 0.7×12 threshold) — explain, not contention.
   build-b5 gate unblocks once verdict.txt exists.