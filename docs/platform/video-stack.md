# MS-R1 Video-Stack Forensic Audit — Type-C Alt-DP / linlon-dp

Auditor: video-mine (subagent) · 2026-12-19 · Board R1 `10.255.0.2`, kernel `6.6.10-cix-build-generic`
Method: READ-ONLY ssh, 6 probes. No module load/unload, no kills, nothing written to the board. All cites = command+output or file:line.

## 0. VERDICT (one line)
Video was **never disabled by config — it was never enabled**, and the only way to enable it (reload `linlon_dp`) **oopses the kernel and force-reboots** (pstore-proven). `linlon_dp` ships `enable_fb=N` (driver default; no config overrides it) so the 5 DP cards create **no framebuffer**; separately the display manager was masked (Dec 17) and the Type-C path now also fails at **firmware/link level** (BIOS HDMI-only; live DP link `chanel_eq_ok[0]`).

## 1. TIMELINE RECONSTRUCTION
**bash_history is NOT the goldmine for video** — neither `/root/.bash_history` (85 ln) nor `/home/yonneh/.bash_history` (230 ln) contains ANY `modprobe/rmmod/linlon/trilin/mali/drm/fbcon/nomodeset/edid/enable_fb/blacklist/7.3` command (probe6 P6A; only `apt install htop/nvtop/git`, `apt upgrade`). The fumbling left **no shell trace**; artifacts live in pstore + dpkg.log + file mtimes + systemd symlinks:
- **≤2026-09-23** earliest retained journal boot (`mini-localhost`).
- **2026-12-16 12:06** (offset unknown; board was UTC+8 until 2026-12-20) boots resume; `linlondp enable fb is 0` already present (P5E) → enable_fb=N predates the repair.
- **2026-12-17 15:09** (offset unknown; board was UTC+8 until 2026-12-20) `gdm.service`→`/dev/null` (masked); **17:14** `display-manager.service`→`gdm3.service` symlink + `Xsession.d` touched (P6D) — display-manager fumbling.
- **2026-12-17 18:11→22:50** (offset unknown; board was UTC+8 until 2026-12-20) 7.3.9 saga (dpkg.log, P6C): `linux-modules-7.3.9+deb14` not-installed; `linux-image-7.3.9-cix-build-mainline73` installed→**purged the same second** (the "0-byte initrd" break, README.md:63); `linux-image-7.3.9-cix-r1`+headers **installed 22:48–22:50, still `ii`** — but **no /boot image, no /lib/modules** (S3): orphaned packages.
- **2026-12-18** recovery: `fstab.bak-20261218-141854`, `initrd.img` rebuilt 14:17, `power.conf`/`r1-power.sh`/`cix-fan-policy.sh` `.bak-20261218-192933` (P2G/P3F) — **power/fan/fstab only, NOT video**.
- **2026-12-18 20:24 CST** (`[2026:12:18 12:24:42]`) **`rmmod linlon_dp` → kernel oops → CIX DST forced reboot** (pstore, §2). ← the "enabling video crashed the board" event.
- **2026-12-19** EFI toolkit refreshed 17:14–17:26 (offset unknown; board was UTC+8 until 2026-12-20) (`/boot/efi/EFI/UPD`); clean reboot 17:30; current boot 17:33. Hostname `mini-localhost`→`R1` at Dec17 14:58.
- **2026-12-19 ~20:56 CST (live, during audit)** Prechen plugged: DP-3 HPD Unplugged→Plugged then **link-EQ failure** (§4).

## 2. CRASH SIGNATURE — FOUND (verbatim, pstore)
`/var/lib/systemd/pstore/dmesg-ramoops-0` ("Oops#1") + `dmesg-ramoops-1` ("Panic#2"), Dec18 20:24, 6.6.10 (Tainted G S O):
```
modprobe Call trace: [2026:12:18 12:24:42] t≈8418s
  __clk_put+0x34/0x158        <- faulting instr (Code: ... (f9000020))
  clk_put <- devm_clk_release <- release_nodes <- devres_release_group
  component_master_del+0xb0/0xb8
  linlondp_platform_remove+0x20/0x30 [linlon_dp]
  platform_remove <- device_remove <- driver_detach <- bus_remove_driver
  driver_unregister <- platform_driver_unregister
  linlondp_platform_driver_exit+0x18/0x13ac [linlon_dp]
  __arm64_sys_delete_module   <- rmmod / delete_module(2)
---[ end trace ]---  ->  dst: set_reboot_reason 0x61; handle_ap_reset "reboot now!"
```
**Mechanism:** bad/second `clk_put` in the linlon-dp **remove** path (`component_master_del`→devres) on module unload. **REPRODUCIBLE by mechanism** (trace captured verbatim on the running kernel); **NOT re-run** (prohibited + would brick the live benchmark). The **journal has no oops** — the DST forced-reboot prevented a journald flush, so pstore/ramoops is the authoritative record (P3A `console-ramoops-0` = a *clean* shutdown, for contrast).

## 3. CURRENT STATE TABLE (P1-S6/S8, P3-P3C/D, P5-B/C/D)
| item | value | source |
|---|---|---|
| DRM cards | **5, all `linlondp`** (CIXH5010:00-04 KMS + CIXH502F:00-04 DPTX) | S6 |
| card0/1/4 | DP-1/2/4 **disconnected** | S6 |
| card2 | eDP-1 disconnected (panel path; CIXH5040 edp-panel) | S6/P3A |
| **card3** | **DP-3 connected + enabled** = Type-C Alt-DP (Prechen) | S6 |
| fb0 | **`efi-framebuffer.0`** (EFI VGA) 1920x1080 32bpp — **the ONLY fb** (`/proc/fb`=`0 EFI VGA`) | P3C |
| fbcon/console | fbcon on fb0(EFI); consoles tty0(EFI)+ttyAMA0(serial) | P3C |
| mali | CIXH5000:00 present (kbase r53p0, compute); **`mali-dp` BLACKLISTED + not loaded → NOT a card** | P2B/P3D |
| loaded mods | linlon_dp, trilin_dpsub, drm_display_helper(←trilin), mali_kbase — all refcount 0 | S8/P3D |
| **enable_fb** | **`linlon_dp enable_fb=N`** (`-rw-r--r--`); **no config sets it** (cmdline/modprobe.d/initramfs clean) → driver default | P5A |
| trilin params | aux_timeout_ms=50, power_on_delay_ms=4 (defaults) | P3D |
| CMA | 655360k total / **632460k free** — not a mem issue | S7 |
| display mgr | gdm/gdm3 **masked**, lightdm disabled, display-manager→gdm3(masked), cix-check-display disabled; **no weston/Xorg** | P2H/P6D |

## 4. WHY "DISPLAY VANISHES AFTER LOADING" (live mechanism)
Prechen plugged → DP-3 reads `connected/enabled` (stable ×12/60s, P5B) and EDID 2560x1440 reads, **but** dmesg (P5C) shows the real failure:
`trilin-dptx-cix CIXH502F:03 … hpd Unplugged→Plugged … link status:[1] but ignore now … [ERROR] clock_recovery_ok[1], chanel_eq_ok[0]` = **DP channel-equalization / link-train FAILS** → connector up, no stable video link → image vanishes. Compounding: continuous `usb usb14-port1: Cannot enable. Maybe the USB cable is bad?` (monitor's USB hub over the same Type-C cable) → **signal-integrity/cable suspect**. typec port0 = host/source, partner present (P5D). Matches operator: BIOS-now-HDMI-only ⇒ path degraded at firmware/link level, not a Linux config.

## 5. WHY-DISABLED VERDICT
**No blacklist disabled the active path.** `linlon/trilin/dptx` are NOT blacklisted and ARE loaded; the only video blacklists are `mali-dp`+`drm_{vram,shmem,ttm}_helper`+`pl111_drm` (blacklist.conf:433-470) and old-PCI-fb (fbdev-blacklist.conf) — **none is the Type-C DP path**. Effective "disabled" state = **`enable_fb=N` (driver default, never enabled by any config)** + **no framebuffer created** + **the rmmod-to-enable path oopses** (attempts abandoned) + **display-manager masked (Dec17, GUI layer)** + **firmware/link-level Type-C degradation**. I.e. *"it just never came back"* — compounded by a crash-on-reload bug, not a deliberate disable. (Answers "crashes-now vs never-re-enabled": **both** — never enabled, AND enabling-now crashes.)

## 6. SAFE ENABLEMENT LADDER (zero-brick; RUNG 1 = document-only, await green-light)
- **R0 (done, read-only):** state above. *Obs:* DP-3 connected but link-EQ fails; enable_fb=N; only EFI fb.
- **R1 — COLD BOOT w/ Prechen in Type-C, watch BIOS/POST video** (vs HDMI). *Distinguishes:* BIOS-shows ⇒ hardware/PD/mux/link OK at firmware ⇒ pure-Linux problem (go R2+); BIOS-HDMI-only ⇒ firmware/hardware/cable path dead ⇒ no Linux fix. **DOCUMENT ONLY — do not reboot until benchmark done + lead green-light.**
- **R2 — reseat/swap cable, replug Prechen, watch dmesg HPD+link** (physical, safe). *Obs:* does `chanel_eq_ok` go 1 / a mode get set? Transient-flap vs persistent-EQ-fail; rules out bad cable.
- **R3 — config-only, REBOOT (never rmmod):** vendor GRUB **entry 2 already sets `linlon_dp.enable_fb=1`** (R1.md boot chain; `/boot/efi/GRUB/GRUB.CFG` line 33+) → `grub-reboot 2` one-shot; reboot (clean shutdown avoids the buggy remove path — cf. clean `console-ramoops-0`). *Obs:* `cat /sys/module/linlon_dp/parameters/enable_fb` =1, dmesg `enable fb is 1`, `/proc/fb` gains a card3 DRM fb, fbcon binds → console on DP **iff** link trains (R2) & firmware OK (R1).
- **R4 — modeset test (only if R3 fb exists, no image):** `modetest`/CIX `linlondp_cv_unit` on the **already-loaded** card3 (no reload). *Obs:* test-pattern on monitor.
- **R5 — GUI (optional, orthogonal):** unmask gdm3/display-manager only if a desktop is wanted (was masked Dec17).
- **AVOID — BRICK PATH:** never `rmmod/modprobe -r linlon_dp` (or reload trilin/dptx): remove-path oops → DST force-reboot (§2). Also don't load `mali-dp` (blacklisted, not the path).

## 7. OPEN QUESTIONS (≤3)
1. **Cable/connector known-good?** `usb14 … bad cable` + DP `chanel_eq_ok[0]` both implicate signal integrity on that Type-C cable/port — a verified DP-alt-mode cable or a second port separates cable vs board PHY/retimer.
2. **When did BIOS regress to HDMI-only** — before or after the Dec17-18 7.3.9 recovery/flash (FlashUpdate/mem6400 reflash Dec19)? Pins whether an NVRAM/firmware event caused the firmware-level Type-C loss.
3. **Where did the enable attempts run?** Nothing in any bash_history and no surviving script unloads the DP modules — interactive root shell (history unflushed) or a since-deleted script? Confirms rmmod-oops is the only crash mechanism vs other (mali-dp/modeset) attempts.

## 8. EVIDENCE-SOURCE COVERAGE (all 10)
1 `/root/.bash_history` — **EMPTY of video** (85 ln; only apt). +`/home/yonneh` (230 ln) EMPTY of video. 2 modprobe.d/modules-load/modules — **no video blacklist in /etc**; `/lib/modprobe.d/blacklist.conf:470 blacklist mali-dp` (+drm helpers), `fbdev-blacklist.conf`=old PCI fb only. 3 `/boot` — single 6.6.10 kernel, **no 7.3.9 image, no .bak config**; `/boot/config`==`build/.config` (diff empty). 4 journal — **persists** (Sep23→now); **NO crash** (ramoops false-positives only); crash is in **pstore**. 5 services/ps/bin — **no DM/compositor** (gdm masked, no weston/Xorg); modetest present. 6 card map — 5×linlondp, card3-DP-3=Type-C, fb0=EFI-VGA, mali-dp blacklisted. 7 CMA — 632M/640M free, **not a factor**. 8 module params — **`enable_fb=N`** (the knob), trilin defaults. 9 hung/modetest — **none** (no blocked tasks; load=LLM bench). 10 local repo — README.md:63 (7.3.9 boot-break); **git has NO video/drm/mali commits**; `evidence/pstore/`=fb0-shot.py+103B png only; `firmware/`=flash/mem docs, no video-recovery doc.
## 9. FIRST EXPERIMENT — REDESIGNED (2026-12-20): which part of the Type-C handoff is missing?

The t=727 s event (task-4 window grab, `evidence/usbdp/rts5453h-genirq-20261220.txt`)
changes the question: a live Type-C attach produced alt-mode entry (`Alt Mode:USB`),
partner registration, an orientation switch, and `usbdp_typec_mux_set` toggles —
**despite** both ports logging `No switch control for port` and the RTS5453H IRQ-141
contention (`genirq: Flags mismatch irq 141 … (i2c-CIXH200D:00) vs. …:01`). The PD
stack partially functions; "does Type-C work" is the wrong question. The right one:
**which stage of the DP alt-mode handoff fails — mux/lane assignment, link training/EQ,
or signal integrity?**

Hypotheses — the experiment discriminates H2 vs H1+H4; H3 via cable swap:
- **H1 — mux/lane-switch handoff incomplete:** DP lanes never reach the connector.
  Counter-evidence: mux toggles observed at t=727 s; but toggling ≠ correct DP lane
  assignment completed.
- **H2 — link training/EQ failure:** alt-mode + mux complete, lane EQ/training fails
  (`chanel_eq_ok[0]`, warm-plug). The Dec-18 probe saw both `trilin_dp_get_link_status:1`
  and `trilin_dp_panel_read_sink_caps … link status:0` — contradictory readings this
  experiment resolves by cold-vs-warm comparison.
- **H3 — cable/signal integrity:** a subset of H2's physical layer
  (`usb14-port1: Cannot enable. Maybe the USB cable is bad?`).
- **H4 — the PD role-swap gap is a red herring for DP:** `No switch control for port`
  is USB data-role swap (DRP), which DP alt-mode does not require.

Procedure (board window, **cold-attached** monitor; known-good DP alt-mode cable as
variant B; never `rmmod linlon_dp`; every config variant boot-time only via one-shot
`grub-reboot 2`):
1. Cold boot with monitor attached; capture `dmesg`: HPD flow,
   `trilin_dp_get_link_status`, every `chanel_eq_ok[*]`, EDID reads, alt-mode lines.
2. Warm replug ×3 with the same capture; compare EQ lines cold vs warm (this is §6-R2
   with explicit EQ-line capture).
3. Variant B: swap to the known-good cable; repeat 1–2 (discriminates H3).
4. After each step read `/sys/class/drm/card3-DP-3/{status,enabled,edid}` and the
   connector's `link-status` property (Good/Bad — modetest showed the property exists).
5. Only if the link trains: §6-R3 (`grub-reboot 2`, `enable_fb=1`) then R4 (`modetest`
   paint) — the fb path gives a visible signal independent of any compositor.

**Positive result (pre-registered):** cold-attach boot yields `card3-DP-3
status=connected`, EDID parses to the monitor's native modes, `link-status: Good`, all
`chanel_eq_ok` bits true — and with R3 applied, fbcon visible on the Type-C monitor;
R4 paint confirms end-to-end. **Informative negative:** EQ lines identical cold vs
warm ⇒ not warm-plug sequencing ⇒ deeper (PHY/firmware); EDID reads but
`link-status Bad` with EQ failing ⇒ training/EQ or cable (variant B discriminates).

**What this experiment cannot discriminate:** whether the PD chip's DP-bit latch
(`usbdp_set_dpphy_status`, written only by the mux path — R1.md constraints) is set
correctly; that needs `cix-usbdp-phy` tracepoints or a PD analyzer. Flagged as
follow-up if EQ fails despite observed mux toggles.

### Pre-registered negative: if cold-attach ALSO fails `chanel_eq_ok`

Decided before any run (lead instruction, 2026-12-20):

- **Meaning:** warm-plug sequencing is not the cause. The failure is in the cold path
  too, which excludes "plug-in-time EQ race" as the sole explanation and moves the
  search to deterministic causes.
- **Surviving hypotheses:** H3 (cable/connector signal integrity — a degraded cable
  fails cold AND warm) and the PD-latch gap (DP bit never set by the mux path →
  `usbdp_set_dpphy_status` latch never written → DPTX never sees HPD → EQ/training
  never runs or never succeeds; unobservable from Linux per R1.md constraints).
  H2-broad (deterministic link-training failure, not warm-specific) also survives.
- **Discriminating step:** variant B (known-good DP alt-mode cable), cold boot. EQ
  passes with the known-good cable → H3 confirmed, board PHY/connector exonerated. EQ
  still fails with the known-good cable cold → H3 excluded; PD-latch gap and
  deterministic training failure remain; next instrument is `cix-usbdp-phy` tracepoints
  or a PD analyzer (out of scope for this experiment).
- **Anti-pattern rule:** one cold trial per cable/configuration, record the EQ lines,
  move to the discriminating variant. Do NOT repeat the same configuration expecting a
  different result; a second identical failure adds no information beyond the first.

### Operator run sheet (one handoff; reboots batch behind the operator's power cycle)

Hard rules for the operator: **never `rmmod linlon_dp`** (pstore-proven oops → DST forced
reboot, §2); `grub-reboot 2` is one-shot and never edits the default entry; the monitor
stays attached through every step; serial `ttyAMA0` is the safety line if video dies.

1. [Operator] Attach the monitor to the Type-C port (card3/DP-3) with the CURRENT cable;
   note/photograph the cable label (variant A).
2. [Operator] Power off the board, wait 10 s, power on. The board cold-boots with the
   monitor attached — this is the cold-attach trial. (Every reboot in this experiment
   happens only behind an operator power cycle.)
3. [Operator] Watch the screen during POST/GRUB: note whether BIOS paints Type-C at all
   (answers the firmware-regression open question for free).
4. [Agent, over SSH if the network is up; else operator reads from console] Capture:
   `dmesg` HPD + `chanel_eq_ok[*]` + `trilin_dp_get_link_status` lines;
   `/sys/class/drm/card3-DP-3/{status,enabled,edid}`; connector `link-status` property.
5. [Operator] Unplug/replug the cable 3×, ~15 s apart. [Agent] Capture the same EQ lines
   per replug (warm trials).
6. [Agent] Compare cold vs warm EQ lines against the pre-registered positive/negative
   above; state which hypothesis the pattern supports.
7. [Operator, only if step 6 points at H3 or is ambiguous] Swap to the known-good DP
   alt-mode cable (variant B); repeat steps 2–6 once.
8. [Agent, gated on link trained + lead green-light] `grub-reboot 2` (one-shot) →
   [Operator] power-cycle → verify `/sys/module/linlon_dp/parameters/enable_fb`=1,
   `/proc/fb` gains a linlon fb, fbcon visible on the Type-C monitor (R3) → [Agent]
   `modetest` paint on card3 (R4).

Sizing: steps 1–6 are the handoff; 7 is conditional; 8 is gated behind a trained link and
the lead's window. Nothing in this sheet requires more than one power cycle per
configuration.

## OPERATOR CONSTRAINT + BOUNCE CHECKLIST v3 (2026-12-19, GRUB-native; supersedes v1/v2)
Console is status/monitoring only: **pin 1920×1080**; no 2560/4K framebuffer memory reservation. **NEVER `rmmod linlon_dp`** (pstore-oops-dec18.txt = proof).
**RETRADED (see docs/llama-cpp/corrections-2026-12-19.md H1/H2):** "no GRUB / initramfs carries linlon_dp / update-initramfs needed / efibootmgr clone+bootnext". All false: boot policy is the ESP text file `GRUB.CFG`; the ESP-carried initrd contains NO display modules (video-mine's own state table said "initramfs clean" — correct); `/etc/modprobe.d` applies normally; the stray rootfs initrd copy grepped earlier is not what boots. Stale `/etc/modprobe.d/linlon-fb.conf` removed from board 2026-12-19.
**BOUNCE CHECKLIST (operator pre-authorized; one-shot, self-reverting):**
1. Board quiet: no `llama-*` processes; no open bq runs.
2. `grep -n menuentry /boot/efi/GRUB/GRUB.CFG` — confirm the `linlon_fb` entry is menu-index **2** (labels are ordered; verify, don't assume).
3. Backup: `cp /boot/efi/GRUB/GRUB.CFG /boot/efi/GRUB/GRUB.CFG.bak-<stamp>` (ESP staging via `msr1-esp-stage` rules, /etc/msr1/boot-policy.md) + `grub-script-check`.
4. `grub-reboot 2` — one-shot ONLY; never touch `set default=`; leave no grubenv behind.
5. COLD reboot with Prechen(Type-C) **and** HDMI attached — operator watches **which port BIOS paints** (answers the firmware-regression open Q); serial `ttyAMA0` is the no-video safety line (earlycon live).
6. Post-boot: `cat /sys/module/linlon_dp/parameters/enable_fb` → `1`; `ls /dev/fb*` (expect linlon fb beyond EFI fb0); `dmesg | grep -e "enable fb" -e chanel_eq_ok -e "link status"`; pin `video=` 1080p only if mode selection wrong.
7. If fb on wrong card/output: round-2 = edit entry 2 line in GRUB.CFG to add `video=DP-3:1920x1080` (text-file edit, same backup discipline).
8. Record warm vs cold `chanel_eq_ok` pattern ⇒ policy candidate "Type-C console = connect-at-boot device".
Fallback ladder: default=1 never changed → bad boot self-reverts next reboot; worst case EFI-shell manual boot line (R1.md Boot chain) → GRUB menu → recovery runbook.
**Open Qs to operator:** BIOS HDMI-only regression timeline vs Dec17-18 recovery; known-good DP-alt-mode cable test.
