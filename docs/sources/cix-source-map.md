# CIX / MS-R1 source map — where every driver, DTB and firmware source actually lives

Authoritative index. **Nothing on this list needs to be searched for again**: each entry gives the exact
fetch command, the exact local path it lands at, and the files inside it that matter for the work in
[this repo](../../README.md). Probed/verified 2026-12-22.

Naming: the machine is **R1** (Minisforum MS-R1, CIX P1 / CP8180, aarch64). X1 is the Windows workstation
this repo lives on.

---

## 1. The GitHub organisation: `cixtech` (74 public repositories)

Read with a browser (not guessed): <https://github.com/orgs/cixtech/repositories> — `74 repositories`,
3 pages. The whole org is mirrored into the table below; only the rows marked **●** carry anything this
project uses. Everything else is Android/AOSP mirrors (`android_repo__*`), robotics demos, or media
stacks (ffmpeg/gstreamer/nnstreamer/VAAPI) irrelevant to the platform work.

| ● | repo | what it actually is | verified facts |
|---|---|---|---|
| ● | [`cixtech/cix_opensource__linux`](https://github.com/cixtech/cix_opensource__linux) | **the vendor kernel source** for CIX P1: full Linux tree, `TARGET_SOC_PLATFORM := sky1`, `VERSION=6 PATCHLEVEL=6 SUBLEVEL=89`. Branch `cix_p1_k6.6_master` (tip `9c2c8c53a`, commit date **2026-08-19 16:47 +0800** measured with `git log -1 --format=%ci` on the R1 clone - an earlier revision of this table said 2026-07-29, which was wrong), 7 branches (`…_xenomai3`, `…_xenomai4`, `cix_p1_A16_K6.6_2025Q3_dev`), 3 tags. | cloned on R1 → **`/usr/src/linux-cix-6.6`** (moved out of `/root` 2026-12-25; 1.8 GiB, 82 545 files). **REFERENCE ONLY - never a module build root:** its `include/config/kernel.release` is `6.6.89-cix-build+` and the running kernel's stamp object `3ff3050a104b` is absent from the tree, so anything compiled here gets a `6.6.89` vermagic the live 6.6.10 kernel refuses. The only valid build root for the running kernel is `/lib/modules/$(uname -r)/build` = `/usr/src/linux-headers-6.6.10-cix-build-generic` (it owns `Module.symvers`); the 6.18 root is `/usr/src/linux-6.18.71`. The `ref/vendor-kernel/` mirror is md5-identical to this 6.6.89 tree (`sky1.dtsi effba6f9…`, `perf.c 3eb4c6c4…`, `cix_sysctl_drv.c a886927b…`), so it is **not** a 6.6.10 capture - the 6.6.10 source is not published. Contains `arch/arm64/boot/dts/cix/` (the DTB sources — **no MS-R1 board tree exists**, grep msr1/minisforum/mgp: empty; cache wiring lives only in `sky1.dtsi` and no board dts overrides it), `drivers/cpufreq/cix-cpufreq-dt.c`, `drivers/soc/cix/{sched,cix_sysctl,acpi}`, `drivers/firmware/arm_scmi/`, `arch/arm64/configs/cix.config`. |
| ● | [`cixtech/cix-linux-main`](https://github.com/cixtech/cix-linux-main) | **patch sets for mainline Linux**, not a kernel. Dirs `patches-6.18`, `patches-7.0`, `patches-7.3` + `config/config-*.defconfig`. README: *"Device Manager → O/S Hardware Description Selection has to be set to ACPI"*, Orion O6 tested with edk2 `1.1.0-2`, "Firmware from other vendors based on 2025Q3 SDK release should also work", GPU = **panthor** (upstream linux-firmware ≥ 20250808, mesa ≥ 25.1), VPU + NPU = "Supported via external DKMS", DSP = `dsp_fw.bin`. | This is the only route to a *mainline* OS on Sky1, and it is **ACPI-only**. Our production boot is DT (`acpi=off`) because of the NIC fix — see §4. |
| ● | [`cixtech/bios`](https://github.com/cixtech/bios) | vendor **UEFI/EDK2** tree (MGP1WSB / Sky1). Mirrored locally (see §3). | Source of the ACPI tables (DSDT/`HardwareMonitor.asl`), the PM config headers, and the FlashUpdate app. |
| ● | [`cixtech/edk2`](https://github.com/cixtech/edk2) · [`edk2-platforms`](https://github.com/cixtech/edk2-platforms) · [`edk2-non-osi`](https://github.com/cixtech/edk2-non-osi) | the three EDK2 repos the BIOS build consumes (`edk2-platforms`/`edk2-non-osi` carry topic `bios`). | pulled in by the §3 clone. |
| ● | [`cixtech/cix_proprietary__cix_firmware`](https://github.com/cixtech/cix_proprietary__cix_firmware) | firmware blobs for the SDK: `common/brom/brom.{bin,elf,hex,md5}`, and the rest of the prebuilt chain. Branch `cix_p1_K6.6_2025Q3_dev`. | inventoried file-by-file into [`../../ref/cix-repo-inventory.tsv`](../../ref/cix-repo-inventory.tsv) (1 327 rows: repo / branch / type / size / path). |
| ● | [`cixtech/cix_opensource__npu_driver`](https://github.com/cixtech/cix_opensource__npu_driver) | **NPU kernel driver** = the Arm China AIPU driver (`armchina-npu`), i.e. `/dev/aipu`. | Matches the on-machine copy `/usr/src/aipu-6.0.1/armchina-npu/` (see §2). |
| ● | [`cixtech/cix_opensource__vpu_driver`](https://github.com/cixtech/cix_opensource__vpu_driver) | **VPU kernel driver** (`amvx`, `/dev/amvx*`). | loaded on R1 (`lsmod | grep amvx`). |
| ● | [`cixtech/cix_opensource__gpu_kernel`](https://github.com/cixtech/cix_opensource__gpu_kernel) | **Mali GPU kernel driver** (`mali_kbase`) for the 6.6 BSP line. | the module whose thermal interaction is documented in [`../platform/cooling.md`](../platform/cooling.md). |
| ● | [`cixtech/cix_opensource__isp_driver`](https://github.com/cixtech/cix_opensource__isp_driver) | ISP/CSI driver. | not used here. |
| ● | [`cixtech/mesa`](https://github.com/cixtech/mesa) · [`xserver`](https://github.com/cixtech/xserver) · [`vulkan-wsi-layer`](https://github.com/cixtech/vulkan-wsi-layer) | display stack for the BSP. | not used here. |
| ● | [`cixtech/cix_package-tool`](https://github.com/cixtech/cix_package-tool) | topic `bios`; the tool that assembles the `.bin` firmware images. | relevant to [`../../firmware/FLASH-SPEC.md`](../../firmware/FLASH-SPEC.md). |
| ● | [`cixtech/cix-developer-docs`](https://github.com/cixtech/cix-developer-docs) | docs only. | unread — see §6. |
| ● | [`cixtech/ai_model_hub`](https://github.com/cixtech/ai_model_hub) · [`cix_p1_ubuntu_adaption_debs`](https://github.com/cixtech/cix_p1_ubuntu_adaption_debs) | AIPU model zoo / Ubuntu adaptation debs. | unread — see §6. |
| ● | [`cixtech/cix_opensource__thermal_hal`](https://github.com/cixtech/cix_opensource__thermal_hal) · [`…__power_hal`](https://github.com/cixtech/cix_opensource__power_hal) | **Android HALs** for thermal/power. Worth one read: they encode the intended fan/thermal policy in userspace. | unread — see §6. |
| ● | [`cixtech/cix_opensource__toolchain__gcc`](https://github.com/cixtech/cix_opensource__toolchain__gcc) | BSP GCC. Not needed: the machine's own GCC 12 builds everything here. |
| | `cixtech/linux-mainline` | a fork of `torvalds/linux` (upstream mirror, no CIX commits of interest). |
| | `cixtech/linux_repo__cix_os_src` | **only `irqbalance/`** — checked; the name is misleading, there is no OS source in it. |
| | `cixtech/linux_repo__cix_debian12` · `linux_repo__cix_build_scripts` | Debian 12 packaging + build scripts for the BSP image. |
| | `cixtech/cix-manifest` · `ext` · `android-manifest` · `android_repo__*` (20) · `cix_robotics_sdk` · `cix-autonombot` · `cix-panda-vision-grasp` · `cix-vla-app` · `ethercat` · `cix_opensource__{wlan__rtl_wlan_driver,gralloc,uvc_gadget,usb_hal,tv_input_hal,tee_sdk,iio_sensor,cix_hdcp2,audio,cix_unit_test,cix_nnstreamer,cix_media_engine,cix_libva,cix_gstreamer,cix_ffmpeg,gstreamer-cix,ffmpeg-cix,chromium-cix,release__edk2,release__edk2-platforms,release__edk2-non-osi}` · `tools__cix_binary` | irrelevant to this project (robotics, Android, media, misc HALs). Listed so nobody re-enumerates the org. |

Fetch (once, on R1 — already done):

```sh
mkdir -p /root/src && cd /root/src
git clone --depth 1 --single-branch -b cix_p1_k6.6_master \
    https://github.com/cixtech/cix_opensource__linux.git linux-cix-6.6
```

A `--depth 1` clone answers *what the tree contains today*; it cannot answer *who wrote a given file and
when* (every path reports the tip commit). If provenance ever matters, `git fetch --unshallow
--filter=blob:none` first. Do not state authorship from a shallow clone.

---

## 2. Sources already installed on R1 (no download, no WAN)

| path on R1 | what it is | used for |
|---|---|---|
| `/usr/src/linux-cix-6.6/` | vendor kernel 6.6.89 (§1) | DTB authoring, `cix.config`, cpufreq/thermal/sched drivers |
| `/usr/src/linux-headers-6.6.10-cix-build-generic/` | **build dir of the running kernel** (`Makefile`, `Module.symvers`, `scripts/`, `include/`) | out-of-tree modules against the live kernel |
| `/usr/src/aipu-6.0.1/armchina-npu/` | NPU driver source matching the loaded `aipu` module (`aipu_job_manager.c`, `aipu_mm.c`, `zhouyi/v1..v3_2.c` = the AIPU generations) | NPU work |
| `/usr/src/aipu-5.11.0/` | older NPU driver copy | history only |
| `/usr/src/npu-upstream/driver/armchina-npu/` | git clone of `cix_opensource__npu_driver` | NPU upstream diff |
| `/opt/cix/` | vendor userspace: `libnoe.so`, `libaipudrv.so`, `noe_llm`, `aipu_llm_test`, `sd_demo`, `cixgpu-pro`, `cixgpu-compat` | NPU/GPU userspace |
| `/usr/share/cix/bin/` | vendor perf tooling (`perf` with the CIX PMU events) | measured clocks |
| `/mnt/esp/` (`/dev/nvme0n1p1`) | the ESP: 28 `SKY1-*.DTB` blobs, `IMAGE`, `GRUB/GRUB.CFG`, `initrd.img-6.6.10-cix-build-generic`, `post6400.bin`, `tq3.bin` | DTB deployment |

The running kernel is **6.6.10-cix-build-generic** (built 2026-04-29); the published vendor tree is
**6.6.89**. They are the same 6.6.y BSP line, not the same commit: the vendor `.config` symbols differ
from the shipped one (see §5).

---

## 3. Firmware / UEFI source (local, already extracted)

`ref/q3-research/edk2-cix-sky1/` holds the Q3-era EDK2 tree (BIOS + `edk2-platforms` +
`edk2-project`), the authority for ACPI tables, PM config and the flash layout:

| path (under that tree) | matters because |
|---|---|
| `edk2-project/Platform/CIX/Sky1/MGP1WSB/ACPI/AcpiPlatfomTables/HardwareMonitor.asl` | **the fan mode interface.** `Device(HWMN)` `_HID "CIXHA024"`, methods `SFAT`→`\_SB.SPFA()`, `SFMT`→`\_SB.SPFM()`, `SFPF`→`\_SB.SPFP()`, each `Serialized`. The EC alternatives (`\_SB.EC0.SFAT()` etc.) are **commented out** — on this platform fan mode goes to the **PM**, not the EC. |
| `…/MGP1WSB/pm_config/pm_export_config.h` | the PM config ABI: `pm_export_config_t` = PMIC + PVT weights (13 named sensors) + **`pm_config_opp_t opp_config`** (13 domains × 13 `dvfs_opp_t {level,voltage,frequency,power}`) + **`pm_config_fan_t fan_config[3]`** (per-mode RPM tables, `FAN_MODE_NORMAL/PERFORMANCE/QUIET`, `pwm_freq`, `fan_polarity`, `sensor_id`) + `spt_config` (skin-power throttling) + `gpio_config` (`PM_GPIO_FUNC_EC` = "handshake with EC to switch fan mode"). Signature `'PMCF'`, version 3.1. |
| `…/MGP1WSB/pm_config/csupm_bin_config.c` | the board's own PM config values. |
| `…/MGP1WSB/{MGP1WSB.dsc,BoardInfo.c,GPIO_Tb.c,FlashEnvParsing.c,PlatformEnvHookLib/}` | build + board wiring (see the analysis in [`../../firmware/FLASH-HISTORY.md`](../../firmware/FLASH-HISTORY.md)). |
| `…/Sky1/Application/FlashUpdate/` | the in-firmware flash app (`FlashUpdate.c`, `differences.md`, `README.md`) — what the on-screen "please wait" path really does. |
| `…/Sky1/Drivers/Realtek/RTS5.exe` | Realtek RTS5453 hub firmware tool (`…/Drivers/Radicssion/Radicssion.c` too). |
| `…/Sky1/Drivers/DtbUpdateDxeSi/` | The only firmware driver that opens an ESP `SKY1-*.DTB` **read-write** and rewrites it at ReadyToBoot. Enabled in every other Sky1 build (Alcor, Edge, Merak, OPI6, OPI6Plus, Radxa O6/O6N); **`#INF`-commented-out only in `MGP1WSB.fdf`** — no firmware volume on this board ships a DTB-touching driver (zero enabled INFs mention Dtb/Fdt/DeviceTree/BootLinux). Residual `PcdSiliconDtbUpdateFileName\|L"SKY1-EVB.DTB"` records the intended blob lineage: this board's DTB is EVB-derived. |
| `…/MGP1WSB/PlatformSmbios/SmbiosType1.c` | Board identity, proven not assumed: SKU `MGP1WSB`, Family `MINISFORUM`; Type2 maker `Meigao Innovation Technology (Shenzhen)` — MGP1WSB **is** the MS-R1 firmware build. |

[`ref/cix-src/`](../../ref/cix-src/) holds the extracted `common/cix_config` pieces —
most importantly
[`common_cix_config_common_pm_config_opp_config_custom.h`](../../ref/cix-src/common_cix_config_common_pm_config_opp_config_custom.h),
the **per-domain OPP ladder CIX ships** (see §5 — read the `PM_OPP_TABLE_CONFIG` caveat).

[`ref/firmware-hashes.tsv`](../../ref/firmware-hashes.tsv),
[`ref/firmware-vendor-analysis.md`](../../ref/firmware-vendor-analysis.md) and
[`ref/dtbs/`](../../ref/dtbs/) (all 27 stock `SKY1-*.DTB` + a decoded dump) are the firmware/DTB
reference set. `ref/20250312-ARM-SystemReady`, `ref/20260419-UpdateNPUSupport`, `ref/2025-11-15-PowerSAVE`
are Minisforum `.7z` update packages; `ref/acpi/` holds extracted ACPI tables.

---

## 4. The device tree: what is actually loaded, and what is missing

Live tree (decompiled 2026-12-22 from the ESP blob R1 boots, `/mnt/esp/SKY1-EVB-NICFIX.DTB` →
`/root/dtb/live.dts`, 5 731 lines):

| fact | value |
|---|---|
| `compatible` | `cix,sky1` |
| `firmware/scmi` | `arm,scmi`, `status = "okay"`, `mboxes = <&mbox_ap2pm 8> <&mbox_pm2ap 8>`, `shmem = <0xcf 0xd0>` |
| `firmware/scmi/protocol@13` | SCMI **PERFORMANCE**, `phandle = <0x0e>`, `#clock-cells = <1>`, `#power-domain-cells = <1>`, `status = "okay"` |
| `protocol@14` / `@15` / `@81` | SCMI CLOCK / SENSOR / vendor `0x81` (PM exception) |
| `cpus/cpu@0` … `cpu@b` | `clocks = <0x0e N>` with **N ∈ {2,3,4,5,6}** — the CPUs are already wired to five SCMI perf domains, and each CPU node has `#cooling-cells = <2>` |
| `operating-points-v2` | **absent — zero occurrences in the whole live tree** |
| `cix,pm-fan-mode` | **absent from the shipped blob** (it exists in the vendor 6.6.89 `sky1.dtsi`, `status = "disabled"`) |

Two consequences, both mechanical rather than speculative:

* `arm_scmi_perf-domain` **is** built into the running kernel (`scmi_perf_domain_probe`,
  `scmi_perf_fill_custom_report` in `/proc/kallsyms`), and scmi-cpufreq reports
  `registering cpufreq failed, err: -19` because with no OPP table it finds no perf domains to build
  policies from. The device tree is the missing piece, not the firmware.
* The fan driver the vendor ships for DT boots (`cix,pm-fan-mode`) has no node to bind to in the blob we
  boot. Adding the node is the fix; see [`../platform/cooling.md`](../platform/cooling.md).

Authoring rules for this repo: **never patch the stock blob in place.** Work is
`decompile → edit the generated .dts → recompile to a new filename → new GRUB entry`, with the diff
against the stock blob shown before deploy — the procedure and the one property this is derived from
(`wlan-en-supply` removed for NIC #2) are in
[`../platform/ec-supply-chain.md`](../platform/ec-supply-chain.md) §3.

---

## 5. Kernel drivers that matter, by file, with their symbols

All paths relative to `/usr/src/linux-cix-6.6/` (vendor kernel) unless stated.

### CPU frequency / scheduler

| file | what it is |
|---|---|
| `drivers/cpufreq/cix-cpufreq-dt.c` | CIX DT cpufreq driver, `compatible = "cix,cpufreq"`, `postcore_initcall`, builds its freq table from `operating-points-v2` and groups CPUs by a `cix,freq-domain` + `#freq-domain-cells` phandle on each CPU node. **`cix_cpufreq_target_index()` is `return 0;`** — the published driver never programs hardware. It is a skeleton, not a DVFS path. Do not build work on it. |
| `drivers/cpufreq/Kconfig.arm:290` → `ARM_CIX_CPUFREQ` → `obj-$(CONFIG_ARM_CIX_CPUFREQ) += cix-cpufreq-dt.o` | the above. `arch/arm64/configs/cix.config:281` has it **off** too. |
| `drivers/cpufreq/cpufreq-dt.c` + `cpufreq-dt-platdev.c` | the generic path this platform is actually wired for (CPU nodes carry `clocks`, and the SCMI perf-domain driver provides those clocks). `grep -i 'cix\|sky1' drivers/cpufreq/cpufreq-dt-platdev.c` → **no entries**, so instantiation is a real gap to close. |
| `drivers/firmware/arm_scmi/perf.c` | SCMI PERFORMANCE protocol: `scmi_dvfs_device_opps_add`, `scmi_dvfs_transition_latency_get`, `scmi_dvfs_freq_set/get`, `scmi_dvfs_est_power_get` — the functions that turn an OPP table into SCP frequency requests. |
| `drivers/perf/arm_scmi_perf-domain.c` (`CONFIG_ARM_SCMI_PERF_DOMAIN=y`, built in) | exposes SCMI perf domains as clocks/OPP-linked devices; already present in the running kernel. |
| `drivers/cpufreq/scmi-cpufreq.c` | the SCMI cpufreq driver that is failing with `-19` on the live machine. |
| `drivers/soc/cix/sched/{Kconfig,Makefile,core_ctl/}` | `CONFIG_CIX_SCHED` → `cix_core_ctl.o` from `core_ctl/{core_ctl.o,sched_avg.o,core_pause.o}`: **Android-style `core_ctl` — it brings CPU cores online/offline from scheduler task utilisation**, plus a "core pause" driver that forces a CPU idle and resumes it fast. `Kconfig` help text still says "mtk scheduler feature" (this is the Mediatek lineage). `MAX_NR_CPUS` is its own 2–32 symbol. Not enabled in the shipped kernel (`# CONFIG_CIX_SCHED is not set`, `# CONFIG_CIX_CORE_CTL is not set`). |
| `drivers/soc/cix/Kconfig` → `CIX_CPU_INSTPIPE_FRESH` ("fresh instpipe in `sched_clock`") | enabled (`=y`) in the shipped kernel: affects `sched_clock` on these cores. |
| `kernel/sched/` + `CONFIG_SCHED_THERMAL_PRESSURE=y` | thermal pressure is available; it becomes meaningful once CPU cooling devices exist. |

### Fan / thermal

| file | what it is |
|---|---|
| `drivers/soc/cix/cix_sysctl/cix_sysctl_drv.c` | **"CIX PM fan mode sysfs driver — direct AP↔PM IPC (no SCMI common hooks)."** DT-matching (`compatible = "cix,pm-fan-mode"`), `reg = <0x0 0x06590000 0x0 0x84>`, exposes `/sys/.../{mode,available_mode}` with `mute`/`normal`/`performance`, module param `debug`. Wire format from its own header comment: `+0x00 = 0xc7f` (attr), `+0x04` channel status (bit FREE), `+0x14 = 8` (len), `+0x18 = 0x802` (msg hdr), `+0x1c = mode`, `+0x20 = fan_id`, `+0x80` doorbell. It read-back-verifies the frame before ringing the doorbell because the channel is **shared with `ap_to_pm_scmi`**, and restores FREE on abort. There is **no PM "get fan mode"** command: `mode` reports the last value the driver successfully wrote. |
| `drivers/soc/cix/cix_sysctl/Kconfig` | `CIX_SYSCTL` (default n, `depends on ARCH_CIX`) + `CIX_SYSCTL_DRIVER`; `arch/arm64/configs/cix.config:598-599` has **both `=y`** — the vendor builds this; the shipped Debian kernel does not. |
| `drivers/soc/cix/acpi/cix-fan-mode.c` | the **ACPI** twin: creates the `cix_fan` kobject with `mode`/`available_mode`/`pwm`, calling AML `SFMT/SFAT/SFPF` on `\_SB.HWMN`; returns 0 silently when `\_SB.HWMN` is absent, i.e. it is inert under `acpi=off`. This is why `/sys/cix_fan` does not exist on our boot. |
| `drivers/platform/chrome/cix_ec/cix_ec_fan.c` | Chrome-EC fan driver (the dead-on-this-unit EC path). |
| `arch/arm64/boot/dts/cix/sky1.dtsi` | `cix_pm_fan: cix-pm-fan@6590000` (`status="disabled"`); `cix_fan: pwm-fan { compatible = "pwm-fan"; cooling-levels = <0 150 200 255>; #cooling-cells = <2>; pwms = <&cros_ec_pwm 0>; status = "disabled"; }`; `pinctrl_fch_fan0/1/2` = `FAN_OUT0/1/2` on UART1/UART0 pins; `thermal_zones` block from line 4005 with `thermal-sensors = <&scmi_sensor …>` and 60 °C passive / 95 °C hot trips. |
| `drivers/soc/cix/cix-plat.c`, `cix-plat-base.c` | platform glue; contains `sky1_power_wq`, the workqueue `mali_kbase` calls into (see [`../platform/cooling.md`](../platform/cooling.md)). |

### NPU (AIPU)

| path | what it is |
|---|---|
| `cixtech/cix_opensource__npu_driver` → on-machine `/usr/src/aipu-6.0.1/armchina-npu/` | the AIPU kernel driver: `aipu_job_manager.c`, `aipu_mm.c`, `aipu_io.c`, `aipu_tcb.c`, `aipu_irq.h`, `include/armchina_aipu_soc.h`, and `zhouyi/{v1,v2,v3,v3_2}*.c` — one file set per AIPU generation. Kbuild: `armchina-npu/Kconfig`, `default/default.c`. |
| `/usr/src/npu-upstream/` | the same driver as a git clone, for diffing against the installed version. |
| `/opt/cix/` | `libnoe.so`, `libaipudrv.so`, `noe_llm`, `aipu_llm_test` — userspace above `/dev/aipu`. |
| `arch/arm64/boot/dts/cix/sky1-evb-npu-resmem.dts` | the DTB variant that gives the NPU reserved memory. |

### VPU / GPU / misc SoC

| path | what it is |
|---|---|
| `cixtech/cix_opensource__vpu_driver` | `amvx` VPU driver (loaded on R1). |
| `cixtech/cix_opensource__gpu_kernel` | `mali_kbase` for the 6.6 BSP. Mainline path instead is **panthor** (`cix-linux-main`). |
| `drivers/clk/clk-sky1.c`, `drivers/reset/reset-sky1.c`, `drivers/pinctrl/pinctrl-sky1*.c`, `drivers/pci/controller/dwc/pcie-sky1*`, `drivers/mailbox/*cix*`, `drivers/hwspinlock/sky1*`, `drivers/soc/cix/cix_dst/` | the rest of the Sky1 BSP, all `=y` in the shipped kernel. |

---

## 6. Deliberately unread (so it is recorded as unread, not as absent)

`cixtech/cix-developer-docs`, `ai_model_hub`, `cix_p1_ubuntu_adaption_debs`,
`cix_opensource__thermal_hal`, `cix_opensource__power_hal`, `linux_repo__cix_debian12`,
`linux_repo__cix_build_scripts`. The two HALs are the most likely to contain the intended fan/thermal
policy in userspace form; read them before writing any policy of our own. Two of them — `ai_model_hub`
and `cix_p1_ubuntu_adaption_debs`, both **unread** — are the only places in the org an AIPU
compile/link toolchain (`cixbuild`/`aipuold`) or generation-matched operator libraries could plausibly
come from; nothing on this image supplies either, which is why the `QLinearMatMul` device link cannot be
closed board-side ([`../platform/npu-link-analysis.md`](../platform/npu-link-analysis.md) §5–6). Reading
them is a request for the operator, not a board measurement.
