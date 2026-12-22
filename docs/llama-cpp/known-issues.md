> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# Known issues — llama.cpp fork + board-side bench assets

Recorded 2026-12-20 from the docs/code audit (route: lead). These are real defects, recorded
not patched: fixes land fork-side / board-side with proper verification, not blind offline
edits. Board is off for a cold-boot measurement as of this writing.

## 1. Fork `feat/strata-backport` — spec-cost controller defects (audit item D)

### 1.1 Ratio arrays initialize to 0.0, not the documented neutral 1.0

- Where: `common/spec_cost.hpp:41` (`dense_ratio{}`) and `:45` (`distinct_ratio{}`) —
  value-initialized to 0.0 while the adjacent comments say "1.0 = flat". Consumed by
  `common/spec_cost.cpp:11-25` (`step_ms`).
- Symptom: with only the three required env vars set (`LLAMA_SPEC_COST_DENSE_MS`,
  `LLAMA_SPEC_COST_CPU_ALL_MISS_MS`, `LLAMA_SPEC_COST_DRAFT_MS`), both ratio arrays stay
  0.0 → dense term = 0 and `u` clamps to 1e-9 → `step_ms(0)` ≈ 1e-9 → `base_rate =
  1/step_ms(0)` ≈ 1e9 tok/ms → every candidate loses → `choose()` returns k = 0 forever:
  a "calibrated" controller that silently never speculates, and that drops both verify-cost
  terms from the model entirely.
- One-line fix: fill both ratio arrays with 1.0 at construction (ctor / `from_env` defaults),
  and guard `step_ms(0) > 0` before dividing in `choose()`.

### 1.2 Depth override is dflash2-only; the MTP path is a silent no-op

- Where: `common/speculative.cpp:1739-1757` — the `choose()` / `last_round_k` override lives
  inside `common_speculative_impl_draft_dflash2` (class at :1681, next class at :1860); it is
  the only call site of `adaptive_n_draft` / `choose()`. MTP
  (`common_speculative_impl_draft_mtp`, class at :1993) never consults `choose()`, and the
  generic accept site (:3747) feeds `observe()` `last_round_k = 0` → early return.
- Symptom: on MTP — our primary prose path — the controller is a silent no-op. Commit
  `f5ef60bea`'s message and `strata-portability.md` §5.1 describe the wiring as if it were
  general; it is not.
- One-line fix: wire the same override into the MTP draft path, or state the dflash2-only
  scope in code comments and §5.1.

## 2. Board-side bench assets (no repo copy exists to fix)

- `/root/b60/gpu-sampler.sh` (board copy) still implements the retracted "NVML-or-nothing"
  temperature view. The driverless BAR0 path is real and measured: BAR0 `+0x020460`
  (nouveau `gp100_temp_get`, covers Volta), 52–53 °C read during bring-up — FACTS.md V100
  chapter + `docs/v100/arm64-nvidia-bringup.md` §3. **Repo-side fix landed 2026-12-20:**
  `bench/gpu-sampler.sh` — register path primary (BAR0 `+0x020460`, decode per FACTS.md:
  valid bit `0x20000000`, temp °C = `(raw & 0x0001fff8) >> 8`), nvidia-smi when a driver is
  up, failure-marker rows (audit S3-G). Not yet run on hardware; the board copy stays stale
  until this is deployed, deployment is a board operation: it waits on board access, not on a person.
- `bench/r1-build.sh` + `bench/r1-sync.sh` were fixed in-repo 2026-12-20 (pipefail rc
  capture; gate-timeout now fails loudly instead of printing "gate passed"; fetch/checkout
  failures halt instead of proceeding on a stale ref). Board copies are stale until the next
  sync.
