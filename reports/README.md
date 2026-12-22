# `reports/` — what belongs here

Point-in-time investigation reports, handoff histories, and forensic write-ups. These are **records of
a past session**, not live state — current state lives in the fleet card
`C:\Projects\docs\hardware\R1.md` and [`../FACTS.md`](../FACTS.md).

- `HANDOFF-history-through-2026-11-20.md` — the long-running handoff history (large; deduplicate
  against it rather than restating).
- `acr-*`, `cix-source-audit-*`, `v100-*` — dated forensic / source-audit reports (V100 ACR, CIX
  source audits). V100-related reports support the **blocked-pending-bifurcation** workstream
  ([`../docs/v100/README.md`](../docs/v100/README.md)) — not dead.

When a report's subject moves on, fold the surviving fact into the doc that owns it and leave the
report as the dated record. Do not restate measurements that live in `evidence/`.
