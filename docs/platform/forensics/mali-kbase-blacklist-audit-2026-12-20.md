# mali_kbase blacklist audit — R1, 2026-12-20 (live)

Scope: is `mali_kbase` **actually** prevented from loading on R1, and why does loading it kill the
box. Probed live over SSH (`root@192.168.1.209`), read-only except the two hardening steps in §6.
Each layer below quotes the read-only command that established it, so the audit is reproducible by hand.
The recovery helpers named in it (`mali-audit`, `blacklist-mali`, `mali-recover`) were board-side scripts
and are **not in this repo** — only their effects and their text are recorded here.

## 0. Verdict

| # | Question | Answer |
|---|---|---|
| 1 | Loaded now? | **No.** `lsmod`/`/proc/modules` clean, zero `mali` lines in dmesg this boot, `/dev/mali0` absent, `CIXH5000:00` enumerated with **no driver bound**. |
| 2 | Actually blacklisted? | **Yes — 4 independent layers** (§2). Load by any `modprobe` name is intercepted (`install mali_kbase /bin/false`), and the file does not exist. |
| 3 | Documented layer missing? | **Yes.** The `module_blacklist=mali_kbase` **kernel-cmdline layer does not exist** on this box — `mali-recover.sh` never applied it (tooling bug, §4). The box has been safe on layers 1–4 only. |
| 4 | Did manual `rm` of the `.ko` break anything? | **No collateral** (§3). It is also the *only* thing standing between the box and the vendor `insmod`-by-`find` loader (§5) — the deletion was the right call. |
| 5 | Risk still live? | **Yes, fully.** Firmware is Q3-generation (DMI release date `11/17/2026`) and the crash precondition is still in the DSDT. Restoring the `.ko` re-arms a deterministic boot crash. |

## 1. Board state at audit time

`Linux R1 6.6.10-cix-build-generic #2 SMP PREEMPT`, Debian 12. Uptime 4 min at contact — the box had
**just rebooted** (boot after deleting the `.ko`). pstore **empty** → no Oops since.
`journalctl` persistent (768 MB, `/var/log/journal` exists) — forensics survive reboots now, unlike the
micro-boot era.

`DMI: Micro Computer (HK) Tech Limited MS-R1/P1WSB, BIOS 1.0 11/17/2026` — the DMI **Version** string
reads `1.0` and identifies nothing (FACTS §3 version-string truth); the **release date `11/17/2026` is
the Q3 build** (`2026Q3-w20261116`). RV: `dmidecode -t bios`, dmesg DMI banner.

Boot files are intact: `GRUB/GRUB.CFG` sha256 `b14803b5…` and `IMAGE` `7e6e77df…` both match
`/var/lib/msr1-esp/manifest.sha256`. The `GRUB.CFG` mtime landing 2 s after boot is cosmetic (vendor
`cix_resume_prepare.service` runs at boot and touches the ESP); content has not drifted. RV.

## 2. Defense layers, as actually present

| Layer | State | Evidence | What it stops |
|---|---|---|---|
| L1 `blacklist mali_kbase` | ✅ `/etc/modprobe.d/blacklist-mali-v100.conf:1` (persistent `/etc`, not `/run`) | `modprobe --showconfig` line 1 | autoload **by name** (udev/systemd) |
| L2 `install mali_kbase /bin/false` | ✅ same file line 2 | `modprobe -n -v mali_kbase` → `install /bin/false` | **explicit** `modprobe mali_kbase` (which ignores `blacklist`) — the load-bearing modprobe rule |
| L3 module file absent | ✅ deleted; `modinfo -n mali_kbase` → `ERROR: Module mali_kbase not found`; `find /lib/modules -iname '*mali*'` → only in-tree `mali-dp.ko` | | every name- and path-based load, **and** the vendor `insmod`-by-`find` (§5) |
| L4 no autoload target | ✅ `modules.alias` has **0** lines for `CIXH5000`, **0** for `TZGT` (depmod regenerated 04:26, after the 04:25 delete; `modules.dep` has no `mali_kbase` line) | | the *historical* load mechanism itself — udev matching the `acpi*:CIXH5000:*` modalias |
| L5 `modules-load.d` / `/etc/modules` | ✅ no mali entries in `/etc/modules-load.d`, `/usr/lib/modules-load.d`, `/etc/modules`; `systemd-modules-load` exited 0 | | force-load, which would ignore L1 |
| L6 cmdline `module_blacklist=mali_kbase` | ❌ **ABSENT** — 0 occurrences in `/boot/efi/GRUB/GRUB.CFG`, none in `/proc/cmdline`, no `*.bak-pre-mali-recover` on the ESP | | (would be the rootfs-revert-proof layer) |
| L7 package-proof (added this audit) | ✅ `apt-mark hold cix-gpu-driver` + `dpkg-divert` of the `.ko` path → `mali_kbase.ko.disabled-by-operator` | §6 | apt/dpkg reinstall or a vendor BSP "repair" putting the `.ko` back at the canonical path |

Boot-load paths on this box are only udev modalias autoload and `systemd-modules-load`; nothing else
modprobes at boot. RV: unit grep + service state.

## 3. Did deleting the `.ko` break anything? — No

- **No reverse dependency anywhere.** `modules.dep`: `extra/aipu.ko:`, `extra/memory_group_manager.ko:`,
  `extra/protected_memory_allocator.ko:` all have **empty** dep lists; the only `mali` line in the whole
  file is the unrelated in-tree `kernel/drivers/gpu/drm/arm/mali-dp.ko`. `mali_kbase` was a *consumer* of
  `memory_group_manager`/`protected_memory_allocator` (it loaded them, per the dec18 ramoops), never the
  reverse. RV.
- **NPU unaffected.** `armchina CIXH4000:00: sky1_npu_probe: armchina_aipu_probe done` in this boot,
  `/dev/aipu` present. RV.
- **Display unaffected.** `linlon_dp` / `trilin_dpsub` / `drm_display_helper` load normally (never touch
  kbase). Still never reload them live — separate oops class (FACTS §7).
- **No new failures.** `systemctl --failed` lists only `lvm-bigvg-activate.service`, proven pre-existing
  with the drive physically absent (commit a94d18e). RV.
- **`depmod` clean** after the delete (`modules.dep`/`.bin`/`modules.alias.bin` regenerated 04:26, after
  the 04:25 removal); no stale reference to the deleted path, so `modprobe` never errors on a missing file.
- **Package bookkeeping (expected, benign):** `dpkg -V cix-gpu-driver` →
  `missing /lib/modules/…/extra/mali_kbase.ko`. `cix-gpu-driver` also owns `memory_group_manager.ko` and
  `protected_memory_allocator.ko` (both still present). That package has **no postinst/prerm**, nothing in
  `modules-load.d`, no cached `.deb` (`/var/cache/apt/archives` holds no cix packages) and no repo
  candidate — its only source is `/var/lib/dpkg/status`, so `apt` cannot silently restore the file. RV.
- **Rollback-path note:** the file was **deleted, not renamed** — no `mali_kbase.ko.disabled` anywhere on
  the box, and `/root/MALI-RECOVERED.txt` is absent (the live root was never processed by
 `mali-recover.sh`; used the manual path). No loose copy of the `.ko` exists anywhere on the
  analysis workstation either. Restore therefore means extracting it from a vendor BSP rootfs image under
  `ref/` — **and restoring it re-arms the crash.**

## 4. Why the documented ESP cmdline layer is missing — tooling bug (FIXED)

The board-side `mali-recover` patched the ESP with:

    sed -E '/^[[:space:]]*linux[e1]?[[:space:]]/ { /\\$/! s/$/ module_blacklist=mali_kbase/ }' "$cfg"

`/boot/efi/GRUB/GRUB.CFG` writes every `linux` command as a **backslash-continued** block, and the
`/\\$/!` guard deliberately skips exactly such lines — so the substitution matched **nothing**. `sed`
still exits 0, so the `{ log "CMDLINE PATCHED: $cfg"; patched=1; }` branch reported success: a silent
no-op logged as a fix. RV (script text + live `GRUB.CFG` format + 0 occurrences on disk).

Fixed: the patch is now a buffering `awk` that appends the parameter to the **terminal** line of each
`linux` command, followed by a mandatory `grep -c` verification that logs `FAIL` instead of claiming
success.

## 5. The one path the blacklist cannot cover (vendor loader)

`/usr/share/cix/bin/gpu/check_gpu_driver.sh` (vendor, from the CIX BSP):

    mali_kbase_module=$(find /lib/modules/ -name "mali_kbase.ko")
    [ -n "$mali_kbase_module" ] && insmod "$mali_kbase_module"

`insmod` bypasses `blacklist` **and** the `install` rule, so against this script the only defense is
that `find` returns nothing. It is **not scheduled** — no unit, timer, cron or `rc.local` reference
(`rc.local` holds only a conditional AMD `modprobe` chain and `cix_audio_codec.sh`) — so it is a manual/
tool path, not a boot path. RV. Consequence: never "repair" the missing `.ko` to silence this script or
the Mali GL suites next to it (`mali_egl_integration_tests`, `mali_gles_*`) — the box dies instead. The
`dpkg-divert` in §6 parks any package-restored copy at `mali_kbase.ko.disabled-by-operator`, which
`-name mali_kbase.ko` does **not** match.

## 6. Hardening applied 2026-12-20 (reversible, no boot path touched)

    apt-mark hold cix-gpu-driver
 dpkg-divert --add --divert /lib/modules/6.6.10-cix-build-generic/extra/mali_kbase.ko.disabled-by-operator \
                 /lib/modules/6.6.10-cix-build-generic/extra/mali_kbase.ko

Verified after: hold listed, diversion present, `.ko` still absent, L1+L2 still in the effective config,
`modinfo` still cannot resolve the module. Undo: `apt-mark unhold cix-gpu-driver` and
`dpkg-divert --remove --no-rename <canonical path>`.

## 7. Why loading it kills the box

**One deterministic chain, ~4.16 s into every boot.** Frames and instruction decode are the recorded
pstore decode (`oops-decode-dec20.md`); the firmware side is re-verified live here.

1. `mali_kbase` probes `CIXH5000:00` (ACPI `_HID "CIXH5000"`, live Q3 DSDT line 13341; device present,
   currently unbound).
2. Its IPA / power-model init wants a thermal zone. The Q3 GPU device (`_HID "CIXH5000"`, live DSDT
   line 13341) carries **both halves of the binding** in one `_DSD`:
   `Package { "tzgt", TZGT }` (lines 13414–13417 — the value is an AML **reference** to the
   `ThermalZone (TZGT)` object, zone at line 2262 with `_PSV` = 0x0DFE → 358.2 K = 85 °C and `_CRT` =
   0x0E80 → 371.2 K = 98 °C) **and** `Package { "thermal-zone", "tzgt" }` (lines 13503–13506 — the
   **string** the driver hands to `thermal_zone_get_zone_by_name()`).
3. **This kernel can never provide a zone named `tzgt`.** All five AML thermal zones in the Q3 DSDT
   (`TZB0 TZB1 TZM0 TZM1 TZGT`) register through the ACPI thermal driver as type **`acpitz`** — live
   check: exactly 5 zones, every one `acpitz`. The driver does *parse and banner* the zone by its AML
   name (`ACPI: thermal: Thermal Zone [TZGT] (25 C)`, measured on this boot) but registers the thermal
   zone device with type `acpitz`, so a `thermal_zone_get_zone_by_name("tzgt")` lookup still resolves to
   nothing. `modules.alias` offers **0** providers for `TZGT`, and the only thermal code in the tree is
   built-in `thermal.ko`. The by-name lookup returns `-ENODEV` → `Error -19 getting thermal zone 'tzgt'`.
   **No retry can succeed**: the supplier does not exist, so `EPROBE_DEFER` can only expire.
   (Operational note: that banner is **not** a crash canary — it appears on healthy Q3 boots too. The
   kbase-side strings in step 4 are the canaries.)
4. The failed supplier propagates: `recalculation of power model mali-simple-power-model returned error
   -517` → `IPA initialization failed` → `Continuing without devfreq`. **The driver decides to continue**
   rather than abort probe, but the power-model object was never instantiated.
5. The vendor work item already queued on `sky1_power_wq` fires **~8 ms** later:
   `sky1_power_model_work_handler+0x78` → `kbase_get_real_power_locked+0xc8` executes
   `LDR x2,[x22,#0x10]` with **x22 = 0** → level-0 translation fault at VA `0x10` → Oops in kthread
   context → `die()` → `panic()`.
6. `dst` (CIX reset/blackbox driver) logs `handle_ap_reset: reboot priority[Now] … set reboot reason
   0x61` → **`reboot now!`** — forced warm reset. The hard-lockup detector is disabled on this build
   (`lockup detector -19`), so nothing else intervenes.
7. Every boot repeats 1–6 at the same instant → **2–4 s micro-boot loop**. Over SSH the board is
   indistinguishable from a dead one: it never reaches userspace, and only pstore/ramoops witnesses it.

So this is not "a GPU driver that fails to load": the failure happens **after a probe that reports
success**, in a workqueue with **no NULL/error-path guard** (the missing guard is the actual bug; the
firmware property is the trigger). INFERRED (medium-high, DDK source not on the box) for the guard; the
−517 preamble, the `LDR x2,[x22,#0x10]` with `x22=0`, and the forced reset are RV in pstore.

### 7.1 Correction to the earlier "Q3 lacks tzgt" wording

FACTS §6 / crash-forensics said Q3 **lacks** the `tzgt` thermal zone. Primary sources disagree on the
detail; the conclusion is unchanged but stronger: **Q3 *adds* both `ThermalZone (TZGT)` and the GPU
`"tzgt"` binding — what is missing is any kernel-side provider that could name a zone `tzgt`.** The
pre-Q3 dump archived in this repo (`ref/acpi/dsdt.dsl`, only `TZB0/TZB1/TZM0/TZM1`, no `TZGT`) binds the
GPU with `Package { "thermal-zone", "" }` — an **empty string** (line 12232; a second node carries
`"thermal-zone", "tzgt"` at line 13505). Empty → kbase takes the benign branch
`No thermal zone specified, will use the default temperature value of 55000` (dec18 ramoops) and runs for
hours. The poison is therefore the **Q3 GPU thermal binding**, not the module's mere presence — which is
also why factory and 0429 probe the module clean (firmware matrix, FLASH-HISTORY §3).

### 7.2 Fix options beyond the blacklist

1. **Blacklist (in force, proven).** Mali is the only casualty on a headless box. Cost: no Mali compute.
2. **Patch `mali_kbase`** — NULL/`IS_ERR` guard after power-model init, or fall back to the default
   temperature when the zone lookup fails (i.e. do what the factory path does). Correct fix; needs the
   vendor DDK source, which is not on this box.
3. **Generation-matched firmware** (factory/0429) — but 0429's 16 GiB window cannot host the V100's
   32 GiB BAR1, so Q3 + blacklist remains the GPU-capable configuration.

## 8. Residual risks

| Risk | Status |
|---|---|
| Package/BSP reinstall restores the `.ko` | Covered: hold + divert (L7). `dpkg -V` will keep reporting it missing — **expected, do not "repair"**. |
| Full vendor rootfs re-image wipes L1–L5 (all live on the rootfs) | **Open.** Only the L6 cmdline layer survives a rootfs revert; add it with the fixed `mali-recover.sh` at the next planned boot-file touch. |
| Manual `insmod` of a re-obtained `.ko`, or of a copy under another name | Open by definition — `insmod` is unblockable. Treat any `mali_kbase.ko` reappearing on this box as a board-kill event. |
| restores the `.ko` to get Mali compute back | Re-arms a deterministic boot crash. Documented here and in FACTS §6. |
