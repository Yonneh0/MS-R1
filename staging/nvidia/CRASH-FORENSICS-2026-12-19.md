# Q3 crash-loop forensics (journal evidence, captured 2026-12-19 15:52 UTC via SSH post-restore; journal timestamps below are board-local CST = UTC+8)

## Decisive per-boot table (journalctl --list-boots + grep 'Unable to handle kernel|Internal error|Oops')
- Q3 crash-era micro-boots 22:43-23:38 board-local CST (UTC+8) = 14:43-15:38 UTC (boot -25..-3): 2-4 second journal lifetimes, EVERY one contains NULL-pointer-deref Oops at 0x10 in kworker/u25 (pid ~555-585, various cpus), first hits within 1-2 s of journald start.
- Recovery-era boots (boot -1, 0): 0 hits. Firmware-conditional, 100% correlation.
- tzgt thermal-zone error (Error -19 getting thermal zone 'tzgt', mali CIXH5000) present in crash-era boots ONLY.

## Mechanism (high confidence)
Q3 ACPI tables lack/mismatch the 'tzgt' thermal zone Mali CIXH5000 kbase expects -> IPA/power-model init fails ('recalculation of power model returned -517', 'IPA initialization failed', 'Continuing without devfreq') -> later display-init workqueue path NULL-derefs (0x10 level-0 translation fault, DABT, PREEMPT SMP Oops) -> panic -> warm reset ~2-4 s into userspace (at the Debian splash). Kernel hard lockup detector is disabled on this kernel (-19), so the reset is panic-policy, not watchdog. Explains ALL negative tests: nomodeset (mali is platform dev, not KMS), iommu.passthrough, SMMU toggle (unrelated table), panic=-1 (if edits reached kernel; micro-boot lifetimes suggest it never got to apply or panic-policy bypassed), and the 'video-init-timed' operator observation.

## pstore
/sys/fs/pstore empty (no ramoops backend; volatile evidence lost otherwise). Journal persisted on rootfs - that is why we have this.

## Mitigations for next Q3 attempt (priority)
1. Kernel with mali/ACPI fix for Q3 tables (Armbian cix-* patched tree - dated third-party Armbian boots on HeyMeco UEFI are documented (issue #4, cix-acpi 7.3.4; Q3-KPATHS:81-89); Q3-table tolerance is inferred from those reports, not measured here - confirm in the patched-kernel retest). 2. On stock 6.6.10: disable mali kbase (modprobe blacklist only helps if modular; check /lib/modules) or ACPI override adding tzgt. 3. Report upstream with this forensics file (field report updated).

## Second crash class, 2026-12-19 evening: micro-boot storm on factory firmware (console-deadlock deaths)

**Evidence (in-repo):** `staging/dp/console-ramoops-dec20-microboot.txt` — 568-line full console
capture copied from the board's `/var/lib/systemd/pstore/console-ramoops-0` (into the repo
2026-12-19 ~11:50 ET). Storm window 16:38-16:41 UTC = 00:38-00:41 board-local CST, Dec 20
(hence the filename). The capture holds one boot generation, kernel timestamps 4.05 s -> 8.72 s.

**Death signature (operator classification, measured 11:4x ET):** every micro-boot in the storm
ends the same way - boot -1's console ends `console_flush_all -> console_unlock -> vt_ioctl`
running **in irq/softirq context** (capture lines 333-353: pid 349, cpu11, `__do_softirq -> ...
-> console_flush_all -> vt_ioctl -> tty_ioctl`), then `SMP: stopping secondary CPUs` (line 354),
then the vendor `dst` black-box dump runs and forces the reset: `set reboot reason 0x61` ->
`reboot now!` (lines 566-568). The hard-lockup detector is disabled (-19) on this kernel
(Mechanism section above), so these are **panic-path** deaths, not watchdog resets.
Operator/lead read: **vendor-kernel console deadlock** - a **separate bug class** from the
Q3-era tzgt/mali NULL-deref loop above.

**What the same capture also shows (recorded as captured, line-cited):** ahead of the panic
window the console ring holds a mali CIXH5000 power-model failure - `recalculation of power
model ... returned error -517`, `IPA initialization failed`, `Continuing without devfreq`
(lines 9-11) - then `Unable to handle kernel NULL pointer dereference at virtual address
0000000000000010` (line 12; ESR 0x96000004, EC 0x25 DABT, level-0 translation fault, lines
14-19) at `kbase_get_real_power_locked+0xc8 [mali_kbase]` via
`sky1_power_model_work_handler` / `sky1_power_wq` (lines 34, 213-214), then `Kernel panic -
not syncing: Oops: Fatal exception` (line 221) and the panic-notifier chain (lines 502-550;
525-528 `dst::ap_panic_notify`). The hardware string reads `MS-R1/P1WSB, BIOS 1.0 11/17/2026`
(lines 29, 356); board state per operator = factory 1.0 restored
(serve/NEEDLE-MTP-CHECKPOINT.md:67; FLASH-EVENT RESOLUTION). The DMI "1.0" matches the
factory-restored state; the 11/17/2026 date field is unexplained - recorded as-is, not
reconciled here.

**Status of the two reads:** one boot generation is captured; the tail signature above is what
the operator keyed on (console-deadlock class). Whether the mali kbase preamble recurs in every
micro-boot of the storm - and therefore whether this is the same kbase power-model path as the
Q3 loop or a distinct console-deadlock class - is not settled by this single capture. Next step
if it matters: on the next storm, `journalctl -b -1` + a `tzgt` grep per boot (does the evening
boot carry the Q3-era `Error -19 getting thermal zone 'tzgt'` line or not?).
