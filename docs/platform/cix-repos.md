# CIX upstream source inventory (github.com/orgs/cixtech)

Recorded from the live org listing over HTTPS via Browser MCP on **2026-12-22** (`/orgs/cixtech/repositories`,
74 public repos; the table below is the subset this project uses, in the order the org lists them).
Re-list with `gh api orgs/cixtech/repos?per_page=100` or the browser page — do not trust this as current,
it is a pointer set, not a state record.

## Why this list matters

Minisforum has discontinued the MS-R1 and the vendor product tree is frozen, but CIX keeps shipping fixes
in its own trees. Where a defect has a CIX fix, the job is to integrate the CIX fix here, not to engineer a
permanent workaround around a vendor that is no longer shipping (see [FACTS.md](../../FACTS.md) SS1).

## The trees that matter for MS-R1

| Repo | Default branch | Last push | What it is / why we care |
|---|---|---|---|
| [`cixtech/bios`](https://github.com/cixtech/bios) | `cix_p1_dev` | 2026-11-17 | **The firmware source of record.** EDK2 platform code for Sky1 boards: `Platform/CIX/Sky1/MGP1WSB/` is the **MS-R1** board (codename MGP1WSB — the same string in `cix_flash_all2_MGP1WSB_<date>.bin`), `Alcor/`, `OPI6/` are sibling boards. Contains the ACPI tables (`ACPI/AcpiPlatfomTables/*.asl`), the PM firmware config (`pm_config/user_config.h` → OPP ladder + **fan RPM tables**), and the setup drivers. Local copy: `ref/q3-research/edk2-cix-sky1/`. |
| [`cixtech/cix_package-tool`](https://github.com/cixtech/cix_package-tool) | `cix_p1_community_dev` | 2026-02-02 | **PackageTool**: builds/repacks the firmware image from `pm_config` (the copy vendored inside the BIOS tree lives at `edk2-non-osi/Platform/CIX/Sky1/PackageTool/`). This is the supported route for changing the PM firmware config — i.e. the fan tables — without touching the ABL/UEFI build. The PM config is produced by a **host-built generator in the board tree**: `pm_config/Makefile` runs `gcc -Wall -Wno-overflow csupm_bin_config.c` and then executes it to emit `csu_pm_config.bin`; build and run the **MS-R1/MGP1WSB** copy, because the per-board `pm_export_config.h`/`csupm_bin_config.c` differ (MGP1WSB `pm_export_config.h` = 6760 B vs Orion O6 = 6277 B). |
| [`cixtech/edk2-platforms`](https://github.com/cixtech/edk2-platforms) | `cix_p1_community_dev` | 2026-03-13 | Sky1 platform drivers/ACPI upstream of the release drop. |
| [`cixtech/edk2`](https://github.com/cixtech/edk2), [`edk2-non-osi`](https://github.com/cixtech/edk2-non-osi) | `cix_p1_community_dev` | 2026-01-26 / 2026-03-13 | Cix forks of the EDK2 core + non-osi blobs (incl. `PackageTool`). |
| [`cixtech/cix_opensource__release__edk2`](https://github.com/cixtech/cix_opensource__release__edk2) (+`__edk2-non-osi`, `__edk2-platforms`) | `cix_p1_dev` | 2026-06-30 / 2026-08-24 | The **release** snapshots the product images were actually built from — diff these against `cix_p1_community_dev` to find what shipped vs what is still only in dev. |
| [`cixtech/linux-mainline`](https://github.com/cixtech/linux-mainline) | `master` | **2026-12-19** | CIX's mainline-tracking kernel. The freshest thing in the org — check here first for a fix that post-dates the product. |
| [`cixtech/cix-linux-main`](https://github.com/cixtech/cix-linux-main) | `main` | 2026-12-11 | CIX's working kernel tree (`patches-6.18` = **105** patches the product never took — 94 numbered `<1000` + 8 `1xxx` + 3 `2xxx`, measured 2026-12-25; FACTS §1). |
| [`cixtech/cix_opensource__linux`](https://github.com/cixtech/cix_opensource__linux) | `cix_p1_k6.6_master` | 2026-10-09 | The **6.6 vendor BSP kernel** — the tree the running `6.6.10-cix-build-generic` comes from. Source of `drivers/soc/cix/acpi/cix-fan-mode.c` (the ACPI-only fan driver: no OF match table, so no `/sys/cix_fan` under a Device-Tree boot). |
| [`cixtech/linux_repo__cix_debian12`](https://github.com/cixtech/linux_repo__cix_debian12), [`linux_repo__cix_build_scripts`](https://github.com/cixtech/linux_repo__cix_build_scripts), [`linux_repo__cix_os_src`](https://github.com/cixtech/linux_repo__cix_os_src) | `cix_p1_k6.6_master` | 2026-08-24 | Debian 12 rootfs/kernel packaging + the build scripts that produce the vendor image (kernel config lives here). |
| [`cixtech/cix_proprietary__cix_firmware`](https://github.com/cixtech/cix_proprietary__cix_firmware) | `cix_p1_K6.6_2025Q3_dev` | 2026-05-12 | `cix_tools` (`cix_mkimage_rsa`, flash/pack tools) used by the vendor update path. Local copy: `ref/cix_proprietary__cix_firmware/`. |
| [`cixtech/cix_proprietary__cix_proprietary`](https://github.com/cixtech/cix_proprietary__cix_proprietary), [`tools__cix_binary`](https://github.com/cixtech/tools__cix_binary) | `cix_p1_k6.6_master` | 2026-08-24 | Binary-only vendor pieces (the `/usr/share/cix/**` userspace stack on the board). |
| [`cixtech/cix_opensource__gpu_kernel`](https://github.com/cixtech/cix_opensource__gpu_kernel) | `cix_p1_k6.6_master` | 2026-08-24 | **`mali_kbase` + the Sky1 power-model source** (`enable_sky1_power_model`, the `tzgt` IPA path) — the defect behind the boot-loop in [mali-kbase.md](mali-kbase.md). Read the by-name thermal-zone lookup here. |
| [`cixtech/cix_opensource__npu_driver`](https://github.com/cixtech/cix_opensource__npu_driver), [`cix_opensource__vpu_driver`](https://github.com/cixtech/cix_opensource__vpu_driver) | `cix_p1_k6.6_master` | 2026-08-24 | `aipu` / `amvx` — the NPU + VPU kernel drivers on the board. |
| [`cixtech/cix-developer-docs`](https://github.com/cixtech/cix-developer-docs) | `main` | 2026-04-09 | Vendor developer documentation (GPIO/pinmux, board manuals). |
| [`cixtech/cix_opensource__toolchain__gcc`](https://github.com/cixtech/cix_opensource__toolchain__gcc) | `arm-10.2-2020.11-…` | 2026-05-11 | The cross toolchain the firmware/PM payloads are built with. |
| [`cixtech/mesa`](https://github.com/cixtech/mesa), [`xserver`](https://github.com/cixtech/xserver), [`cix_vaapi`](https://github.com/cixtech/cix_vaapi), [`cix_libva`](https://github.com/cixtech/cix_libva), [`vulkan-wsi-layer`](https://github.com/cixtech/vulkan-wsi-layer), [`cix_ffmpeg`](https://github.com/cixtech/cix_ffmpeg)/[`cix_gstreamer`](https://github.com/cixtech/cix_gstreamer)/[`ext`](https://github.com/cixtech/ext) | various | 2026 | GPU/multimedia userspace (relevant to the Mali/OpenCL/Vulkan picture, [opencl-mali-on-the-r1.md](opencl-mali-on-the-r1.md)). |
| [`cixtech/cix_p1_ubuntu_adaption_debs`](https://github.com/cixtech/cix_p1_ubuntu_adaption_debs) | `cix_k6.6_25q4_ubuntu_dev` | 2025-12-30 | Ubuntu adaptation debs — packaging reference when Debian 12 packaging drifts. |
| [`cixtech/ai_model_hub`](https://github.com/cixtech/ai_model_hub) | `main` | 2025-09-01 | Vendor model zoo for the AIPU (`noe_llm` / `libnoe.so` demos on the board). |

Not used by this project: the `android_repo__*` / `cix_opensource__*_hal` Android 16 set, the robotics set
(`cix_robotics_sdk`, `cix-autonombot`, `cix-panda-vision-grasp`, `cix-vla-app`, `ethercat`), and
`cix-manifest` / `android-manifest` (repo manifests).

## Fan control: which source is authoritative (this is the "fix it properly" pointer)

The CPU fan on MS-R1 is **not** a Linux-managed PWM. The chain, with the exact files:

1. **Curve (the real knob)** — `edk2-project/Platform/CIX/Sky1/MGP1WSB/pm_config/user_config.h`,
   `fan_config[MAX_FAN_NUM]`: `[0]` CPU fan (`fan_id=2`, PWM 5 kHz, tach polarity 2, closed-loop RPM),
   `[1]` PCIe fan (`fan_id=1`, `sensor_id=13`), `[2]` SSD fan (`fan_id=0`, `sensor_id=14`). Each has three
   tables indexed by `FAN_MODE_NORMAL` / `FAN_MODE_PERFORMANCE` / `FAN_MODE_QUIET`, entries of
   `{target_rpm, temp_increase_threshold, temp_decrease_threshold}`. **The ramp lives here, in PM firmware,
   not in any OS policy daemon.**
2. **Structure/limits** — same dir, `pm_export_config.h` (`fan_mode_t`, `pm_config_fan_t`, `MAX_FAN_NUM`) and
   `csupm_bin_config.c` (`check_fan_table()` — validates and serialises the tables into the PM blob; it is
   the contract a hand-edited table has to satisfy).
3. **Mode selection at boot** — `Drivers/SetupManagerDxe/` + `gCixPlatformTokenSpaceGuid.PcdEcDefaultFanMode`,
   consumed in `Library/PlatformEnvHookLib/PlatformEnvHookLib.c`:
   `ConfigData->PlatConfig->EcFanMode → Params.ThermalAutoFanCtl.FanAutoFlg`
   (`EC_FAN_MODE_AUTO` / `EC_FAN_MODE_PERF`, and `EC_FAN_MODE_MUTE` on Radxa boards). This is the setup-menu
   "fan mode" and it is programmed by firmware at boot — no OS involvement.
4. **Runtime mode change (ACPI boot only)** — `ACPI/AcpiPlatfomTables/HardwareMonitor.asl`: device `HWMN`
   (`\_HID "CIXHA024"`) with `SFAT`/`SFMT`/`SFPF` → `\_SB.SPFA/SPFM/SPFP` (the EC branch is commented out,
   so the CPU fan goes to **PM**, not the EC). Kernel-side this is
   `drivers/soc/cix/acpi/cix-fan-mode.c` in [`cix_opensource__linux`](https://github.com/cixtech/cix_opensource__linux),
   which binds on the ACPI HID only → under a Device-Tree boot (`acpi=off`, the live MS-R1 default) it never
   probes and `/sys/cix_fan` **does not exist**. The DT-boot fan surface is the other vendor driver:
   `drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c` (`compatible = "cix,pm-fan-mode"`, node `cix-pm-fan@6590000`,
   the same PM-mailbox framing the driver header documents as matching `SFMD`: attr `0xc7f`, msg `0x802`,
   mode payload) exposes `/sys/cix_scmi_fan/{mode,available_mode}` — mode-set only (no PM get-command, no
   PWM, no tach), Kconfig `bool`-only, deployed on this board as an out-of-tree module. It hardcodes
   `fan_id=0` in the message while `fan_config` names PWM+tach channels 0/1/2 per fan (SSD = 0); whether
   the message's fan_id selects a channel or is ignored is unresolved.

Practical consequence: to change how this box cools, change (1) the PM `rpm_table`s and rebuild the PM payload
with [`cix_package-tool`](https://github.com/cixtech/cix_package-tool), or set (3) the boot fan mode in firmware
setup. Do not write an OS polling loop to emulate a curve the PM firmware already owns.
