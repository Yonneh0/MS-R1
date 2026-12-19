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

## Judge semantics (v1.4, 6a45b6b — IMPLEMENTED + unit-tested locally)
- Lead rule implemented: identical truncation pattern in BOTH arms at a depth
  (both stop_type=limit, answers byte-identical, recall failed both) ⇒
  TRUNCATED_DEPTHS warning with truncated:true, never CORRUPT.
- NEEDLE_CORRUPT only when mtp recall fails WITHOUT that explanation
  (genuine recall failure, identical or divergent answers).
- Supplementary depth-75 n_predict 96 probe added to `arm` (4th request on
  the warm instance, outputs a-suppl-*/m-suppl-*; failure does not fail rc).
  Judge prints SUPPLEMENTARY section + headroom-confirmed line when both
  arms recall at 96.
- TIMING block per arm: prompt_n/cache_n/prompt_ms per probe — documents the
  cache-reuse finding (d25=6603/0/224822ms; d50/d75=516/6134/~18000ms).
- Unit-tested 3 scenarios (trunc-both⇒OK+warning RC0; genuine-fail⇒CORRUPT
  RC1; diverge⇒DIVERGE+FIRST_DIVERGENCE RC1). All pass.
- NOT yet deployed to board (board down per lead; deploy = scp needle-mtp.sh
  + sed 's/\r$//' after RESUMED).

## Resume plan (after RESUMED)
1. Deploy: scp serve/needle-mtp.sh → /root/b60/needle-mtp.sh; ssh sed -i 's/\r$//'; bash -n.
2. Verify board: registry state of interrupted run 20261219T141442Z-needle-mtp;
   rm stale /root/b60/needle/arm-mtp.log + any partial a-mtp-*; confirm no
   llama running + bq lock free (if f1-transfer rsync running: expected,
   serialize behind it only for server START — bq load gate handles it).
3. Re-run plain arm (gets supplementary probe + determinism re-confirm):
   nohup /root/b60/bq run needle-plain -- bash /root/b60/needle-mtp.sh arm plain 8090
4. Run mtp arm: nohup /root/b60/bq run needle-mtp -- bash /root/b60/needle-mtp.sh arm mtp 8091
5. bash /root/b60/needle-mtp.sh judge → /root/b60/needle/verdict.txt
6. Report verdict + all transcripts + cache-reuse finding + wall-time artifact
   note (285s = one-time 6.6K prefill at 29.4 t/s; harness exception to the
   2-min rule; arms' compute ≤ ~225s worst prefill) to lead. build-b5 gate
   unblocks once verdict.txt exists.