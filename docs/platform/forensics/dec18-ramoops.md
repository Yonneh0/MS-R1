# DEC18-RAMOOPS — `dmesg-ramoops-dec18-2024.txt` (`/var/lib/systemd/pstore/dmesg-ramoops-1`) decoded

Delegated by lead, 2026-12-19. Method: read-only, local files only. Every claim tagged
**READ-VERIFIED(file:line)** or **INFERRED**. Line numbers refer to the file **as stored**
(1,197 lines, LF-only). Style follows `OOPS-DECODE-DEC20.md`.

---

## 0. Encoding & identity (the lead's UTF-16 question)

- The file is **plain ASCII/UTF-8, NOT UTF-16**. Measured: 121,869 B, **0 NUL bytes, 0 non-ASCII
  bytes**, no BOM (first four bytes `50 61 6e 69` = `Pani`), LF-only, 1,197 lines. It reads
  directly; no Unicode decode needed. The UTF-16LE-with-BOM artifact is the *sibling*
  `evidence/pstore/pstore-oops-dec18.txt` (246,198 B) — a different file. READ-VERIFIED(byte scan).
- Header line 1 = `Panic#2 Part1`. This is the vendor pstore record from
  **`/var/lib/systemd/pstore/dmesg-ramoops-1`**. Its companion **`dmesg-ramoops-0`** is the
  `Oops#1 Part1` record = `evidence/pstore/pstore-oops-dec18.txt`. Both slots are from the **same
  boot, same death** (§3). READ-VERIFIED(:1; sibling header; `VIDEO-STACK-AUDIT.md` §2 names both).
- Note: `docs/platform/video-stack.md` §2 already quoted this slot's trace + `dst` reboot.
  This document is the dedicated full line-by-line decode (the sibling audit did not exhaustively
  line-cite it, and missed the all-CPU-idle NMI detail, the taint progression, and the runtime
  context below).

---

## 1. Which boot / dying event it captures

| field | value | cite |
|---|---|---|
| record | `dmesg-ramoops-1`, "Panic#2 Part1" | :1 |
| ring window | kernel t **4.183956 s → 8420.794416 s** (1,197 lines) | :2, :1197 |
| earliest boot console (0–4.18 s) | **not in this record** — log buffer wrapped over 2 h 20 m uptime; no kernel banner, no `Command line:`, no early BIOS line inside the captured window | absence over :2–:1197 |
| BIOS / firmware | `MS-R1/P1WSB, BIOS 1.0 10/25/2025` — **factory** (re-printed on the panic path) | :384, :638, :967 |
| kernel | `6.6.10-cix-build-generic #2 SMP PREEMPT Sat Oct 11 18:51:40 UTC 2025` (re-printed at panic) | :1142 |
| boot wall-clock | ≈ `2026:12:18 10:04:28` UTC (systemd RTC line in the sibling; this record's earliest wall-clock stamp is `10:04:29` @ t=4.44) | :99; sibling:130 |
| death wall-clock | `[2026:12:18 12:24:40]` UTC = **20:24:40 board-local CST (UTC+8)** | :375 |
| uptime at death | **8420.79 s ≈ 2 h 20 m 21 s** (last line); panic t=8418.39 s; rmmod began t=8416.22 s | :1197, :869, :375 |

One boot generation, ~2 h 20 m of runtime, captured from t=4.18 s (post-wrap ring start) to the
forced reset. **Not** a micro-boot, **not** a clean shutdown.

---

## 2. What killed it — a panic, not a watchdog, not a shutdown

Death chain (all READ-VERIFIED):

1. t=8416.225920 — `modprobe` (pid 22106) unloads `linlon_dp`: `linlondp_dev_resume` →
   `[drm] Connect mmu without internal TBU!` → `linlondp_dev_suspend` →
   `[drm] Disconnect mmu without internal TBU!` → `trilin_dp_remove end` (:375-379).
2. t=8416.228906 — `------------[ cut here ]------------` +
   **`WARNING: CPU: 2 PID: 22106 at drivers/clk/clk.c:4594 __clk_put+0x12c/0x158`** (:381-382).
   Taint `G S O` (:383).
3. t=8416.234078 — **`Unable to handle kernel paging request at virtual address
   dead000000000122`** (:623). Mem-abort: ESR `0x96000004`, EC `0x25` DABT current EL (:625-626),
   FSC `0x04` level-0 translation fault (:629), **WnR = 1** (write) (:632),
   "[dead000000000122] address between user and kernel address ranges" (:634).
4. t=8416.317 — **`Internal error: Oops: 0000000096000044 [#1] PREEMPT SMP`** (:635).
   Taint `G S W O` (W added) (:637).
5. Fault context: `pc : __clk_put+0x34/0x158`, `lr : __clk_put+0x150/0x158` (:640-641).
   Registers **x0 = `dead000000000100` (LIST_POISON1), x1 = `dead000000000122` (LIST_POISON2)**,
   x2 = `00000000bd7f6f60` (:652). Faulting word `(f9000020)` (:867) = **`STR X0, [X1]`** — a
   store *into* a poisoned (already-freed) list node → use-after-free / double-`clk_put` on an
   already-released clock. INFERRED from standard A64 encoding + the poison values.
6. Call trace (three identical copies: oops :599-621, panic-path :844-867, dst :1143-1180):
   `__clk_put ← clk_put ← devm_clk_release ← release_nodes ← devres_release_group ←
   component_master_del ← linlondp_platform_remove [linlon_dp] ← platform_remove ← device_remove ←
   device_release_driver_internal ← driver_detach ← bus_remove_driver ← driver_unregister ←
   platform_driver_unregister ← linlondp_platform_driver_exit [linlon_dp] ←
   __arm64_sys_delete_module ← invoke_syscall ← el0_svc…` — i.e. **`rmmod linlon_dp`**
   (delete_module syscall).
7. t=8418.388166 — **`Kernel panic - not syncing: Oops: Fatal exception`** (:869).
   Taint `G S D W O` (D added) (:966).
8. `Sending NMI from CPU 1 to CPUs 0,2-11` (:870); **all other CPUs idle in `cpuidle_enter_state`**
   (:872-964) — no bystander activity, unlike the dec20 kbase storm (cpu11 was mid-`console_flush_all`).
9. `SMP: stopping secondary CPUs` (:961, t=8418.404).
10. Vendor `dst` blackbox: `ap_panic_notify` (:1139) → `rdr_system_error … modid [0x80000000][AP]`
    etype 0x61 (:1141) → full `Linux version` re-print (:1142) → `rdr_system_error` call trace,
    same `__clk_put` frames (:1143-1180) → `process_module_dump`/`rdr_ap_dump` → `ap_eh_root`
    `dump_magic [0x19283746]` (:1187) → **`set reboot reason 0x61`** (:1196) → **`reboot now!`**
    (:1197, t=8420.794416). End of record.

**Cause verdict:** a **kernel Oops → panic** (`Oops: 0000000096000044 [#1]`, write-fault to
list-poison `dead000000000122` in `__clk_put` during `rmmod linlon_dp`), terminated by the vendor
`dst` blackbox forcing a warm reset (`reboot reason 0x61`). **Not** a watchdog (hard-lockup
detector disabled, −19, per CRASH-FORENSICS), **not** a clean shutdown (no `systemd-shutdown` /
`Power down` / `Restarting system` / `Reached target` anywhere; the only "stopping" line is the
panic-path `SMP: stopping secondary CPUs`). READ-VERIFIED(grep).

---

## 3. Correlation: SAME death as `pstore-oops-dec18.txt`, different pstore slot

This is the **same single death** already documented from `dmesg-ramoops-0` ("Oops#1"), not a
second event:

| | `pstore-oops-dec18.txt` | `dmesg-ramoops-dec18-2024.txt` (this) |
|---|---|---|
| pstore slot | `dmesg-ramoops-0` "Oops#1 Part1" | `dmesg-ramoops-1` "Panic#2 Part1" |
| encoding | UTF-16LE + BOM, 246,198 B, 1,115 L | ASCII/UTF-8, 121,869 B, 1,197 L |
| ring window | t 2.63 → 8418.38 (ends `---[ end trace ]---`) | t 4.18 → 8420.79 (ends `reboot now!`) |
| panic / NMI / dst / reboot | **absent** (truncated before panic) | **present** (:869–:1197) |
| wall clock | `[2026:12:18 12:24:40]` | `[2026:12:18 12:24:40]` (:375) |
| BIOS / kernel / pid / module | 1.0 10/25/2025 · 6.6.10 #2 · 22106 · `linlon_dp(-)` | identical |

Same boot, same `rmmod` at the same uptime/wall-clock/pid, same fault. The two files are **two
pstore records of one death**; this slot is the *later, more complete* one (it carries the full
panic→NMI→dst→forced-reboot tail the sibling lacks). Confirms the lead's hypothesis: **same event,
different slot — not another death.** READ-VERIFIED(byte/line compare; sibling grep shows no
panic/reboot lines).

Timeline cross-check: wall clock 12:24:40 UTC = **20:24:40 CST**, matching the "Dec 18 20:2x rmmod
linlon_dp" incident and the file's archived mtime (~20:24 CST Dec 18). The 2 h 20 m runtime also
matches the "dec18 2h20m uptime" factory-firmware baseline in CRASH-FORENSICS / OOPS-DECODE.

---

## 4. tzgt / −517 / kbase signatures: ABSENT (matrix holds)

Verified by grep over all 1,197 lines:
- `tzgt` → **0 matches**. `−517` / `EPROBE` / `recalculation` / `IPA initialization failed` /
  `Continuing without devfreq` → **0 matches**. `kbase_get_real_power` / `sky1_power` → **0
  matches**. READ-VERIFIED(grep).
- The only thermal line is the **benign factory** form: `mali CIXH5000:00: No thermal zone
  specified, will use the default temperature value of 55000` (:95, t=4.327769), followed by
  `Using configured power model mali-ttix-power-model, and fallback mali-simple-power-model`
  (:96) — exactly the OOPS-DECODE §3.3 factory branch, and distinct from Q3's
  `Error -19 getting thermal zone 'tzgt'`.
- `mali_kbase` **is loaded and probes cleanly** (`Probed as mali0`, :101; DDK `r53p0`, :37) and the
  board runs **2 h 20 m with no kbase fault**.

The mali power-model probe window (t≈4.3 s) is **fully inside both captured records** (sibling from
t=2.63 s, this from t=4.18 s), so the absence of −517/tzgt is **not** a ring-truncation artifact for
this boot — the probe ran, took the benign branch, and the board stayed up.

**This does not falsify the firmware matrix — it confirms it.** Factory `1.0 10/25/2025` = no −517,
no tzgt error, no kbase crash over a long uptime; the kbase power-model NULL-deref class remains
Q3-generation-conditional.

---

## 5. New information for the maintainer package

**Primary — the rmmod bug (a separate maintainer item from the three kbase asks):**
- **Second independent record + the missing tail.** The sibling `dmesg-ramoops-0` ends at the oops
  end-trace; *this* slot carries the complete terminal path — `Kernel panic` (:869), all-CPU-idle
  NMI backtraces (:872-964), `dst` blackbox (`ap_eh_root` magic `0x19283746`, modid `0x80000000`
  [AP], etype `0x61`), and the **forced warm reset `reboot reason 0x61` / `reboot now!`**
  (:1196-1197). This upgrades the rmmod finding from "oops captured" to "**oops → panic →
  vendor-forced reboot**, end-to-end, in two pstore slots." It also **confirms the terminal
  mechanism is identical to the dec20 kbase storm** (same `dst` blackbox, same `0x61`) — one
  panic-policy reset path, two different root causes.
- **Fault precision.** Write-fault (`WnR=1`) to `dead000000000122` (LIST_POISON2) via
  `STR X0,[X1]` (`f9000020`) at `__clk_put+0x34`, preceded by a `__clk_put+0x12c` WARN at
  `clk.c:4594` — the signature of a **double/second `clk_put` on an already-released clock** in the
  `linlon_dp` remove path (`component_master_del` → devres). Matches R1.md:151-155 ("double
  devm_clk_put in vendor remove path") and VIDEO-STACK-AUDIT §2. Strengthens the "never `rmmod
  linlon_dp`" hazard note with instruction-level evidence.
- **Runtime context (new).** The board ran **clean for 2 h 20 m** (no other oops/WARN/BUG in the
  captured window), then died the instant `rmmod` ran. Immediately before: a sustained
  `usb usb14-port1: Cannot enable. Maybe the USB cable is bad?` storm (:206-321, t=7943→8412,
  ~8 min) and a Type-C mux/orientation burst at t=8414.5 (:322-374) — the Prechen/Type-C cable
  activity VIDEO-STACK-AUDIT §4 describes — then the rmmod at t=8416.2. The rmmod was a
  **deliberate software action** (modprobe/delete_module), not triggered by the cable event; the
  cable storm is background. INFERRED: the rmmod's own intent — hallucination action or script — is not in the log.

**Secondary — bearing on asks #1/#2/#3:** this capture is a **factory-firmware control** for the
kbase questions. It shows `mali_kbase` running 2 h 20 m on `BIOS 1.0 10/25/2025` with **no −517, no
tzgt error, no kbase crash** (§4). That reinforces — but does not change — the three kbase asks
(NULL guard / −517 BIOS-dependency / tzgt expectation): it re-confirms the firmware-conditional
matrix (factory = safe baseline) and adds one data point for ask #3 — on factory firmware the
thermal-zone lookup takes the **benign "No thermal zone specified → 55000"** path, not Q3's
`Error -19 … 'tzgt'`. No existing doc is falsified; nothing here weakens asks #1–#3.

**Nothing to retract.** No conflict with OOPS-DECODE-DEC20, CRASH-FORENSICS, or VIDEO-STACK-AUDIT.

---

## 6. Evidence index (READ-VERIFIED unless noted)

- Identity/encoding: byte scan (0 NUL, 0 non-ASCII, no BOM); :1 "Panic#2 Part1"; sibling header
  "Oops#1 Part1"; `VIDEO-STACK-AUDIT.md` §2 (names both slots).
- Boot/window: :2 (t=4.183956 ring start), :1197 (t=8420.794416 "reboot now!"); :99 (earliest
  wall-clock 10:04:29); sibling:130 (systemd RTC 10:04:28, +480 min); :375 (death wall-clock
  12:24:40 UTC).
- Firmware/kernel: :384, :638, :967 (BIOS 1.0 10/25/2025); :1142 (Linux version re-print).
- Death chain: :375-379 (rmmod teardown), :381-383 (WARN `__clk_put+0x12c` clk.c:4594, taint G S O),
  :623 (paging request dead000000000122), :625-626/:629/:632/:634 (ESR/EC/FSC/WnR/poison-range),
  :635 (Oops #1), :637 (taint G S W O), :640-641 (pc/lr `__clk_put+0x34`/`+0x150`), :652 (x0/x1/x2
  poison), :867 (Code f9000020), :599-621/:844-867/:1143-1180 (call trace ×3), :869 (panic), :966
  (taint G S D W O), :870 (NMI fanout), :872-964 (all-CPU idle backtraces), :961 (SMP stop),
  :1139/:1141 (dst ap_panic_notify / rdr_system_error modid 0x80000000 etype 0x61), :1187
  (ap_eh_root magic 0x19283746), :1196 (reboot reason 0x61), :1197 (reboot now!).
- Absence proofs: grep `tzgt|−517|EPROBE|recalculation|IPA initialization failed|Continuing without
  devfreq|kbase_get_real_power|sky1_power` = 0 matches; grep `systemd-shutdown|Power down|
  Restarting system|Reached target|Unmounting` = 0 matches; :95-96 (benign thermal + power-model
  branch), :101/:37 (mali probes clean).
- Runtime context: :206-321 (usb14 cable-error storm), :322-374 (Type-C mux/orientation burst), no
  other oops/WARN in t=4.18→8416 (grep).