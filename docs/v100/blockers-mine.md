# V100-BLOCKERS-MINE — pre-OS GPU-hang root-cause classes from primary sources + discriminating bench tests

Date: 2026-12-19. Author: v100-mine (delegated by lead). **Method: web research + local source
forensics only — NO board, NO ssh, NO benchmarks.** Every claim carries a URL (web) or `file:line`
(local repo). Inference is labelled. Search-engine caveat in §7.

## 0. The case (given facts)

- Board: Minisforum MS-R1, CIX CP8180 ("Sky1") aarch64, UEFI EDK2/ACPI. Firmware **0429 vendor
  build** (`Beta2-W18M260429130207N`, `ref/extract/MS-R1-BIOS-20260429/cix_flash_all2_MGP1WSB_20260429.bin`;
  menu surface tabulated in `docs/firmware/firmware-menu-diff.md`).
- Card: **PCIe Tesla V100S 32 GB (`10de:1df0`, board PG500-216)** in a **Minisforum OCuLink dock**,
  in the OCuLink "x8" slot. PCI-ID-verified (commit `f2c403e`) → **BAR1 = 32 GiB**. **There is no
  SXM2 module on this board and there never has been**; the identity question settled in favour of a
  genuine PCIe part. Where this file reasons about SXM2 modules it is quoting other people's
  hardware, and that reasoning does not transfer — see Class 5.
  Slot = **PRC0** (x8 RC, ctrl-id 0, ECAM 0x2C000000, buses C0–FF, 16 GiB 64-bit window
  0x18_0000_0000–0x1B_FFFF_FFFF) — `docs/v100/pcie-topology.md:9-31`.
- Slot `_STA` is **link-up gated**: PRC0/PCP0/PCI0 appear only when ARV byte 0x0D (RP_00 link-up,
  RAM-side table rebuilt every boot) is set — `docs/v100/enable-options.md:6-20`,
  `PCIe-TOPOLOGY.md:81-82` (correction: 0x0D is link status, NOT a SKU byte).
- Symptom: **pre-OS hang when the card is present** — board never reaches Linux/journald, pstore
  empty for those attempts; card-out boots clean every time. Operator live facts: enabling
  bifurcation "fails" (explained, `FIRMWARE-MENU-DIFF.md` §4a) and **M.2 (boot NVMe) disappears /
  becomes disabled with the V100 present** (`FIRMWARE-MENU-DIFF.md` §4b — unexplained by any
  firmware-level coupling; power-delivery or AER/strap destabilization are the stated suspects).
- Why pstore is empty is itself diagnostic: ramoops/pstore record *kernel* crashes; a hang inside
  EDK2 (or a hard SoC bus hang before the kernel writes anything) leaves zero residue, and this
  kernel's lockup detector is dead — "hangs are silent; serial console is the witness"
  (`docs/platform/known-issues.md:17`). The hang is therefore somewhere between power-on and
  ReadyToBoot, or a hard bus hang the kernel never survives to report.

Board observables for the "what does the operator see" columns: this is a headless ARM board —
display is the iGPU over HDMI (the V100 itself has **no display outputs**,
`docs/v100/volta-capability.md:65-66`); there is no POST-code display and no PC speaker known
to exist on this board [INFERRED — not in any local doc]. So the discriminating observables are:
**(a)** black screen before logo, **(b)** logo then hang, **(c)** setup reachable (F2/Del),
**(d)** reset-loop period vs solid freeze, **(e)** whether the NVMe boot option is visible at all.

---

## Class 1 — NVIDIA VBIOS without UEFI GOP / x86 OpROM on a non-x86 UEFI host

### Verdict up front: REFUTED as a hang cause on this platform — EDK2 never executes x86 OpROMs

The question was whether EDK2's PCI bus driver hangs trying to exec an x86 OpROM when no IA32
emulator exists, or skips cleanly. **Source answer: it skips cleanly — there is no execution path
to hang on, in either upstream EDK2 or this board's firmware fork.**

1. **This board's firmware fork (the code actually running, retail 2026Q3-RC2.3 tree — best
   available proxy for 0429's BL33; see caveat in §7):** `Platform/CIX/Sky1/Drivers/Pci/PciBusDxe/`
   is a full PciBusDxe fork. Its OpROM path, `LoadOpRomImage()`
   (`_research/cix-edk2-platforms/Platform/CIX/Sky1/Drivers/Pci/PciBusDxe/PciOptionRomSupport.c:379-570`),
   only **reads** the Expansion ROM BAR into a pool buffer via `PciRootBridgeIo->Mem.Read`
   (:453-459, :533-539), registers it in the internal ROM database for light enumeration
   (`PciRomAddImageMapping`, :553-561), and stores it as `PciIo.RomImage` (:547). **There is no
   call that transfers execution to the ROM** — no init-entry call, no `Exec16`, no function
   pointer invocation, anywhere in the fork (grep for `Execute|RunOpRom|->Init(|StartImage|
   LoadImage` over the whole fork directory returns only the EFI-image dispatch below and unrelated
   `gBS->` service calls). Legacy `PCI_CODE_TYPE_PCAT_IMAGE` OpROMs are measured and copied
   (:502-518) and then dropped. An x86-only VGA OpROM therefore cannot hang the CPU on this board:
   the worst it can do is make the *ROM BAR read* stall — which is a link/power problem (Class 3),
   not an OpROM-execution problem.
2. **The only execution path is EFI-format OpROMs, and it fails closed on arm64:** the same fork
   detects `PCI_CODE_TYPE_EFI_IMAGE` OpROMs (:357, :701) and dispatches BS/RD-driver images via
   `gBS->LoadImage` + `gBS->StartImage` (:731-746); `EFI_IMAGE_SUBSYSTEM_EFI_APPLICATION` images
   are skipped (:708). Upstream EDK2 is identical in structure
   (`tianocore/edk2` `MdeModulePkg/Bus/Pci/PciBusDxe/PciOptionRomSupport.c`:79-81 subsystem check,
   :741-756 LoadImage/StartImage —
   https://raw.githubusercontent.com/tianocore/edk2/master/MdeModulePkg/Bus/Pci/PciBusDxe/PciOptionRomSupport.c).
   On an arm64 build an x64 PE/COFF OpROM image **fails `LoadImage` on machine-type mismatch** and
   the driver records the device path and continues (:741 "Record the Option ROM Image device path
   when LoadImage fails") — a clean skip. EDK2 has **no CSM and no x86 emulation at all**, so a
   legacy-only VBIOS is simply never executed on any EDK2 platform, x86 included (this is why OVMF
   cannot boot legacy-OS scenarios). A native-arm64 EFI OpROM driver would load — but NVIDIA does
   not ship arm64 OpROM drivers in Tesla VBIOSes [INFERRED from absence in all VBIOS databases
   checked; no arm64 GOP exists for GV100].
3. **The V100 doesn't need an OpROM to be enumerated.** Real-world x86 UEFI precedent: the Dell
   Precision 7920T thread's original poster runs a V100 16GB PCIe on a no-CSM UEFI BIOS with
   above-4G decoding; the card enumerates (`lspci` sees `GV100GL [Tesla V100 PCIe 16GB]`) and only
   the *driver* stage fails later on BAR1 allocation — no firmware hang
   (https://forums.developer.nvidia.com/t/tesla-v100-16g-pcie-on-dell-precision-7920t/351568).
   Tesla/datacenter cards are headless compute devices; EDK2 enumerates them without any OpROM.
4. **VBIOS identity:** do not touch it. Third-party reports describe V100 variants whose device
   identity is a config-level hardware strap rather than VBIOS-set, and document cross-flashing
   between variants as bricking
   (https://forums.developer.nvidia.com/t/tesla-v100-32gb-pcie-detected-as-sxm2-original-vbios-verification/390481).
   Not a live question here: our part reports `10de:1df0`, its own PCIe identity, unambiguously.

### ARM-platform + Minisforum/CIX community reports (what is retrievable; see §7 for gaps)

- HeyMeco tracker (the firmware this board's Q3 image comes from): **no discrete-GPU pre-OS hang
  report exists** — `ENABLE-OPTIONS.md:32` "NOBODY has reported a card in the slot yet." The
  closest items are #7 (I/O-window absence hid an RTL8126 NIC — the *skip* behavior, below) and
  #5 (MS-R1 bricked by a Q3 flash, recovered by reflash):
  https://github.com/HeyMeco/edk2-cix-sky1/issues/7 , https://github.com/HeyMeco/edk2-cix-sky1/issues/5 .
- Discrete GPUs **do** work on this SoC family when power/PERST are sane: Neol00 issue #10 reports
  an AMD graphics card running on the Orion O6 (same CIX Sky1 CD8180 SoC)
  (https://github.com/Neol00/edk2-cix-unlocked/issues/10); Neol00's V2.5 window work was
  "tested on the Radxa Orion O6" (patch 0010 header, local) and the window option "was verified on
  an Orion O6 by its original author" (`_research/edk2-cix-sky1/docs/validation.md:14`).
- Spacemit-K1 (different ARM/RISC-V SoC, same failure physics): an endpoint that is electrically
  odd **hard-hangs the host controller's register accesses** — see Class 3; NVIDIA Quadro P400 and
  T400 enumerated fine on the same port, so "NVIDIA card" is not inherently the trigger; the
  specific card's electrical/behavioral response is
  (https://lore.kernel.org/all/20260825052249.66921-1-bbanelli@gmail.com/).
- **Gap (honest):** Asahi/Apple-Silicon eGPU threads, Jetson Orin eGPU threads, Qualcomm-laptop and
  Ampere/ThunderX2-with-NVIDIA reports, r/minisforum and Minisforum-forum GPU threads, and the
  sffed.com OCuLink board were **not retrievable from this environment** (search backends bot-
  degraded; sffed.com connection timed out; reddit 403). Absence of evidence here is NOT evidence
  of absence in the wild. Nothing retrieved contradicts the source-level verdict above.

### Distinguishing signature / 30-second test / fix

- **Signature if it were real** (it isn't, per source): hang during early enumeration with the ROM
  BAR being read — indistinguishable from a dead link; no setup, no logo. **But the source rules
  out execution; the only stall vector is the ROM-BAR MMIO read on an unresponsive card = Class 3.**
- **30-second test:** none needed for the hang question. Confirmatory only: on any x86 UEFI host
  without CSM the same card enumerates fine (Dell precedent above) — OpROM is not required.
- **Fix:** none applicable. Do not chase VBIOS flashing (brick risk, thread above).

---

## Class 2 — MMIO/BAR space exhaustion at DXE for big-BAR GPUs on small 64-bit windows

### What this platform's firmware actually does on allocation failure: SKIP, not hang (source-verified)

1. **The stock window math is a proven blocker for this card:** every Sky1 root bridge gets a
   fixed 16 GB above-4G window aligned to 16 GB; RB0 (x8) = 0x18_0000_0000 + 16 GiB
   (patch 0010 header + `mLayouts[]`, local
   `_research/edk2-cix-sky1/patches/2026Q3/edk2-platforms/0010-Platform-CIX-Sky1-selectable-PCIe-64-bit-MMIO-window.patch:7-18,679-685`;
   `docs/architecture.md:125-133`). A Resizable BAR must align to its own size, so **a 16 GB BAR1
   can only sit at the window base, leaving zero room for the device's other BARs or the bridge
   window — "GPUs with 16 GB of VRAM fail to resize and 24 GB cards (32 GB BAR) cannot be placed
   at all"** (patch 0010:7-11). This card's BAR1 is **32 GiB** (32 GB V100S PCIe, PG500-216, PCI-ID
   verified — `f2c403e`; BAR1 = full VRAM per `docs/v100/volta-capability.md:27-29`) → it
   **cannot be placed at all** in the stock 16 GiB window; the 64G layout is the minimum that
   houses it (`V100-Q3-PLAYBOOK.md:80`: "64G suits 24 GB GPUs" i.e. 32 GiB BARs). **V100 (Volta) has no
   Resizable-BAR capability** [INFERRED — ReBAR postdates Volta; playbook `V100-Q3-PLAYBOOK.md:94`
   reaches the same conclusion], so even Q3's "Auto" window mode picks Stock 16G for it
   (`V100-Q3-PLAYBOOK.md:94`) — the window must be set **manually** (32G for a 16 GiB BAR1).
2. **0429 has no window control at all:** the "PCIe 64-bit Window" setup item is **Q3-only** —
   absent from the factory and 0429 images entirely (`FIRMWARE-MENU-DIFF.md` §2a row 3, §2b list,
   §3 conclusion); there is **no "Above 4G"/"4G Decoding" item anywhere** in any of the three
   images (`FIRMWARE-MENU-DIFF.md` §2a row 11 — "4G Decoding" has no HII string in any image;
   the windows are firmware-fixed, not setup-selectable). So on the operator's current firmware
   the 16 GiB-window-vs-BAR1 conflict **cannot be configured around**.
3. **Failure behavior on this platform is skip, with two documented variants:**
   - Memory-window exhaustion: the retail PciBusDxe allocator keeps successfully-allocated bridges
     — "Keep the resources that were successfully allocated so one over-sized root bridge does not
     block the other root bridges" (`_research/cix-edk2-platforms/Platform/CIX/Sky1/Drivers/Pci/PciBusDxe/PciLib.c:720-733`;
     Q3 tree equivalent `PciLib.c:466,943-952` per `V100-Q3-PLAYBOOK.md:30`) — plus a ReBAR-shrink
     attempt first (`AdjustPciDeviceBarSize`, `PciLib.c:841-844`; no-op for a non-ReBAR V100) and a
     final "continue with satisfied root bridges" path (:863-874). Result: **the V100's bridge is
     skipped/hidden; the rest of the system keeps booting.** It also raises an
     `EFI_IOB_EC_RESOURCE_CONFLICT` progress status code (:826-833) — visible only to a debugger,
     not the operator.
   - I/O-window variant (patch 0009, local): reporting the I/O window as absent makes "PciBus
     submits every endpoint I/O BAR as a resource request, allocation … fails, and **PciBus skips
     that whole root bridge — hiding all of its devices**" (patch 0009 commit message;
     HeyMeco issue #7 is the field confirmation: the original patch "would make pcie r8126 card not
     detectable" — https://github.com/HeyMeco/edk2-cix-sky1/issues/7). And with the stock
     zero-based window (`Bridge->Io.Base = 0`, retail `Silicon/CIX/Sky1/Library/PciHostBridgeLib/PciHostBridgeLib.c:122-123`),
     "a device's legacy I/O BAR could be placed at CPU physical address 0 with I/O decode enabled
     (**garbage or fault on discrete-GPU legacy BARs**)" (patch 0009 commit message;
     `docs/architecture.md:160-179` — "observed with discrete-GPU legacy BARs"). **Note:** a
     headless V100 almost certainly has no legacy I/O BAR [INFERRED — Tesla cards present no VGA
     range], so this variant likely does not apply to this card; it applies to consumer GPUs.
   - Hardware-decode failure variant: relocating bridge 0's base to a non-decoding address "fails
     completely — the card behind the x8 slot never comes up, **and the resulting allocation
     failure takes the integrated graphics down with it**" (patch 0010 `PcieWindowLib.c:20-24`,
     local). This shows resource/decode failures on this platform can have system-wide display
     consequences — but that is a wrong-base scenario, not our stock-config scenario.
4. **x86 precedent shows both signatures exist in the wild — firmware-dependent:**
   - *Skip/degraded (boots fine):* Dell 7920T, V100 16GB, above-4G enabled, no CSM: card
     enumerates, driver fails `NVRM: BAR1 is 0M @ 0x0 … probe of … failed with error -1`
     (https://forums.developer.nvidia.com/t/tesla-v100-16g-pcie-on-dell-precision-7920t/351568 —
     the canonical "invalid PCI I/O region" family:
     https://forums.developer.nvidia.com/t/nvrm-this-pci-i-o-region-assigned-to-your-nvidia-device-is-invalid/81645).
   - *POST hang:* same thread, steve396 (May 2026): "I am having trouble posting with my 32gb v100.
     It errors out on CPU0 pcie and hangs up on CPU1" with 4G memory map enabled — i.e., **some x86
     firmwares do hang POST on a 32GB-BAR V100** instead of skipping. A fix PDF was contributed
     (liamerskine91, same thread; image-only PDF, not text-extractable — BIOS workaround, content
     unverified). So "big BAR → POST hang" is a real class, but it is **firmware-behavior
     dependent**, and this platform's own source says skip.

### Distinguishing signature / 30-second test / fix

- **Distinguishing signature on THIS platform:** Class 2 predicts **"boots but invisible"** — board
  completes POST, logo renders, setup reachable, OS even boots — but the card never appears (no
  C0–FF bus in UEFI shell `pci`/`devtree`; no `10de` in `lspci`; no `CIXH2020:00` platform device
  and no 0x2C000000 in `/proc/iomem` — `V100-Q3-PLAYBOOK.md:274`, `PCIe-TOPOLOGY.md:39`). It does
  **not** predict a pre-OS hang on this firmware (allocator skips). If the operator's symptom is
  truly "never reaches OS," Class 2 alone does not explain the hang — but it is a **guaranteed next
  wall** the moment the hang is fixed, because 0429 cannot be configured around the 16 GiB window.
- **30-second test:** boot card-in. (a) If it hangs pre-OS → not Class 2 (go Class 3). (b) If it
  reaches UEFI shell: `pci` / `devtree` — **no C0–FF bus at all** = link never trained or bridge
  skipped (`V100-Q3-PLAYBOOK.md:248,274`); **C0–FF present but no `10de`** = enumeration/resource
  problem; **`10de` present with `BAR1 0M`** = allocation failure (Dell signature). Record actual
  BAR1 size (16 vs 32 GiB) — decides whether the stock window could ever fit it.
- **Known fix:** flash Q3/HeyMeco image (carries patch 0010) → setup **PCIe 64-bit Window = 64G
  manual** for this card's 32 GiB BAR1 (not Auto — Auto keys off a ReBAR capability the V100 lacks,
  `V100-Q3-PLAYBOOK.md:94,127`; 64G is the layout that houses a 32 GiB BAR per
  `V100-Q3-PLAYBOOK.md:80`; a 16 GiB-BAR1 card would use 32G)
  + patch 0009 I/O window + a kernel matched to Q3 tables (the 2026-12-19 boot loop was
  Q3-tables + year-old vendor kernel, Mali kbase −517; `FLASH-EVENT-2026-12-19.md`,
  `HEYMECO-FIELD-REPORT-DRAFT.md`) — a **two-variable change**, and igorpecovnik's brick-and-recover
  is the flash-risk precedent (HeyMeco issue #5). On 0429 there is **no fix path** for the window.

---

## Class 3 — PCIe link-training / PERST / power-sequencing hang (external dock / riser / OCuLink)

### This is the leading class for our exact symptom — multiple independent primary sources

1. **The exact failure physics is documented on an ARM SoC:** Spacemit-K1 (Milk-V Jupiter, RISC-V
   ARM-class SoC): probing the PCIe controller **with one particular card installed permanently
   wedges the CPU** — the CPU ignores NMI for 10 s; `kernel_init()` blocks forever; "the machine
   never finishes booting." Localization: it dies on the **first DBI write after clock/reset
   enable, before link training** — "an MMIO access that never receives a completion"; "a hard CPU
   hang due to an unanswered DBI read … because RISC-V has no completion timeout and no machine
   check to abort it" (https://lore.kernel.org/all/20260825052249.66921-1-bbanelli@gmail.com/).
   Three facts from that thread map directly onto our case:
   - **Cards that fail to train fail gracefully** ("Device found, but not active" → boot continues)
     — a clean link-down is NOT a hang; the hang needs a card that *half-responds* (electrical/
     behavioral quirk), exactly what a non-standard external dock can present.
   - **It is card-specific**, not SoC-specific: six other cards + NVIDIA Quadro P400/T400 were fine
     on the same port.
   - **The vendor kernel survived the same card** ("Phy link never came up" → boots) because it
     doesn't perform the same register sequence — i.e., **hang risk lives in the init sequence
     (firmware trainer / driver), not in "the card exists."**
2. **This SoC's PCIe error family is real and documented:** cix-linux-main #103 — on Orange Pi 6
   (Sky1), the NVMe root port's `aer_nf` line fires nonstop "right after link training
   ('waiting PHY is ready! retries = 1')"; cause = **local error register 0 bit 31, the
   LTSSM-transition indication, latches unmasked and nothing acks it**; 62,000 log lines in 13
   minutes; **hard lockup on 7.x** (1,730 interrupts in 19 s); "silent resets" under load
   (https://github.com/cixtech/cix-linux-main/pull/103). **Correction to the repo's standing
   hypothesis:** `PCIe-TOPOLOGY.md:46-50` and `boot-survival-kit.md:4` cite cix#103 as the pre-OS
   hang suspect, but #103 is a **post-OS kernel-driver bug** (AER IRQ storm) — it cannot itself
   cause a *pre-OS* hang. What it proves is that the **sky1 PHY/LTSSM error-latch hardware family
   is real on this SoC**; the pre-OS equivalent would be the closed trainer (`PcieInitDxe`) hitting
   the same latched-error/PHY-ready condition with no timeout.
3. **Strap/DLUC facts make a marginal link unrecoverable:** lane width and rate are PHY-strap
   programmed at probe (`strap_lane_count_in`, `strap_pcie_rate_max`, EQ-iteration timeout 2);
   **DLUC is disabled (`I_CFG_5=0x1F000000`) so links train at the strapped width and never
   renegotiate** (`pcie-bifurcation.md:52-66`); there is a known strap-address typo fix family
   (`1001-sky1-pcie-x2-fix.patch`, "rcsu strap addr typo fix", `pcie-bifurcation.md:180`,
   `firmware/FLASH-SPEC.md:29`). A bad OCuLink cable/connector/PERST timing → marginal or failed
   training → **no width renegotiation to fall back on**.
4. **The firmware trainer runs with the card present regardless of any gate:** EDK2 PCIe init
   (`PcieInitDxe` / per-controller AXI+refclk init) runs irrespective of the ACPI SKU/link gate
   (`PCIe-TOPOLOGY.md:46-50`, `boot-survival-kit.md:15-18`); the closed trainer waits for link-up
   with a **LinkUp Timeout (300–1000 ms, Q3-only knob; absent on 0429 — `FIRMWARE-MENU-DIFF.md`
   §2a row 6)** (`V100-Q3-PLAYBOOK.md:115`). Chain: setup var → ConfigData → closed trainer →
   `PcieLinkUpStatus` → GPNV/ARV 0x0D → `_STA` (`ENABLE-OPTIONS.md:16-20`). UEFI then **skips
   link-down bridges** (`PciHostBridgeLib.c:217`, retail tree verified :217-221;
   `V100-Q3-PLAYBOOK.md:30`) — so a cleanly-dead link yields an invisible-but-booting system; a
   **hang requires the trainer itself to wedge** (PHY-ready poll without timeout, or a controller
   register access that never completes — the Spacemit physics).
5. **Power-delivery signature is already on this board:** operator's live fact "**M.2 (boot NVMe)
   disappears / becomes disabled with the V100 present**" (`FIRMWARE-MENU-DIFF.md` §4b) — unexplained
   by any firmware-level coupling (PRC0/PRC1 are independent at every source layer: separate
   controllers, clocks, refclk groups, no shared strap block, no runtime bifurcation —
   `pcie-bifurcation.md`, `PCIe-TOPOLOGY.md`), so the doc's own ranking is: "**power delivery
   (shared upstream regulator, inrush/brownout) is the most likely explanation**, with cix#103
   AER/strap-fault family as the runner-up" (`FIRMWARE-MENU-DIFF.md` §4e). A V100-on-dock drawing
   250–300 W through an OCuLink-adjacent path can brown out a shared rail → NVMe drops → and the
   trainer/SoC can wedge. Also relevant: "**EC will not restore power after AC loss without
   power-key press**" (`docs/platform/known-issues.md:16`) — this board's power-on sequencing is already
   quirky.
6. **PERST/power-stable timing:** the PCIe convention (PERST# deasserted only after power is
   stable, ≥100 ms per the PCIe base spec) is what a compliant dock must implement; the Spacemit
   vendor driver's instrumented sequence shows the expected shape ("assert PERST# + 100 ms" then
   clock enable — lore thread above). The OCuLink spec itself carries power appendices for
    hot-plug power control (https://pcisig.com/specification-overview/oculink). **A third-party
    dock that does not hold PERST until the card's rails are sequenced/stable, or back-powers
    the card through the lanes, is precisely the "half-responding card" the Spacemit thread shows
    can wedge a host controller.** No sequencing spec is published for this dock — its behaviour is
    documented only via community threads (Class 5 below). [Spec
    fact from PCIe base spec is not publicly citable; the driver sequence + OCuLink spec page are
    the citable proxies.]

### Distinguishing signature / 30-second test / fix

- **Distinguishing signature:** hang **before logo / during early POST** (training + trainer run in
   early DXE); setup **not** reachable (console not yet up) or reachable if the hang is later;
   **reset-loop vs solid freeze** discriminates WDT involvement — on 0429 the boot WDT period is
   the pre-Q3 value (Q3 patch 0004 "raises period from 20 s to 90 s and disarms at ReadyToBoot",
   `HEYMECO-FIELD-REPORT-DRAFT.md:80-81`; the playbook's 90–120 s loop signature is Q3-specific,
   `V100-Q3-PLAYBOOK.md:246`) → a 0429 pre-OS hang with WDT armed should loop at **~20 s**
   [INFERRED — 0429 WDT disarm behavior not in local sources; verify on bench]; M.2/NVMe boot
   option **missing at power-on** (inrush/brownout) vs **missing only after x8 link trains**
   (AER/strap family) — the exact discrimination `FIRMWARE-MENU-DIFF.md` §4e recommends; ARV 0x0D
   link-status byte = **0** with card seated (if the board reaches a state where the table is
   readable); hang timing **varies with dock power state / cable / reseat**.
- **30-second bench test (the discriminator suite, in order):**
  1. Card **out** → power-on → confirm baseline boots (proven: `boot-survival-kit.md:74`).
  2. Power off. Seat card + dock. **Dock aux power ON first, then board power.** Watch: hang before
     logo? NVMe boot option visible in the UEFI boot menu? ~20 s reset loop vs solid freeze?
  3. Repeat with **dock power OFF** (card seated, unpowered). If the hang disappears → power/
     sequencing implicated (Class 3/5); if it persists unpowered → the trainer wedges on a
     present-but-dead endpoint (still Class 3 physics, Spacemit-style).
  4. **Swap the OCuLink cable**; reseat the dock. A cable alone "can hang training"
     (`boot-survival-kit.md:30-33`).
  5. If the board reaches any readable state: read **ARV 0x0D** (link-up byte) — 0 = never trained;
     1 = trained, hang is downstream (enumeration/ASPM/power-stable).
  6. Note **when the M.2 disappears** (power-on vs post-training) — `FIRMWARE-MENU-DIFF.md` §4e.
- **Known fix:** no firmware fix exists yet ("hang-with-card cause still unexplained" even on Q3,
  `ENABLE-OPTIONS.md:33`). Levers, in order: correct dock power sequencing (module rails stable +
  PERST held before board PERST deassert); verify adapter power-good/PERST behavior against the
  module's expectations; rated OCuLink cable; **Q3-only** levers once flashed: LinkUp Timeout
  300→1000 ms for a slow-training docked card (`V100-Q3-PLAYBOOK.md:115`) and forced Gen3
  (`V100-Q3-PLAYBOOK.md:101-105`); serial capture from power-on is the only forensic channel
  (`boot-survival-kit.md:34-35`, `docs/platform/known-issues.md:17`). Kernel-side cix#103 AER fix is
  post-OS only and irrelevant to this hang (`firmware/FLASH-SPEC.md:29` lists it as a
  kernel-side follow-up, correctly).

---

## Class 4 — ASPM during boot (UEFI-level training hang, not just the Linux `pcie_aspm=off` class)

### What is real, what is not

- **The Linux-side ASPM hang class is post-OS and does not apply to a pre-OS hang.** This board's
  cmdline already carries `pcie_aspm=off` (`boot-survival-kit.md:25,45`), and
  `pcie_aspm=force` is documented to cause lockups (local kernel 6.6 params doc
  `docs/v100/_ref/kernel-parameters-6.6.txt:4464-4469`, verified `docs/meta/repo-qa-2026-12-19.md:56`).
  Only the **UEFI-level** variant matters here: if the closed trainer enables ASPM during/after
  training and the docked card's ASPM implementation is flaky, the link can drop mid-init → hang.
- **ASPM L1 timing is a documented hardware concern on ARM PCIe controllers (primary sources):**
  - NVIDIA's own Tegra194 (ARM SoC) driver needed an `aspm-l1-entry-delay-ns` property because L1
    entrance latency must be programmed per-endpoint; default = maximum latency (7)
    (https://lore.kernel.org/all/20260409184034.GA508609@bhelgaas/ — Bjorn Helgaas / NVIDIA,
    Apr 2026). Mis-programmed L1 entrance latency → link drops entering L1.
  - The Spacemit-K1 **vendor** driver carries `k1_pcie_disable_aspm_l1()` as an init workaround —
    ARM SoC vendors disable ASPM L1 during bring-up as a matter of course (lore thread above).
- **This platform's ASPM surface:** stock defaults in the Q3/retail trees: `ASPM Max Support = L1`
  (`MGP1WSB.dsc:502` `PcdPcieRootPort0MaxAspmSupport|0x02`), per-port `ASPM = Disabled`
  (`CixPkg.dec:187`) — `V100-Q3-PLAYBOOK.md:60-67`. The DSDT publishes `max-aspm-support`/`aspm`
  from ARV bytes 0x43–0x4C (`V100-Q3-PLAYBOOK.md:65`), and the CIX kernel driver **clears L0s/L1
  bits from the root port's Link Capabilities when not set**, so the OS can only enable what
  firmware left (`docs/architecture.md:141-148` via playbook). Firmware copies setup values into
  those ARV bytes from `PlatformSetupVar.PcieAspm[]` (`PlatformSetupVariableInitDxe.c:114-115`
  via playbook) — i.e., **the trainer's ASPM behavior is setup-driven**.
- **0429 has a usable ASPM knob today:** the 0429 image carries a single **ASPM** item under
  PCIE Configuration → PCI Express X8(Port0) with values **{ASPM Disable, ASPM Enable, L0sL1}**
  (`FIRMWARE-MENU-DIFF.md` §2b, §3 — "0429 only has a simpler ASPM on/off"; the richer
  "ASPM Max Support" oneof + LinkUp Timeout + window + SMMU items are Q3-only, §2a rows 4/6/7/8).
  The 0429 *default* value for that item is not recorded in the menu-diff [GAP — read it on bench
  before changing]. So the operator can test this class **for free, no flash**.

### Distinguishing signature / 30-second test / fix

- **Distinguishing signature:** hang **after** link-up (mid/late POST or post-logo) that **toggles
  with the ASPM setting**; otherwise indistinguishable from Class 3 (both are trainer-stage).
  Weaker prior than Class 3 because the stock per-port ASPM default is Disabled in the source
  trees — the trainer would have to enable L1 anyway (or 0429's default differs) for this to bite.
- **30-second test:** in 0429 setup: photograph the current **ASPM** value → set **ASPM Disable** →
  Save & Exit (all PCIe items are RESET_REQUIRED, `V100-Q3-PLAYBOOK.md:45`) → card-in retry. Hang
  gone ⇒ Class 4 confirmed; hang identical ⇒ rule out (move on). Zero risk, zero flash.
- **Known fix:** ASPM = Disable at firmware level (0429 single item; Q3: ASPM Max Support =
  Disable + ASPM = Disable, `V100-Q3-PLAYBOOK.md:129`) + keep `pcie_aspm=off` on the kernel
  cmdline (already present). Never `pcie_aspm=force` (`boot-survival-kit.md:103`).

---

## Class 5 — dock and card-integration quirks (power, cooling, no display)

These are the V100-specific flavours that feed Classes 2/3; listed separately because the dock is a
first-class suspect. **Scope note:** an earlier version of this class assumed an SXM2 module on a
third-party adapter carrier. That hardware is not here and never was — the card is a standard PCIe
Tesla V100S in a Minisforum OCuLink dock — so SXM2 baseboard power-sequencing arguments do not apply
and have been removed rather than restated. What survives is what applies to a 250–300 W PCIe card
behind a dock.

1. **Power and inrush through the dock:** a 250–300 W card
   (`VOLTA-CAPABILITY.md:30`; 300 W default power limit) fed through a dock rather than a PSU rail
   direct is the power-sequencing/inrush suspect of Class 3 [INFERRED]. The card had **no working
   fan for its entire life on this board until 2026-12-20**, which is measured, not inferred, and is
   sufficient on its own to explain thermal collapse under load.
2. **Dock as signal-integrity surface:** OCuLink is a passive external link with no retimer budget
   for a marginal lane; Gen3 ×4 trained (measured), and AER counters are clean, so this is a standing
   suspect rather than an evidenced one.
3. **No display outputs:** pure compute card (`VOLTA-CAPABILITY.md:65-66`) — display always comes
   from the iGPU (HDMI); a "black screen" with the card seated is therefore **not** explained by
   the card lacking outputs (the iGPU should still paint); black-screen-before-logo points at the
   SoC/trainer, not the card's headlessness.
4. **Board power-on quirk:** "EC will not restore power after AC loss without power-key press or
   internal auto-power-on switch" (`docs/platform/known-issues.md:16`) — keep the power-on procedure
   identical across tests (same key/switch sequence) or you conflate EC state with card state.
5. **Hot-plug is contraindicated:** the slot's `_STA` is link-up gated by design and the whole
   failure history is cold-boot history (`V100-Q3-PLAYBOOK.md:205`); PciBusDxe has hotplug
   scaffolding but nothing local validates slot hot-plug. Cold-boot only.

### Distinguishing signature / 30-second test / fix

- **Signature:** card-power observables — fan spin / warmth / aux-LED after power-on; hang timing
  correlated with dock power application; M.2 disappearing **at power-on** (inrush) vs post-training
  (Class 3 discrimination, `FIRMWARE-MENU-DIFF.md` §4e).
- **30-second test:** (a) verify aux-power connector type + rating on the carrier before first
  spin (`boot-survival-kit.md:30-31`); (b) dock power on **before** board power-on; (c) feel/listen
  for card power after 10 s (fan, warmth); (d) if the dock has a power switch, repeat the board
  power-on with dock power off (Class 3 test step 3).
- **Fix:** correct/adequate carrier power + sequencing; directed airflow for the passive module
  (`boot-survival-kit.md:30-31`); rated OCuLink cable; then the Class 3 lever ladder.

---

## 6. Ranked probability for OUR exact case

**Historical** — written before the 2026-12-19 Q3 resolution and kept for the reasoning behind each
class. It assumed an SXM2 module on an adapter carrier; the hardware is a PCIe Tesla V100S in a
Minisforum OCuLink dock, which removes the carrier power-sequencing argument that weighted class 3+5
highest. Read the weights as indicative of the surviving classes, not as a current assessment.

Given: pre-OS hang only · card-present only · firmware 0429 · PCIe Tesla V100S in a Minisforum
OCuLink dock · OCuLink x8 slot on PRC0 · link-status byte visible in ARV table · M.2 disappears with
V100 present.

| # | Class | P(hang cause) | Why |
|---|---|---|---|
| 1 | **Class 3+5 fused — power/PERST/link-training on the external dock** | **~55–65%** | Only class whose signature matches *pre-OS + card-present-only*: the closed trainer runs with the card present regardless of gates (`PCIe-TOPOLOGY.md:46-50`). The **M.2-disappears** live fact is a power/brownout or system-destabilization signature with no firmware-level explanation (`FIRMWARE-MENU-DIFF.md` §4b,e). The Spacemit thread proves the exact physics on an ARM-class SoC (endpoint wedges controller register access → silent hang, no completion timeout; clean link-downs fail gracefully; card-specific) (lore URL above). The sky1 PHY/LTSSM error-latch family is documented on this SoC (cix#103 — post-OS, but proves the hardware family; **correction:** it is not itself a pre-OS cause). DLUC-off + strap-fixed width = no recovery from a marginal link (`pcie-bifurcation.md:52-66`). Power delivery through an external dock rather than a PSU rail direct is not standardised and is community-documented as a risk surface. Sub-split [INFERRED]: power/brownout ~30%, link/PERST trainer wedge ~25%, card/dock fault ~10%. |
| 2 | **Class 2 — MMIO/BAR exhaustion** | **~15–20% as hang cause; ~100% as usability blocker once the hang is fixed** | The 16 GiB-window-vs-BAR1 conflict on 0429 is **proven and unfixable on 0429** (no window item; patch 0010 math; V100 lacks ReBAR so even Q3 Auto picks Stock — `FIRMWARE-MENU-DIFF.md` §2a, patch 0010:7-11, `V100-Q3-PLAYBOOK.md:94`). BUT this platform's allocator **skips** on failure, it does not hang (`PciLib.c:720-733,863-874`; HeyMeco #7) — so Class 2 predicts "boots but invisible," not "hangs." The x86 precedent shows both signatures exist (BAR1-0M boots vs 32GB-POST-hang, Dell thread) — firmware-dependent, and this firmware's source says skip. Rank 2 because it is the *next* wall, and because the Dell 32GB POST-hang keeps a nonzero "some firmware hangs on big BAR" prior. |
| 3 | **Class 4 — UEFI-level ASPM** | **~10–15%** | 0429 carries a real ASPM knob (single item, {Disable, Enable, L0sL1} — `FIRMWARE-MENU-DIFF.md` §2b) and ASPM L1 entrance latency is a documented ARM-controller hazard (Tegra194 patch; Spacemit vendor `disable_aspm_l1` workaround — lore URLs above). But source-tree defaults are ASPM=Disabled per-port, and ASPM acts post-training; the trainer would have to enable L1 for this to bite. **Cheapest class to rule out: free setup test, no flash.** |
| 4 | **Class 1 — VBIOS/OpROM** | **<5% — source-refuted as a hang cause** | No x86 OpROM execution exists in EDK2 (upstream or this fork): PCAT OpROMs are load-only; EFI OpROMs dispatch via LoadImage/StartImage and x64 images fail closed on arm64 (Class 1 §1–2, URLs above). The only stall vector is the ROM-BAR MMIO read on an unresponsive card = Class 3. Listed so the team does **not** chase VBIOS flashing (brick risk documented). |
| 5 | Unexplained residual | ~5–10% | Board-level hardware (OCuLink connector/riser fault, board rail), EC power-state quirk (`docs/platform/known-issues.md:16`), or closed-trainer behavior invisible in any source (the trainer is closed-source — `docs/closed-firmware.md`). UART capture from power-on is the only way to convert this residual (`boot-survival-kit.md:34-35`). |

**Postscript — concurrent data point (commit `f2c403e`, landed during this research):** "V100 ALIVE
on Q3+blacklist: c1:00.0 PG500-216 (32 GB V100S PCIe …) enumerated in predicted PRC0 range; BAR1 32GiB
pending 64G window menu." Implications: (a) the pre-OS hang **did not reproduce on Q3 firmware** in
that test — consistent with the hang being **0429-specific or state-dependent** (dock power/
sequencing state at test time), which *strengthens* the Class 3+5 ranking (a state-dependent hang
is exactly what power/PERST marginality produces); (b) enumeration at c1:00.0 inside the predicted
PRC0 bus range proves the x8 link **can** train with this card+dock — the training path is not
universally broken; (c) "BAR1 32GiB pending 64G window menu" — **since executed: window 64 G applied, BAR1 measured 32 GiB @ 0x1800000000 (2026-12-20, FACTS §8)** — confirmed Class 2 as the **next wall**
(32 GiB BAR1 unplaceable in stock 16 GiB; 64G manual window required); (d) the blacklist implies
the Q3 boot needed kernel-module mitigation (kbase family) — the two-variable flash risk stands
(`FLASH-EVENT-2026-12-19.md`).

**Top 3 with discriminators up front (for the lead):**

1. **Dock power/PERST/link-training (Class 3+5).** Discriminator: hang timing vs **dock power
   state** (hang disappears with dock power off ⇒ power/sequencing; persists ⇒ trainer wedges on a
   dead endpoint) + **M.2 disappears at power-on** (inrush) vs post-training (AER/strap) + ARV 0x0D
   = 0 + reset-loop period (~20 s on 0429 [INFERRED] vs solid freeze). Test: Class 3 suite steps
   1–6, all physical, no flash.
2. **MMIO/BAR exhaustion (Class 2).** Discriminator: **"boots but invisible"** (no C0–FF in shell
   `pci`/`devtree`; `10de` absent or `BAR1 0M`) — *not* a hang. Proven 0429 blocker (16 GiB window,
   no ReBAR, no window knob); guaranteed next wall; fix = Q3 + manual 32G window + matched kernel
   (two-variable, brick precedent exists).
3. **UEFI ASPM (Class 4).** Discriminator: hang **toggles** with the 0429 setup ASPM item
   (Disable vs current). Free, zero-risk, no flash — do this one first as a cheap elimination
   before any flash decision.

**Do not chase:** VBIOS/OpROM (Class 1) — source-refuted; cix#103 as a *pre-OS* cause — it is a
post-OS kernel AER storm (correction to `PCIe-TOPOLOGY.md:46-50` / `boot-survival-kit.md:4`);
bifurcation — no runtime bifurcation exists on Sky1 (`FIRMWARE-MENU-DIFF.md` §4a); "Above 4G"
setup hunting — no such item exists in any image (`FIRMWARE-MENU-DIFF.md` §2a row 11).

---

## 7. Source list + retrieval caveats

### Web (all fetched 2026-12-19)

- https://github.com/HeyMeco/edk2-cix-sky1 — firmware repo (remote of local clone
  `reference/q3-research/edk2-cix-sky1`); issues #4/#5/#7 via
  https://api.github.com/repos/HeyMeco/edk2-cix-sky1/issues (Armbian kernel mismatch; MS-R1
  brick+recover; I/O-window device-hiding). **No MMIO-window-failure report found in its tracker.**
- https://github.com/Neol00/edk2-cix-unlocked — issues #2 (SMMU IORT storm → freeze, post-OS),
  #10 (Orion O6 + AMD GPU running; PSU run-on), #12 (firmware layout) via
  https://api.github.com/repos/Neol00/edk2-cix-unlocked/issues . **No MMIO-window-failure report
  found here either**; window verification record = `docs/validation.md:14` ("verified on an Orion
  O6 by its original author").
- https://github.com/cixtech/cix-linux-main/pull/103 — AER interrupt storm / LTSSM-transition latch
  / hard lockup on 7.x / "waiting PHY is ready! retries = 1" (post-OS; sky1 PHY error family).
- https://lore.kernel.org/all/20260825052249.66921-1-bbanelli@gmail.com/ — Spacemit-K1 endpoint
  hard-hang (pre-link-training DBI write, no completion timeout); graceful link-down; vendor
  survives; PERST+100 ms sequence; `k1_pcie_disable_aspm_l1()` workaround.
- https://lore.kernel.org/all/20260409184034.GA508609@bhelgaas/ — Tegra194 ASPM L1 entrance
  latency (`aspm-l1-entry-delay-ns`), NVIDIA/Bjorn, Apr 2026.
- https://raw.githubusercontent.com/tianocore/edk2/master/MdeModulePkg/Bus/Pci/PciBusDxe/PciOptionRomSupport.c
  — upstream OpROM: EFI-image-only LoadImage/StartImage (:79-81, :741-756); no x86 execution.
- https://forums.developer.nvidia.com/t/tesla-v100-32gb-pcie-detected-as-sxm2-original-vbios-verification/390481
  — third-party identity-strap lore (not our part: ours reports `10de:1df0`), dock power/cooling risks, no VBIOS cross-flash.
- https://forums.developer.nvidia.com/t/tesla-v100-16g-pcie-on-dell-precision-7920t/351568 —
  "BAR1 is 0M @ 0x0" skip signature; steve396 32GB POST hang ("errors out on CPU0 pcie and hangs
  up on CPU1"); liamerskine91 fix PDF (image-only).
- https://forums.developer.nvidia.com/t/nvrm-this-pci-i-o-region-assigned-to-your-nvidia-device-is-invalid/81645
  — canonical BAR-allocation-failure family (38 replies).
- https://pcisig.com/specification-overview/oculink — OCuLink spec + power appendices (existence).

### Local (repo files; paths relative to `C:\Projects\MS-R1`)

- `reference/q3-research/edk2-cix-sky1/patches/2026Q3/edk2-platforms/0009-…-keep-a-non-zero-IO-window.patch`
  (I/O-window skip behavior; Io.Base=0 garbage/fault on discrete-GPU legacy BARs)
- `reference/q3-research/edk2-cix-sky1/patches/2026Q3/edk2-platforms/0010-…-selectable-PCIe-64-bit-MMIO-window.patch`
  (16 GiB window math; 16 GiB BAR fills window → resize fails; 32 GiB BAR unplaceable; base
  relocation kills card + iGPU; `mLayouts[]`; Auto keys off ReBAR)
- `reference/q3-research/edk2-cix-sky1/docs/architecture.md:125-179` (window + I/O-window docs),
  `docs/validation.md:14` (window verified on Orion O6)
- `docs/v100/_research/cix-edk2-platforms/Platform/CIX/Sky1/Drivers/Pci/PciBusDxe/PciOptionRomSupport.c`
  (OpROM load-only :379-570; EFI dispatch :731-746), `PciLib.c:543,720-733,841-844,863-874`
  (allocator skip-on-failure), `Silicon/CIX/Sky1/Library/PciHostBridgeLib/PciHostBridgeLib.c:122-123,217-221`
  (Io.Base=0; link-down bridge skip) — retail 2026Q3-RC2.3 tree, best proxy for 0429 BL33
- `docs/firmware/firmware-menu-diff.md` (0429 setup surface: Port0 menu exists; window/SMMU/
  LinkUp/ASPM-Max are Q3-only; no "Above 4G" item anywhere; §4 live facts incl. M.2-disappears)
- `docs/v100/q3-playbook.md` (:30 link-down skip, :45 RESET_REQUIRED, :60-67 ASPM
  defaults, :94 no-ReBAR→Auto picks Stock, :115 LinkUp Timeout, :205 cold-boot only, :243-252
  abort criteria, :274 detection)
- `docs/v100/pcie-topology.md` (:9-31 PRC0 mapping/windows, :46-50 trainer-runs-regardless
  hypothesis, :57-66 Gen/strap, :81-82 ARV correction), `ENABLE-OPTIONS.md` (:6-20 ARV/byte layout,
  :23-43 Q3 options, :58-63 unknowns), `boot-survival-kit.md` (:26-35 checklist, :74 pull-card
  escape), `VOLTA-CAPABILITY.md` (:27-31, :65-68), `docs/v100/_ref/kernel-parameters-6.6.txt`
  (:4464-4469 aspm-force lockup)
- `docs/platform/known-issues.md` (:16 EC power-on, :17 silent hangs), `pcie-bifurcation.md`
  (:52-66 straps/DLUC/x211, :180 x2-fix + Lenovo CD8180 corroboration), `firmware/FLASH-SPEC.md:29`
  (cix#103 + x2-fix as kernel-side follow-ups)

### Caveats / gaps (honest)

1. **0429 BL33 vs open tree:** the open-source tree is 2026Q3-RC2.3; the 0429 vendor image differs
   in BL33 (`docs/validation.md:10` via HeyMeco). Source-level claims about 0429 are the best
   available proxy; the menu-diff (offline image analysis) is the image-verified layer.
2. **Search retrieval degraded this session:** Bing/duckduckgo/websearch backends returned bot-
   degraded generic results; reddit.com 403; sffed.com connection timed out. **Not retrievable:**
   sffed OCuLink threads, Minisforum-forum / r/minisforum GPU reports, Jetson Orin eGPU threads,
   Asahi/Apple-Silicon eGPU reports, Ampere/ThunderX2-with-NVIDIA reports, Qualcomm-laptop reports.
   This is an environment limitation, **not** evidence of absence in the wild; the verdicts that
   rest on source code (Classes 1, 2 allocator behavior, 4 defaults) do not depend on those.
3. **No published sequencing spec for this dock** (Minisforum OCuLink); dock sequencing claims
   are community-documented + PCIe-convention inference, labelled as such.
4. **0429 WDT period/disarm behavior** not in local sources — the ~20 s loop prediction is
   [INFERRED] from patch 0004's "raises 20 s→90 s" framing; verify on bench.
5. **V100 BAR1 actual size (16 vs 32 GiB) and ReBAR absence** should be confirmed on bench
   (`lspci -vv`) before committing to a window setting.
