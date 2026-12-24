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

## Board state as of the 2026-12-22 factory re-flash

The 2026-12-22 re-flash reset the boot chain and disk GUIDs; everything below is the
**post-reflash** posture, cross-checked against the read-only fleet card `R1.md`. Verify
live before acting (`cat /proc/cmdline`, `sh bench/msr1-grub-read.sh`); do not trust this
section as a substitute for a probe.

- **Boot / GRUB.** `GRUB/GRUB.CFG` on the ESP — **nine entries (indices 0–8), `set timeout=4`,
  `set default=0`**. Every entry names its DTB; selection is by editing `set default` (permanent —
  grubenv is inert in this build, there is no GRUB one-shot; the only self-consuming selection is
  firmware BootNext, reachable from a boot of entry 4). Key entries:
  - `0` **NORMAL (live default)** — `/Image` + `SKY1-EVB-PROBE.DTB`, `efi=noruntime`.
  - `1` **SAFE (immutable)** — `/Image.safe` + `SKY1-MSR1.DTB`; excluded from every cleanup, ever.
  - `2` VERBOSE · `3` RESCUE (SAFE files, headless multi-user) · `4` EFI-RUNTIME (entry 0 +
    `efi=runtime` — the only boot with efivars/efibootmgr; clean Boot0003 there:
    `efibootmgr -b 0003 -A`, and keep `\startup.nsh` absent).
  - `5` ALT-ROOT [UNVERIFIED] · `6` ACPI [UNVERIFIED] · `7` SHELL · `8` DT-TEST
    (`SKY1-MSR1-FIX.DTB`, `panic=20`, idle).
  - **ESP edit procedure (live reality):** the `msr1-esp-{rw,ro,stage,check}` tools and
    `/var/lib/msr1-esp/manifest.sha256` do **not** exist on this board, and `grub-script-check`
    is not installed. The ESP (`nvme0n1p1`) is not auto-mounted: mount rw, timestamped backup in
    `GRUB/`, structural verify + read back, `sync`, remount ro.
  - `SKY1-MSR1-SURGICAL.DTB` sits on the ESP referenced by **no** entry — the cpufreq campaign's
    test entry (which had been left as `default`) was deleted on 2026-12-24; the DTB is a
    human-delete candidate.
- **Inbound filter: none, by design.** `iptables-legacy -S` / `ip6tables-legacy -S` are policy
  `ACCEPT` with zero rules; there is no `msr1-netwall`. Do **not** "restore" a firewall here.
  (`nf_tables` is not in this kernel; `nftables.service` is enabled-but-failed and stays so.)
- **iperf3 / network damage.** Any iperf3-disable or custom firewall left by a prior session is
  to be undone back to the factory posture above (no filter, iperf3 available). Confirm with a
  probe, not from memory.
- **Fans: no OS control.** There is no `/sys/cix_fan` and no `cix-fan-policy` unit;
  fan mode is owned by PM firmware (`cix,pm-fan-mode` / ACPI `CIXHA024`), not the EC. Do not write
  fan scripts. Verify: `ls /sys/class/thermal/`, `ls /sys/class/hwmon/`.
- **Audio.** The MS-R1 jack is HDA (ALC256-class) per the Minisforum block diagram and DSDT
  `Device(HDA)` CIXH6020 @ `0x070C0000`; the I2S RT5682 path in the vendor DTB is EVB hardware
  (bus 2 ACKs nothing). A prior audio-DTB rebuild panicked because the rebuild pipeline dropped
   the top-level `/memreserve/` reservation; the build rule that keeps that from recurring is in
   [`platform/audio-msr1.md`](platform/audio-msr1.md).
- **Bench.** MiniCPM5-1B only. Qwen4/35B is a POC artifact and is **never** benchmarked.

## Repo hygiene

`temp/` is purged; PMCF doc refs point at `firmware/`; the bench harness lives in `bench/`;
the DT path is `tools/msr1-dt-patch.py` (FIXES + provenance) → `tools/msr1-dt-build.sh check|try`, whose
gate is semantic diff + `reg_format=0` + reserved-memory parity. No diary/log files are kept; history lives
in `FACTS.md` and `firmware/FLASH-HISTORY.md`.
