# MS-R1 — Minisforum MS-R1 (CIX CP8180) knowledge base

**Start here.** This README is a short index. The consolidated factbook is
[`FACTS.md`](FACTS.md); the live static card for the machine is the fleet
file `C:\Projects\docs\hardware\R1.md`.

## What R1 is

A production arm64 mini-PC — **not a development board**. CIX **CP8180** ("Sky1"): 8×A720 + 4×A520,
SVE2/SVEi8mm/BF16/I8MM on all cores, Mali CIXH5000 iGPU, Zhouyi NPU (`/dev/aipu`, out-of-tree KMD; it
executes jobs — no defensible peak published by us yet, `docs/platform/npu-zhouyi.md`),
2×RTL8127 10GbE, an OCuLink slot wired as PCIe PRC0, ARM SystemReady UEFI. Durable work homes live
under `/usr/src/` (`msr1` = the DT pipeline, `msr1-bench`, `msr1-clidr`, `msr1-npucap`,
`linux-6.18.71`, `aipu-*`); `/root` holds nothing but backups. Call the machine **R1** — never "the board".

## Current state — read live state, not prose

- **Up and networked:** wired `10.255.0.2` (2.5 GbE, `enP2p1s0`) + Wi-Fi `192.168.1.124`; both RTL8127
  ports enumerate on the Device-Tree build after the one-property nicfix DTB
  ([`docs/platform/ec-supply-chain.md`](docs/platform/ec-supply-chain.md)).
- **Firmware:** `dmidecode` BIOS `1.0` / `11/17/2026`, 2026Q3 lineage. A hand-built PMCF blob written to
  SPI `0x3FC000` made **every** boot entry fail identically (BL2 consumes PMCF, upstream of GRUB) and was
  recovered by a whole-SPI re-flash with the same-board `ms-r1_2026Q3.bin` image; the live PMCF sector is
  **v3.1 / length 3532** and is byte-reproducible from the board's own generator
  ([`docs/platform/dvfs-pm-config.md`](docs/platform/dvfs-pm-config.md)).
- **Memory: 6400 MT/s.** The recovery re-flash had dropped it to the stock 5500 profile; the type-3 region
  was rewritten and proven by byte-exact read-back
  (`post3.bin` = `01b58add…` = the blob written; `pre3.bin` = `f7cc2d1a…` = the prior 5500 state), with
  DMI `6400 MT/s` ×4 and `ddrc*_dficlk` 799999999 / `ddrc*_aclk` 1066666666 as independent readings
  ([`firmware/MEM-6400.md`](firmware/MEM-6400.md), `FLASH-HISTORY.md` E18). Any 5500-era number is
  therefore no longer the machine's state.
- **Boot:** six ESP menu entries — `0 NORMAL` (frozen known-good, gui) · `1 CONSOLE` · `2 SAFE` ·
  `3 RECOVERY` · `4 ACPI` (operator-proven; carries `module_blacklist=mali_kbase`) · `5 TEST`
  (`panic=20`), `set default=0`. Every DT entry boots `efi=runtime`, so `efibootmgr` works from NORMAL.
  Tooling writes only `SKY1-MSR1-TEST.DTB`; PROD/SAFE/`GRUB.CFG` change only by manual operator edit.
  Map + rules: [`docs/platform/boot-chain.md`](docs/platform/boot-chain.md).
  Verify: `cut -c1-90 /proc/cmdline`, `tr -d '\0' < /proc/device-tree/msr1-dtb-id`.
- **No host firewall** (factory posture: `-P INPUT ACCEPT`, zero rules, both families). Deliberate — do
  not "restore" one.
- **Display: nothing in Linux drives a connector.** `card3-DP-3` reports `status=connected` with a
  2560×1440 EDID (mfr `CQB`, product `0x3674`, model string `6CM0200WMQ`) but **`enabled=disabled`** — it
  has never been modeset. The visible console is `fb0` = `EFI VGA` at 1920×1080, the firmware GOP path: a
  different output at a different resolution. On the measured connector map card3/DP-3 is the **Type-C
  DP-alt-mode** instance and HDMI is not on the `linlon_dp` stack at all, so which physical socket the GOP
  console actually lands on is **[UNSETTLED]**. All five `linlondp` cards plus `renderD128-132` bind; the
  other four connectors report `disconnected`.
  ([`docs/platform/video-stack.md`](docs/platform/video-stack.md) §9)
- **iGPU is boot-conditional:** on the DT (NORMAL) boot `mali_kbase` loads — `/dev/mali0` present, the
  devfreq cooling device live; the `module_blacklist=mali_kbase` flag rides only on the ACPI entry. The
  13 DTB thermal zones are present, the four `cpu-*-thermal` with `trip0` = 60 °C. Mali/GPU/Vulkan/OpenCL
  availability depends on boot mode + blacklist state — never treat it as a static fact.
  Verify: `ls /dev/mali0`, `cat /sys/class/thermal/cooling_device*/type`.
- **cpufreq is live: 5 policies bind; the ladder reaches the vendor tops (`msr1-scmi-cpufreq`, built-in ladder).**
  `ls /sys/devices/system/cpu/cpufreq/` → `policy0 policy1 policy5 policy7 policy9`;
  `scaling_driver` = `msr1-scmi`, governor `performance`, and `cpu_pll0-4` hold at the domain tops —
  lit 1800 / mid1 2200 / mid0 2300 / big0 2500 / big1 2600 MHz [MEASURED]. The driver carries its own
  PMU-verified ladder (`tools/etc/msr1/cpu-ladder.tsv`, the full CIX `opp_config_custom.h` ladder — not
  truncated at a 790 mV rail) and a corrected core→domain map, so it binds on the **stock production
  DTB** — no DTB change, no reboot.
  Installed to `/lib/modules/.../extra` + `/etc/modules-load.d/msr1-cpufreq.conf`.
  Why the in-tree routes stay dead: stock `scmi-cpufreq` resolves the domain only via `dev->fwnode`
  (NULL on this 6.6.10 build, `of_node` valid) → -19; and the booted tree has no
  `operating-points-v2`, with `dev_pm_opp_of_add_table()` returning **-517** because vendor
  `protocol@13` falsely declares `#clock-cells`, so the OPP core's `clk_get()` defers forever
  ([`ops/dvfs-validation-ladder.md`](ops/dvfs-validation-ladder.md)). The built-in ladder bypasses both.
  The `full` DTB (OPP-in-DT) has never booted — a separate, open experiment; cpufreq does not
  depend on it. Read live state with `ls /sys/devices/system/cpu/cpufreq/`,
  `cat .../scaling_cur_freq`, and `cat /sys/kernel/msr1_perf/dom*/freq_hz`
  ([`docs/platform/dvfs-pm-config.md`](docs/platform/dvfs-pm-config.md)).
- **CPU cache topology (hardware `CLIDR` wins over the firmware PPTT):** per core L1i+L1d
  (big 64 KiB, little 32 KiB) + **private L2 on the 8 A720 big cores only** — the A520 quad has
  **no L2** (`CLIDR` levels=2) and reaches the shared L3 directly, so the production tree's size-0
  "little L2" nodes are fabricated PPTT artefacts; **one 12 MiB L3 shared by all 12 cores**
(share=[0-11]) directly, so the vendor tree's size-0 "little L2" nodes are fabricated PPTT
  artefacts; the private big L2 is **512 KiB / 8-way / 1024 sets** (`CCSIDR` `0x3ff`/`0x3a`), which
  `lscpu -C` and the `msr1_clidr` sweep both confirm - nothing here is open on cache geometry.
  `lscpu` numbers levels along each CPU's own chain, so the shared L3 appears as `index2` on the
  little quad and `index3` on the big cores; the tree declares one L3 and `cpu-cache.md` sec.2
  covers the representation. PPTT-faithful blob `msr1-c5-pptt12`
  ([`dtb/msr1-c5.dts`](dtb/msr1-c5.dts)) is the SAFE rollback; hardware-true trees
  ([`dtb/msr1-c7.dts`](dtb/msr1-c7.dts) and its successors) are what the box runs.
  Live read (with the booted `msr1-dtb-id`): `cat /sys/devices/system/cpu/cpu*/cache/index*/{level,size,shared_cpu_list}`.
  Live read (with the booted `msr1-dtb-id`): `cat /sys/devices/system/cpu/cpu*/cache/index*/{level,size,shared_cpu_list}`.
- **V100 / GV100:** on the bus and **driver-blocked, not seating-blocked** — `lspci -d 10de:` shows it with
  32 GiB BAR1 and `nvidia` bound, but RM refuses init, so `nvidia-smi` finds no device. Replacement driver
  (`nvidia_rs.ko`) is its own workstream: [`docs/v100/`](docs/v100), `FACTS.md` §8.
- Verify live state with probes (`lsmod`, `lspci -nn`, `lspci -d 10de:`, `cat /proc/cmdline`, `dmidecode -t 17`,
  `ls /sys/class/drm/card*-*/status`, `grep dficlk /sys/kernel/debug/clk/clk_summary`), not this list.

## Where to look

| You want | Go to |
|---|---|
| Every consolidated fact, evidence-classed | [`FACTS.md`](FACTS.md) |
| Which upstream sources this repo is built against, and how far behind | [`sources.md`](sources.md) |
| Platform RE — boot, firmware, PCIe, thermal, display, iGPU, sockets | [`docs/platform/`](docs/platform) · [`firmware/`](firmware) · [`docs/pcie/`](docs/pcie) |
| Tesla V100 / GV100 RE (**blocked pending PCIe bifurcation**) | [`docs/v100/`](docs/v100) · [`ops/nvdriver-msr1/`](ops/nvdriver-msr1) |
| llama.cpp engine work — bench records, fork patch series, model tooling | **outside this repo**: `C:\Projects\llama\` (`docs\` · `patches\` · `bench\`) |
| Flashing / firmware events | [`firmware/FLASH-HISTORY.md`](firmware/FLASH-HISTORY.md) ★ |
| Closed-driver analysis corpus (V100) | [`ops/nvdriver-msr1/`](ops/nvdriver-msr1) |
| Kernel drivers and module notes authored here | [`drivers/`](drivers) (`msr1-scmi-probe`, `msr1-scmi-cpufreq`, `msr1-pm-fan`) |
| Kernel patch series kept for this board (SCMI / CPU-perf fwnode) | [`patches/`](patches) (`msr1/dvfs`) — the llama.cpp series are at `C:\Projects\llama\patches\` |
| Durable tooling — decoders, flash map, link check, PMCF diff | [`tools/`](tools) |
| On-machine operations helper (bootguard) | [`ops/bootguard/`](ops/bootguard) |
| PCIe AER/port driver port material + 6.6 reference copies | [`ops/aer-port/`](ops/aer-port) — analysis lives in [`docs/pcie/`](docs/pcie) |
| Raw proof / captures | [`evidence/`](evidence) |

## Local corpora — gitignored, and therefore invisible to `git status`

These directories sit beside the repo on the workstation and hold the evidence base. `.gitignore`
excludes them, so they never appear in a diff and are easy to lose track of; several are multi-GB and
must not be re-fetched.

| Path | What it holds | How to check |
|---|---|---|
| `ref/` | Vendor drops, their extracts, **and** the CIX source corpus (only `README.md` tracked): `2025-11-15-PowerSAVE/`, `20250312-ARM-SystemReady/`, `20260419-UpdateNPUSupport/`, the factory image zip + `MS-R1-2025101202-0003301.7z`, `acpi/` (dumped AML — **factory generation**, see the note under this table), `dtbs/` (the 26 stock DTBs incl. `all_dtbs_dump.txt`), `cix-src/` (common config, incl. the published OPP ladder), `cix_proprietary__cix_firmware/` (PM firmware + release notes), `q3-research/edk2-cix-sky1/` (UEFI, 9,846 files — `edk2-platforms/Platform/CIX/Sky1/Drivers/AcpiSocTables/*.asl` are the firmware side of the GPU thermal-zone and SCMI-mailbox contracts; also the **MGP1WSB = MS-R1** board `pm_config`), `vendor-kernel/` (mirrored `cix_sysctl` driver), `firmware-builds/`, `MS-R1-Docs/` (Minisforum docs drop), audit notes | [`ref/README.md`](ref/README.md) |
| `ops/nvdriver-msr1/` | nvdriver clone on `msr1-acr-optional` + its bundle; the V100 driver corpus | `git -C ops/nvdriver-msr1/nvdriver log --oneline -1` |
| `ops/v100-research/` | Loose V100 material: EDK2 `PciBus.c/.h`, upstream `PciOptionRomSupport.c`, 7820 fix notes | `Get-ChildItem ops/v100-research` |
| `temp/` | **Scratch only** — extractions and local generator builds. Not durable, not evidence | `Get-ChildItem temp` |

**Which AML generation `ref/acpi/` holds changes what its line numbers mean.** It is the **factory**
tables: four thermal zones (`TZB0`/`TZB1`/`TZM0`/`TZM1`, `dsdt.dsl:1791-1965`), no `TZGT`, and the GPU
`_DSD` says `"thermal-zone" = ""` (`:12232`) — which is why a factory boot logs the benign
`No thermal zone specified … 55000`. The Q3-generation tables are the binary capture
[`evidence/acpi-tables-20261224.tgz`](evidence/acpi-tables-20261224.tgz), whose DSDT *does* carry `TZGT`.
The five-zone DSDT line numbers cited in
[`docs/platform/mali-kbase.md`](docs/platform/mali-kbase.md) §2.1 come from a disassembly that is in
neither of these places, so do not go looking for them in `ref/`. State the generation whenever you cite
a table — same discipline as boot mode, [`docs/platform/dmesg-triage.md`](docs/platform/dmesg-triage.md) C0.

## Standing rules

1. **Read [`firmware/FLASH-HISTORY.md`](firmware/FLASH-HISTORY.md) before touching firmware.** Reflashing
   is not routine; R1 has needed manual recovery more than once.
2. **Benchmarks are MiniCPM5-1B only** — Qwen4/35B is withdrawn
   ([`bench/README.md`](bench/README.md)).
3. **V100/bifurcation work is open, not dead** — do not retire it; the PCIe side is measured good and
   what remains is the proprietary driver's host init. Read the state with
   `nvidia-smi -L`; the card enumerates as `GV100GL [Tesla PG500-216]`, trains an x4 link on
   either splitter half with AER clear, and firmware allocates its 32 GiB BAR1.
4. **No firewall here is intentional** — leave the factory `ACCEPT` posture alone.
5. Document current state in place; git history is the archive. Don't append change-records.
6. **Nothing under `temp/` is evidence.** Promote anything worth citing into `firmware/`, `evidence/`,
   `patches/` or `docs/` — and say how it was produced — before referencing it.
7. `sources.md` is the only place that tracks how stale our third-party trees are. Read it before
   building against `nvdriver` or any vendored upstream.
8. **NORMAL (boot slot 0) is the frozen known-good.** DTB iteration writes only
   `SKY1-MSR1-TEST.DTB` via `/usr/src/msr1/tools/msr1-dt-deploy.py`; PROD/SAFE/`GRUB.CFG` change only by
   manual operator edit inside an ESP maintenance window. Rules: [`docs/platform/boot-chain.md`](docs/platform/boot-chain.md).

---
Keep it short — detail belongs in the doc that owns the subject.
