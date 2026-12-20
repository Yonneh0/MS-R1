# bench/ — benchmark policy & tooling (effective 2026-12-19)

## STANDING POLICY (session-wide)
1. **Every benchmark runs through `bq`** (bench-guard). A number that doesn't carry a bq run-id
   and `status=valid` **does not exist** for reporting purposes. Statuses: `valid` (clean exit, no
   contention), `failed` (non-zero exit — a crashed arm is NEVER citable; added 2026-12-19 after
   five crashed/hollow runs sat marked `valid`), `suspect` (mid-flight contention flagged).
2. Never delete run history; wrong runs get `bq invalidate ID reason`.
3. Citations in docs/README/REPORT must state host + run-id (+ validity) for bench numbers.
4. **Every arm ≤ 2 minutes; small-model canary ladder FIRST.** Multi-minute arms are scheduled
   exceptions, documented as such. (Doctrine born the hard way: hours of dead Qwen4 arms read as
   "spec-decode died" when a 49 s MiniCPM ladder exposed the real mechanics immediately.)

## Why (incident ledger — read before "just quickly running" anything)
- **2026-12-19, 35B gate**: botched `nohup` launches left zombie sessions; two `-t 8`
  llama-benches ran **concurrently pinned on the same 8 cores**, poisoning every number
  (tg 2.04 vs ~11.3 clean baseline — measured later; the "~30" figure floating around was the
  reference unit's, never this board's). A hardware verdict nearly shipped on contention-poisoned data.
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
`bq precheck` checks all of these; `bq run` checks load/mem/foreign inline (swap gate lives in
`precheck` only — run it first on swapful boxes, which ours is not: no swap by design).
- another bq run holds the lock (single-instance by construction)
- 1-min load > 0.7 × cores (`BQ_LOAD_FACTOR`)
- MemAvailable < 10% of total (`BQ_MEM_MIN_PCT`)
- swap flowing si+so > 10 kB/s (`BQ_SKIP_SWAP=1` on swapless boxes)
- any `llama-bench|llama-server|llama-cli|llama-perplexity|stress-ng|stress|mprime|memtester|sysbench|gpu-burn`
  process outside its own subtree (`BQ_FOREIGN_PAT`)
Mid-flight supervisor (every 10 s) flags SUSPECT (foreign pids / load spike / memory cliff) —
status of the run records it, so contaminated data is never *accidentally* trusted.
(The load-spike leg had a float-arith bug that made it dead code until 2026-12-19; repo and
board versions are now identical — keep them so: board hotfixes get pulled back immediately.)

## Integration
Wrap existing harnesses wholesale: `bq run gate-bench -- bash gate-qwen4.sh bench`.
The gate's internal serialization (sequential draws) is complementary; bq guards the
machine-level exclusivity and the audit trail. For a board under our own full control with
nothing else running, `bq precheck` first is still mandatory discipline.

## Runs of record (as of 2026-12-19 late)
- **Canonical matrix** (b1, manual-solo provenance, pgrep-verified at launch — predates bq; cited
  with that note): k0t8 pp512 37.26 med / pp2048 33.69 / **tg128 11.31** — see docs/llama-cpp/gap-analysis.md.
- **bq-era**: ladder m1/m2 arms; spec arms (`20261219T133*` re-runs after five `131x/132x` IDs were
  INVALIDATED for hollow capture — the invalidations are in the registry, reason-cited); PSHAPE
  battery (psh-*). Anything citing a `1316*/1325*` ID is citing a dead run: values were rescued
  from output tails, but the ID is not citable.
- Lesson baked into tooling: exit-awareness (`failed`) exists because rc was swallowed twice
  (hollow captures + a `llama-cli` args-usage death with rc=0 via pipe — check the `.err`, not
  just the summary line).

## Boot-entry trap doctrine (learned 2026-12-19, FOUR recoveries)
- BootNext pointing at an INACTIVE entry is ignored by this firmware (attempt v1 no-op).
- Activating an entry that already sits in BootOrder AHEAD of the OS entry creates a park-at-shell (or worse, re-run) loop. ALWAYS read BootOrder first: `efibootmgr | grep -E 'BootOrder|Boot000'`; if the shell entry is in the order, REMOVE it from the order before activating it for BootNext use: `efibootmgr -o 0001,0004`.
- Deadman `rm startup.nsh` must be line 1 (it was, but the entry ordering made it moot after the reset).
- Vendor ssh PATH lacks /usr/sbin but efibootmgr lives at /usr/bin/efibootmgr; a login shell (`sh -lc`) is needed. CR gotcha: sed 's/\r\$//' fails on CRLF from pwsh here - use `tr -d '\r'`.
- After any deadman cycle: verify nsh GONE + BootOrder sane + BootNext absent, and state it from measured output only.

## Board contention rule — lead-authored operational policy, NOT an operator order
**Correction 2026-12-20:** this section previously read "BENCH BAN (active, 2026-12-19, operator order stated four times)". That attribution is **unsupported**: every instance of the ban in this repo traces to our own 2026-12-19 commits cross-citing one another (`c63848a` and the docs it annotated), and no operator-authored record of such an order exists anywhere. The claim was ours, laundered into doctrine, and it constrained work for a day while I asked the operator to "release" a rule they never set. Removed, and retained here as a lesson in attribution.

What actually applies is ours and is about measurement validity, not permission:
- **One heavy workload at a time.** Never run I/O- or CPU-saturating work while another lane owns the board — it contaminates their numbers and their timing.
- **Correctness and identity gates are always fine** (needle checks, md5, enumeration, device queries, ≤ ~2 min).
- **No long perf sweeps while firmware or driver bring-up is in progress**, because those runs invalidate each other's baselines and we cannot attribute a delta afterwards.
`halt-benches.sh` stays as the parent-first killdown tool for stopping a running queue.

## postflash-check.sh — read-only post-BIOS-flash verification (added 2026-12-19)

Strictly READ-ONLY companion to the surgical type-7 UEFI flash (`FU.efi -s` → 0429
build). Run on the board after the flash and first boot(s). Every section is
independent and failure-tolerant (`cmd || echo "SECTION-X-FAIL: reason"`); the
final line is a runner-readable verdict: `POSTFLASH-OK` or
`POSTFLASH-SUSPECT <list>`. It performs zero writes, zero `efibootmgr -o/-b/-n`,
zero reboots, zero flash commands, and touches nothing under `/boot/efi` beyond
`ls`/`md5sum`. It launches no workload of
any kind.

Script header (verbatim, 6 lines):
```sh
# postflash-check.sh — READ-ONLY post-BIOS-flash verification for MS-R1 (CIX P1).
# Run after the type-7 UEFI flash to the 0429 build and the first boot(s).
# STRICTLY read-only: zero writes, zero efibootmgr -o/-b/-n, zero reboot,
# zero flash commands; nothing under /boot/efi beyond ls/md5sum; no module
# load/unload; no workload launches. Every section is independent and
# failure-tolerant; final line is POSTFLASH-OK or POSTFLASH-SUSPECT <list>.
```

Syntax validation — POSIX sh, checked under bash, sh, and dash (all clean):
```
$ bash -n bench/postflash-check.sh    # Git-bash, from repo root; exit=0, no output
$ sh -n   bench/postflash-check.sh    # exit=0
$ dash -n bench/postflash-check.sh    # exit=0 (strictest POSIX check)
```

Deploy + run (one line — scp, strip CR, execute; mirrors the rearm-flash.ps1 pattern):
```
scp -i C:\Users\Yonneh\.ssh\id_ai bench/postflash-check.sh root@10.255.0.2:/tmp/ && ssh -i C:\Users\Yonneh\.ssh\id_ai root@10.255.0.2 "tr -d '\r' < /tmp/postflash-check.sh > /tmp/pfc.sh && sh /tmp/pfc.sh"
```
