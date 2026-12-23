# BOOT-SURVIVAL KIT — first V100-present boot on MS-R1 (CIX CP8180)

Purpose: the board must NOT hard-hang again. Last attempt hung **before OS** (suspect: PCIe
enumeration / AER storm territory — cix-linux-main issue #103; V100 attempt left zero OS residue).
This kit is a checklist for the next window. **It is documentation only — nothing here has been
executed. Do not run `msr1-esp-rw` / `msr1-esp-ro` / any ESP tooling now (benchmark owns the
board).**

## 0. Ground truth we build on (from local dumps + dossier)

- The x8/OCuLink path is **PRC0** (x8 RC, ctrl-id 0, ECAM 0x2C000000, buses C0-FF) — see
  PCIe-TOPOLOGY.md. Port0 is **enabled-by-default** (`PcdPcieRootPort0Enable=TRUE`, x8, in both
  the retail and HeyMeco trees).
- `GETV(0x0D)` reads byte 0x0D of the RAM-side ARV/GPNV table at 0xFFFE0000, rebuilt every boot:
  it is the **RP0 link-up status** (0 = empty slot = normal), **not** a factory SKU byte. PRC0's
  ACPI `_STA` is gated on that link-status byte (Dsdt-CdnsPcie.asl:109-117), and UEFI skips
  link-down root bridges — so an untrained link is invisible (no ECAM, no OS device) until it
  trains. With the card seated and the link trained it enumerates as `c1:00.0 GV100GL`
  (`FACTS.md` §8).
- Kernel cmdline options below only help if a failure is in **Linux**, not EDK2. Keep both tiers.

## 1. Pre-boot checklist (card OUT baseline first)

- [ ] Boot with **no card** (proven-good baseline). Record: `cat /proc/cmdline`, `lspci -tv`,
      `dmesg | grep -iE 'pcie|aer|smmu'`, GRUB config state, ESP listing (`/boot/efi` contents).
- [ ] Confirm current cmdline already carries `pcie_aspm=off` (dossier: yes) — keep it.
- [ ] Check UEFI for **Above-4G decoding / MMIO high size** settings. The card is **32 GB**
      (operator-inspected; BAR1 = 32 GiB). PRC0's stock _CRS declares only a 16 GiB 64-bit window
      (0x18_0000_0000–0x1B_FFFF_FFFF), which a 32 GiB BAR1 will not fit — the 2026Q3 firmware /
      patch 0010 "PCIe 64-bit Window" = 64 G provides the room (measured, FACTS §8). Verify what
      EDK2 actually allocates before blaming Linux.
- [ ] V100 power/cooling: 250 W TDP, **passive** card — needs directed airflow + correct aux
      power connector before first spin. OCuLink cabling: confirm the cable/connector the owner
      used is rated for the link and that PERST#/refclk wiring is sane (a bad cable alone can
      hang training).
- [ ] Serial/UART: locate the debug UART (if the board exposes one) — it is the ONLY forensic
      channel for a pre-OS hang. Note console= settings in current cmdline.

## 2. Defensive kernel cmdline (for the Linux tier)

Add to a **non-default** GRUB entry (see §3), one tier at a time:

| Option | Effect | Notes |
|---|---|---|
| `pci=noaer` | Disables AER reporting entirely | Prime suspect given cix#103 AER-storm history. First thing to try. |
| `pcie_ports=native` | Linux takes over PCIe port services (PME/AER/DPC/hotplug) even without _OSC permission | Alternative branch if firmware-first AER handling is the problem. Use INSTEAD of (not with) `pci=noaer`. |
| `pcie_aspm=off` | ASPM off | Already on this board's cmdline; keep. (`pcie_aspm=force` is documented to cause lockups — never use.) |
| `iommu.passthrough=1` | SMMU bypass for DMA | Fallback if nvidia-uvm/arm-smmu-v3 stage-1 faults appear post-detection. |
| `pci=realloc` | Reallocate bridge windows if firmware under-allocated | Useful if BAR allocation fails for the big-BAR GPU. |
| `pci=nomsi` | MSI off system-wide (INTx) | Last resort for interrupt-storm hangs; costs performance/MSI-X. |
| `pcie_pme=nomsi` | PME via INTx only | Narrower variant of the above. |

Caveats (verified against kernel 6.6 `Documentation/admin-guide/kernel-parameters.txt`, kept at
`_ref/kernel-parameters-6.6.txt`):
- `pci=assign-busses` and `pci=nocrs` are documented **[X86]** — likely no-ops on arm64. Don't
  rely on them; if bus/resource assignment is the issue, the lever is firmware, not these flags.
- `pci=noaer` requires `CONFIG_PCIEAER` in the kernel (check `/boot/config-$(uname -r)`).

## 3. Blind-revert strategy (headless, GRUB/ESP)

The board boots headless via ESP `startup.nsh` automation; ESP is mounted RO by default; policy:
**nothing on the ESP is replaced, only added alongside** (`/etc/msr1/boot-policy.md` on board).

1. **Before the attempt** (in a board window, with msr1-esp tooling as policy allows):
   - Copy current `startup.nsh` and the active `grub.cfg` alongside themselves
     (`*.bak-<date>`), record sha256 of both.
   - Read `startup.nsh` to learn whether it invokes GRUB or boots a kernel entry directly.
2. **Make the experiment non-default**: add a NEW GRUB menuentry carrying the §2 options, keep
   the existing entry as default with a short timeout that falls back to it. If the experimental
   entry hangs, a power-cycle returns to the default (known-good) entry with **no interaction** —
   that is the blind-revert property we need.
   - If startup.nsh bypasses GRUB: add a second .nsh-driven path or a BootNext one-shot per the
     board's established BootNext pattern (README row 4: OS-side re-arm; note `dmpstore` cannot
     write firmware globals).
3. **Never edit the default entry in place.** Additive only.
4. Physical revert always exists: unplug the OCuLink card → board boots clean (proven baseline).

## 4. If it still hangs (pre-OS, card in, defensive cmdline in)

- Power-cycle, boot card-out, confirm baseline healthy → the hang is **firmware/PCIe-training**
  territory, not Linux. Kernel cmdline cannot fix it.
- Levers, in order of risk:
  1. **BIOS/firmware update** (README row 3: fully feasible headless, `-s pkg 7` UEFI-only,
     rollback entry built — deferred so far; this is the lever if the hang is firmware).
  2. **SKU-byte investigation**: the gate is `GETV(0x0D)` = byte at phys `0xFFFE000D`. Direct
     read is blocked (`/dev/mem` strict devmem on R1). Flipping it is a factory-config change —
     needs vendor tooling/risk acceptance (see FLASH-SPEC/CDCB knowledge in firmware/). Do NOT
     poke this casually; it gates PRC0+PCP0+PCI0 together.
  3. Ask CIX / check cix-linux-main #103 for the known sky1 PCIe init hang + fix (dossier also
     references a `sky1-x2-strap` fix — strap-related training failures are a known family).
- Capture whatever UART output exists before/while hanging; it is the only evidence channel.

## 5. Post-boot verification (if OS is reached with card present)

- [ ] `lspci -vvv` — expect a `10de:xxxx` Volta endpoint behind the x8 RC (buses C0-FF) IF
      firmware exposed PRC0. If nothing appears: PRC0 still gated → firmware/SKU route (§4).
- [ ] `dmesg | grep -iE 'aer|pcieport|10de'` — watch for correction storms even on "successful" boots.
- [ ] Only then install the driver per DRIVER-PLAN.md (proprietary module; Volta ≠ open modules).
- [ ] Record link state: expect **Gen3 x8** (V100 is Gen3; RC is Gen4-capable) ≈ 7.9 GB/s raw.

## 6. Do-not list

- Do NOT run `msr1-esp-rw`/`msr1-esp-ro`/`msr1-esp-stage`/`msr1-esp-check` outside a board window.
- Do NOT replace ESP files (add alongside only).
- Do NOT `pcie_aspm=force`.
- Do NOT assume the 32 GB V100's BAR1 fits the 16 GiB aperture — check first.
- Do NOT SSH anywhere for this (mission constraint; benchmark owns the board).