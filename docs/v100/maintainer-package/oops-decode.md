> Vendor-facing defect report: `docs/platform/upstream-cix-mali.md` (canonical asks; it
> supersedes the §7 ask-list below). This file is the internal evidence copy of
> `docs/platform/forensics/oops-decode-dec20.md`.

# OOPS-DECODE-DEC20 â€” `console-ramoops-dec20-microboot.txt` decoded


**READ-VERIFIED(file:line)** or **INFERRED**. Line numbers for the dec20 capture refer to the
568-line file as stored; line numbers for `pstore-oops-dec18.txt` refer to the text after
UTF-16LE decode (the file on disk is UTF-16LE with BOM, 246,198 B, 1,115 decoded lines â€” the
`read` tool rejects it as "binary"; all dec18 reads below were done via explicit Unicode decode).
INFERRED = kernel-naming convention + temporal/contextual evidence from the captures; not a
quoted source line.

Artifacts read: `evidence/pstore/console-ramoops-dec20-microboot.txt` (568 L),
`evidence/pstore/pstore-oops-dec18.txt` (1,115 L decoded), `docs/platform/forensics/crash-2026-12-19.md`,
`[internal audit]`, `[static board reference doc]`.

---

## 0. What the dec20 capture is (and is not)

- One boot generation, kernel timestamps **4.057254 s â†’ 8.718629 s** (4.661 s of console),
  ending in the vendor `dst` blackbox forcing a reset. Storm window 00:38â€“00:41 board-local CST
  (= 16:38â€“16:41 UTC) 2026-12-20. READ-VERIFIED(console-ramoops-dec20:1,568; CRASH-FORENSICS:21-22).
- Board/firmware string: `MS-R1/P1WSB, BIOS 1.0 11/17/2026`. READ-VERIFIED(console-ramoops-dec20:29,356).
- Kernel: `6.6.10-cix-build-generic #2`, built `Sat Oct 11 18:51:40 UTC 2025` by
  `svc.swciuser@wuh-build01.cixtech.com`, GCC 12.3.Rel1. READ-VERIFIED(console-ramoops-dec20:28,528).
- Taint at first oops: `G S O`; at panic: `G S D O` (D added). READ-VERIFIED(console-ramoops-dec20:28,223).
- **The capture contains exactly ONE fault** (`Oops: ... [#1]`, READ-VERIFIED:26). Everything after
  line 220 is panic handling / NMI backtraces / vendor blackbox. There is no second oops and no
  console-deadlock evidence in this file (see Â§6).

---

## 1. Line-by-line timeline (kernel t; Î” = since previous listed event)

| t (s) | Î” | Event | Line | Tag |
|---|---|---|---|---|
| 4.057254 | â€” | Ring starts: `sky1-pinctrl CIXHA016:00` missing `pinctrl_substrate_i2s5_dbg` pin group (udev-worker). Earlier boot console (0â€“4.05 s) is NOT in the ring. | 1-2 | RV |
| 4.071658 | +14.4 ms | `armchina CIXH4000:00: sky1_npu_probe: armchina_aipu_probe done` (NPU up). | 3 | RV |
| 4.072893 | +1.2 ms | `rt5682s ... Device with ID register 0 is not rt5682s` (audio codec I2C not answering â€” benign-looking preamble noise). | 4 | RV |
| 4.105â€“4.148 | â€” | More pinctrl i2s6/i2s8 dbg pin-group misses (same class). | 5-8 | RV |
| **4.159069** | â€” | **`mali CIXH5000:00: recalculation of power model mali-simple-power-model returned error -517`** (kworker/u24:4, pid 104). âˆ’517 = `-EPROBE_DEFER`. | 9 | RV |
| 4.171037 | +11.97 ms | **`mali CIXH5000:00: IPA initialization failed`**. | 10 | RV |
| 4.178937 | +7.90 ms | **`mali CIXH5000:00: Continuing without devfreq`**. | 11 | RV |
| **4.187094** | **+8.16 ms** | **`Unable to handle kernel NULL pointer dereference at virtual address 0000000000000010`** â€” kworker/u25:0 (pid 544, cpu6). This is the crash. | 12 | RV |
| 4.187099â€“4.209898 | +22.8 ms | Mem-abort decode: ESR `0x96000004`, EC 0x25 DABT (current EL), FSC 0x04 level-0 translation fault, `pgd=0` at VA 0x10. | 13-25 | RV |
| 4.209906 | +0.01 ms | `Internal error: Oops: 0000000096000004 [#1] PREEMPT SMP`. | 26 | RV |
| 4.209909 | â€” | Modules linked in include `mali_kbase(O)`, `trilin_dpsub`, `drm_display_helper`, `pwm_bl`, `linlon_dp`, `aipu(O)` â€” display+GPU stack loaded. | 27 | RV |
| 4.209931 | â€” | `CPU: 6 PID: 544 Comm: kworker/u25:0 Tainted: G S O 6.6.10-cix-build-generic #2`. | 28 | RV |
| 4.209934 | â€” | `Hardware name: ... MS-R1/P1WSB, BIOS 1.0 11/17/2026`. | 29 | RV |
| 4.209936 | â€” | **`Workqueue: sky1_power_wq sky1_power_model_work_handler [mali_kbase]`** â€” the dying context is the vendor power-model workqueue. | 30 | RV |
| 4.227406 | â€” | `pc : kbase_get_real_power_locked+0xc8/0x354 [mali_kbase]`. | 34 | RV |
| 4.266409 | â€” | `lr : kbase_get_real_power_locked+0xc8/0x354 [mali_kbase]` (LR == PC: a BL at +0xc4 had just returned to +0xc8 when the load faulted â€” see Â§2). | 36 | RV/INFERRED |
| 4.205â€“4.296 | (parallel) | `sky1-asoc-card` HDMI-audio codec component registration + `input: cix,sky1 HDMI/DP,pcm=0..2` on **pid 77, kworker/u24:1, cpu1/7** â€” a *different* worker, *after* the crash began; parallel probe, NOT the trigger. | 15,31,35,37,45 | RV |
| 4.527â€“5.979 | â€” | PC/LR/SP/X0â€“X29 register + memory dumps. **x22 = 0000000000000000** (line 41). X7 dump contains the ASCII `sky1_power_wq` string (line 117: `31796b73 776f705f 775f7265` = "sky1_pow er_w"), X12/X5 dumps contain `kworker/u25:` fragments â€” consistent with the worker touching its own workqueue/workstruct. | 41,46-50,117 | RV |
| 5.979395â€“6.045710 | â€” | **Call trace** (Â§2). | 213-218 | RV |
| 6.045719 | â€” | `Code: 35000040 3920c05f aa1703e0 940008ad (f9400ac2)` â€” faulting instruction in parens. | 219 | RV |
| 6.045721 | â€” | `---[ end trace ... ]---`. | 220 | RV |
| 6.049971 | +4.25 ms | **`Kernel panic - not syncing: Oops: Fatal exception`**. | 221 | RV |
| 6.049975â€“6.050224 | â€” | NMI backtrace of cpu6 (the panic path: `panic+0x3bc â†’ arch_trigger_cpumask_backtrace â†’ ... â†’ kbase_get_real_power_locked`). | 222-249 | RV |
| 6.050224 | â€” | `Sending NMI from CPU 6 to CPUs 0,2-5,7-11`. | 250 | RV |
| 6.050230â€“6.050840 | â€” | NMI backtraces: **cpu0 and cpu9 are inside `load_module â†’ kick_all_cpus_sync â†’ finit_module`** (module load still in progress at the moment of panic); cpu2/3/4/5/7/8/10 idle; **cpu11 in `__do_softirq â†’ ... â†’ console_flush_all â†’ console_unlock â†’ vt_ioctl â†’ tty_ioctl â†’ ioctl`** (a bystander doing a normal console flush, interrupted â€” NOT a deadlock, NOT the cause). | 251-353 | RV |
| 6.055230 | â€” | `SMP: stopping secondary CPUs`. | 354 | RV |
| 6.873â€“8.345 | â€” | Second (post-stop) dump: `kernel_dump_panic_notify â† atomic_notifier_call_chain â† panic+0x190 â† die â† ... â† kbase_get_real_power_locked+0xc8`; Kernel Offset, PHYS_OFFSET, CPU features. | 355-524 | RV |
| 8.379â€“8.409 | â€” | `dst::ap_panic_notify` / `dst::rdr_system_error` blackbox (modid 0x80000000 [AP], etype 0x61). | 525-528 | RV |
| 8.408980 | â€” | Full `Linux version ... #2 SMP PREEMPT Sat Oct 11 18:51:40 UTC 2025`. | 528 | RV |
| 8.437â€“8.570 | â€” | `rdr_system_error` call trace (same kbase frames). | 529-550 | RV |
| 8.575â€“8.680 | â€” | `dst` module dump (`process_module_dump`, `rdr_ap_dump`, regs_dump, `ap_eh_root` magic 0x19283746). | 551-564 | RV |
| 8.688â€“8.718629 | +30.6 ms | `dst::handle_ap_reset: reboot priority[Now] ... set reboot reason 0x61` â†’ **`reboot now!`** â€” end of capture; vendor blackbox forces the warm reset. | 566-568 | RV |

**Death chain in one sentence:** mali power-model recalculation fails âˆ’517 â†’ IPA init fails â†’
"Continuing without devfreq" â†’ 8.16 ms later the `sky1_power_wq` work runs
`sky1_power_model_work_handler â†’ kbase_get_real_power_locked` and loads from `[NULL+0x10]` â†’
Oops #1 â†’ panic â†’ dst blackbox â†’ forced reset. INFERRED (chain is RV line-cited; causality is
temporal adjacency, high confidence).

---

## 2. Full symbolization of the call trace

Primary trace (lines 213-218; identical at 244-249, 515-520, 545-550):

| Frame | Module | What it is / who calls it | Tag |
|---|---|---|---|
| `kbase_get_real_power_locked+0xc8/0x354` | `[mali_kbase]` | **Faulting frame.** Reads a field at offset 0x10 of a NULL pointer. PC=LR=+0xc8: the preceding word at +0xc4 is `940008ad` = `BL` (line 56/67 dump, offset 0134), so a call returned to +0xc8 and the very next instruction faulted. Function size 0x354. | RV(34,213,219); BL decode INFERRED |
| `sky1_power_model_work_handler+0x78/0xd0` | `[mali_kbase]` | The workqueue handler. 0xd0-byte function; it calls `kbase_get_real_power_locked` at offset 0x78. This is the vendor (CIX "sky1") power-model work entry point. | RV(214) |
| `process_one_work+0x144/0x3d0` | (vmlinux) | Generic workqueue worker core â€” runs one `work_struct`. | RV(215) |
| `worker_thread+0x324/0x43c` | (vmlinux) | kworker thread main loop. | RV(216) |
| `kthread+0x114/0x118` | (vmlinux) | Kernel-thread wrapper. | RV(217) |
| `ret_from_fork+0x10/0x20` | (vmlinux) | Kernel-thread birth return path. | RV(218) |

**Faulting instruction decode.** `Code:` line 219 gives the faulting word `(f9400ac2)`. A64
decode: `f9400ac2` = `LDR x2, [x22, #0x10]` (64-bit LDR, imm12=2 â†’ byte offset 0x10, Rn=x22,
Rt=x2). Register dump line 41: **x22 = 0x0000000000000000**. Therefore fault VA = 0 + 0x10 =
`0x10`, matching line 12 exactly. READ-VERIFIED(219 + 41 + 12); instruction mnemonic INFERRED
from standard A64 encoding.

**What is the NULL pointer?** INFERRED (medium-high): a pointer to the GPU *power model* (or its
ops/callbacks table) that was never instantiated because `mali-simple-power-model` recalculation
returned âˆ’517 and IPA init failed (lines 9-11). `kbase_get_real_power_locked` reads offset 0x10 of
it unconditionally. The vendor handler has **no NULL / error-path guard** after a failed power-model
init. (Source not available locally; the NULL-base + 0x10-offset + the âˆ’517 preamble make this the
 parsimonious reading.)

**`sky1_power_wq` â€” who registers it, who schedules it.**
- *Who registers:* **`mali_kbase` (CIX vendor build).** READ-VERIFIED that the handler is tagged
  `[mali_kbase]` (line 30). INFERRED that mali_kbase also owns the queue: the queue name and the
  handler share the vendor `sky1_` prefix used across this board's drivers (`sky1-pinctrl`,
  `sky1-asoc-card`, `clk_sky1_audss`, `reset_sky1_audss`, `snd_soc_sky1_sound_card`,
  `cix,sky1 HDMI/DP` â€” lines 1,15,27,35), and no non-GPU module has a power-model role.
  `kworker/u25:0` = **unbound** pool, consistent with a dedicated vendor `WQ_UNBOUND` queue.
- *Who schedules it:* INFERRED (high confidence): the **mali probe / power-model-init failure path
  itself** queues the work. Evidence: the work fires **8.16 ms** after `Continuing without devfreq`
  (line 11 â†’ 12), on a *different* worker pool (u25) than the probe worker that logged the âˆ’517
  trio (u24, pid 104 vs pid 544). The module-load cascade was still running at panic (cpu0/cpu9 in
  `load_module`, lines 255, 276).
- *Ruled out from this capture:* **display hotplug / DP-HDMI connector change / cable plug / DPMS /
  backlight blank-restore** â€” there is **no such event anywhere in the ring** before the work fires.
  The only display-adjacent activity (HDMI audio codec component registration, lines 15/31/35/37/45)
  is on a different worker (pid 77, u24, cpu1/7) and *after* the crash began (t â‰¥ 4.205 vs crash at
  4.187). The GPU idle-clock governor is not a candidate either: devfreq was explicitly skipped
  ("Continuing without devfreq", line 11), so there is no active devfreq governor to schedule power
  work. READ-VERIFIED (absence over 568 lines; adjacency lines cited).

---

## 3. DECISIVE question: does the capture contain `tzgt` / thermal-zone errors?

**NO.** `grep -n -iE 'tzgt|thermal'` over all 568 lines of
`console-ramoops-dec20-microboot.txt` returns **zero matches**. READ-VERIFIED(grep on file).

But the absence is **not** proof the thermal zone is healthy, and it is **not** proof of a second
trigger path by itself. Three measured facts bound the inference:

1. **The ring window ends at the crash.** The capture spans t = 4.057 â†’ 8.719 s, and the fatal fault
   is at t = 4.187 s (lines 1, 12). On the dec18 capture the analogous mali thermal message appears
   at **t = 4.327769 s** â€” i.e. *later* than the point where dec20 died. So a thermal-zone message
   on dec20 would necessarily fall outside the captured window. READ-VERIFIED(dec18:341; dec20:1,12).
2. **The Q3 chain puts the tzgt error *before* âˆ’517.** CRASH-FORENSICS:6,9 records the Q3-era order
   as `Error -19 getting thermal zone 'tzgt'` â†’ `âˆ’517` â†’ `IPA initialization failed` â†’
   `Continuing without devfreq` â†’ NULL-deref. In dec20, âˆ’517 appears at t = 4.159 s with **no tzgt
   line in the 102 ms of ring that precedes it** (4.057 â†’ 4.159 s, lines 1-9). Either the tzgt error
   was emitted before t = 4.057 s and lost to ring start/wrap, **or** dec20's âˆ’517 has a non-tzgt
   root cause. This capture cannot distinguish the two. READ-VERIFIED(grep; dec20:1-12);
   CRASH-FORENSICS:6,9 RV.
3. **Missing thermal zone alone does NOT produce âˆ’517.** On dec18 (BIOS 1.0 10/25/2025) the same
   kernel logs `mali CIXH5000:00: No thermal zone specified, will use the default temperature value
   of 55000` (dec18:341) â€” a *different string* from Q3's `Error -19 getting thermal zone 'tzgt'` â€”
   and there is **no âˆ’517, no IPA failure, and no crash**; the board ran to t = 8416 s. So a missing
   thermal zone by itself is benign; the crash requires the âˆ’517 recalculation-failure path.
   READ-VERIFIED(dec18:318-320,341; absence of âˆ’517/IPA-fail/devfreq-skip by grep).

**Sharpened verdict for the maintainer report:** the dec20 capture reproduces the *same* NULL-deref
signature (VA 0x10, `kbase_get_real_power_locked+0xc8`, `sky1_power_wq`) and the *same* âˆ’517 â†’
IPA-fail â†’ no-devfreq preamble as Q3, but it does **not** carry a `tzgt` error in the captured
window. Therefore the crash is definitively in the **power-model error path** (missing NULL guard),
and the âˆ’517 preamble has **at least one trigger path beyond the Q3 missing-tzgt case** â€” or the
tzgt lookup fell outside the ring. The decisive follow-up is a full `dmesg`/`journalctl -k` from a
crashing boot (not the console ring) plus a per-boot `tzgt` grep, exactly the next step already
recorded at CRASH-FORENSICS:52-53.

---

## 4. Does `pstore-oops-dec18.txt` show the SAME symbols?

**NO â€” dec18 is a different bug.** Grep over the decoded 1,115 lines finds **no**
`kbase_get_real_power_locked`, **no** `sky1_power`, **no** âˆ’517, **no** `IPA initialization failed`,
**no** NULL-deref at 0x10. READ-VERIFIED(grep on decoded dec18).

What dec18 actually contains (single oops, "Oops#1 Part1", dec18:1):
- At t = 8416.2 s (â‰ˆ 2 h 20 m after boot; embedded wall-clock `[2026:12:18 12:24:40]`, dec18:621),
  `modprobe` (pid 22106) is **removing the `linlon_dp` module** (`__arm64_sys_delete_module`,
  dec18:1106; module list shows `linlon_dp(-)`, dec18:628,882).
- Preceding it: `linlondp_dev_resume` â†’ `[drm] Connect mmu without internal TBU!` â†’
  `linlondp_dev_suspend` â†’ `[drm] Disconnect mmu...` â†’ `trilin-dptx-cix ... trilin_dp_remove end`
  (dec18:621-625) â€” the component master being torn down.
- `WARNING ... at drivers/clk/clk.c:4594 __clk_put+0x12c` (dec18:627), then
  `Unable to handle kernel paging request at virtual address dead000000000122` (dec18:869),
  `Oops: 0000000096000044` (dec18:881), with **x0 = dead000000000100, x1 = dead000000000122**
  (dec18:898) â€” the arm64 list-poison values â€” and `WnR = 1` (write fault, dec18:878), faulting
  code `(f9000020)` = `STR` into the poison address (dec18:1113).
- Trace: `__clk_put â† clk_put â† devm_clk_release â† release_nodes â† devres_release_group â†
  component_master_del â† linlondp_platform_remove [linlon_dp] â† ... â†
  linlondp_platform_driver_exit [linlon_dp] â† __arm64_sys_delete_module` (dec18:845-867, 1090-1112).
- Firmware: `BIOS 1.0 10/25/2025` (dec18:630,884) â€” a *different, older* BIOS build than dec20's
  `11/17/2026`, same kernel `6.6.10-cix-build-generic #2` (dec18:629,883).

**Implications:**
- The kbase NULL-deref does **not** predate Q3 on this evidence: it is absent from the 12-18
  capture. First appearances are the Q3-era journal crash-loop (CRASH-FORENSICS:4-6) and dec20.
- dec18 instead **confirms the separate, known `linlon_dp` rmmod bug** already documented at
  R1.md:151-155 ("Never unload the display modules. `rmmod linlon_dp` deadlocks in
  `linlondp_platform_driver_exit()`"). Note a refinement: R1.md describes a *silent* deadlock, but
  dec18 shows a **visible `__clk_put` list-poison oops** on the same exit path â€” same broken rmmod
  path, different observed failure mode. READ-VERIFIED(dec18:1090-1114; R1.md:151-155).
- dec18's `No thermal zone specified` line (dec18:341) shows the thermal-zone absence predates both
  firmwares, but in a benign form (default 55000, no âˆ’517) â€” see Â§3.3.

---

## 5. Post-flash stability implications (the "0429 BIOS" question)

**The premise needs correcting: the trigger is NOT display hotplug.** Â§2 rules hotplug/DPMS/backlight
out; the trigger is the boot-time mali power-model âˆ’517 failure. So whether the crash recurs on the
0429 BIOS depends **entirely on whether the âˆ’517 preamble reproduces on that firmware**, not on any
display activity. Measured behavior to expect:

- The failure is **deterministic once âˆ’517 occurs**: the work fires ~8 ms after
  "Continuing without devfreq" and panics the board ~1.86 s later, with the vendor `dst` blackbox
  forcing a reset ~2.66 s after that (total ~4.5 s from âˆ’517 to reset; Â§1 deltas). A reproducing
  boot looks exactly like the dec20 micro-boot (2â€“4 s journal lifetime, CRASH-FORENSICS:4).
- A boot that reaches userspace **without** the âˆ’517 trio did not hit the bug on that firmware â€”
  regardless of later display/hotplug behavior (dec18 ran 2 h 20 m with no âˆ’517).
- Firmware dependence is real but not Q3-exclusive: the bug appears on Q3 firmware *and* on the
  factory-restored `BIOS 1.0 11/17/2026` (dec20), and is absent on `BIOS 1.0 10/25/2025` (dec18).
  So the 0429 BIOS outcome is genuinely unknown; treat the âˆ’517 preamble as the canary.

**What to watch in the first post-flash boots** (board-side; not run here):
1. `journalctl -b 0 -k | grep -iE 'mali|kbase|devfreq|IPA|EPROBE|-517'` â€” the three canary lines
   (`recalculation of power model ... -517`, `IPA initialization failed`, `Continuing without devfreq`).
2. `journalctl -b 0 -k | grep -iE 'tzgt|thermal'` â€” settles the Â§3 open question for the 0429
   firmware (does `tzgt` exist / error âˆ’19?).
3. `journalctl -b 0 -k | grep -E 'kbase_get_real_power|sky1_power|Unable to handle kernel'` â€” the
   crash signature itself.
4. After any suspicious boot: `ls -l /var/lib/systemd/pstore/ /sys/fs/pstore/` and read
   `console-ramoops-0` (the dec20 artifact's source path, CRASH-FORENSICS:20) before it is lost.
5. Boot-lifetime check: `journalctl --list-boots` â€” a 2â€“4 s lifetime = micro-boot storm recurrence.

---

## 6. Correction to the prior "second crash class" read

CRASH-FORENSICS:31-32 records the the user read of the storm tail
(`console_flush_all â†’ console_unlock â†’ vt_ioctl` in irq context) as a **separate vendor-kernel
console-deadlock bug class**. This capture does **not** support that split:
- There is exactly **one** fault (Oops `[#1]`, line 26) â€” the kbase NULL-deref â€” and it fully
  explains the death: Oops â†’ panic (221) â†’ NMI backtraces â†’ `SMP: stopping secondary CPUs` (354) â†’
  `dst` blackbox â†’ `reboot now!` (568).
- The `vt_ioctl/console_flush_all` stack (lines 333-353) is the **NMI backtrace of a bystander CPU
  (cpu11)** that was performing a normal ioctl-driven console flush when the panic NMI arrived
  (`__do_softirq â† ... â† irq_exit_rcu â† el1_interrupt â† console_flush_all â† vt_ioctl`). It is a
  snapshot of an interrupt, not a CPU spinning on a lock, and it is on a different CPU from the
  crash. READ-VERIFIED(333-353); "bystander, not deadlock" INFERRED.
- The tail is therefore an **artifact of where the ring ends** (the last console flush captured
  before the dst reset), shared by every micro-boot because every micro-boot ends the same way â€”
  not evidence of a distinct cause. If every storm boot ends with this tail *and* this capture shows
  the kbase NULL-deref producing it, the parsimonious conclusion is **one bug class (kbase power-model
  NULL-deref), not two**. This sharpens the maintainer package: report one bug, with the
  console-deadlock tail explicitly identified as panic-path console output in a dying context.

---

## 7. What to tell the vendor kernel dev (10 lines)

1. Board: Minisforum MS-R1, CIX P1/CP8180 ("Sky1"), aarch64, 12 CPU; vendor kernel
   `6.6.10-cix-build-generic #2` (built 2025-10-11, GCC 12.3.Rel1), out-of-tree `mali_kbase` (CIX build).
2. Crash: NULL-pointer deref at VA `0x10` (level-0 translation fault, ESR `0x96000004`) at
   `kbase_get_real_power_locked+0xc8/0x354 [mali_kbase]`; faulting insn `LDR x2,[x22,#0x10]` with `x22=NULL`.
3. Path: `sky1_power_wq` â†’ `sky1_power_model_work_handler+0x78/0xd0 [mali_kbase]` â†’
   `kbase_get_real_power_locked` â€” an **unbound kworker at boot time, during the module-load cascade** (cpu0/cpu9 still in `load_module` at panic).
4. Preamble, within ~30 ms before the fault, on `mali CIXH5000:00`:
   `recalculation of power model mali-simple-power-model returned error -517` â†’ `IPA initialization failed` â†’ `Continuing without devfreq`.
5. Root defect: the sky1 power-model work handler runs and dereferences the power model **even though
   recalculation failed with âˆ’EPROBE_DEFER and devfreq was skipped** â€” there is no NULL/error-path
   guard. Fix candidate: bail out of `sky1_power_model_work_handler` when the power model was not
   successfully instantiated.
6. Trigger is **boot-time probe, not display hotplug**: no connector/DPMS/backlight/cable event
   precedes the work in the full 568-line console ring; devfreq (the idle governor) was explicitly
   disabled, so it cannot be the scheduler either.
7. Firmware dependence: reproduces on Q3 firmware (with `Error -19 getting thermal zone 'tzgt'`)
   **and** on factory-restored `BIOS 1.0 11/17/2026` (âˆ’517, no visible tzgt line in the captured
   window); does **not** reproduce on `BIOS 1.0 10/25/2025` (no âˆ’517; `No thermal zone specified` â†’
   default 55000; stable 2 h 20 m). So âˆ’517 has â‰¥1 non-tzgt trigger path, or the tzgt lookup fell
   outside the console ring (ring starts t=4.06 s, crash t=4.19 s).
8. The âˆ’517 root cause needs a **full boot dmesg** (journalctl -k), not the console ring, plus a
   per-boot `tzgt` grep â€” please confirm what dependency returns âˆ’EPROBE_DEFER on the 11/17/2026 BIOS.
9. Separate, unrelated bug in an earlier 12-18 capture â€” do not conflate: `rmmod linlon_dp` â†’
   `__clk_put` list-poison fault (`dead000000000100/0x122`) in `linlondp_platform_driver_exit`.
10. Asks: (a) add the NULL guard on the sky1 power-model work error path; (b) explain the âˆ’517
    dependency on the newer BIOS; (c) confirm whether the `tzgt` thermal zone is expected to exist on MS-R1.

---

## 8. Evidence index (all READ-VERIFIED unless noted)

- dec20 canary + crash: console-ramoops-dec20:9-12 (âˆ’517/IPA/no-devfreq/NULL-deref), :26 (Oops #1),
  :28-30 (CPU/PID/taint/hardware/workqueue), :34,36 (pc/lr), :41 (x22=0), :213-218 (trace),
  :219 (Code f9400ac2), :221 (panic), :250 (NMI fanout), :255,276 (load_module bystanders),
  :333-353 (cpu11 console-flush bystander), :354 (SMP stop), :503-520 (panic notifier),
  :525-528 (dst notify), :528 (build string), :566-568 (dst reboot).
- dec20 tzgt absence: grep `tzgt|thermal` = 0 matches over 568 lines.
- dec18 (UTF-16LE decoded, 1115 lines): :1 (Oops#1 Part1), :318-320 (prfcnt caps), :341 (No thermal
  zone / 55000), :621-625 (linlondp resume/suspend/remove), :627 (__clk_put WARN clk.c:4594),
  :628,882 (linlon_dp(-)), :630,884 (BIOS 10/25/2025), :845-867 (WARN trace), :869 (paging request
  dead000000000122), :878 (WnR=1), :881 (Oops #1), :898 (x0/x1 list poison), :1090-1114 (fault
  trace), :1113 (Code f9000020 STR).
- Cross-refs: CRASH-FORENSICS-2026-12-19.md:4-6 (Q3 tzgt chain), :9 (mechanism), :20-22 (capture
  provenance/window), :31-32 (console-deadlock read, corrected in Â§6), :52-53 (open next step);
  R1.md:41 (mali_kbase present, linlon_dp drives display), :48 (ACPI TZB0/TZB1/TZM0/TZM1),
  :151-155 (rmmod linlon_dp hazard), :56 (loglevel=4 cmdline).
