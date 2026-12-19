# Q3 crash-loop forensics (journal evidence, captured 2026-12-19 15:52 UTC via SSH post-restore)

## Decisive per-boot table (journalctl --list-boots + grep 'Unable to handle kernel|Internal error|Oops')
- Q3 crash-era micro-boots 22:43-23:38 CST (boot -25..-3): 2-4 second journal lifetimes, EVERY one contains NULL-pointer-deref Oops at 0x10 in kworker/u25 (pid ~555-585, various cpus), first hits within 1-2 s of journald start.
- Recovery-era boots (boot -1, 0): 0 hits. Firmware-conditional, 100% correlation.
- tzgt thermal-zone error (Error -19 getting thermal zone 'tzgt', mali CIXH5000) present in crash-era boots ONLY.

## Mechanism (high confidence)
Q3 ACPI tables lack/mismatch the 'tzgt' thermal zone Mali CIXH5000 kbase expects -> IPA/power-model init fails ('recalculation of power model returned -517', 'IPA initialization failed', 'Continuing without devfreq') -> later display-init workqueue path NULL-derefs (0x10 level-0 translation fault, DABT, PREEMPT SMP Oops) -> panic -> warm reset ~2-4 s into userspace (at the Debian splash). Kernel hard lockup detector is disabled on this kernel (-19), so the reset is panic-policy, not watchdog. Explains ALL negative tests: nomodeset (mali is platform dev, not KMS), iommu.passthrough, SMMU toggle (unrelated table), panic=-1 (if edits reached kernel; micro-boot lifetimes suggest it never got to apply or panic-policy bypassed), and the 'video-init-timed' operator observation.

## pstore
/sys/fs/pstore empty (no ramoops backend; volatile evidence lost otherwise). Journal persisted on rootfs - that is why we have this.

## Mitigations for next Q3 attempt (priority)
1. Kernel with mali/ACPI fix for Q3 tables (Armbian cix-* patched tree - exactly why EvilOlaf's boots work). 2. On stock 6.6.10: disable mali kbase (modprobe blacklist only helps if modular; check /lib/modules) or ACPI override adding tzgt. 3. Report upstream with this forensics file (field report updated).
