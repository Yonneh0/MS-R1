# MS-R1 FACTS — consolidated factbook (everything verified through 2026-12-22)

This file replaces the scattered progress logs/diaries. Each section is **organized facts**,
each with where the evidence lives. Claims inherited from campaign prose are kept only where
independently anchored (bench run-ids, pstore, dmidecode, git commits, source reads); the
flash-related ones carry evidence classes — see `firmware/FLASH-HISTORY.md` §4 for the
poisoned-claims register.

**State as of 2026-12-22 (after the whole-SPI recovery re-flash).** Firmware per
`dmidecode -s bios-version -s bios-release-date` = **`1.0` / `11/17/2026`**; the live flash carries
**PMCF v3.1 (length 3532)** — Q3 lineage, restored by the 2026-12-22 whole-SPI recovery re-flash after
the PMCF brick (byte-reproducible from the board's own generator; `docs/platform/dvfs-pm-config.md` §4;
method in `firmware/FLASH-HISTORY.md` §6). Q3 is the BAR1-capable image, so the GV100's absence is not
the firmware. **The card is docked and enumerating** — that wording was stale until 2026-12-22 and §8 now
carries the re-measured state (`lspci -d 10de:` → `0001:c1:00.0 GV100GL [Tesla PG500-216]`, BAR1 32 GiB at
`0x1800000000`, `LnkSta` Gen3 **x4**). The 2026-12-19/20 enumeration state was real, it is real again, and the
driver conclusion is unchanged: RM has no platform table for the CIX root complex, so stock NVIDIA cannot
init the adapter (now reproduced on the 575.57.08 branch too — §8). Memory is back on **6400 MT/s**
(the recovery re-flash had reset memconfig to stock 5500; re-applied the same day, §4, `FLASH-HISTORY.md`
E18), not 5500. Mali/GPU availability is
**boot-conditional**: on DT (NORMAL) boots `mali_kbase` loads — `/dev/mali0` and the GPU `devfreq`
cooling device are present (§6); the `module_blacklist=mali_kbase` flag rides only on the ACPI entry
(added after that entry boot-looped), so on an ACPI boot `/dev/mali0` and the cooling device are
absent. Both RTL8127 NICs
enumerate (§1); wired `10.255.0.2` at 2.5 GbE, Wi-Fi `192.168.1.124` static. No host firewall
(factory posture: `-P INPUT ACCEPT`, zero rules, both families). The PRC0 complex is only present
while the dock link trains — absent link ⇒ no `c*` devices at all.

## 0. Writing rules (all docs in this repo)
- Document **current state**. Found a wrong claim? Replace it in place — no "corrected on <date>",
  no strikethroughs, no record of the mistake surviving in the body.
- **Record live board state as the command that produces it, not as a present-tense assertion.**
  Prose like “the module is loaded” is stale at the next reboot: give the read command
  (`lsmod | grep …`, `cat /var/lib/msr1/mali-state`) plus a dated `as of` snapshot, and treat that
  command's output as the only source of truth.
- **No changelogs, no process narrative.** Evidence class plus an artifact pointer is the whole
  justification: `[MEASURED]` (ran it) · `[SOURCE]` (read in code) · `[TRACED]` (from the vendor
  trace) · `[INFERRED]` (reasoned, not checked). If a sentence explains how we got a fact rather than
  what the fact is, cut it.
- **No invented actors, no invented authority.** Nothing in these files is justified by what a person
  did, ordered, approved, or is waiting to approve. Record what an artifact supports or what was run:
  "the `.ko` is absent from the module tree" is a fact; "someone removed the `.ko`" is a story with
  no evidence behind it.
  * Unfinished work names its **real** blocker — the board is unreachable, the artifact does not
    exist, the measurement has not been taken — and resumes the moment it is gone. **No task in this
    repo waits on a person.** A destructive board step carries its technical discipline (backup
    first, surgical package only, read back to verify), never a permission.
  * A claim with no artifact behind it is `[UNVERIFIED]`. Prefer deleting the sentence over keeping
    it with a label.
  * A **negative** claim ("no public source", "no tool exists", "unavailable", "closed-source") is the
    hardest kind and needs a **search** artifact, not merely a missing one: where looked, the query,
    the date, and the scope it is limited to. Missing any of those → write `[ABSENCE-UNVERIFIED]`, or
    say "not checked", or stay silent. Two of these fired on 2026-12-22 — a public CIX 6.6 BSP called
    nonexistent, and our own committed 8 MiB flash dumps called unreachable — both corrected in place.
- **Consolidate on the way out.** A finished task's doc diff should be net zero or negative: fold the
  result into the canonical file for that subject, replace the superseded text, and delete dead
  hypotheses, ranked tables of things that turned out false, interim statuses, hunt logs and
  duplicated tables. Git history is the archive — retired prose does not belong in the tree.
  * **Script output is not evidence, and scripts must not make claims.** Text my own commands
    `echo`/`print`/log is authored by me: it cannot corroborate anything, and a word that appears
    in it is not a fact about the world. Script strings carry measurements and labels only -
    never a person, an intent, a permission, or a requirement. Attribution loops are how this repo
    once acquired a bench ban that no one ordered.
  * **No regex over prose.** Corrections are per-sentence edits reviewed in the diff. A
    whole-word find/replace across a tree has destroyed working code here twice (`operator()`
    in a header, `dpkg-divert` target names, upstream issue captures). Mechanical sweeps are for
    mechanical files - never for prose, headers, vendored copies, or patches.  * **Script output is not evidence, and scripts must not make claims.** Text my own commands
    `echo`/`print`/log is authored by me: it cannot corroborate anything, and a word that appears
    in it is not a fact about the world. Script strings carry measurements and labels only -
    never a person, an intent, a permission, or a requirement. Attribution loops are how this repo
    once acquired a bench ban that no one ordered.
  * **No regex over prose.** Corrections are per-sentence edits reviewed in the diff. A
    whole-word find/replace across a tree has destroyed working code here twice (`operator()`
    in a header, `dpkg-divert` target names, upstream issue captures). Mechanical sweeps are for
    mechanical files - never for prose, headers, vendored copies, or patches.  * **No progress logs, no diaries.** A correction replaces the sentence it corrects; it does not
    narrate the correction, the attempt, or the mistake behind it — the commit message is the
    record. Keep a wrong-claim story only where the wrongness is itself load-bearing (a trap a
    reader could walk into), and then in **one sentence**. Docs are consumed, not read for
    process: a section that needs its own history to be understood is a section that is too long.
- Keep three things, in this order: **end state**, **proof** (the numbers plus the artifact path),
  **recreation** (exact commands, hashes, configure lines, module parameters, recovery path). Raw
  captures — oops text, register dumps, traces, logs — live in `evidence/` or `reports/`; the doc
  carries one line and the pointer.
- Never delete an artifact, a reproduction recipe, or a negative result that narrows the search.
- Canonical homes — write here instead of opening a new file: `FACTS.md` (board truth) ·
  `README.md` (index + status only) · `docs/v100/arm64-nvidia-bringup.md` (V100 driver bring-up:
  state, failure locus, closed explanations, reproduction, platform traps) ·
  `docs/v100/cuda-build-bench.md` (CUDA build + measurements) · `docs/v100/driver-plan.md` (strategy) ·
  `docs/platform/` (one file per subsystem: firmware doctrine, Mali/kbase, OpenCL, known issues) ·
  `C:\Projects\llama\docs\` (engine findings + implementation record) · `docs/pcie/`.

---

## 1. The board — Minisforum MS-R1 (CIX CP8180 "Sky1", aarch64)

- **What this is:** a Minisforum MS-R1 — a **USD 900-class production arm64 mini-PC** (12 cores in three
   SKUs, 64 GB LPDDR5-6400 on a 128-bit bus with ECC, NVMe, 2×10GbE, OCuLink), not a development board and
   not expendable. The attached Tesla
   V100S 32 GB is **USD 1200-class** (`UNVERIFIED CLAIM - market estimate, no source in repo, no measurement`).
 - **Maintenance status:** Minisforum has **discontinued** the MS-R1 and support is effectively dead on
   their side (`docs/platform/community-intel.md`: CIX declines MGP1WSB BIOS support, Minisforum's
    open tree is a stale beta, production possibly ceased - MS-R1-Docs#23). CIX itself keeps publishing
    fixes (`cixtech/cix-linux-main` `patches-6.18`, **105** patches = 94 numbered `<1000` + 8 `1xxx` linlon-dp
    + 3 `2xxx`; measured `ls | wc -l` on the checked-out dir 2026-12-25 - the earlier "96 `0xxx`" count was
    wrong by 2, and the numbering is mixed-width: 61 four-digit `0xxx` plus 33 five-digit `00xxx`) that the
    product firmware/OS never took.
   **So this project is the board partner:** where a defect has a CIX fix, the job is to integrate the
   CIX fix on this machine - not to engineer a workaround around a vendor who is no longer shipping.
 - **Risk posture that follows:** nothing runs against either machine without a verified rollback — SPI
   + NVRAM backup before any firmware write (`firmware/FLASH-HISTORY.md` §3 is the taxonomy of what
   actually makes this box unbootable), the existing kernel entry kept alongside any new kernel, a
   known-good module for driver work. **The V100 is never a probe device:** first-touch PCIe, riser and
   link-training probes go to a low-value spare card, because first touch is exactly when the
   unexpected happens.
- CPU: 8×Cortex-A720 (MIDR part 0xd81) + 4×Cortex-A520 (0xd80), ARMv9.0. **Logical numbering
  differs by boot path** — ACPI boot: big {0,1,6–11}, little {2–5}; DT boot: big {0,5–11},
  little {1–4} (BSP = MPIDR 0xb00 → logical0). State the boot path with any pin set or capacity
  claim. SVE2 + SVE-i8mm + SVE-BF16 + I8MM on **all** cores.
- CPU cache (**measured on the cores themselves: `CCSIDR_EL1`/`CLIDR_EL1` via `drivers/msr1-clidr`,
  which overrides the PPTT**): A720 L1 **64 KiB I + 64 KiB D** (4-way, 256 sets, line 64) + **private
  L2 512 KiB** (8-way, 1024 sets); A520 L1 **32 KiB I + 32 KiB D** (4-way, 128 sets) and **no L2 at
  all** — `CLIDR` reports 2 levels and the level-2 entry *is* the 12 MiB cache; **one 12 MiB L3**
  (12-way × 16384 sets) **shared over all 12 cores** (`shared_cpu_list=[0-11]`). So: **8 L2 domains +
  1 L3**, not 12. The production tree's size-0 "little L2" nodes were fabricated to mirror a hardcoded
  0-size PPTT subtable and do not exist in hardware. Production blob `msr1-c5-pptt12` reproduces the
  **PPTT**; TEST blob `msr1-c7-hwcache` (`dtb/msr1-c7.dts`, gate PASS, booted+verified) reproduces the
  **hardware**. Table, raw CCSIDR words and the instrument:
  [`docs/platform/cpu-cache.md`](docs/platform/cpu-cache.md) §1-2. A sysfs `index*/size` read is a
  device-tree readback (`cacheinfo.c:129` is the only writer of `->size`), never a hardware read —
  state the booted `msr1-dtb-id` with any such read.
- CPU: **three SKUs on one die** — `4× Cortex-A720 @ 2.6 GHz (big)` + `4× Cortex-A720 @ 2.4 GHz (medium)` +
  `4× Cortex-A520 @ 1.8 GHz (LITTLE)`
  ([SBCwiki CD8180/P1](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/)); "8×A720 + 4×A520" is the
  core *count* and it hides the SKU split, so it is no longer the heading phrasing here. Fused into **5 SCMI
  perf domains** — {0,11} 2600, {9,10} 2500, {5,6} 2300, {7,8} 2200 MHz, little {1,2,3,4} 1800; common floor
  800 MHz (`cat /sys/devices/system/cpu/cpufreq/policy*/{affected_cpus,scaling_max_freq}`; `msr1-scmi` with
  built-in ladder, `docs/platform/power-posture.md` §2). Big and medium are the same Cortex-A720 at different
  ceilings, which is why cache topology treats them as one class (`docs/platform/cpu-cache.md` §1). The
  SMBIOS `CIX P1 CP8180 CPU @ 1.9GHz` string is nominal BIOS naming, not a cap.
- Memory: **4 channels × 32 bit = 128-bit LPDDR5**, four 16 GB rows @ 6400 MT/s, **ECC enabled**
  (`dmidecode -t 16` → "Single-bit ECC"), 62.3 GiB visible (`MemTotal: 65328628 kB`), no swap configured.
  Geometry, how the kernel learns the RAM map, the 4 GiB `memory` node in our device trees and the
  ECC-visibility gap: [`docs/platform/memory-ddr.md`](docs/platform/memory-ddr.md).
- GPU: **ARM Mali-G720 (Immortalis-G720) r0p0**, 10 CUs, ACPI `Device (GPU)` / `_HID
  "CIXH5000"` — vendor `mali_kbase` (CIX DDK r53p0, CSF firmware). The vendor module binds
  and enumerates it (`Probed as mali0`, OpenCL 3.0, 62.3 GiB unified) — for this SoC the
  driver of record is the vendor DDK; the kbase-vs-panthor question is settled. See §6.
- NPU (Arm **China Zhouyi** — 30 TOPS, INT4/INT8/INT16/FP16/TF32 per
  [SBCwiki CD8180/P1](https://sbcwiki.com/docs/soc-manufacturers/cix/cd8180-p1/); the binding is
  `compatible = "armchina,zhouyi"`, and the vendor kernel ships **no in-tree NPU driver** — `grep -rn
  ARMCHINA_NPU /usr/src/linux-cix-6.6/drivers --include=Kconfig` is empty, so the KMD is out-of-tree DKMS
  `cix-npu-driver`): Zhouyi **V3** (`arch=0 ver=5`), **1 partition, 1 cluster, 3 cores, 4 TEC/core**, 4 MiB
  GM0, behind IOMMU (group 5), `/dev/aipu` 10:115. The node is `aipu@14260000`
  (`reg = <0x0 0x14260000 0x0 0x10000>`, `core_mask = <0x03>`, `iommus = <… 0x1e>`, `gm-policy = <1>`,
  `power-domains` = `pd_core0/pd_core1/pd_core2/perf`, `interrupts = <0 0x147 4>`), present in **every**
  tracked tree — `dtb/msr1-c8.dts:3737-3748`, `dtb/sky1-msr1.dts:3869`, `dtb/msr1-c5.dts:3723`,
  `dtb/msr1-c7.dts:3689`, `dtb/factory/sky1-evb.dts:3514` — with `status = "okay"`, while the stock firmware
  blobs carry the same node `status = "disabled"` (`ref/dtbs/all_dtbs_dump.txt:2247`, UTF-16). It binds on
  the **DT** boot, not only under ACPI; note it is named `aipu`, so a grep for `npu` misses it entirely.
   **Capability, read through the driver's own ABI** (`AIPU_IOCTL_QUERY_CAP` on `/dev/aipu`, via
   `bench/npu/probe.c`, measured on the active 5.11.0 KMD): the ioctl **is served by 5.11.0**. The
   `ENOTTY` recorded here earlier was an artifact of building against a mismatched header — `_IOR`
   encodes the struct size, and the public 6.0.1 header declares `asid_base[4]` while the board's 5.11.0
   header declares `[32]` (`sizeof(struct aipu_cap)=424` confirms the board's). Answer: `partitions=1
   asid_cnt=32 gm0=4194304 gm1=0`, `id=0 arch=0 isa_version=5 cluster_cnt=1`, **`cluster0 core_cnt=3
   en_core_cnt=3 tec_cnt=4`** — obtained without touching MMIO (`docs/platform/npu-zhouyi.md` §1).
   The on-board UMD is `libaipudrv 5.10.0` + `libnoe 0.6.0` and carries a hard version gate
   (`ENABLE/DISABLE_VER_CHECK`), so **5.11.0 (KMD) ↔ 5.10.0 (UMD) is the matching pair this rootfs ships**
   and is what stays active; the DKMS 6.0.1 build stays uninstalled.
   **A completed NPU job is proven.** `libnoe`: `noe_init_context → noe_load_graph → noe_create_job →
   noe_load_tensor_from_file → noe_job_infer_sync` runs shipped `.cix` graphs to completion, and the
   output tensor is byte-identical to the vendor golden while *changing* when the input data changes —
   so the job computes rather than replaying a buffer. **`.cix` graphs are on the board**
   (`/usr/share/cix/testdata/npu/*/noe.cix`: resnet50 at 1-core, 3-core, and 3-core/3-batch; alexnet ×2),
   which an earlier note here got wrong. What is **not** installed is the compiler `cixbuild`
   The UMD↔KMD backend comes up on the shipped pairing: `libnoe.NPU` (python bindings, package
   `cix-noe-umd 2.0.4`) → `noe_init_context()` returns `NOE_STATUS_SUCCESS` against the active **5.11.0**
   KMD. Call-order reference: `/usr/share/cix/bin/npu/run_model.py`.
   `[MEASURED 2026-12-26, DT boot msr1-c5-pptt12]` modules `aipu` + `memory_group_manager` loaded (refcount
   0), `/dev/aipu` = 10:115, and the probe banner prints **`AIPU KMD (v5.11.0)`**, which corroborates the
   decision above: `/lib/modules/$(uname -r)/extra/aipu.ko` md5 `1cfa9be58abe3bfdfbbf25882ec56e61` is **not**
   the DKMS 6.0.1 artifact (`/var/lib/dkms/aipu/6.0.1/…/module/aipu.ko` md5 `3282ff23f0b47b80ab6140374a6a4c52`;
   `dkms status` says `aipu/6.0.1 … : built`, not installed). UMD on disk: `/usr/share/cix/lib/libaipudrv.so.5.10.0`
   and `libnoe.so.0.6.0` (packages `cix-npu-driver 2.0.2`, `cix-npu-umd 1.0.0`, `cix-npu-onnxruntime 1.0.0`);
   a `libaipudrv.so` also sits in `/usr/lib/python3/dist-packages/`. `configure cluster #0 done:
   en_core_cnt 0 (0x1014)` is **not** a capability failure: that line reports `[11:8]` of
   `CLUSTER_CONTROL_REG` (+0x4), while the driver seeds its core count from the separate **Read-Only**
   `CLUSTER_CONFIG_REG` (+0x0, `v3.h:23-26`, "number of **available** AIPU cores") which says 3; the line
   also re-fires whenever a client opens and releases `/dev/aipu` without submitting work, including for
   the probe itself. Mechanism and evidence: [`docs/platform/npu-zhouyi.md`](docs/platform/npu-zhouyi.md).
- NICs: 2×RTL8127, driver **`r8127`** (r8169 is blacklisted), **2.5 GbE measured** — `ethtool` gives
  `Speed: 2500Mb/s` full-duplex with an advertising link partner; "10 GbE-class" in older notes is the
  part's marketing class, not this link. **Both ports enumerate since 2026-12-22**: `enP2p1s0` =
  `38:05:25:34:15:0f` (RC4 `pcie@0a0d0000`) and `enP3p49s0` = `38:05:25:34:15:10` (RC3 `pcie@0a0e0000`).
  RC4 had never enumerated under DT boot: the EVB tree hangs `wlan-en-supply` (a cros-EC GPIO
  regulator, and the EC does not ACK) on that one node, so it sat in deferred probe forever — fixed by
  a one-property device tree ([docs/platform/ec-supply-chain.md](docs/platform/ec-supply-chain.md)).
  Enumeration order changed with it, so **profiles match by MAC, never by name** (`r1-lan` retargeted).
  Connectivity: wired SSH `root@10.255.0.2` (fleet LAN 10.255.0.0/24, no DHCP; X1 side is `10.255.0.3`),
  Wi-Fi `192.168.1.124` static (`SpectrumSetup-1ED4`) fallback; SSH key `id_ai`. The warm-reboot
  link-loss workaround did not reproduce on 2026-12-22 (`r8127: enP2p1s0: link up` at 9.4 s).
- **USB Wi-Fi — a Realtek RTL8822BU (`0bda:b812`) enumerates and does nothing**: no netdev, no wiphy,
  because the vendor kernel built rtw88 for **PCIe only** — `/boot/config-$(uname -r)` has `CONFIG_RTW88=m`
  plus the PCI chip drivers, and every `RTW88_*U` symbol `is not set`, so there is no module to load. The
  chip *is* in the in-tree table (`rtw88/rtw8822bu.c`:
  `USB_DEVICE_AND_INTERFACE_INFO(0x0bda, 0xb812, 0xff, 0xff, 0xff)` → `rtw8822b_hw_spec`), its firmware
  `rtw88/rtw8822b_fw.bin` is already installed, and stable backported the USB stack into 6.6.y — so this is
  config, not a vendor blob. Route, the `rtw88_` vs `rtw_` symbol trap that silently defeats it, and the open
  items: [docs/platform/wifi-usb.md](docs/platform/wifi-usb.md). The PCIe Wi-Fi is the MediaTek MT7921
  (`0e8d:c616`, `wlP1p97s0`, mt7921e) and works; the two paths are unrelated.
- Firmware/boot: UEFI EDK2 ships **ACPI**, but this board boots a **device tree** — `SKY1-MSR1-PROD.DTB`
  (`msr1-c5-pptt12`) on the ESP with `acpi=off efi=runtime` on the kernel cmdline — so the ACPI tables are
  not used on this boot. Entry `4 ACPI` boots the AML tables and is operator-proven
  (`evidence/r1-acpi-boot-20261224/`). Any claim sourced from `ref/acpi/dsdt.dsl` describes the ACPI boot,
  never the running DT system unless re-read there. Read: `cat /proc/cmdline`,
  `tr -d '\0' < /proc/device-tree/msr1-dtb-id`, `ls /sys/firmware/devicetree/base`.
  **EFI variables are boot-mode-dependent, not absent**: every DT slot now boots `efi=runtime`, so
  `efibootmgr` (installed via `apt-get install -y efibootmgr`) reads and writes NVRAM from NORMAL. Under an
  `efi=noruntime` boot efivarfs will not mount — a mode consequence, not permissions and not empty NVRAM.
  Flash one-shots via firmware `BootNext` → UEFI Shell: `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md`.
  Console: `console=ttyAMA2,115200` (plus `tty0`), no POST codes, no speaker; EC does not
  auto-power after AC loss (someone presses the button).
- Kernel: vendor 6.6.10-cix-build-generic on Debian 12. Vendor updates are NOT coming (CIX
  won't support MGP1WSB boards; intel-audit bios#1).
- Board work lives under `/usr/src/` (DT pipeline `/usr/src/msr1`, bench `/usr/src/msr1-bench`); never
  the home root, never `/tmp`; models sha-verified.
- ESP policy: the ESP is not in fstab and is normally unmounted; every write goes through an explicit
  maintenance window (`fsck.vfat -n` gate → rw → tmp+rename + md5 read-back → umount → fsck), rules in
  `docs/platform/boot-chain.md` §5. The `msr1-esp-rw/-ro/-stage/-check` tools and
  `/var/lib/msr1-esp/manifest.sha256` do **not** exist on this board.
- Second machine in the fleet: **"R9" (x86)** — formerly hosted the Intel Arc Pro B60 24G ×2
  llama.cpp campaign (§9); those cards have been removed and R9 is no longer part of the GPU
  work. Not the R1.

## 2. PCIe topology & bifurcation (deep RE)

- 5 Gen4 root complexes over 16 physical lanes (Cadence host-PCI-adapter + uDSL PHY):
  **PRC0** = the OCuLink "x16-length" slot (ECAM 0x2C000000, buses C0-FF, slot-class resources,
  dualmode) — the V100 dock lives here. **Two nested windows, both correct, not a contradiction:**
  the host bridge claims `1800000000-27ffffffff` = **64 GiB** (`grep pcie@0a010000 /proc/iomem`),
  while the root port's prefetchable **bridge** window is `1800000000-23ffffffff` = **48 GiB**
  (`lspci -vv -s c0:00.0 | grep -i prefetchable`). The bridge window is the one that binds a card:
  the V100's 32 GiB BAR1 and 32 MiB BAR3 both land inside it from `0x1800000000`. Quote the bridge
  window when reasoning about what a device can be given; quote the host window when reasoning
  about what the RC can decode.
  PRC1 x4 = boot NVMe (Gen4 live); PRC2 x2 = Wi-Fi; PRC3/PRC4 x1 = the NICs.
- **Physical topology at the dock (measured).** The board's x8 OCuLink feeds a **2-port splitter**
  that presents each half as x4; **both halves were measured carrying a working 4-lane link**
  (`LnkSta 8GT/s x4`, AER `CESta`/`UESta` clear on the path), so the earlier "port B dead" note is
  retracted and the splitter description stands — it was briefly dropped as "unverified", but the
  halves are identified by the operator's physical labels (0 = inside, 1 = outside), since `LnkSta`
  gives width only. The root port straps to **x8** (`num-lanes=8`; `LnkCap 16GT/s Width x8` on DT
  boot); the negotiated **x4** is one splitter half and **8 GT/s** is the V100's own Gen3 ceiling —
  neither is a fault (per-boot-mode detail below). The strap is a single lane count with no lane
  offset, and the only multi-controller-on-one-PHY structure in the source is the x211 macro
  (consumed by Wi-Fi + 2 NICs), so a splitter leg carries an endpoint but not a second host bridge.
  Second GPU: **no path is proven and none is ruled out by anyone.** Both candidates — a second leg
  on the existing dock assembly, or an M.2→OCuLink adapter — are unmeasured, and PRC1 x4 is the
  **boot NVMe's** root complex, so an adapter there puts the boot device at risk. Ranked flash-free
  experiments: `docs/pcie/bifurcation-impl.md` §2A. The 2×250 W rail question remains for any second
  card. No "M.2 drops when the V100 is present" behaviour was ever measured; the boot failures that
  claim was built from were our own 2026-12-19 bifurcation/lane-training misconfiguration (§8).
- **Width is platform data, and the boot mode decides what the controller gets.** Measure per mode;
  do not mix them up. **ACPI/Q3 boot**: live DSDT `Device (PRC0)` = `Name (NUML, 0x08)`
  (`/root/acpi/DSDT-q3-live-20261220.dsl:5986`, `_INI` overwrites `NUML = Local1` at :6017 from the
  setup width byte) yet the controller reads `LnkCap: Speed 16GT/s, **Width x4**` - on that unit the
  recomputation resolved NUML to 4 and that value reached silicon. **DT boot with our tree**
  (2026-12-23, `acpi_tables=0` so PCIe is enumerated purely from the fdt, `sky1-pcie a010000.pcie`
  probed): the fdt carries `num-lanes = <0x08>` at `/proc/device-tree/soc@0/pcie@0a010000/num-lanes`
  (big-endian - `od -An -tu4` reads it as 134217728) and the same controller reads
  `LnkCap: Speed 16GT/s, **Width x8**`. So the DT **does** drive the strap, and a claim that the strap
  was independent of the lane description was one ACPI-boot measurement generalised into a falsehood.
  Negotiated link is `LnkSta: 8GT/s x4` in both modes for two non-defect reasons: 8GT/s is the V100's
  own ceiling (GV100 is a Gen3 device, so `max-link-speed = <0x04>` cannot lift it), and x4 is the
  leg/splitter width (§0 of `docs/pcie/bifurcation-impl.md`), not a controller limit. What is left is
  the 4+4 partition itself: one controller still equals one link. Width is strap-only, DLUC disabled (`I_CFG_5=0x1F000000`) → no runtime widening,
  and the setup "PCIe Bandwidth" value is **not** inert: EDK2 itself only publishes it, but the
  vendor kernel latches the strap from that same `_DSD "num-lanes"`
  (`sky1_pcie_parse_num_lanes` → `sky1_pcie_get_max_lane_count` → `sky1_pcie_set_strap_pin0`) — so
  width is *editable platform data*, not a locked door (this corrects
  `docs/firmware/firmware-menu-diff.md §4a`; corroboration: cix-linux-main PR #112 commit text).
  The real obstacle is **one controller = one link** (single 3-bit lane count, no lane offset; the
  PHY driver ships register sequences for x8 and for the 4-lane x211 split only). See
  **`docs/pcie/bifurcation-impl.md`** for the ranked paths to a 2nd V100 and the decisive
  zero-flash experiment (kernel-side `num-lanes` override, then re-read `LnkCap`).
- `_STA` visibility is **link-status-gated** (GPNV RAM-table byte 0x0D = RP0 link status),
  not a SKU gate. Port0 is **enabled by default** (`PcdPcieRootPort0Enable` TRUE, x8).
  Authority: `docs/v100/enable-options.md`.
- MCFG table has a 4-entry base-aliasing bug (all 0x20000000) — Linux tolerates it; note it
  when reading `/proc/iomem`.
- Docs: `docs/pcie/bifurcation-impl.md` (**the bifurcation/2nd-GPU plan**),
  `docs/pcie/bifurcation.md` (SoC lane/PHY/strap truth; §4 verdict = stock config),
  `docs/v100/pcie-topology.md`, `docs/v100/enable-options.md`.

## 3. Firmware / flashing (pointer — the authoritative file is separate)

> **Flashing discipline (technical, not procedural):** prefer a zero-reboot experiment; one firmware
> event at a time; backup with `-dump` first; `-s <pkg> 7` only, never `-f`, never `-force`; read
> back to verify; never flash a full image carrying public-tree BL1/BL2. Only the evidenced entries
> of `firmware/FLASH-HISTORY.md` count — the "~14× bricks" figure that circulated here has no
> artifact behind it.

- **Everything about flashing → `firmware/FLASH-HISTORY.md`** (event ledger E0–E15 with
  evidence classes, the ★ verified surgical `-s <pkg> 7` procedure, the `-mem` flow, failure
  taxonomy, poisoned-claims register, standing rules). Read before touching firmware. Raw
  unedited event log: `firmware/FLASH-HISTORY.md`.
- Container RE: header @0x100000; type 1=BL1, 2=BL2FIP, **3=MemConfig (CDCB)**, 4=CSU_PM,
  **7=BL33 UEFI**, 100=NVRAM. Open FlashUpdate (HeyMeco) CLI: `-dump / -i / -r / -s pkg 7 /
  -mem / -pm / -f`. **`-f` rewrites NVRAM defaults + memconfig** (two documented incidents —
  flash history E6/E7). Format doc: `firmware/FLASH-SPEC.md`; open-source tool + rebuilt
  variants: `firmware/tools/open-flashupdate/`.
- Version-string truth: vendor brands everything `Beta2-<build>`: factory
  `Beta2-W43M251025052445N` (1.0, 10/25/2025), 2026-03-12 `Beta2-W11M260312071405N`,
  2026-04-29 `Beta2-W18M260429130207N`, Q3 `2026Q3-w20261116` (11/17/2026). "Beta2" on the
  setup screen identifies NOTHING — tail only. Identify firmware by full string.
  **Current install (2026-12-22): Q3 — and the generation has never changed** — `dmidecode` BIOS `1.0` / release `11/17/2026`,
  live flash PMCF **v3.1 (length 3532)**, restored by the 2026-12-22 whole-SPI recovery re-flash after
  the PMCF brick (byte-reproducible from the board generator; `docs/platform/dvfs-pm-config.md` §4).
   Q3 is the BAR1-capable image (§8), so a missing GV100 would be a seating/firmware question, not the firmware's BAR window — re-check with `lspci -d 10de:` (§8).
  Mali availability is boot-conditional —
  `mali_kbase` is cmdline-blacklisted on the current boot (§6).
- Firmware matrix (kbase behavior; **per image, and only under an ACPI boot** — on our `acpi=off` boot the
  GPU zone name comes from the DTB (`gpu1-thermal`, present in all 26 vendored blobs), so the Q3 row does
  not apply there; see `docs/platform/mali-kbase.md` §2.1a): factory 10/25/2025 = clean;
  **Q3-generation = poisoned**
  (Q3 AML **adds** `ThermalZone(TZGT)` and the GPU `_DSD` `"thermal-zone"="tzgt"`; the kernel
  registers every AML zone as `acpitz`, so the by-name lookup fails → power-model −517 → NULL-deref
  crash, §6); **0429 = clean**
  (probe-level, commit a94d18e). For the V100: Q3(+blacklist) is the GPU-capable config;
  0429's 16 GiB window can't host 32 GiB BAR1.
- Images on disk (gitignored): `firmware/r1-spi-backup.bin` (md5 8f5ac387…, the factory SPI),
  `firmware/r1-uefi-factory-entry.bin`, `firmware/ms-r1_2026Q3.bin`, `ref/firmware-builds/`
  (fw-20251115/20260312/20260429) + `ref/` vendor corpus (BIOS zips + fs archives + ACPI DSL
  dumps + dtbs — **57.0 GiB across 80 files**, re-measured on disk 2026-12-22; the 61.3 GiB /
  81-file figure of 2026-12-21 and the older 21.9 GB figure are both superseded).

## 4. Memory overclock (MS-R1 6400 MT/s achieved here)

- **SMBIOS is a starting point on this platform, not a verdict — and its ECC field is real.**
  `[MEASURED]` `dmidecode -t 16` reports "Single-bit ECC" with `Number Of Devices: 4`, each device
  `Total Width: 32 bits` / `Data Width: 32 bits` (`-t 17`) → a **128-bit bus with ECC enabled**. The width
  fields do not count ECC bits, so `Total Width == Data Width` is *not* evidence against ECC. The rate claim
  below is trusted only because the clock tree agrees with SMBIOS independently — that is the rule:
  cross-check, never a single field. Geometry and the ECC-observability gap:
  `docs/platform/memory-ddr.md`.
- **DRAM rate: RESOLVED 2026-12-21, re-confirmed 2026-12-22.** The 6400 profile was live then; the
  2026-12-22 whole-SPI recovery re-flash reset memconfig to stock 5500 and 6400 was re-applied the same
  day (`FLASH-HISTORY.md` E18). `[MEASURED]` at the 6400 state, `dmidecode -t 17` read
  `Configured Memory Speed: 6400 MT/s` on all four 16 GB rows, and the memory controller agrees
  independently: `ddrc0..3_dficlk = 799999999` (800 MHz) and `ddrc0_aclk = 1066666666` (1066 MHz) in
  `/sys/kernel/debug/clk/clk_summary`. The discriminator is ours, established on this board by
  measurement at **both** rates during the 2026-12-19 OC session: 687.5 MHz ↔ 5500 (687.5 × 8 = 5500)
  and 800 MHz ↔ 6400 (800 × 8 = 6400). Two unrelated interfaces (SMBIOS + clock tree) agreeing on a
  mapping we derived from the board's own two states is what makes this a measurement, not a guess.
  - **The rate is decidable from Linux.** `clk_summary` resolves it directly (687.5 MHz ↔ 5500,
    800 MHz ↔ 6400), and the mapping is recorded in this same section ("Related clocks follow
    (dficlk 800 MHz, aclk 1067)"). The rule that settles it: no single SMBIOS field is proof;
    cross-check.
  - **Provenance gap closed 2026-12-22.** WHAT re-applied 6400 is recorded end to end: `firmware/FLASH-HISTORY.md`
    **E18** (blob + sha256, the `pre3.bin` / `post3.bin` bracketing read-backs, tool identity) and
    `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md` (the flow, corrected in the same commit as the apply). The
    ledger runs E15 → E16 → E17 → E18; "no commit, no board artifact, no window" described the 2026-12-21
    state and is superseded. The rule that produced the gap stays: an apply without a read-back is not a
    fact, and every `-f` restore silently erases type 3, so the rate is re-verified after each one.
  - **What stays unresolved:** the DRAM rate of the historical CPU baselines in §5
    (37.2 / 33.7 / 11.31 and siblings, measured inside the 5500↔6400 window on 2026-12-19) is still
    unrecorded per-run. Those numbers keep their "rate unconfirmed" caveat. This bullet resolves the
    board's CURRENT rate, not what past runs ran at.
- Live now: **6400 MT/s** (re-applied 2026-12-22 11:13 UTC). History: 6400 first achieved 2026-12-19, wiped same day by an
  `-f` factory-side-event, restored 2026-12-22 by a recorded read-back-verified procedure
  (`firmware/APPLY-ONE-SHOT-UEFI-SHELL.md`; ledger rows E16/E17); the 2026-12-21 "back at 6400 by an
  unrecorded route" note is superseded — that state did not persist. The board measured 5500 at the
  start of the 2026-12-22 session, was returned to 6400, then the **whole-SPI recovery re-flash** (after
  the PMCF brick) put it back on the **stock 5500 profile** for the third time; it was returned to 6400
  the same day by the same flow, bracketed by read-backs: `pre3.bin` matched the staged 5500 image and
  `post3.bin` came back byte-identical to the blob written (E18). **Verify the rate before comparing any
  two perf numbers** — this machine has moved between 5500 and 6400 four times in four days.
- Method: CDCB memconfig blob (container type 3, @0x3F8000; `CDCB` magic at 0x3F8020). Patch = 4×u16
  `MaxFreq` 0x0ABE→0x0C80 at CONF+16 + 4 block checksums (`cks = ~sum` of block bytes with the cks
  byte excluded — vendor `GenCheckSum`). **The image size is firmware-generation dependent: 976 B /
  16 blocks on the current factory-restore layout, 896 B / 14 blocks in December — read the live entry
  with `FUQ.efi -r 3` and patch that.** Apply with `FlashUpdate-Q3.efi` (the `0312` build cannot read
  this region and its `update success` line is meaningless), then verify with a `-r 3` read-back +
  `dmidecode` + `ddrc*_dficlk` = 800 MHz.
- **6400 is the wall:** vendor BCL5/PADC training tables end at 3200 MHz; 7500/8533 do not
  exist — attempts forbidden. Related clocks follow (dficlk 800 MHz, aclk 1067).
- Measured: STREAM big8 42.68 GB/s @5500 → 44.22 @6400; the ~44 GB/s figure tracks `ci700_gclk0`
  fabric @1.5 GHz (the limiter in that configuration; bios#3: 1.7 GHz → 48). Thermal fine: 49 °C sustained peak (1.7/1.8 GHz
  GPU-load-only watchdog qualifier noted; CPU-only survived).
- **Priority claim — unsourced, kept honest.** "First documented stable 6400 on MS-R1 with stock
  cooling", "the only other stable-6400 unit adds a heatsink", "nothing above 6400 reported anywhere":
  these are our reading of the public record as of 2026-12-19, **not** the result of a survey, and no
  link or dated comparison backs them anywhere in this repo. What the artifacts DO support: this board
  trained and ran 6400 MT/s on stock cooling with a 49 °C sustained peak, and STREAM moved 42.68 →
  44.22 GB/s. If the priority claim is going to be published, it needs a dated survey with sources —
  not a stronger adjective here.
- **Cross-check (2026-12-21, twice):** `clpeak` CPU-backend DRAM reads **43.5 / copy 42.9 / triad
  40.4 GB/s** (19:3x run, `evidence/mali/clpeak-full-20261221.txt`); the morning capture read
  43.5 / 43.2 / 40.7 (`evidence/mali/clpeak-cpu-dram-bw-20261221.txt`). Same ~44 GB/s fabric-limited figure this
  section describes from STREAM, from an independent tool. Note this **also corroborates the rate
  resolution above**: measured at a now-confirmed 6400, clpeak lands on the 6400-era STREAM figure
  (44.22), not the 5500-era one (42.68) — three independent interfaces agree.
- **Memory bandwidth (corrected 2026-12-22) — measured STREAM in ONE configuration; ~40–46 GB/s is
  NOT a machine-wide ceiling.** Tiers: (1) CPU↔DRAM ≈ 40–46 GB/s; (2) Mali **on-chip local** ≈ 315 GB/s (float4 SRAM);
  (3) NPU **on-chip TCM↔TEC** is high, but the NPU has **no separate memory** — it shares the same
  `ddrc0–3` LPDDR controllers as the CPU. So "NPU 300+ GB/s" is **on-chip only**; it cannot stream a
  651 MB DDR-resident model that fast. **[MEASURED on-board]** `npuclk` 1.2 GHz, `npu_memclk` **750
  MHz**, `npu_sysclk` 1.2 GHz (`/sys/kernel/debug/clk/clk_summary`) → the NPU's memory port is ~
  **23–24 GB/s** (128/256-bit × 750 MHz), i.e. *below* the CPU fabric. Corroborated by a fitted
  hardware cost model (tinygrad `gemm_plan_coeffs.json`, 111 device calibrations: ddr ≈ 23 GB/s) and
  by measured NPU LLM speeds (Reonarudo/tinygrad-npu-examples: ~10 tok/s for 2B-class NPU-alone).
  **Caveat — what is and isn't established:** ~44 GB/s is **not** a hardware ceiling for anything, it
  is **not** shown to apply to the NPU or GPU paths, and it does **not** bound decode. The memory
  controller is understood to be capable of more (~52 GB/s cited, ~48 GB/s observed elsewhere), and
  **we have never measured this machine's memory-controller achievable bandwidth.** *Conditional
  arithmetic, not a law:* **if** bandwidth were the binding constraint **and** this configuration's
  ~44 GB/s held, then MiniCPM5-1B-Q4_K decode ≈ 44 GB/s ÷ 0.683 GB/token ≈ ~64 t/s (0.683 GB/token is
  derived from parameter count, not measured), and via the NPU's ~24 GB/s port ≈ ~35 t/s — an
  assumption **unverified for the NPU path and contradicted by observed results in other
  configurations** (e.g. 1.7 GHz fabric → 48 GB/s). The accelerators' measured value is
  **prefill / compute-dense** work: NPU prefill ~2× CPU (Qwen3-30B-A3B
  62.2 vs 29.6); Mali Mesa-panvk **+20.6% prefill / +12.9% decode** (llama.cpp Vulkan, cix-linux#38);
  Mali 4.9 TFLOPS FP16 / int8_dp 8 TOPS but 46 GB/s. Mali is compute-rich / memory-starved →
  accelerates *prefill*, not weight-streaming decode.
- **MiniCPM5-1B-Q4_K_M CPU decode — KNOWN-BAD BASELINE [MEASURED 2026-12-22]:** model 651 MiB ≫ L3
  12 MB → streams all weights from DRAM each token. 40.4 GB/s ÷ 0.683 GB/token ≈ **~59 t/s**
  bandwidth-derived figure; measured tg128 **56 t/s** (7–8 threads). **Conditions: broken rootfs, no
  CPU DVFS (clocks uncontrolled)** — a *before* number for comparison, **not** a healthy-machine
  ceiling and **not** a target. Measured decode sat within ~5% of that figure, so under *these*
  conditions decode has little headroom for scheduling or prefetch ideas; the machine's int8 ceiling
   (21.2 TOPS MT, `docs/platform/performance-scoreboard.md` §2, now accounted for per core class) sits
  idle because the step is waiting on DRAM, not on compute. Decode recovery on CPU = fewer bytes/token
  (Q2_K/Q3_K) or a smaller model. Accelerators do not raise the decode ceiling: the NPU's own memory
  port is ~23–24 GB/s (bullet above), below the CPU fabric, so accelerator value here is prefill.
  Evidence: `evidence/gpu/clpeak-20261222.txt` — CPU device `SVE2 VL=128b`, DRAM read 43.5 / copy 42.9 /
  triad 40.4 GB/s; cache read MT L1 687 / L2 397 / L3 241 GB/s. That capture's int8 figure (21.4 TOPS
  MT) is superseded by `bench/clpeak-c5-20261224.txt`: **21.2 TOPS MT**, and
  [`docs/platform/performance-scoreboard.md`](docs/platform/performance-scoreboard.md) §2 accounts it
  per core class (A720 1.023 vs A520 0.255 TOPS/GHz) rather than as one machine ceiling.
- **Vulkan / OpenCL state [MEASURED 2026-12-22]:** the vendor **Vulkan 53.0.0** stack is present, and
  **GPU availability is boot-conditional** — on the current boot `mali_kbase` is cmdline-blacklisted (no
  device enumerates); on a boot without the blacklist it is FUNCTIONAL. `libmali.so.0.53.0` (pkg
  `cix-gpu-umd`, `/opt/cixgpu-pro/lib/aarch64-linux-gnu/`) is on the ldconfig path (via
  `/etc/ld.so.conf.d/00-cixgpu-pro.conf`), `/etc/vulkan/icd.d/mali.json` → `library_path: libmali.so`,
  `api_version 1.3.296`; `mali_kbase` loaded, `/dev/mali0` + renderD128 present; a direct
  `vkCreateInstance` enumerates **1 device = Mali-G720-Immortalis, driverVersion 222298112 = 53.0.0**.
  A clpeak run that shows no Vulkan reflects that clpeak build (an OpenCL-only capture), not driver
  absence. OpenCL loads via `libmali` too (no `/etc/OpenCL/vendors/*.icd`; system `libOpenCL` +
  `libmali`). A "missing" feature set relative to a pre-wipe capture means the tool, not the driver.
- **Memory-fabric clock is NOT runtime-tunable on this kernel [MEASURED 2026-12-22].** `ci700_gclk0`
  = `ci700_pll` = **1.5 GHz**; `ddrc0_dficlk` 800 MHz (=6400); `ddrc0_aclk` 1066 MHz. Writing
  `/sys/kernel/debug/clk/ci700_gclk0/clk_rate` → **fails** (gate has no configurable rate; `ci700_pll`
  exposes no `clk_rates`/possible-parents). So the ~44 GB/s figure *in that configuration* moves only
  via **DT/firmware** ci700_pll change (README §15: 1.7 GHz → ~48 GB/s; ≥1.8 GHz watchdog-resets under
  GPU load). The kernel/CIX/Sky1 patch-set, measured at **~10% decode / ~20% prefill**, was a fabric
  bump of exactly this kind — already baked into the current 40–44 GB/s, not further poked from the
  running kernel. => CPU decode in that configuration landed near the ~59 t/s bandwidth-derived figure
  (conditional — the controller's achievable bandwidth is unmeasured, see the caveat above); a large
  gain would have to come from the **NPU** (whose achievable bandwidth is itself unmeasured) or from
  **bytes/token** (smaller quant). Prefill can use the **Mali** (Vulkan
  53.0.0 up, 4.9 TFLOPS FP16) since prefill is compute-bound, not fabric-bound.
- Evidence: `firmware/MEM-6400.md`, `firmware/post-oc/`, `evidence/bench/bench1_6400_*.txt`,
  `evidence/gpu/clpeak-20261222.txt`, harnesses `bench/oc/`.

## 5. llama.cpp performance on the R1 (CPU side) — the numbers that matter

**Per-engine compute scoreboard** — CPU / Mali / NPU / DRAM measured against the advertised
`45 TOPS (NPU 28.8 TOPS)` on one 2-ops-per-MAC basis:
[`docs/platform/performance-scoreboard.md`](docs/platform/performance-scoreboard.md). This section
is llama.cpp token throughput, which is bandwidth-bound; it is not a peak-rate figure.

Canonical unit: `qwen4exp-35B-A3B IQ4_XS`, big8 taskset, t8, batch 1, KleidiAI OFF, b13501
build line. Policy: every number = `bq` run-id + `status=valid` (valid ⇔ exit 0 + no
contention); canary ladder first; ≤2-min arms.

- Baseline (valid, bq): **pp512 37.2 / pp2048 33.7 / tg128 11.31 t/s** (measured 2026-12-19;
  DRAM rate at measurement unconfirmed — §4: the 6400 window was the same day; §4's marking
  rule applies). Sibling reports of
  32/40 MTP-hot units ⇒ the decode gap is software, not silicon.
- **Spec decode (the 3× decode lever):** our build line had ZERO spec-decode support
  (strings-verified) while the GGUFs already carry the parts: nextn/MTP tensors inside the
  IQ4_XS + a valid 395M DFlash2 drafter. **MTP +24 % (→12.89)**; **suffix-graft (n-gram) +8 %
  (→13.93, graph-replay)**; **DFlash2 on this target = −32 % dead-end on prose** (missing
  #33695 attn_mix tap fix — ancestry later CONFIRMED present in b1; the −32 % is
  workload-shape, PSHAPE: general prose AL ~1.0–1.2 ⇒ spec OFF for prose; **code AL 3.57** ⇒
  spec ON). AL 4.3 on BW-bound CPU math ⇒ 28–35+ t/s realistic ceiling.
- **F1 (SVE q4_K GEMV patch, b60 series 0001):** validated on the B60 host: pp512 96.6 → 276.2
  (+186 %) across 4 runs. On the R1 the same idea is `44907cc3`, likely already in-base
  (expected +0 — A/B still owed).
- `taskset` big8 beats all12 for decode (+11–24 % tg); t12 decode collapse −42 % = big.LITTLE
  scheduling. KleidiAI: helps prefill +7–9 %, hurts tg −1–7 % (build fix: `-f-tree-vectorize`
  off on GCC13; SVE2 kept; runtime switch flag built).
- q8_0 KV adopted (prefill +2.2–3× #33664; decode +15–20 % = **unverified hypothesis**).
- Cold long-context ladder (prod config, `:8081`, `-sm layer`): prefill 377 @32K → 234 @262K;
  decode **63.9 → 18.8 @196K collapse** — open axis. `-sm tensor` = 3× CPU penalty; t32 rejected.
- Upstream/Strata: Strata is NOT a llama.cpp fork (independent engine, x86-only); port verdicts
  R1+R7 worth-try (conditional), R2 conditional, R4/R5/R8 no-port. Patch stacks:
  `C:\Projects\llama\patches\msr1\` (**0001–0007** Belokopytov base only — the 0008–0014 set built on `79513e8fb`
  was removed from the tree: the provenance survives in git history, the files do not),
  `C:\Projects\llama\patches\platform\`
  (KleidiAI/runtime-switch), full final series incl. T6a + buffer-reset in
  `C:\Projects\llama\patches\llama-fork\series\` (0001–0013). **All fork branches + tags live and verified on
  `https://github.com/Yonneh0/llamap.cpp`** (b60-cap/b60-eff/b60-eff-t6a/master etc.).
- Docs: `C:\Projects\llama\docs\` — **bench-minicpm5-1b (the MiniCPM5-1B record — KNOWN-BAD BASELINE, pre-DVFS; MiniCPM5-1B is the only
  supported benchmark target)**, gap-analysis (the historical Qwen4-35B ledger), strata-portability,
  upstream-delta, spec-decode-reference. Qwen4/35B benchmarking is withdrawn (see
  `bench/README.md` §STANDING POLICY); the 35B numbers above are kept as anchored fact, not as a plan.

## 6. The iGPU / `mali_kbase` — canonical doc lives in `docs/platform/mali-kbase.md`

- **Safety rule, boot-mode-qualified:** loading `mali_kbase` with default parameters is **unsafe on
  an ACPI boot** of Q3-generation firmware — deterministic panic ~4.2 s into boot (NULL-deref in the
  sky1 power-model work path after the Q3 DSDT's unresolvable `"thermal-zone", "tzgt"` binding →
  −517 → IPA init fails). On **this DT boot (`acpi=off`) it is the shipped, working configuration**:
  the factory image loads `mali_kbase` at boot with default parameters, `enable_sky1_power_model=Y`,
  `/dev/mali0` present, and R1 is stable. The Q3-era blacklist / `.ko`-absence / hold+divert layers
  were a mitigation for the ACPI-boot defect and are **not present on the current image**; do not
  re-apply them here. Read live state with `lsmod | grep -E 'mali|tzgt'` · `ls /dev/mali0`.
- **GPU identity:** ARM Mali-G720 (Immortalis-G720) r0p0, 10 CUs (§1); vendor DDK r53p0 is
  the driver of record. Vulkan ICD present at `/etc/vulkan/icd.d/mali.json` (`libmali.so`, api
  1.3.296).
- **Thermal:** on this DT boot the GPU zone is `gpu0` (13 named zones, none `acpitz` —
  `docs/platform/cooling.md`); the Q3-era `\_SB_.TZGT`/`acpitz` zone and the `tzgt` name gap do not
  exist here, so `bench/mali-tzgt-shim` is not in the load path. **No GPU temperature ceiling is
  enforced from Linux** — the only cooling device is `devfreq-15000000.gpu` and the surviving control
  is the firmware's own passive trip. The 2026-12-21 `mali-thermal-gate.sh` deployment and its
  `/run/msr1-fan-demand` fan handshake are **retired** (no `/sys/cix_fan` on a DT boot; the monitor
  unit is not deployed).
  Sustained Mali load behaviour stays uncharacterised; bandwidth-scale numbers are in
  `docs/platform/opencl-mali-on-the-r1.md`.
- **Demonstrated safe paths (historical, Q3-ACPI era):** (a) explicit by-path load of the factory
  `.ko` with `enable_sky1_power_model=0` probes clean (`Probed as mali0`), OpenCL enumerates — the
  DSDT is still broken, the parameter only stops the fault; (b) with the tzgt shim loaded, default
  parameters probe clean too. Neither is autoload; doctrine in the canonical doc §4–5.
- Cause, layers, switch + default, proven/unproven, recreation (archive → loop-mount, md5
  `55d5669e3bfc29dc0d378c42ed8bd7e4`), and the recovery path: **`docs/platform/mali-kbase.md`**
  (the `bench/mali-*.sh` recovery helpers named in earlier revisions are not in this repo).
  Vendor-facing defect report: **`docs/platform/upstream-cix-mali.md`**. OpenCL userspace
  half: `docs/platform/opencl-mali-on-the-r1.md`.

## 7. Video / display (mostly: don't)

- `rmmod linlon_dp` = **guaranteed oops** (`__clk_put` double-put in remove) → forced reboot
  (pstore-proven 2026-12-18 20:24 CST = 12:24 UTC; capture `evidence/pstore/pstore-oops-dec18.txt`).
  The mechanism, with what is measured versus inferred, is in
  [`docs/platform/known-issues.md`](docs/platform/known-issues.md) Display. NEVER.
- **Display works, verified unattended after a reboot (2026-12-22).** GNOME on **Wayland** via LightDM
  autologin (`yonneh`), `is-system-running=running`, 0 failed units, two outputs scanning out:
  `card1-DP-2` (rear Type-C, the Prechen, 1920x1080) and `card3-DP-3` (**HDMI**, HP OMEN 2560x1440),
  each mapped to a live `crtc-0`. No out-of-tree module involved. Read: `systemctl is-system-running`,
  `loginctl`, `for c in /sys/class/drm/card[0-9]-[A-Z]*; do echo $c $(cat $c/status) $(cat $c/enabled); done`
- Two root causes, both fixed on the board: **`plymouthd` started inside the initramfs** survived
  `switch_root`, so `plymouth-quit-wait` deadlocked `graphical.target` and the DM never started a server;
  and **GLX is impossible** (DPU driver name `linlondp` → mesa wants `linlondp_dri.so`), so an X session
  fell through zink→`drisw` and died. The Mali (`Mali-G720-Immortalis`) over EGL/GBM is the GL path,
  i.e. Wayland. `docs/platform/display-bringup.md`.
- The older video claims that used to live in this file — "warm-plug Type-C EQ fails (`chanel_eq_ok[0]`)",
  "BIOS paints HDMI-only", "alt-mode never completes", "hardware/PD, not software-fixable" — are
  **falsified** by direct measurement; the HDMI socket is `dp3`/card3 driven by Linux, and both Type-C
  sockets train unassisted (`Alt Mode:DP` → `mux_set mode: 6` → `main link training done`).
  `docs/platform/video-stack.md` §1-§3.
- `enable_fb=N` remains the vendor default, so `/dev/fb0` is the EFI-VGA only; fbdev is not the Wayland
  path, which makes any `linlon_dp.enable_fb=1` boot recipe pointless.
- Evidence honesty: the proof of scanout here is **DRM state** (connector `connected`/`enabled`, 256 B
  EDID, mode lists, connector→crtc in debugfs) plus a running compositor. **No pixel capture of a CIX
  output exists in this repo.** `evidence/pstore/fb0-shot.png` is a 103-byte truncated file (signature +
  IHDR, no IDAT) that does not decode and was an EFI-VGA dump anyway — never cite it as display proof.
- The Prechen's **touchscreen** was never a missing-driver case (`hid-multitouch` bound, raw coords
  accurate to 0.5 %); mutter 43 maps it onto the whole logical stage instead of its monitor. Fixed with
  a **generated** `LIBINPUT_CALIBRATION_MATRIX` rule: `/usr/msr1/touchmap/` recomputes it from the live
  layout on every MonitorChanged (target pinned by EDID vendor string `XYK`, connector names drift here)
  and re-probes the HID interface, because mutter reads the property only at device open.
  `docs/platform/touchscreen.md`.

## 8. The V100 chapter (summary — dossier lives in docs/v100/)

> **Bus state (re-measured 2026-12-22): card docked and enumerated, `nvidia` bound, RM init failing.**
> `lspci -d 10de:` → `0001:c1:00.0 GV100GL [Tesla PG500-216]` behind CIX root port `0001:c0:00.0`;
> `lspci -vvv` → `Region 1 … [size=32G] @ 0x1800000000`, `LnkSta 8GT/s x4` (cap x16); `lspci -k` →
> `Kernel driver in use: nvidia`; `/proc/driver/nvidia/gpus/0001:c1:00.0` → Model, UUID, DMA 47 bits.
> Any "disconnected / zero NVIDIA" sentence in this repo is stale — **probe, don't trust prose.** Note the
> domain is **0001** here (older records say `0000:`); domains 0000–0004 all exist, so never grep one prefix.
> Q3 firmware (the only image hosting the 32 GiB BAR1, §3) is installed. The blocker is driver init:
> `nvidia-smi` → "No devices were found" (driver entry below); a replacement driver
> (`nvdriver`/`nvidia_rs.ko`) is its own workstream, not this file's scope. Records below are Q3-era, taken
> while the card was seated — real results, not a closed chapter.

- **V100 cooling: the card has NEVER had a working fan until 2026-12-20.** The connector was
  unplugged for the whole time the card has been attached to MS-R1 — the attached span is not
  recorded in this repo (the "~1-hour campaign" figure that stood here was ambiguous and is
  struck, audit S3-O) — and it is fixed only now. So this is the card's **first genuinely cooled
  bring-up**, which cuts two ways:
  - **Historical de-risk (major):** every pre-driver result — Q3 UEFI enumerating `c1:00.0`, the
    64 G window, BAR1 32 G, link training at Gen3 x4 — involved a card that was **power-on but
    compute-idle**, which is thermally trivial for a passive board. None of that work needs
    re-testing on cooling grounds. Equally, we have **never** put real load on this card, so no
    sustained-load number exists yet at all.
  - **Stage-8 root cause (leading hypothesis, revised up):** a fanless card *did* run bring-up
    stages 0–7, which include PGRAPH/PFIFO/NVDEC register work — non-trivial silicon activity with
    zero cooling. A deterministic `0x65 = NV_ERR_TIMEOUT` on the PMU/ACR handshake fits a
    thermally-compromised boot path better than a variant defect, and the just-completed cold cycle
    plus restored fan is the first opportunity to test a healthy card. If stage 8 passes now,
    **thermal state, not upstream code, is the finding.**
  - **Still worth one check:** with cooling restored and the current (post-Q3, post-blacklist)
    configuration in place, does the **card-present boot failure** recur? That failure was ours —
    PCIe bifurcation/lane-training misconfiguration during our own experiments, not a pre-existing
    "M.2 disappears" symptom. A
    fanless card on the dock's 12 V rail remains a real brown-out candidate if it recurs.
  - **Standing rule:** every GPU number from this board carries a cooling-confidence line and a
    temperature trace.
- **Stage-8 root cause: thermal is DEAD. SEC2-falcon "never started" is REFINED — it starts,
  runs ~4 s, then HALTS.** Four identical reproductions: module defaults; the `#160` pair; a cold-booted card with cooling restored; and an
  instrumented retry after ~65 min idle with the fan running. Same signature and same stuck refcount
  every time. **Diff against upstream's own working-GV100 trace**
  (`nvdriver-msr1/nvdriver/reports/hardware-first-open-b3-20261120T074603Z.json`, device
  `0000:b3:00.0` — that tree is the gitignored closed-driver clone, so the path only resolves
  with the clone checked out): identical up to
  `41430024/41430025`, then divergence at **`41430030`: working `0x00000000` vs ours `0x00000065`**
  after the 4 s poll; our trace alone emits `41430033 = 0x00000007` and `41430034 = 0x1fec9ff1`;
  terminal `41430001` `ffff0004` vs `00080000`. The poll waits for SEC2-falcon completion
  (`IRQSTAT` bit 3 **and** `REG_DC == 5`) and that condition never becomes true. **Refinement
  (instrumented 22:01 UTC run, `reports/acr-2201-run-20261220.md` + `nvrs-mmio-run-20261220.txt`
  + `dmesg-snapshot-20261220.txt`):** the descriptor/IMEM trampoline/BOOTVEC/START sequence is
  correct and SEC2 **executes** (polls CPUCTL ~3.76 M times, ~4 s) before HALTING at
  `CPUCTL = 0x10`; `REG_DC` trajectory `0x008e003f`→`0x008ec03d`; halt-wait status non-OK.
  Failure class: starts-then-halts, not stalled-at-first-instruction. **Separate unresolved
  anomaly:** the FB image write to BAR2 does not round-trip through a BAR2 read past word 0
  (magic `7f74695e` round-trips; word1+ returns fixed `f2a01020`) — write-bug vs read-bug cannot
  be separated from BAR2 alone; decisive test is a BAR1 identity-window read-back of
  `0x7_fdf79000` vs the source image (kernel diag only — the `nv_rs_pci_bar1_map/read32` window
   API already exists both sides; no REA prerequisite). **RESOLVED by diag v4 (21:5x UTC run;
   record below): neither — `0x7_fdf79000` is not framebuffer at
  all. BAR1 reads there return ARM64 `PACIASP` host-kernel bytes; host `/proc/iomem` shows
  `7f0cd0000-7ffffffff : reserved` covering the whole top-of-aperture placement zone. The
  placement model (geodd03-derived top-of-32GiB constants incl. flush page `0x7_fdf7_f000`)
  allocates into a region our board aliases to host RAM; SEC2 has been executing stale host
  contents in every stage-8 attempt. Fix: place below the card's measured FB boundary.**
  **Deepened same day (v5..v8, same doc):** card reports full 32 GiB (`0x100ce0 = 0x20a`);
  clamping placement low (`vram_limit_mb=4096` → image `0xff779000`) removed the host-code
  reads but stage 8 still halts at ~4 s — because the **BAR2 window data path itself lands
  nowhere on this board** (v8: 4509/4544 words absent via BAR1 after upload; a full BAR1
  rewrite verified the image in VRAM and SEC2 still halted `0x10` after ≈3.73M polls).
  BAR0/falcon-register paths work; all window-memory traffic (image, GMMU page tables,
  instance blocks) is what never reaches VRAM. Next: vendor window-offset comparison +
  BAR1 substitution of the window data path (diag v9).
  **Pinned further (v9..v12, same doc, nvdriver `36b2fe88`/`7aafe33e`/`c1593d6f`):** the
  first-open aperture pattern test had been silently aborting at the unimplemented
  `l2_invalidate_evict` stub in every prior build (`50000056` was the stub). Unmasked, it
  fails at `Bar2ToPramin(word0/1)`; a PRAMIN-written **valid** PTE + double invalidate +
  serialize change nothing: aperture writes **echo** through aperture reads (`a5a51234`)
  while VRAM (PRAMIN/BAR1) never sees them — a data-plane echo chamber; PTE memory writes
  themselves land (sparse marker visible). Next: BAR1 marker scan to pin the actual
  translation law (suspect plain block-window law at `NV_PBUS_BAR2_BLOCK c00fffa1`).
  **Healthy-time anchor, measured from the
  vendor capture's inline timestamps: SEC2 START→HALT = 17.119 ms** (`b3-bar0.txt`), so ~4 s ≈
  235× healthy and, with a non-OK halt status, an *incorrect* halt. **Independent defect:**
  the unload path special-cases `0x65`
  (`acr_unload.rs:696-706`) while the load path returns it as terminal EIO.
- **No path to NVML without stage 8.** `bringup=7 runtime_engines=1 compat_chardev_major=1`:
  engines arm, stock major-195 nodes register, direct-node open is the documented clean errno 95,
  but the session node also returns errno 95 and `nvidia-smi -L` reports **"No devices found"** —
  the runtime refuses a session on partial bring-up. Combined with there being **no ACR-off / skip
  parameter among all 92 module params**, no configuration reaches NVML on this card today. Lane B
  is blocked until stage 8 completes.
- **Ghost `rmmod` closed as benign.** The `rmmod` was non-interactive (in neither root's nor
  yonneh's history); removing `nvidia-nvlink` harms nothing. The `mali_kbase` state recorded beside it
  is superseded, and the "board-risk class" framing was wrong in both directions (measured 2026-12-26,
  DT boot): `mali_kbase.ko` **is** in the module tree
  (`/lib/modules/6.6.10-cix-build-generic/extra/mali_kbase.ko`), `/etc/modprobe.d` holds **no**
  `mali_kbase` rule of any kind, and the module is **loaded with `/dev/mali0` live** — created at boot,
  so something autoloads it. How the `.ko` got back is unrecorded; the `dpkg` reinstall that the same
  bullet once called the only residual risk is the obvious mechanism, but nothing on the board proves
  it. The off-tree working copy `/root/mali-mod/` is gone. What is durable: the vendor `.ko`'s identity
  (md5 `55d5669e3bfc29dc0d378c42ed8bd7e4`, matching the package `md5sums`) and its recreation path
  ([`docs/platform/mali-kbase.md`](docs/platform/mali-kbase.md) §7), and that the deterministic panic
  belongs to the **ACPI** boot alone (same doc §2.1) — on the DT boot the GPU runs, which is what the
  scoreboard's Mali column is measured on.
- **M.2 baseline healthy under the current config:** with the V100 installed and idle and the fan
  connected, the Kingston NVMe is present at `91:00.0` / `/dev/nvme0` — the "M.2 disappears with
  the V100 present" claim (which was **ours**, misrecorded as an observed symptom: §8 retraction)
  does not reproduce; no M.2 failure was ever measured. An **under-GPU-load** recheck remains open
  until stage 8 passes, as a load-robustness measurement, not a symptom recheck.
- Card: **Tesla PG500-216 (`10de:1df0`)**, a PCIe card in a **Minisforum OCuLink dock** on the
  board's OCuLink slot (PRC0). **It is a PCIe card; there is no SXM2 module here.** Framebuffer
  capacity is **32 GB**, known from the operator handling the card. `lspci` prints no size and the
  32 GiB BAR1 is an aperture rather than memory, so no PCIe read settles it; the software
  confirmation is `nvidia-smi -q -d MEMORY`, unavailable while RM refuses host init. Do not
  re-open this from a PCI ID table: device ids do not carry memory size.
- **Endpoint PCIe facts** from `lspci -vvv -s c1:00.0` `[MEASURED]`, each of which bears on a
  question this repo used to leave open:
  - `LnkCap2: Supported Link Speeds: 2.5-8GT/s` → the card is **Gen3-max**. Gen4 is not reachable
    with this card and never was, whatever the root port offers (it advertises 16 GT/s x8). The
    question "is Gen4 reachable on the platform" needs a different endpoint, not a setting.
  - `DevCap: MaxPayload 256 bytes` but `DevCtl: MaxPayload 128 bytes, MaxReadReq 512 bytes` → the
    payload **in use is 128 B**, not the 256 B the capability mentions. Any efficiency arithmetic
    built on 256 B describes a capability that is not active. The assignment comes from the host
    side; `setpci` would override it manually and nothing we own sets it.
  - `LnkSta2: EqualizationComplete+ EqualizationPhase1+ EqualizationPhase2+ EqualizationPhase3+`
    with `-6dB` de-emphasis → 8 GT/s equalisation ran to completion on the occupied half.
- **No pre-existing "blocker" existed.** The "pre-OS hang with card present" and "M.2 disappears
  when the V100 is present" symptoms were never real conditions; the boot failures observed during
  bring-up were our own PCIe bifurcation / lane-training misconfiguration. What stands: 2026Q3
  firmware trains the link (fixing the two allocator blockers — 16G BAR resize + legacy I/O) and the
  `mali_kbase` blacklist kills the crash loop, so the card enumerates as `c1:00.0 GV100GL [Tesla
  PG500-216]` exactly where predicted (PRC0 buses C0-FF). The dock/link facts that survived are
  folded into §8 below and `docs/v100/pcie-topology.md`.
- **Window step DONE (was the staged next step):** setup "PCIe 64-bit Window" = **64 G**
  (32 GiB BAR1 cannot fit the 16 G default; no ReBAR on GV100 so Auto can't key off) →
  **measured**: PRC0 window `0x18_0000_0000–0x27_FFFF_FFFF` (64 GiB, `/proc/iomem`
  `CIXH2020:00`) and `Region 1: Memory at 1800000000 (64-bit, prefetchable) [size=32G]`
  (`lspci -vvv -s c1:00.0`). Regions print `[disabled]` because **no driver is bound** (memory
  decode off) — that is NOT an allocation failure; the earlier read of "regions [disabled] ⇒
  window too small" was a misread, do not repeat it. `docs/v100/q3-playbook.md` §2.4/§5 is the
  procedure; §5's window item is checked.
- **Driver: the stock NVIDIA driver does not initialise on this host; `nvdriver_rs` is the named,
  in-progress remedy. The platform side is good — the card enumerates as `GV100GL [Tesla PG500-216]`
  `10de:1df0`, the link trains `8GT/s x4` on either splitter half, AER is clean, and firmware fully
  allocates the 32 GiB BAR1 (above-4G decoding works); `nvidia-smi -L` currently reports "No devices
  found."** The 580.159.03 proprietary modules were built clean against the vendor kernel (exact
  vermagic, zero warnings) and **did bind**, but RM fails host init: `NVRM: Chipset not recognized
  (vendor ID 0x1f6c, device ID 0x0001)` → `RmInitAdapter failed! (0x24:0x72:1603)`, deterministic
  across 4 attempts **with the version pair matched** (userspace 580.178.04 was already on the box
  from a partial `.run`). NVIDIA's RM has no platform table for the CIX root complex and does not
  recognise this chipset (`CPUID: unknown implementer/part 0x41/0xd81`) — a driver-support gap on
  the host side (a software problem with a named remedy in progress), not a hardware limit and not
  a build defect.
  Same gate on the 575 branch (`[MEASURED]` 2026-12-22): the CUDA 12.9.2 `.run` installs 575.57.08 modules
  that bind the card with no version skew, and RM fails identically — `Chipset not recognized (vendor ID
  0x1f6c, device ID 0x0001)` → `RmInitAdapter failed! (0x24:0x72:1589)`. The third field is a source line,
  so `…:1603` and `…:1589` are one path; 575.x hits the same refusal as 580.x. Not causes: arm64/sm_70, nor
  the `.run`'s own abort on an optional GPU-Direct dependency (`Install of nvidia-fs failed, quitting` —
  MOFED absent — leaving a 108 KB `/usr/local/cuda-12.9` with no `nvcc`). A failed `.run` still leaves
  modules loaded and the card bound, so the test is `nvidia-smi` plus the `RmInitAdapter` line in `dmesg`.
   Fresh re-test on the docked card (`[MEASURED]` 2026-12-25): full module unload + PCI unbind/rebind +
   **`NVreg_EnableMSI=0` actually applied** — identical `Chipset not recognized (0x1f6c:0001)` →
   `RmInitAdapter failed! (0x24:0x72:1589)`; MSI is not a cause. The platform shape behind the refusal:
   the DT host bridges (`compatible = "cix,sky1-pcie-host"`, nodes `pcie@0a010000`/`pcie@0a070000`/
   `pcie@0a0c0000`/`pcie@0a0d0000`) carry **no `dma-coherent`
   property**, RM logs `CPUID: unknown implementer/part 0x41/0xd81` — `0xd81` is the Cortex-A720 part;
   MS-R1 production layout measured per-core via `midr_el1`: cpu0,5–11 = `0x410fd811` (A720 r1p0),
   cpu1–4 = `0x410fd801` (A520) — and `1f6c` is absent from RM's chipset table — three platform
   axes stock RM has no answer for on CIX.
  `nvdriver` is a `#![no_std]` Rust driver that (a) builds `aarch64-unknown-none` with
  **explicit non-coherent DMA cache sync for ARM64 PCIe boards**, (b) has **Tesla V100 / GV100 as
  its primary validated silicon** — including 8× V100-SXM2-32GB (`10de:1db5`: same GV100 silicon and
  32 GB HBM2 class as our `1df0`, but *not* our variant, and see the clock derate below), and (c)
  covers kernels 5.15–7.3+, so `6.6.10-cix-build-generic` is in range. It runs **unmodified NVIDIA
  userspace**, so the installed 580.178.04 + staged `/lib/firmware/nvidia-rs/580.178.04/gv100.fw`
  (sha256 `681b0cee…`, verified) are the correct pairing — **do not downgrade userspace**. Needs
   no `CONFIG_RUST` (rustc runs out-of-tree via `utils.mk`), so no kernel rebuild for bring-up.
   **Firmware pack re-staged (`[MEASURED]` 2026-12-25):** the 2026-12-22 rootfs re-flash wiped the
   original staging — `/lib/firmware/nvidia-rs/` was gone from the board. Regenerated byte-identical:
   `NVIDIA-Linux-x86_64-580.178.04.run` (378.8 MB, workstation sha256 `5975a86e…`) → unpacked
   `kernel/nvidia/nv-kernel.o_binary` (107.5 MB, sha256 `5269a23f…` = the digest
   `tools/fetch_580_kernel_object.sh` pins) → `tools/extract_gv100_firmware.py --family gv100` →
   `gv100.fw` **85 records, 472,613 B, sha256 `681b0cee99790916…`** — matches the pre-wipe
   `681b0cee…` exactly. Copies: board `/lib/firmware/nvidia-rs/580.178.04/gv100.fw` (+ manifest) and
   `/root/src/nv-kernel.o_binary`; workstation `ops/nvdriver-msr1/fw-src/nv-kernel.o_binary` + the
   `.run`. Re-fetch recipe lives in the repo script (installer never executed; digest-checked).
   **First board build of `nvidia_rs.ko` complete (`[MEASURED]` 2026-12-25):** tree = E4 `b89b460b`
   + one local commit `e8e0eeb5` (12-line `pci_dev_is_disconnected` shim in `sriov_reveal.c` — the
   CIX headers lack the `drivers/pci/pci.h` declaration; identical predicate to the shim upstream
   already ships in `pci_adapter.c` for the same gap; `sriov_reveal.c` is GA10x/x86-fleet code,
   untouched by our GV100 path). `make modules` linked all three `.ko`s (rustc 1.100.0 exact toolchain
   pin; kernel-built-by gcc 12.3 vs ours 12.2 warn only). The only build-gate failure is the
   **documented arm64 false positive** (`upstream-issue-arm64-memcpy-gate.md`): `check_kernel_module.py`
   rejects `memcpy/memmove/memset` references — verified `nm -u` shows exactly those three and every
   undefined symbol resolves to a kernel `Module.symvers` export; vermagic matches. Staged (never
   installed over stock): `/root/nvstage/lib/modules/6.6.10-cix-build-generic/extra/` —
   `nvidia_rs.ko` md5 `96e892046cd7bb9fe0713aeeb93dcacb`, `_modeset` `d723e210811ad4496ab93167caa7388d`,
   `_peermem` `2433bae308296551be72f3f2061e228a`.
  Running record: `docs/v100/arm64-nvidia-bringup.md` (canonical); `docs/v100/driver-adapt.md`
  is the board artifact index.
- **Support ceiling: R580 is the last NVIDIA branch that supports Maxwell/Pascal/Volta**
  `[SOURCE]` — NVIDIA's public driver-support matrix. Pin userspace and firmware to **580.178.04**; never install or diff against
  590/6xx — sm_70 is gone there and the code paths assume silicon we do not have.
  `open-gpu-kernel-modules` is **Turing and later only** (no GSP on Volta), so it contains no
  GV100 ACR/PMU/SEC2 bring-up and is not a source for this card. The only version-correct
  Volta references are the stock 580 payload on the board and the card's own VBIOS.
- **Provenance caveat (`[SOURCE]` — our own read of nvdriver's `reports/`, 2026-12-20):** the project
  describes itself as *clean-room*; that
  is **not** accurate — it is built on direct reverse engineering of NVIDIA binaries (their own
  `nvdriver-msr1/nvdriver/reports/nvidia-580-artificial-restrictions-rea.md` (gitignored clone) is
  disassembly, `.rodata` tables and struct
  offsets). Irrelevant for one-off local use, but two consequences for us: **do not repeat the
  clean-room claim in our docs or in anything upstream-facing** (issue text, PRs), and treat their
  register-level assertions as *reverse-engineered from the real RM* rather than as documentation —
  which is arguably stronger evidence, just differently sourced. Their `reports/` disassembly notes
  are also the only place we are likely to find GV100 PCIe/BAR/P2P register semantics, useful later
  for the BAR1/P2P side of the second-GPU plan (the CIX host-PHY question is still answered nowhere).
- **Kernel rebuild/upgrade is in scope** — it is a technical decision made here: if a kernel change
  is needed, make it. Constraints that remain
  in force: any new kernel must preserve the §6 `mali_kbase` lockdown (one that binds it is a
  board-kill event, not a soft failure); rebuild from the **CIX vendor tree**, not a mainline bump
  — losing `pci-sky1` / `phy-cix-pcie` / CRU loses both boot and the `_DSD "num-lanes"` strap path
  the whole §2 analysis rests on; keep the currently-booting kernel as an explicit GRUB fallback
  and never remove it; no `apt upgrade`/purges; and keep `nvdriver`'s DKMS **unregistered** so a
  future kernel update cannot auto-load a GPU driver on this board.
  - **Two measured constraints on *how* a new kernel can even be tested** (2026-12-25, full record
    `docs/platform/kernel-upgrade.md` §10): **kexec is not a usable test vehicle on this board** —
    four `6.18.71-msr1+` starts died silently, and the control (kexec of the *running, known-good*
    6.6 kernel with its own initrd) failed identically and needed a physical power cycle, so a GRUB
    boot is the only valid first-boot method; and `patches-6.18` **ships no `cix,sky1-wdt` driver**
    (0 of 290 patches in any `cix-linux-main` set adds one, so there is nothing to cherry-pick) while
    6.6 leaves `/sys/class/watchdog/watchdog0` `state=active timeout=30` (kernel-held, not
    magic-closable from userspace) — so a 6.18 kernel has no watchdog support at all. **Do not read
    the firmware's `AP_AWDT` (`0x43`) as that watchdog firing**: 6.6's `sky1_wdt_shutdown()` runs on
    the kexec path and reprograms the counter to ~3.26 days before jumping, and the self-kexec control
    proved no 30-second reset fired, so the identity of the `AP_AWDT` block is **UNVERIFIED**. Record:
    `docs/platform/kernel-upgrade.md` §10.3(4) + §10.4.
- Link trains at **Gen3 8 GT/s × 4**. The board's x8 OCuLink feeds a **2-port splitter** that presents
  each half as x4; **both halves were measured carrying a working 4-lane link** (AER `CESta`/`UESta`
  clear), so x4 is the splitter half-width — not a dock/cable/latch/slot unknown (an earlier note
  dropped the splitter as "unverified"; it is not, and the halves are told apart only by the
  operator's physical labels, since `LnkSta` gives width only). Budget **~3.9 GB/s raw / ~3.4 GB/s
  effective per GPU** for load / partial-offload spill, and note that HBM-resident decode is not link-bound.
  This card is **`10de:1df0`**, which `lspci` names exactly as `GV100GL [Tesla PG500-216]`. Its
  **rated** HBM2 clock is **1107 MHz (~1134 GB/s)** — ~1040 GB/s
  reachable per upstream Triad on a V100 at that clock. **Trap:** `nvdriver` defaults all V100s to
  `v100_hbm_ndiv=0` = **877.5 MHz (~900 GB/s)** as a family-wide safety default aimed at the
  low-power SXM2 modules, so benching at its defaults silently costs ~26 % memory bandwidth on this
  part; restoring spec is `v100_hbm_ndiv=82`. (Their issue #76 instability report at 1053/1107 is
  against a non-S `V100-PCIE-32GB`, where those clocks genuinely are above spec.)
- **Reading nvdriver's tables against our card (`[SOURCE]`-derived — nvdriver parameter docs + NVIDIA
  published V100S specs, cross-checked by us 2026-12-20):** much of what
  their README calls "opt-in tuned" is simply **our factory baseline**, because their test vehicle
  was a low-power SXM2 module and ours is the PCIe V100S. Their HBM "unlock" (1107 MHz) is our
  stock; their *defaults* (877.5 MHz HBM, 1290 MHz GPC) are a **derate on both axes** relative to
  this card (max SM **1380 MHz** per `../docs/hardware/UM780.md` — the fleet-docs repo, local-only;
  contributed by us as `C:\Projects\llama\patches\llama-fork/series/0003-docs-UM780-backport-proof-record-environment-method-.patch`
  (it lived at `patches/msr1/0010-…` until the series consolidation; that path no longer exists);
  same card model, and our card has never run a
  driver and has never reported a clock). So "bench at driver defaults" is not a fair stock
  comparison — it would silently lose ~26 % memory bandwidth and ~6.5 % SM clock.
- **Divider map** (from their parameter docs; arithmetic checks out on both published points):
  GPC `MHz = ndiv × 7.5` → `511/172`→1290 (the default open-loop cap), `184`→**1380 = our spec**,
  `190`→1425, `204`→1530; HBM `MHz = ndiv × 13.5` → `82`→**1107 = our spec**, `80`→1080,
  `78`→1053. Reaching GPC > 1290 requires PMU VOLT V/F, which their V100 field report says answers
  `NV_ERR_NOT_SUPPORTED` — so **`nvidia_rs` may be unable to hold our card's rated 1380 MHz SM.**
  If it caps at 1290, that is a driver limitation to report as a delta, not a dock or thermal fault;
  capture the `GV100 P0 GPC NDIV request capped` dmesg line to tell the two apart.
- Volta capability for llama.cpp (`docs/v100/volta-capability.md`): sm_70 supported in CUDA
  backend (CUDA 12.x toolkit); FA has Volta branches (untuned); FP16-TC ~125 TF but **no
  int8-TC** (DP4A present ⇒ Q4/Q8 fine), no BF16 ⇒ full offload of Q4/Q8 is the play (~60–120
  t/s estimated vs CPU 12–19); no display outputs; HBM2 ECC on + `nvidia-persistenced`.
- eGPU alternatives: **the board has no USB4/Thunderbolt host controller** — absent from everything
  readable (DSDT/IORT, the EDK2 tree, the running kernel config; the Type-C ports are 10 Gbps USB +
  TCPC). Projected bandwidth: TB-chip chains ≈ 2.2–2.8 GB/s (community figure), below the ~3.5 GB/s
  working figure. The M.2/PRC1 riser path is set aside by operator preference and no M.2→OCuLink
  adapter is in this fleet (weights-resident only); it was never tested. `docs/v100/usb4-egpu.md`.
- **Card is GV100 stepping A1.0 (PCI rev `a1`).** `[MEASURED]` off BAR0: `PMC_BOOT_0 = 0x140000a1`
  (exact match to nvdriver's GV100 ID constant; the `a1` suffix is chip-type, not stepping) and
  `PMC_BOOT_42 = 0x140a1000` → A1.0. So stage 8 is not an identification failure. nvdriver's ACR
  path has no chip/revision branching and `gv100.fw` has no revision field at all (85 records keyed
  by descriptor/bundle/tag only) — a mismatch would be image *content*, not selection. Upstream's
  own parameter text calls `v100_hbm_ndiv=82` (1107 MHz) the **V100S** value.
- **BAR1 is 32 G @ `0x18_0000_0000`, assigned by firmware.** `[MEASURED]` at cold boot with no
  driver bound; `enable_resizable_bar=0` does not reduce it. The #160 parameters are free, and the
  second-GPU window arithmetic does not depend on them.
- **Stage-8: placement aliasing disproven; FB-aperture reads are lethal (`[MEASURED]` 2026-12-25).**
  E4 emits the placement notes (`42320010` FB word = `0x20a` = 32 GiB; `41430024` HS-image pages):
  unclamped the SEC2 image lands at `0x7FDF79000` (inside the `0x7F0CD0000+` alias window); with
  `vram_limit_mb=30720` it lands at `0x77DF79000` — the clamp demonstrably fired — and the failure is
  byte-identical anyway. The HEAD read-back suite then ran on the board tree (variant A,
  `ae866ef9`) and returned the verdict: **the BAR2-window path does not round-trip** — the controlled
  16-byte pattern fails at head and tail (`1B13=1B17=0`, only window word 0 sticks), read-back is a
  stable aarch64-code page (`f2a01020 f2c00080 d5380501`), reproducing the 2026-12-20 capture
  byte-for-byte. SEC2 executes host-kernel bytes past word 0 — stage 8 is an **upload-path failure**,
  placement-independent. Next lever: route all ACR memory traffic via the working BAR1 identity path
  under a low clamp (≤4 GiB, v8-proven), or root-cause the BAR2 window. Full receipts:
  `docs/v100/arm64-nvidia-bringup.md`. The param-only `bringup_bar1=1` cross-check then localized
  the fault **below register level**: BAR1→BAR2 read sees nothing and BAR2→BAR1 returns error bytes
  even at `0xFF770000` with the window register programmed (`42310008=0`, `42310009=bad0ac51`,
  post-run `0x1714=0x400fffa1`) — BAR1 works, BAR2 is dead both directions; the variant-C BAR1
  route is the confirmed lever. **Variant C then ran (`3ad66149`, `acr_bar1_route=1` + 4 GiB clamp)
  and the ACR load PASSED: `41430030=0x0` (first time; was 0x65 always), halt-polls 3.8M→6,
  read-back `1AF3=0/1AF6=1/1B13=1B17=1` — image+instance+page-tables all land and verify via
  BAR1.** The wall moved to **PMU bring-up** (`504d_00xx` note family, `halted at poll 6 value
  0x10`); PMU buffer write paths are the next audit. Receipts:
  `evidence/variantC-*-20261225.txt`, `docs/v100/arm64-nvidia-bringup.md`.
  Userspace streaming reads of the BAR1 aperture **hard-hung the board** once (log dies at the 16 GiB
  boundary, empty pstore, self-reset ~10 s later; clean recovery, no data lost): BAR0 dword reads and
  driver-side accesses only, from now on, permanently.

## 9. Fleet history — the R9 / Intel Arc Pro B60 campaign (removed 2026-12-22)

- A llama.cpp SYCL campaign ran on the night of 2026-12-18/19 on a **second fleet machine,
  "R9" (x86)**, fitted with **two Intel Arc Pro B60 24 GB** cards. Those cards have since been
  **removed from R9**; R9 is no longer part of this fleet's GPU work and has nothing to do with
  the MS-R1.
- The campaign's detailed record — the `docs/b60/` tree and the B60 patch artifacts under
  `patches/` — was **removed from this repo on 2026-12-22** as R9 contamination. It is **not
  lost**: recover it from git history (the commit that removed it). The 13-patch llama.cpp series
  itself (`C:\Projects\llama\patches\llama-fork\series\`, 0001–0013) and the fork branches stay — they are
  engine work, not R9 material.

## 10. Known issues catalog (pointers)

`docs/platform/known-issues.md` is the catalog; headline items: RAM byte-18 corruption saga
(other units; **this unit screened clean**; ipbloq RSVL-DMA fix merged Armbian; bios#5/#81),
bios#7 A720 voltage margins, #70 panthor PM stray DMA, AER storm PR#103 (LTSSM latch
unmasked), #106 NVMe handoff, NIC link loss after warm reboot, CPPC AE_NOT_FOUND (governors
decorative), no vendor BIOS updates coming. The two **board-safety** items: kbase crash class
(§6) and `rmmod linlon_dp` (§7) — plus the entire flashing doctrine (§3 pointer). OpenCL note:
the vendor `libOpenCL` **segfaults** when the Mali kernel driver is absent (open defect, not a
choice); run `clinfo`/`clpeak` with `LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu`; board has
a platform count that tracks whether `mali_kbase` is loaded — read it with
`ls /etc/OpenCL/vendors/ && clinfo | grep -c 'Platform Version'` (measured 2026-12-21: 1 with
`mali_kbase` up) — details + the demonstrated guarded Mali path:
`docs/platform/opencl-mali-on-the-r1.md`.

## 11. Provenance & what happened to the old files

- Full event timeline = the git log + `firmware/FLASH-HISTORY.md`. Measured 2026-12-21:
  **196 commits, first `90bdd45` on 2026-12-19** (66 on 12-19, 127 on 12-20, 3 on 12-21). An earlier
  revision of this line said "46-commit git log (Dec 17–19)"; **zero commits exist on Dec 17–18**, so
  both the count and the range were wrong, and the sentence had been copied forward without re-measuring.
- Campaign diaries were deleted after consolidation; their wrong claims (impl10_state.md's
  "intentional cycles", read as **wrong** — see FLASH-HISTORY §4) survive only in git history.
- Raw benchmark transcripts kept: `evidence/bench/`. pstore captures: `evidence/pstore/`.
  USB-DP forensics: `evidence/usbdp/`. Video probes: `evidence/video-audit/`.
- Repo layout migration + casualties (one unrecoverable untracked doc: `ABI-GUARD-6610.md`,
  never committed — subject reconstructed in driver-plan/kernel-upgrade).
- ~47 GB of re-downloadable corpora and build trees deleted after proving every commit tip
  lives on the fork/tags and every fact these docs cite is preserved here or in `docs/`.
- **V100 thermal throttle — UNVERIFIED ASSUMPTION, not a planning threshold.** The figures
  "hard-throttles at 84 °C, down to ~150 MHz (~9× collapse from 1380 MHz); >80 °C means already
  throttling" are an **unverified assumption**: never measured on this card, which has never run
  under load (no driver → no NVML → no clock or temperature ever reported from it), and backed by
  no dated in-repo artifact — they trace only to docs commit `535a9f1` (2026-12-20), which asserts
  them without a source (lead adjudication D1, 2026-12-20). Normal operating clock **1380 MHz** is
  UM780-recorded for the same card model (separate, measured). Because the ceiling is unverified it
  does **not** gate bench planning; the measurement-hygiene consequences below are kept as
  **precautionary** practice, not as responses to a known hard limit: (1) point sampling at
  start/middle/end is **insufficient** — a transient excursion that recovers prints as a clean row,
  so every arm still needs a ~1 Hz continuous sampler logging `clocks.sm / temperature.gpu /
  power.draw / clocks_event_reasons.active`, reported as **min/max/mean SM clock + max temp per
  row**, with any row whose min clock is far below its mean labelled throttled regardless of its
  t/s; (2) if throttling ever binds, the answer is **cooling, not configuration**; (3) establish
  *which* mechanism enforces it (`Sw Thermal Scaling` vs `HW Thermal Slowdown`) and the settling
  clock — that decides whether a cooling fix on this dock is even reachable. (The old claim that
  this ceiling "dwarfs link width, clock derate and ECC" and ranks ahead of `cuda-build-bench.md`
  §5.2 is withdrawn with the unverified figure.)
- **GPU temperature is readable with no driver at all** — "no driver ⇒ no temperature" is false.
  The GV100 path (nouveau `gp100_temp_get`, which also covers Volta) reads **BAR0 + `0x020460`**:
  bit `0x20000000` = valid, bit `0x40000000` = shadowed, **temp °C = `(raw & 0x0001fff8) >> 8`**.
  Same ioremap harness as the `bootid` module that captured `PMC_BOOT_0`. Worth one read at the
  moment of a stage-8 attempt so "the card was cold" is a measurement, not an inference.

## Firmware image facts

- `firmware/r1-spi-backup.bin` 8,388,608 B md5 `8f5ac3871a99bf7a92f637f76f64d8e5`. `firmware/ms-r1_2026Q3.bin` 8,388,608 B md5 `a8706fdc373d6e48b623eaa6732a1ff3`. Differing bytes 2,296,336 over 621 4 KiB blocks, first divergence `0x100000`.
- `TZGT`/`tzgt`: factory 0, Q3 4. `linlon`: factory 0, Q3 5. `dptx`/`DPTX`: factory 0/0, Q3 2/2. `display`: factory 0, Q3 2. `CIXH502F`: 5 in both. `backlight`: 1 in both.
- Q3 `DSDT` declared length 71,269 B vs factory 65,836 B. Q3 carries one additional `SSDT` of 3,229 B; the factory's two (`3,328`, `8,034`) are byte-length identical to two of Q3's three.
- The Mali thermal-zone defect and the `linlon_dp` binding surface are Q3 artifacts. Mali under factory firmware requires none of the Q3-era enablement/recovery tooling (the `tzgt` shim, `msr1-mali-enable`, the module-recreation and recovery helpers — see `docs/platform/mali-kbase.md`).
- `docs/platform/upstream-cix-mali.md` defect 1 is a defect in Q3 code; the shipping image does not contain the zone. Defects 2-5 unaffected.
- `FU.efi -f backup.bin` (`r1-spi-backup.bin`) is a full restore: it rewrites NVRAM to defaults (BootOrder reverts, USB entry lost) and drops memconfig to 5500, so boot entries and `FU.efi -mem mem6400.bin` must be re-applied afterwards. Bricking path; console required.
- Firmware matrix (`firmware/FLASH-HISTORY.md` §6): factory `Beta2-W43M251025052445N` and 0429 `Beta2-W18M260429130207N` probe clean, but their PCIe 64-bit window (16 GiB hard-wired on 0429) cannot host the V100's 32 GiB BAR1. Only `2026Q3` hosts the card, and `mali_kbase` blacklisting is the deliberate Q3 crash kill-switch. A firmware restore is therefore a trade between objectives, not a free win.
