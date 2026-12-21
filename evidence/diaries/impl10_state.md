# impl10 state (MS-R1 Phase-2 takeover) — update each checkpoint
Board: ssh root@10.255.0.2 -i C:\Users\Yonneh\.ssh\id_ai ; ALL work /root/b60/ ; pwsh single-quoted remote cmds, NO inner double quotes (they get stripped -> pipe corruption). Don't tail memsmoke.log raw (spinner junk); use grep -a.

## Facts gathered
- Predecessor memsmoke ALREADY RUNNING: pid 6364 bash script = `memtester 4G 2` (pid 6367, started ~16:24) then `stress-ng --vm 4 --vm-bytes 2G -t 120s --metrics-brief` (NOTE: 120s not 180s — deviation to note). Output -> /root/b60/memsmoke.log with markers MEMTESTER_RC=/STRESS_RC=.
- PATCHES.md: Delta1 = SVE2 march derivation (pp512 96.6->276.2 @8thr); Delta2 = kleidiai -fno-tree-vectorize for GCC12; Delta3 = NO runtime GGML_CPU_KLEIDIAI switch (upstream lacks getenv) -> B1(OFF)/B2(ON) two-binary matrix only.
- Builds: /root/b60/build-b1 (KleidiAI OFF), build-b2 (KleidiAI ON). Verify bin/llama-bench paths.
- Models: models/MiniCPM5-1B-Q4_K_M.gguf (688MB), MiniCPM5-2B-Q4_K_M.gguf (1.5GB), Qwen4-35B 2 shards (32GB, DO NOT RUN until lead GO), dflash2-f16.gguf.
- python3.11 + numpy 1.26.4 present. Predecessor compiled /root/b60/triad (OpenMP C, 3x256MB, a=b+0.5c, best-of-20).
- RECON: 12 CPU (A720 0,1,6-11 big / A520 2-5), 62G RAM no swap, gcc 12.2, no GPU.
- Big8 = taskset -c 0,1,6-11.

## TODO order
1. WAIT for memtester+stress-ng (gate). Poll: pgrep memtester; grep -a -E 'RC=|error|Error' memsmoke.log. Clean -> proceed, note 120s deviation.
2. Bandwidth: scp triad.py (numpy 512MiB a=b*c best-of-5); run taskset -c 0 (1), 0,1,6-11 (8), all 12. Report best-of-3 runs. Write BENCH1.txt.
3. Canary: scp canary.sh (B1/B2 x full12/big8 x 1B/2B, llama-bench -p 512,2048 -n 32,128). nohup + poll. BENCH1.txt.
4. BENCH2.txt + send_message lead <=12 lines. STOP, standby for Qwen GO.

## Tool-call log (this session)
1. ls /root/b60 + df/free/uptime OK
2. ps/tail/cat PATCHES.md (quoting trap hit; got PATCHES.md)
3. pgrep + RECON head + models + numpy + triad.c OK
4. write this file; verified build-b1/b2 bin/llama-bench exist + run (v1.2.0-dev b2 e010ee1)
5. scp triad.py + canary.sh to /root/b60/; chmod +x; BENCH1.txt header written
6. memtester 4G 2 still running (etime 12:14 at ~16:39); no MEMTESTER_RC yet

## Fan/temp situation (lead addendum 03:43 local)
- templog.sh running on board (pid ~18029), /root/b60/templog.txt, 4 zones (acpitz), 5s cadence, 600 samples ~50min. RESTART logger before canary if it expires.
- Fan: /sys/cix_fan/mode writes stick only momentarily; reads back 'normal' ~2s later. Something (policy daemon/service, not yet identified) resets to normal. Temps under memtester load: 41-49C. Do NOT fight it; report to lead.
- memtester still running at 21:31 elapsed (~08:47 UTC). No RC markers yet.

## CHECKPOINT (lead reboot notice ~08:55 UTC)
- Lead rebooting board for EFI dry-run (+maybe firmware). My job: checkpoint STATE10.txt, kill templog, STOP, resume after board returns (<90s ping).
- Bandwidth DONE + recorded in BENCH1.txt. Gate DONE (clean).
- Canary NOT running (died with killed ssh). Direct llama-bench test OK: B1 1B pp512=79.31 t/s @12thr (vs PATCHES.md 276 claim - matrix will resolve).
- After reboot resume: relaunch canary (B1/B2 x full12/big8 x 1B/2B), then BENCH2 + message lead.

## Post-reboot (board back 16:55 board-time / ~08:55 UTC, up 0 min)
- Board healthy: 61GB free, dmesg only benign boot noise (no mem errors/MCE), fan=performance (policy svc).
- Canary was killed mid-run by reboot. Partial saved -> canary_out_partial1.txt. Partial had build-b1 1B full12: pp512=172.04 pp2048=68.68 tg32=44.52 tg128=48.66 (SUSPECT - my direct test 79.31 contended with it).
- RESUME: resume.sh relaunches templog (templog2.txt) + full canary matrix fresh -> canary_out.txt. Use setsid --fork so it survives ssh drop.
- After canary: BENCH2.txt + message lead. STILL need Qwen GO before 35B.

## FLASH WATCH (lead 09:07 UTC / 17:07 board)
- Dry-run done (dead end: no setup vars in UEFI). NEXT reboot = real BIOS flash (FlashUpdate.efi 20260429, sha-verified). Kills matrix again; relaunch after.
- Return expected <3 min. If NOT back in 6-7 min: flag lead AND tell operator power-cycle (5s button) - not bricked, recovery re-flash same command.
- Post-flash success datum: dmi bios_version/date CHANGES from 1.0 / 2025-10-25. Then quick memtester pass as sanity.
- Boots so far: 15:59-16:54 (orig), 16:55-16:58, 16:59-17:03, 17:04-present. Board stable at 17:06:59 (up 2 min).
- postflash.sh ready locally: dmi+dmesg snapshot -> memtester 4G x1 -> canary.sh, all logged to /root/b60/POSTFLASH.txt. scp + launch when board returns from flash.
- Poll: every ~2min check `last reboot | head -2` + uptime + dmidecode bios-version. New boot count = flash happened.

## Matrix progress (17:21 board, running clean)
- build-b1 1B full12 DONE: pp512=173.02 pp2048=81.57 tg32=51.01 tg128=48.69 (clean, load 9.6)
- Config 2/8 (big8) running; 6 more after. ~1-1.5 min/config.
- Post-read-phase checks done+reported: BIOS 1.0/10-25-2025 UNCHANGED, temp peak 49C.
- Write-phase reboot = LATER (lead analyzes dump first). No writes this cycle.

## Reboot churn + matrix status (17:31 board)
- Board rebooted MANY times: 15:59-16:54, 16:55, 16:59, 17:04, 17:15, 17:26, 17:30-now. dmesg clean each boot (no OOM/panic) = lead's intentional BIOS cycles, NOT crashes.
- Lead plan: dry-run DONE (dead end) -> read-only backup phase (dump SPI/layout/mem, NO writes) -> [lead analyzes] -> write/flash phase LATER. BIOS must stay 1.0/10-25-2025 this cycle.
- Canary keeps dying mid-run on reboots. Partial data captured (b1 1B): full12 pp512=173.02 pp2048=81.57 tg32=51.01 tg128=48.69 | big8 pp512=176.19 pp2048=77.29 tg32=62.64 tg128=61.93. big8 WINS tg (+~11-13 t/s), loses pp2048 slightly.
- Relaunched canary+templog 17:31 (pid 1369/1367). Asked lead: churn partials vs HOLD for one stable window. AWAITING lead answer.
- If lead says HOLD: kill canary, wait. If churn: let it run, archive partials, repeat.

## Next poll plan
- Poll: ssh 'ps -o pid,etime -p 6367 --no-headers; grep -a -E "MEMTESTER_RC|STRESS_RC" /root/b60/memsmoke.log' (no inner dquotes!)
- When both RC markers present: check for errors (grep -a -iE 'error|fail' memsmoke.log | head), then dmesg clean check.
- Then: taskset bandwidth runs (1/big8/all12, 3x each), then canary.sh nohup, then BENCH2 + message lead.
