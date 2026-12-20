# llama-fork ? final shipped series (mirrored on the fork)

`series/` = the last-generation patch set as shipped: 0001?0013 (+ `TIP_feat-b60-cap.txt`).
Includes the perf-summary line, DFlash2 adaptive width + suffix-graft, GGUF sampling defaults,
review hardening, per-device graph capture (T6b), device-scheduled MoE (T6a), buffer-reset
removal, and the docs commits.

**Canonical state is the fork, verified live 2026-12-20 (`git ls-remote`):**
https://github.com/Yonneh0/llamap.cpp ? branch heads `feat/b60-cap` (c897a7270),
`feat/b60-eff` (bea2fad7d), `feat/b60-eff-t6a` (5c62e8b56),
`feat/gguf-sampling-defaults` (e317985b), `feat/review-hardening` (fb18d220),
`feat/spec-suffix-graft` (84fd33d0), `master` (a9f1d81e) + pre-sync/post-sync tags pinning
every capstone pre-sync tip. Nothing in this folder is authoritative over the fork.
