# `docs/` — what belongs here

One subdirectory per subject; each has (or should have) a `README.md` saying what belongs in it.
Current live state is **not** documented here — see the fleet card `C:\Projects\docs\hardware\R1.md`
and the repo-root [`FACTS.md`](../FACTS.md). Investigation end states live in
[`END-STATES.md`](END-STATES.md).

| Subdir | What belongs there |
|---|---|
| [`platform/`](platform) | MS-R1 platform RE: boot chain, firmware behaviour, PCIe, thermal/cooling, display/video, iGPU (`mali_kbase`), connectors, known issues, recovery runbook, forensics, power posture. |
| [`v100/`](v100) | Tesla V100 / GV100 dossier. **Blocked pending PCIe bifurcation** — see its README. |
| [`llama-cpp/`](llama-cpp) | llama.cpp performance work on R1. **MiniCPM5-1B only** (Qwen4/35B withdrawn). Canonical record: `bench-minicpm5-1b.md`. |
| [`pcie/`](pcie) | PCIe bifurcation / root-complex / lane-width analysis (the open V100 workstream lives here too). |
| [`firmware/`](firmware) | Firmware-menu / setup-surface diffs and firmware-domain notes. (The flash event ledger is `../firmware/FLASH-HISTORY.md`.) |
| [`sources/`](sources) | Source-map / upstream-source references (CIX source map, etc.). |

Cross-cutting: [`../FACTS.md`](../FACTS.md) (consolidated factbook), [`../README.md`](../README.md)
(short index), [`END-STATES.md`](END-STATES.md) (investigation end states + repo ledger).

---

## Current state, verified 2026-12-22 ~15:20 UTC (post audio-panic episode)

- **Boot**: GRUB default entry 2 (DT-nicfix, SKY1-EVB-NICFIX.DTB md5 0de21b9..., the audio-fix4 tree). Entry 0 = stock EVB tree (boots, wired LAN dead there). Entry 1 = ACPI (boot-loops; do not use). Entries 3/4 = verbose/rescue deltas. Entry 5 (added today) = PROBE: audio5 DTB + ramoops cmdline; never booted; ramoops has no driver in this kernel tree so the cmdline captures nothing.
- **The audio5 panic**: root-caused 2026-12-22 - the DTB rebuild decompiled from /proc/device-tree, which cannot carry top-level /memreserve/ reservations, so the audio5 DTB silently freed reserved memory (0x80000000+0x6000000) to the kernel; early panic, no journal, no pstore. The DT edits themselves were inert. Corrected rebuild NICFIX-r2.dtb (memreserve preserved; diff vs known-good = only the intended 8 edits) is staged as GRUB entry 5 (/SKY1-EVB-PROBE.DTB, ramoops+initcall_debug instrumentation); entry 2 stays on the known-good tree until entry 5 is verified. Post-mortem: docs/platform/audio-msr1.md.
- **Audio**: MS-R1 jack is HDA (ALC256-class) per Minisforum block diagram + DSDT Device(HDA) CIXH6020 @ 0x070C0000; the I2S RT5682 path in the vendor DTB is EVB hardware (bus 2 ACKs nothing). HDA enablement is staged but unproven; see panic note above.
- **Wired LAN**: enP3p1s0 10.255.0.2 on entry 2. Stock DTB (entry 0) drops it (PCIe window bug nicfix carries the fix); Wi-Fi 192.168.1.124 is the fallback path.
- **Fans**: /sys/cix_scmi_fan present (vendor fan node okay + out-of-tree cix_sysctl_drv), mode=normal; firmware owns the curve; 13 zones 42-43 C under 8-thread MiniCPM load. See platform/cooling.md.
- **Bench**: MiniCPM5-1B sweep complete and valid: t4/t6/t8/t12(x2)/soak, see llama-cpp/bench-minicpm5-1b.md. Qwen4-35B is never benchmarked (POC artifact only).
- **usb-pd/typec**: rts5453h on i2c-7 bound, ports 0-3 registered, orientation switch drives the usbdp phy mux, port2 has a PD partner. Phantom i2c-1 rts5453 nodes disabled in the probe DTB. usb10-port1 enable flap: root-caused earlier to cdns-usbssp 9080000 PD lane-switch (hardware-level, documented in known-issues).
- **Repo hygiene**: temp/ purged; PMCF doc refs repointed to firmware/; bench harness copied to bench/; tools/msr1-dt-audio-fix.py + tools/msr1-dt-install.sh are the DT patch/install path (mount-aware, md5-verified).
