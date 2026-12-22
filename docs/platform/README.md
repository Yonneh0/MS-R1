# `docs/platform/` — what belongs here

MS-R1 platform reverse-engineering: how the machine actually works. One file per subject; fold
superseded text in place rather than appending.

| Subject | File(s) |
|---|---|
| Boot chain, GRUB, ESP | `boot-chain.md`, `recovery-runbook.md` |
| Firmware behaviour / setup surface | `../firmware/` (ledger), `firmware-menu-diff` |
| PCIe / root complexes | `../pcie/` |
| Thermal / cooling / fan | `cooling.md`, `power-posture.md` |
| CPU DVFS / PM config (`csu_pm_config`) | [`dvfs-pm-config.md`](dvfs-pm-config.md), `pmcf-brick-20261222.md` (incident) |
| Vendor source map / repos | `cix-repos.md`, `../sources/cix-source-map.md` |
| Display / video / Type-C DP | `video-stack.md`, `mali-display-path.md` |
| iGPU (`mali_kbase`) | `mali-kbase.md`, `opencl-mali-on-the-r1.md`, `upstream-cix-mali.md` |
| Connectors / sockets | `connectors.md` |
| NIC / device-tree fixes | `ec-supply-chain.md` |
| Known issues / forensics | `known-issues.md`, `forensics/` |
| Community intel | `community-intel-2026-12-19.md` |

Live state is **not** here — see the fleet card `C:\Projects\docs\hardware\R1.md`. Investigation end
states: [`../END-STATES.md`](../END-STATES.md).
