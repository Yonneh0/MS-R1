# Stage 3b Runtime Bring-Up — FAILURE (2026-12-20)

Board: MS-R1 (r1 / 10.255.0.2), kernel 6.6.10-cix-build-generic arm64.
GPU: Tesla V100S 32 GB, GV100GL `[Tesla PG500-216]`, 10de:1df0 rev a1, `0000:c1:00.0` (PRC0).
Module: `nvidia_rs.ko` (branch msr1-acr-optional), `driver_version=580.178.04`.

> rev2 (corrected): an earlier revision of this file called `v100_hbm_ndiv=82` (1107 MHz) an
> "overclock" and concluded the failure was "intrinsic hardware." Both were wrong. 1107 MHz is the
> V100S factory HBM speed — there is no overclock — and "intrinsic hardware" was not supported by
> the evidence. Measured facts below are unchanged; the framing is corrected.

## Verdict (measured)

The GPU does **not** come up under `runtime_engines=1`. Stage 3b fails. Proximate cause: the
**SEC2 ACR load returns `0x65` (TIMEOUT) after ~4.3 s**, so the PMU stage does not run and GR is
never started, and the session open fails.

## Runs this session (all FAILED)

| # | insmod params | ACR load | ACR stage verdict | session open |
|---|---------------|----------|-------------------|--------------|
| 1 | `runtime_engines=1 v100_hbm_ndiv=82` | `0x65` @ 4292 ms | `STAGE_FAILED` (`41430001 ffff0004`) | **EIO** (-5) |
| 2 | `runtime_engines=1 v100_hbm_ndiv=82 acr_timeout_tolerate=1` | `0x65` @ 4292 ms | `STAGE_TOLERATED` (`41430001 00080003`) | **EOPNOTSUPP** (-95) |
| 3 | `runtime_engines=1 acr_timeout_tolerate=1` (ndiv left at default 0) | `0x65` @ 4293 ms | `STAGE_TOLERATED` | **EOPNOTSUPP** (-95) |

HBM-clock note: runs 1-2 requested `v100_hbm_ndiv=82` = **1107 MHz, the V100S factory spec**. Run 3
left it at the module default (`0`). The ACR timeout is the same at both (~4.3 s), so it is **not
sensitive to the HBM-clock setting**. 1107 MHz is this card's rated speed, not an overclock.

## Decoded bring-up notes (evidence)

- `41430030 00000065` — `NOTE_LOAD_STATUS` = `0x65` = `flcn::TIMEOUT`; the ACR load did not return zero.
- `414300f0 000010c4` / `000010c5` — `NOTE_LOAD_ELAPSED_MS` = 4292 / 4293 ms.
- `414300f1 00000065` — `NOTE_ACR_TOLERATED` = 0x65 (runs 2-3).
- `504d0001 ffff0003` — PMU stage = `STAGE_NOT_RUN`; source comment: "A lower level did not complete,
  or the ACR load did not return zero." `pmu_bringup.rs:1797` sets `Err(-95)`.
- GR family `4752xxxx`: **0 notes in every run** — GR never runs.
- NVDEC `4e440001 00050000` and FIFO `46490001 00060000` both COMPLETED.
- `adapter_start.rs` `finish_result` propagates `pmu_result` via `?` → the `-95`.
- `acr_timeout_tolerate` changes only the ACR *stage* verdict; it does not change the load result the
  PMU/GR stages read, which is why tolerating it does not bring the card up.

## Established vs. not established

**Established (measured this session):**
- Runtime ACR load returns `0x65` @ ~4.3 s in all three configs; PMU `STAGE_NOT_RUN`; GR never runs;
  session open fails (EIO or -95). The GPU does not come up.
- The failure is not sensitive to the HBM-clock setting (1107 vs default: identical).

**From the prior session (handoff; 22:01 diagnostic, bringup=8, before this session):**
- The SEC2 already took ~4 s to reach HALTED (~635× the healthy ~6 ms). SEC2 slowness **predates this
  session**; it was not introduced by my testing here.

**NOT established (the actual gap):**
- Whether a *runtime* (`runtime_engines=1`) ACR load has **ever** succeeded on this board.
- Whether this session's repeated bring-up/teardown cycles left the SEC2/GPU in a different state than
  a clean boot. I have not run a clean-state single attempt.

## Clean-state determination — DONE (2026-12-20 23:29)

Rebooted to a known-good state (fresh boot 23:28, `nvidia_rs` not loaded, GPU present at c1:00.0),
then ONE runtime session-open with `runtime_engines=1 v100_hbm_ndiv=82 acr_timeout_tolerate=1`.
Result: **identical failure** —

- `41430030 00000065` — ACR load status `0x65` (TIMEOUT), after `414300f0 000010ce` = **4302 ms**.
- `41430001 00080003` — ACR stage TOLERATED; `504d0001 ffff0003` — PMU `STAGE_NOT_RUN`.
- GR family `4752xxxx`: **0 notes**. Session open returns **-95**.

**Conclusion: the failure is deterministic, not state damage.** It reproduces byte-for-byte on a boot
that never went through this session's bring-up/teardown cycles. The SEC2 was not wedged or broken by
my testing; the ACR load timeout is a reproducible condition of this board/GPU/driver.

## Board state after this session

Module cleanly unloaded (unbind OK, rmmod rc=0); GPU released; no stuck opens, no D-state GPU tasks
(only the pre-existing USB-hub kworker and `bbox_main`). Evidence on board:
`/root/stage3b-eio-dmesg.txt`, `/root/stage3b-eopns.txt`, `/root/stage3b-stock.txt`
(+ `stage3b-state.txt`, `stage3b-analysis.txt`, `stage3b_check.sh`).