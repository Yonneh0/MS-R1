# MS-R1 — Minisforum MS-R1 (CIX CP8180) knowledge base

**Start here.** This README is a short index. The consolidated factbook is
[`FACTS.md`](FACTS.md); the record of what every investigation concluded is
[`docs/END-STATES.md`](docs/END-STATES.md); the live static card for the machine is the fleet
file `C:\Projects\docs\hardware\R1.md`.

## What R1 is

A production arm64 mini-PC — **not a development board**. CIX **CP8180** ("Sky1"): 8×A720 + 4×A520,
SVE2/SVEi8mm/BF16/I8MM on all cores, Mali CIXH5000 iGPU, NPU (idle; upstream driver broken),
2×RTL8127 10GbE, an OCuLink slot wired as PCIe PRC0, ARM SystemReady UEFI. Work root on R1 is
`/root/msr1/`. Call the machine **R1** — never "the board".

## Current state (2026-12-22) — read live state, not prose

- **Up and networked:** wired `10.255.0.2` (2.5 GbE) + Wi-Fi `192.168.1.124`; both RTL8127 ports
  enumerate on the Device-Tree build after the one-property nicfix DTB
  ([`docs/platform/ec-supply-chain.md`](docs/platform/ec-supply-chain.md)).
- **Firmware:** factory re-flash 2026-12-22 — `dmidecode` BIOS `1.0` / `11/17/2026`, live flash PMCF
  v3.0 (factory/PowerSAVE lineage, **not** Q3). Memory **6400 MT/s** live.
- **No host firewall** (factory posture: `-P INPUT ACCEPT`, zero rules). Deliberate — do not "restore" one.
- **iGPU is boot-conditional:** `mali_kbase` is **cmdline-blacklisted on the current boot**
  (`module_blacklist=mali_kbase`, added after the ACPI GRUB entry boot-looped), so `/dev/mali0` and the
  GPU devfreq cooling device are absent; the 13 DTB thermal zones are present. Mali/GPU/Vulkan/OpenCL
  availability depends on boot mode + blacklist state — never treat it as a static fact. There is **no
  video output** regardless.
- **V100 / GV100:** owned and intended for use, **currently disconnected** — re-attach is blocked on
  PCIe bifurcation on R1, which does not work yet (open workstream). No NVIDIA device on the bus now.
- Verify live state with probes (`lsmod`, `lspci -nn`, `cat /proc/cmdline`, `dmidecode`), not this list.

## Where to look

| You want | Go to |
|---|---|
| Every consolidated fact, evidence-classed | [`FACTS.md`](FACTS.md) |
| What each investigation concluded (end states, rabbit holes, cleanup, kit) | [`docs/END-STATES.md`](docs/END-STATES.md) |
| Platform RE — boot, firmware, PCIe, thermal, display, iGPU, sockets | [`docs/platform/`](docs/platform) · [`firmware/`](firmware) · [`docs/pcie/`](docs/pcie) |
| Tesla V100 / GV100 RE (**blocked pending PCIe bifurcation**) | [`docs/v100/`](docs/v100) · [`nvdriver-msr1/`](nvdriver-msr1) |
| llama.cpp performance + patches (**MiniCPM5-1B only**) | [`docs/llama-cpp/`](docs/llama-cpp) · [`patches/`](patches) · [`bench/`](bench) |
| Flashing / firmware events | [`firmware/FLASH-HISTORY.md`](firmware/FLASH-HISTORY.md) ★ |
| Closed-driver analysis corpus (V100) | [`nvdriver-msr1/`](nvdriver-msr1) |
| Raw proof / captures | `evidence/` · `reports/` |

## Standing rules

1. **Read [`firmware/FLASH-HISTORY.md`](firmware/FLASH-HISTORY.md) before touching firmware.** Reflashing
   is not routine; R1 has needed manual recovery more than once.
2. **Benchmarks are MiniCPM5-1B only** — Qwen4/35B is withdrawn
   ([`docs/POST-REFLASH-LEDGER.md`](docs/POST-REFLASH-LEDGER.md), [`bench/README.md`](bench/README.md)).
3. **V100/bifurcation work is open, not dead** — do not retire it; it is blocked on making PCIe
   bifurcation work so the card can be re-connected.
4. **No firewall here is intentional** — leave the factory `ACCEPT` posture alone.
5. Document current state in place; git history is the archive. Don't append change-records.

---
*Index last swept 2026-12-22. Keep it short — detail belongs in the doc that owns the subject.*
