# bench/ — benchmark policy & tooling (effective 2026-12-19)

## STANDING POLICY (session-wide)
1. **Every benchmark runs through `bq`** (bench-guard). A number that doesn't carry a bq run-id
   and `status=valid` **does not exist** for reporting purposes.
2. Never delete run history; wrong runs get `bq invalidate ID reason`.
3. Citations in docs/README/REPORT must state host + run-id (+ validity) for bench numbers.

## Why (incident ledger — read before "just quickly running" anything)
- **2026-12-19, 35B gate**: botched `nohup` launches left zombie sessions; two `-t 8`
  llama-benches ran **concurrently pinned on the same 8 cores**, poisoning every number
  (tg 2.04 vs ~30 baseline). A hardware verdict nearly shipped on contention-poisoned data.
  Related traps discovered: hydra parent shells respawn killed children; `pkill -f` patterns
  self-match the ssh session and kill the cleanup chain mid-flight; sshd keeps channels open
  for `&`'d children (needs setsid + full redirection).
- Earlier classes this tool also blocks: benchmark under foreign load, on memory-starved
  box, with swap thrashing, or double-started.

## bq in brief (deployed: board `/root/b60/bq`, repo `bench/bq`)
```
bq precheck                     # would a bench be allowed right now? (exit 75 + loud refusal if not)
bq run NAME -- CMD...           # precheck + lock + registry + mid-flight contention supervisor
BQ_STRICT=1 bq run ...          # additionally KILL the run the moment contention appears
bq status                       # who holds the lock, current pressure, foreign activity
bq history [N] / bq last        # registry tail / tail of last run's log
bq invalidate ID reason...      # mark a past run dead forever (never delete)
```
Runs live under `$BQ_RUNS` (default `~/benchruns/<UTCstamp>-NAME/`): stdout.log + monitor.log;
registry.jsonl holds start/end snapshots (load1, MemAvailable%, si+so/s) + status.

## Refusal conditions (all loud, exit 75)
- another bq run holds the lock (single-instance by construction)
- 1-min load > 0.7 × cores (`BQ_LOAD_FACTOR`)
- MemAvailable < 10% of total (`BQ_MEM_MIN_PCT`)
- swap flowing si+so > 10 kB/s (`BQ_SKIP_SWAP=1` on swapless boxes)
- any `llama-bench|llama-server|llama-cli|llama-perplexity|stress-ng|stress|mprime|memtester|sysbench|gpu-burn`
  process outside its own subtree (`BQ_FOREIGN_PAT`)
Mid-flight supervisor (every 10 s) flags SUSPECT (foreign pids / load spike / memory cliff) —
status of the run records it, so contaminated data is never *accidentally* trusted.

## Integration
Wrap existing harnesses wholesale: `bq run gate-bench -- bash gate-qwen4.sh bench`.
The gate's internal serialization (sequential draws) is complementary; bq guards the
machine-level exclusivity and the audit trail. For a board under our own full control with
nothing else running, `bq precheck` first is still mandatory discipline.

## Known-good run of record pending
The 2026-12-19 35B matrix (manual, post-cleanup) ran contention-free — verified by
pgrep-evidence at launch — but predates bq; when it completes, register its verdict in
`serve/QWEN4-GATE.md` with that provenance note explicitly, or re-run it through bq for the
official record.
