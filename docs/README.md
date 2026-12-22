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
