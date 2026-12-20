# 06 — Known issues (MS-R1 platform + adjacent)

Curated from probes/incidents/upstream trackers. Static board facts: `C:\Projects\docs\hardware\R1.md`.

## RAM corruption (the byte-18 saga) — platform, mitigated HERE
- 64 GB units carry an open upstream corruption report (silent wrong stores; Inline ECC escalates to `synchronous external abort`). Upstream fix progress: 2026-12-19 Armbian merged the ipbloq **RSVL-DMA-pool patch** (root cause: driver DMA pool allocated on unreserved "usable" RAM); watch cixtech/bios#5 and #81.
- **This unit: screened CLEAN** — pre-OC memtester + stress gate, post-OC pass, 12-min sustained soak 0 errors at 6400 MT/s (`firmware/MEM-6400.md`). Re-screen (memtester ≥4 GB, 2 passes) after any mem-profile or firmware change before trusting long inference/build results.
- Related classes (different causes, keep distinct): cixtech/bios#2 MTE-tag corruption on Orion (fix direction = LOWER DDR); cixtech/bios#7 A720 voltage-margin crashes at 2.5–2.6 GHz (never at 2.2 — this unit ran 26-min sustained at 2.6 clean, but keep in mind); cix-linux#70 panthor runtime-PM → stray DMA corruption (GPU/HDA lack IOMMU groups; `power/control=on` workaround).

## Display stack
- `rmmod linlon_dp` = guaranteed oops → DST forced reboot (pstore-captured 2026-12-18; trace in `evidence/pstore/pstore-oops-dec18.txt`). Load-time config only (`grub-reboot 2`).
- `enable_fb=N` is the vendor default (no fbdev by design); warm-plug Type-C DP link-EQ fails (`chanel_eq_ok[0]`) — cold-attach policy candidate; BIOS has regressed to HDMI-only painting (timeline open).
- Black console while Linux runs normally = expected (dummy fbcon/EFI fb), not a fault.

## Boot / firmware
- EC will not restore power after AC loss without power-key press or internal auto-power-on switch.
- "Hard watchdog permanently disabled" on this kernel: lockup detector failed (-19) → hangs are silent; serial console is the witness.
- 7.3.9 mainline attempt (Dec 17) purged its own package on a 0-byte initrd and left orphaned dpkg entries; vendor 6.6.10 is the kernel of record (`README.md` row).

## Model-adjacent (llama.cpp, affects serving choices)
- qwen4exp UD-IQ4_XS >40 K ctx stutter on prefix-resume (#34331) → `cache_prompt:false` in soak/serving until resolved.
- Spec-decode breaks temp-0 output identity on qwen35moe targets (#31472, open; backend-independent, GDN recurrent-state suspect; divergence persists at 100% acceptance) → needle gates, not byte-diffs, are the acceptance bar for MTP/DFlash serving configs.
- `LLAMA_MOE_CACHE_IN_GRAPH=1` corrupts qwen4 output with both drafters (#34508) → never set.
