# `docs/` — what belongs here

One subdirectory per subject; each has a `README.md` saying what belongs in it.
This file is the single readable entry point. Current live board state is **not** duplicated
here as a diary; it lives in the fleet card `C:\Projects\docs\hardware\R1.md` (read-only) and
is re-probed, never asserted. Investigation end states: [`END-STATES.md`](END-STATES.md).

| Subdir | What belongs there |
|---|---|
| [`platform/`](platform) | MS-R1 platform RE: boot chain, firmware, PCIe, thermal/cooling, display/video, iGPU (`mali_kbase`), connectors, known issues, recovery runbook, forensics, power posture, audio. |
| [`v100/`](v100) | Tesla V100 / GV100 dossier. Card **is** on the bus (`lspci -d 10de:`); blocked on proprietary-driver init, not on seating — see its README. |
| [`llama-cpp/`](llama-cpp) | llama.cpp performance work on R1. **MiniCPM5-1B only** (Qwen4/35B is never benchmarked). Canonical record: `bench-minicpm5-1b.md`. |
| [`pcie/`](pcie) | PCIe bifurcation / root-complex / lane-width analysis (the open V100 workstream). |
| [`firmware/`](firmware) | Firmware-menu / setup-surface diffs and firmware-domain notes. Flash ledger: `../firmware/FLASH-HISTORY.md`. |
| [`sources/`](sources) | Source-map / upstream-source references. |

Cross-cutting: [`../FACTS.md`](../FACTS.md) (consolidated factbook), [`../README.md`](../README.md)
(short index), [`END-STATES.md`](END-STATES.md) (investigation end states).

## Board state as of the 2026-12-22 factory re-flash

The 2026-12-22 re-flash reset the boot chain and disk GUIDs; everything below is the
**post-reflash** posture, cross-checked against the read-only fleet card `R1.md`. Verify
live before acting (`cat /proc/cmdline`, `sh bench/msr1-grub-read.sh`); do not trust this
section as a substitute for a probe.

- **Boot / GRUB.** `GRUB/GRUB.CFG` on the ESP is 41 lines, `set timeout=2`, `set default=2`,
  with **three** entries, all loading `/Image` + the vendor initrd:
  - `0` Cix Sky1 (Device Tree) — `devicetree /sky1-evb.dtb`, `acpi=off`, stock DTB.
  - `1` Cix Sky1 (ACPI) — boot-loops on this unit; do not use.
  - `2` **DT-nicfix (live default)** — `devicetree /sky1-evb-nicfix.dtb`; the stock DTB drops
    the second RTL8127, nicfix removes `wlan-en-supply` from the Wi-Fi PCIe node to restore it.
  Entry 2 must stay the default. There is **no** probe/ramoops entry and **no** custom audio
  DTB installed after the re-flash; any audio DTB work is staged in-repo, not on the ESP.
- **Inbound filter: none, by design.** `iptables-legacy -S` / `ip6tables-legacy -S` are policy
  `ACCEPT` with zero rules; there is no `msr1-netwall`. Do **not** "restore" a firewall here.
  (`nf_tables` is not in this kernel; `nftables.service` is enabled-but-failed and stays so.)
- **iperf3 / network damage.** Any iperf3-disable or custom firewall left by a prior session is
  to be undone back to the factory posture above (no filter, iperf3 available). Confirm with a
  probe, not from memory.
- **Fans: no OS control on this boot.** There is no `/sys/cix_fan` and no `cix-fan-policy` unit;
  fan mode is owned by PM firmware (`cix,pm-fan-mode` / ACPI `CIXHA024`), not the EC. Do not write
  fan scripts; the earlier "fan sysfs present / mode=normal" note was wrong for this boot and is
  retracted. Verify: `ls /sys/class/thermal/`, `ls /sys/class/hwmon/`.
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
