# `docs/platform/` — what belongs here

MS-R1 platform reverse-engineering: how the machine actually works. One file per subject; fold
superseded text in place rather than appending.

| Subject | File(s) |
|---|---|
| Boot chain, GRUB, ESP | `boot-chain.md`, `recovery-runbook.md` |
| Kernel upgrade (6.18.71 CIX set, what blocks first boot) | `kernel-upgrade.md` |
| Firmware behaviour / setup surface | `../firmware/` (ledger), `firmware-menu-diff` |
| PCIe / root complexes | `../pcie/` |
| **Every `dmesg` error/warning: mechanism + verdict + fix** | [`dmesg-triage.md`](dmesg-triage.md) |
| Thermal / cooling / fan | `cooling.md`, `power-posture.md` |
| CPU DVFS / PM config (`csu_pm_config`) | [`dvfs-pm-config.md`](dvfs-pm-config.md) (authoritative; brick rules inside) |
| CPU cache topology (`CLIDR` vs PPTT; what each blob asserts) | [`cpu-cache.md`](cpu-cache.md) |
| Memory / DDR (128-bit geometry, ECC, the `memory` node, `ddr_ctrl`) | [`memory-ddr.md`](memory-ddr.md) |
| NPU (`armchina,zhouyi` / AIPU) — zero-core mechanism, register-read safety, the 45/28.8 TOPS basis | [`npu-zhouyi.md`](npu-zhouyi.md) |
| Performance scoreboard — measured vs advertised, per engine, on one stated basis | [`performance-scoreboard.md`](performance-scoreboard.md) |
| DVFS vendor scoping notes (Orion O6 comparison) | `scoping-orion-o6.md` |
| Vendor source map / repos | `cix-repos.md`, `../sources/cix-source-map.md` |
| Display / video / Type-C DP | `video-stack.md`, `mali-display-path.md`, `display-bringup.md` |
| iGPU (`mali_kbase`) | `mali-kbase.md`, `opencl-mali-on-the-r1.md`, `upstream-cix-mali.md` |
| Audio (codecs on board, the `/memreserve/` boot rule) | `audio-msr1.md` |
| Touchscreen | `touchscreen.md` (Prechen panel), `touchscreen-i2c.md` (controller spec) |
| Connectors / sockets | `connectors.md` |
| NIC / device-tree fixes | `ec-supply-chain.md` |
| Wi-Fi — PCIe MT7921 and the USB RTL8822BU driver route | [`wifi-usb.md`](wifi-usb.md) |
| Known issues / forensics | `known-issues.md` (hardware faults only — log classes live in `dmesg-triage.md`), `forensics/` |
| Community intel | `community-intel.md` |

Live state is **not** here — see the fleet card `C:\Projects\docs\hardware\R1.md`.
