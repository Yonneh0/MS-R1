# `docs/` — what belongs here

One subdirectory per subject; each has a `README.md` saying what belongs in it.
This file is the single readable entry point. Current live board state is **not** duplicated
here as a diary; it lives in the fleet card `C:\Projects\docs\hardware\R1.md` (read-only) and
is re-probed, never asserted.

| Subdir | What belongs there |
|---|---|
| [`platform/`](platform) | MS-R1 platform RE: boot chain, firmware, PCIe, thermal/cooling, display/video, iGPU (`mali_kbase`), connectors, known issues, recovery runbook, forensics, power posture, audio. |
| [`v100/`](v100) | Tesla V100 / GV100 dossier. Card **is** on the bus (`lspci -d 10de:`); blocked on proprietary-driver init, not on seating — see its README. |
| — | llama.cpp engine work is **outside this repo**: `C:\Projects\llama\` (bench records, patch series, drivers). This repo keeps no engine material. |
| [`pcie/`](pcie) | PCIe bifurcation / root-complex / lane-width analysis (the open V100 workstream). |
| [`firmware/`](firmware) | Firmware-menu / setup-surface diffs and firmware-domain notes. Flash ledger: `../firmware/FLASH-HISTORY.md`. |
| [`sources/`](sources) | Source-map / upstream-source references. |

Cross-cutting: [`../FACTS.md`](../FACTS.md) (consolidated factbook), [`../README.md`](../README.md)
(short index).

## Board posture — read live state, not prose

How the board is configured, each with the command that reads its current state. Not a status
page. Cross-checked against the read-only fleet card `R1.md`; verify before acting.

- **Boot / GRUB.** `GRUB/GRUB.CFG` on the ESP — **six entries, `set timeout=4`, `set default=0`**:
  `0` **NORMAL** (`/Image` + `SKY1-MSR1-PROD.DTB`, gui) · `1` CONSOLE (same PROD blob, multi-user
  tty) · `2` **SAFE** (`/Image.safe` + `SKY1-MSR1-SAFE.DTB`, `rescue.target`, console only) ·
  `3` RECOVERY (safe files, multi-user tty) · `4` ACPI (no `devicetree`, `acpi=force
  module_blacklist=mali_kbase systemd.unit=multi-user.target`) · `5` TEST (`SKY1-MSR1-TEST.DTB`,
  `panic=20`). Every DT entry boots `efi=runtime`, so `efibootmgr` works from NORMAL.
  **NORMAL is the frozen known-good (operator rule):** tooling writes only the TEST slot
  (`tools/msr1-dt-deploy.py` — verbs `status`/`stage`/`boot-check`); promotion to
   PROD/SAFE is a manual operator action only. Entry selection is either a person at the menu or the
   installed `next_entry` one-shot (`tools/grub-env.py` writes `GRUB/grubenv`; `set default` stays 0).
   SAFE/RECOVERY are file-verified, not boot-proven. Canonical map and rules:
   [`platform/boot-chain.md`](platform/boot-chain.md).
  Verify: `cut -c1-90 /proc/cmdline`, `tr -d '\0' < /proc/device-tree/msr1-dtb-id`.
  - **ESP edit procedure (live reality):** the `msr1-esp-{rw,ro,stage,check}` tools and
    `/var/lib/msr1-esp/manifest.sha256` do **not** exist on this board, and `grub-script-check`
    is not installed. The ESP (`nvme0n1p1`) is not in fstab: `fsck.vfat -n` gate → mount rw →
    timestamped backup in `GRUB/` → tmp+rename with md5 read-back → `sync` → umount → fsck again.
  - **Orphan DTBs.** The ESP holds DTBs referenced by no menu entry (`SKY1-MSR1-CACHE/FULL/
    IDENTITY/SURG2.DTB` and friends). `SKY1-MSR1.DTB` is the untouched vendor blob and stays.
    Pruning the others is a human decision; tooling never deletes ESP files, entries, or backups.
- **Inbound filter: none, by design.** `iptables-legacy -S` / `ip6tables-legacy -S` are policy
  `ACCEPT` with zero rules; there is no `msr1-netwall`. Do **not** "restore" a firewall here.
  (`nf_tables` is not in this kernel; `nftables.service` is enabled-but-failed and stays so.)
- **iperf3 / network damage.** Any iperf3-disable or custom firewall left by a prior session is
  to be undone back to the factory posture above (no filter, iperf3 available). Confirm with a
  probe, not from memory.
- **Fans: PM-firmware modes, OS-stepped ramp.** The mailbox driver `cix_sysctl_drv` exposes
  `/sys/cix_scmi_fan/mode` = `mute|normal|performance` only — no rpm readback, no duty control,
  and the PM firmware itself never rewrites the mode (measured passive). The writers are ours:
  `msr1-fanctl.service` keeps the temperature-driven target and re-asserts any readback mismatch
  (`/etc/msr1/fanctl.conf`); `msr1-guard.service` forces `performance` on warn/crit paths only
  (its old unconditional startup kick is removed). Neither ever writes `mute`. There is no
  `/sys/cix_fan` on this boot (ACPI-only device). Verify: `cat /sys/cix_scmi_fan/mode`,
  `journalctl -u msr1-fanctl -n`. [`platform/cooling.md`](platform/cooling.md).
- **Audio.** The MS-R1 jack is HDA (ALC256-class) per the Minisforum block diagram and DSDT
  `Device(HDA)` CIXH6020 @ `0x070C0000`; the I2S RT5682 path in the vendor DTB is EVB hardware
  (bus 2 ACKs nothing). A prior audio-DTB rebuild panicked because the rebuild pipeline dropped
   the top-level `/memreserve/` reservation; the build rule that keeps that from recurring is in
   [`platform/audio-msr1.md`](platform/audio-msr1.md).
- **Bench.** MiniCPM5-1B only. Qwen4/35B is a POC artifact and is **never** benchmarked.

## Repo hygiene

`temp/` is purged; PMCF doc refs point at `firmware/`; the bench harness lives in `bench/`.

**The DT path, as the code actually is** (the entry point is the root `Makefile`, tracked here so the
rules survive a wiped board — `/usr/src/msr1/Makefile` is the same bytes and `make push` moves this
`dtb/` + `tools/` + `Makefile` tree to it; an earlier revision of this file named a script called
`msr1-dt-build.sh` with `check`/`try` verbs — that script **has never existed**, do not go looking for
it):

| stage | what runs | gate |
|---|---|---|
| factory → master | `tools/msr1-dt-patch.py` (FIXES table + provenance per fix) | idempotent, fails loudly on a non-matching fix |
| master → variant | `dtb/derive.py --variant identity\|cache\|opp-capped\|full` | invariants + the `msr1-dtb-id` stamp |
| variant → artifact | `dtc` (make rule) | log captured per variant |
| artifact → gated | `dtb/gate.py` | dtc-error, `reg_format` (= 0 for master-derived, **must not grow** vs `--base-log` for hand trees), no new warning classes, stamp/id agreement, cpu grouping by L1 size, capacity, SCMI domains, OPP consistency, cache topology vs `--cache-model hw\|pptt`, `memreserve-parity` vs `--base-dts` |
| gated → ESP | `tools/msr1-dt-deploy.py stage --variant V` (any variant with a `build/V.{gate,dtb,id}` triple, hand trees included) | writes `SKY1-MSR1-TEST.DTB` and nothing else, md5 read back |
| ESP → boot | **manual**, and only two paths: a person picks the entry, or the installed block in `GRUB.CFG` + `GRUB/grubenv` from `tools/grub-env.py` so `next_entry=<0-based index>` selects once and is cleared during config parse. `set default=5` is permanent — never for an unproven tree. `make select-note-V` prints the sequence, and `make esp-verify` must pass first | `boot-check` proves *which* blob ran from `/proc/device-tree/msr1-dtb-id` |
| semantic diff | `make delta-V` → `tools/dtb-delta.py` vs the bootable production blob | fails on anything not in `dtb/delta-allow.txt` |

Promotion to PROD/SAFE is a manual operator action; no tool has a `promote` verb. The `Makefile`
targets that appeared to offer `arm`/`probe`/`promote`/`disarm`/`revert` called subcommands that were
never implemented — four were deleted earlier, and a fifth, `promote-%`, survived until 3e1a819 removed
it (it died inside argparse while looking like a supported workflow). `msr1-dt-deploy.py`
implements exactly three verbs: `status`, `stage`, `boot-check`. One stale claim is left in the frozen
`tools/boot/GRUB.CFG:85`, which still describes a `promote` copy step that does not exist — that file is
edited by the operator only, so the contradiction is recorded here instead of patched. No diary/log files
are kept; history lives in `FACTS.md` and `firmware/FLASH-HISTORY.md`.

**What may name a host path.** Repo-internal docs cite the workstation they were written on
(`C:\Projects\…`), and that is legitimate provenance. Anything under
[`v100/maintainer-package/`](v100/maintainer-package/) is different: it leaves the repo, so it carries no
host path, no role name, and no citation to a file that is not in the repo — a reference like
`R1.md:151-155` in a shipped copy is simultaneously a leak and a dead link. Say "the fleet hardware card
(host-local, not shipped)" and keep the technical content identical.

**Encoding hazard, learned the hard way here:** PowerShell `Get-Content` + `Set-Content` does NOT
round-trip these files — it decodes UTF-8 as the console codepage and writes back a BOM, so every
`—`, `§` and `→` in the file silently changes (a one-line edit once produced a 54-line diff). Edit
with a UTF-8-safe tool, and prove it with `python3 tools/mojibake-scan.py`: with no arguments it scans
every tracked text file, prints `file:line` for each suspect run, and **exits non-zero** if it finds one
(`--all` also dumps benign non-ASCII; naming files checks exactly those). A line that documents the
signature on purpose carries a `mojibake-allow` marker and is listed, never silently skipped.
`tools/repair-mojibake.py` fixes a tree that already got mangled. Same trap, smaller scale: write
multi-line commit messages with a UTF-8 tool, not `Set-Content` — here it has no `utf8NoBOM` and
`-Encoding utf8` adds a BOM, which lands a stray `ï»¿` in the commit subject. <!-- mojibake-allow --> Two things about this check belong on
the record: it replaces a version that read only the files named on its command line and always exited 0,
so the bare command this file used to document opened **nothing** and returned success for any tree — any
"encoding clean" reading recorded before that rewrite is void, re-run it; and a cp1252 console renders
correct UTF-8 as `â€"`, which is a display artifact, not corruption. Trust this tool's verdict, not the
terminal's.
