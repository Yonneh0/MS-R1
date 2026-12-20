# V100-BLOCKERS-MINE — dock/link facts that survived

Retired 2026-12-20 per FACTS §0: the ranked blocker classes, probability tables, and source
hunt logs that filled this file are gone (git history: `git log -- docs/v100/blockers-mine.md`).
The pre-OS "hang with card present" mystery was never definitively proven; what is still true
about the dock and the link:

- The GPU (and the whole PRC0 complex) exists only while the dock link trains — absent link ⇒
  no `c*` devices at all. (FACTS.md, last-contact board state.)
- Resolution, 2026-12-19: Q3 firmware (`2026Q3-w20261116`) trains the link — fixing the two
  allocator blockers (16G BAR resize, legacy I/O) — and the `mali_kbase` blacklist kills the
  crash loop; `c1:00.0` enumerates exactly as `GV100GL [Tesla PG500-216]`. (FACTS.md.)
- Gen3 ×4 through the 2-port OCuLink splitter is expected, not a defect.
  (arm64-nvidia-bringup.md §1.)
- Persistent platform behaviour, relevant to any future link work: DLUC is disabled on this SoC
  (`I_CFG_5=0x1F000000`), so links train at the PHY-strap width/rate and never renegotiate — a
  marginal cable/connector cannot fall back to a narrower width.